-- SOFA · 5.58 · RPC orquestador sign_encounter_and_queue.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (sign_encounter_and_queue).
--
-- Qué resuelve: unir el flujo que antes dependía de dos llamadas del
-- cliente (firma, luego capturar reclamación). Si la red fallaba entre
-- medias, quedaba un encuentro firmado sin service_line o viceversa.
-- Ahora ambas cosas viven en una sola transacción.
--
-- Formato de clinical.procedures (opcional, lo manda la UI HCE):
--   [{"procedure_id": "<uuid>", "quantity": 1, "amount": 2500, "notes": "..."}]
-- Si falta o es array vacío → solo firma (consultas sin procedimiento
-- facturable: seguimiento, telemedicina de orientación).
--
-- Reutiliza:
--   - public.sign_encounter (PR #D): firma y calcula SHA server-side.
--   - public.capture_claim: valida contrato + tarifa, aplica reglas de
--     duplicados, no_contracted, etc. (ya en producción desde hace meses).
--   - public.link_appointment_claim: liga la primera línea a la cita.
--
-- Idempotencia:
--   - Si el encuentro ya está firmado Y ya tiene service_line_id, devuelve
--     el estado actual sin volver a encolar (queued: false, reason: already_queued).
--   - Si está firmado pero sin línea (porque la primera llamada firmó pero
--     capture_claim falló y el usuario reintenta), capture_claim se vuelve
--     a invocar. En ese caso la firma original se respeta (es idempotente).

create or replace function public.sign_encounter_and_queue(
  p_appointment uuid,
  p_clinical jsonb
) returns jsonb
language plpgsql security definer set search_path to '' as $$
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
end $$;

grant execute on function public.sign_encounter_and_queue(uuid, jsonb) to authenticated;
