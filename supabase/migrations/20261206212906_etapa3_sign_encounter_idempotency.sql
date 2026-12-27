-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261206212906  name: etapa3_sign_encounter_idempotency

-- Etapa 3 · Adopta app.ensure_idempotent en las RPCs de firma que la UI invoca.
-- sign_encounter no necesita helper porque ya es naturalmente idempotente por
-- signed_at IS NOT NULL. sign_encounter_and_queue y append_to_signed_encounter sí,
-- porque un doble clic puede encolar service_lines duplicadas o crear adendas duplicadas
-- antes de que la primera llegue a materializarse.
--
-- Diseño: se añade p_idempotency_key text DEFAULT NULL como ÚLTIMO parámetro. Si viene,
-- se llama app.ensure_idempotent al entrar (lanza P0IDM en el 2do intento). Si viene NULL,
-- comportamiento anterior (compat hacia atrás con cualquier cliente que aún no lo mande).

create or replace function public.sign_encounter_and_queue(
  p_appointment     uuid,
  p_clinical        jsonb,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_sign record;
  a public.appointments;
  v_procs jsonb;
  v_proc jsonb;
  v_first_line uuid;
  v_line_id uuid;
  v_capture jsonb;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;

  -- Idempotencia antes de leer appointment: si llega doble clic con la misma key,
  -- el segundo intento aborta antes de siquiera disputar el FOR UPDATE del encuentro.
  if p_idempotency_key is not null then
    select organization_id into a.organization_id from public.appointments where id = p_appointment;
    perform app.ensure_idempotent('sign_encounter_and_queue', p_idempotency_key, a.organization_id);
  end if;

  -- Firma: idempotente por naturaleza (signed_at check).
  select appointment_id, signed_at, signature_sha into v_sign
    from public.sign_encounter(p_appointment, p_clinical);

  select * into a from public.appointments where id = p_appointment;
  if not found then raise exception 'Encuentro no encontrado' using errcode='P0002'; end if;

  if a.service_line_id is not null then
    return jsonb_build_object(
      'appointment_id', v_sign.appointment_id,
      'signed_at', v_sign.signed_at,
      'signature_sha', v_sign.signature_sha,
      'service_line_id', a.service_line_id,
      'queued', false,
      'reason', 'already_queued'
    );
  end if;

  v_procs := coalesce(p_clinical->'procedures', '[]'::jsonb);
  if jsonb_typeof(v_procs) <> 'array' or jsonb_array_length(v_procs) = 0 then
    return jsonb_build_object(
      'appointment_id', v_sign.appointment_id,
      'signed_at', v_sign.signed_at,
      'signature_sha', v_sign.signature_sha,
      'service_line_id', null,
      'queued', false,
      'reason', 'no_procedures'
    );
  end if;

  if a.payer_type <> 'ars' or a.ars_id is null then
    raise exception 'Solo citas con pagador ARS pueden encolarse por este RPC' using errcode='22023';
  end if;

  for v_proc in select * from jsonb_array_elements(v_procs) loop
    if (v_proc->>'procedure_id') is null then
      raise exception 'Cada procedimiento requiere procedure_id' using errcode='22023';
    end if;
    v_capture := public.capture_claim(
      p_provider           => a.provider_id,
      p_ars                => a.ars_id,
      p_procedure          => (v_proc->>'procedure_id')::uuid,
      p_service_date       => a.appointment_date,
      p_patient_name       => a.patient_name,
      p_member             => a.member_number,
      p_authorization      => a.authorization_number,
      p_patient_doc        => a.patient_doc,
      p_amount             => nullif(v_proc->>'amount','')::numeric,
      p_quantity           => coalesce(nullif(v_proc->>'quantity','')::numeric, 1),
      p_care_mode          => null,
      p_clinic             => null,
      p_notes              => v_proc->>'notes',
      p_discrepancy_reason => null,
      p_not_contracted     => 'bloquear',
      p_exception_reason   => null,
      p_allow_duplicate    => false,
      p_center             => a.center_id
    );
    v_line_id := (v_capture->>'service_line_id')::uuid;
    if v_line_id is null then v_line_id := (v_capture->>'id')::uuid; end if;
    if v_line_id is null then
      raise exception 'capture_claim no devolvió service_line_id: %', v_capture using errcode='P0001';
    end if;
    if v_first_line is null then v_first_line := v_line_id; end if;
  end loop;

  perform public.link_appointment_claim(p_appointment, v_first_line);

  return jsonb_build_object(
    'appointment_id', v_sign.appointment_id,
    'signed_at', v_sign.signed_at,
    'signature_sha', v_sign.signature_sha,
    'service_line_id', v_first_line,
    'queued', true,
    'procedures_queued', jsonb_array_length(v_procs)
  );
end $function$;

comment on function public.sign_encounter_and_queue(uuid, jsonb, text) is
  'Firma el encuentro + encola service_lines atomicamente. p_idempotency_key opcional: si viene, el 2do intento con la misma clave lanza P0IDM (Etapa 1 helper).';

-- Idem para append_to_signed_encounter.
create or replace function public.append_to_signed_encounter(
  p_original        uuid,
  p_clinical        jsonb,
  p_reason          text,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_addendum_id uuid;
  v_now timestamptz := now();
  v_sha text;
  orig public.appointments;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_reason is null or length(trim(p_reason)) < 10 then
    raise exception 'El motivo del addendum requiere al menos 10 caracteres' using errcode='22023';
  end if;
  if p_clinical is null or jsonb_typeof(p_clinical) <> 'object' then
    raise exception 'clinical_json debe ser un objeto JSONB' using errcode='22023';
  end if;

  select * into orig from public.appointments where id = p_original;
  if not found then raise exception 'Encuentro original no encontrado' using errcode='P0002'; end if;
  if orig.signed_at is null then raise exception 'El encuentro original no esta firmado; no se puede adenda' using errcode='22023'; end if;
  if orig.provider_id <> v_uid then raise exception 'Solo el medico duenio del encuentro puede agregar addendum' using errcode='42501'; end if;

  v_org := orig.organization_id;

  -- Idempotencia: doble clic en "Firmar addendum" no duplica la fila.
  if p_idempotency_key is not null then
    perform app.ensure_idempotent('append_to_signed_encounter', p_idempotency_key, v_org);
  end if;

  v_addendum_id := gen_random_uuid();
  v_sha := encode(public.digest(v_addendum_id::text || '|' || v_uid::text || '|' || v_now::text || '|' || p_clinical::text, 'sha256'), 'hex');

  insert into public.appointments (
    id, organization_id, provider_id, patient_name, patient_doc, member_number, phone, payer_type, ars_id,
    authorization_number, appointment_date, appointment_time, center_id, duration_min, status,
    clinical_json, signature_sha, signed_at, signed_by, created_by,
    original_encounter_id, addendum_reason
  ) values (
    v_addendum_id, v_org, orig.provider_id, orig.patient_name, orig.patient_doc, orig.member_number, orig.phone, orig.payer_type, orig.ars_id,
    orig.authorization_number, orig.appointment_date, orig.appointment_time, orig.center_id, orig.duration_min, 'atendida',
    p_clinical, v_sha, v_now, v_uid, v_uid,
    p_original, trim(p_reason)
  );

  return jsonb_build_object(
    'addendum_id', v_addendum_id,
    'original_encounter_id', p_original,
    'signed_at', v_now,
    'signature_sha', v_sha
  );
end $function$;

comment on function public.append_to_signed_encounter(uuid, jsonb, text, text) is
  'Adenda medico-legal sobre encuentro firmado. Crea nuevo encuentro ligado al original. p_idempotency_key opcional: si viene, el 2do intento con la misma clave lanza P0IDM.';
