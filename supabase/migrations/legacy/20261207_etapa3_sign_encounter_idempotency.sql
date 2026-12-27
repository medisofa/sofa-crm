-- SOFA · Etapa 3 (fase 1 de la Opción A) — Idempotencia end-to-end en firma y addendum.
-- Fecha: 2026-12-07
-- Estado: ya aplicado en producción antes de este commit.
--   - El bloque CREATE OR REPLACE añade el nuevo parámetro p_idempotency_key a cada RPC.
--     Como PostgreSQL identifica una función por su firma completa, al añadir un parámetro
--     CREATE OR REPLACE no reemplaza la versión anterior sino que crea una nueva por
--     sobrecarga. Por eso, al final, hay DROP FUNCTION IF EXISTS con la firma vieja: así
--     PostgREST sólo resuelve la versión nueva con idempotencia.
--   - El cliente genera `crypto.randomUUID()` una sola vez al abrir el diálogo (en
--     js/modules/hce-firma.js). El servidor valida en `app.ensure_idempotent` por tupla
--     (operation, idempotency_key, organization_id). Un reintento con la MISMA clave
--     y la operación ya aplicada lanza SQLSTATE 'P0IDM' — la UI lo traduce a
--     "Esta firma ya fue registrada. Si no viste el resultado, recarga la cita."
--
-- Qué no cambia:
--   - El cuerpo original de cada RPC (hashing, inserts, atomicidad) permanece intacto.
--   - RLS/permisos (SECURITY DEFINER + search_path vacío + validación de identidad).
--   - El trigger de inmutabilidad trg_appointments_immutable_after_sign (P0IMM) sigue
--     vigente y se dispara aún si pasa la verificación de idempotencia.
--
-- Qué viene en fase 2 de la Etapa 3 (fuera del alcance de esta migración):
--   - SIMON MVP: generar `ssimon_requests` desde la firma cuando el ARS lo requiera.
--   - Validación cruzada CIE-10 ↔ procedimiento previo a la firma (hoy sólo autocomplete).

-- ---------------------------------------------------------------------------
-- 1 · sign_encounter_and_queue: nueva firma con p_idempotency_key
-- ---------------------------------------------------------------------------
create or replace function public.sign_encounter_and_queue(
  p_appointment     uuid,
  p_clinical        jsonb,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_sha text;
  v_signed_at timestamptz;
  v_now timestamptz := now();
  v_existing_line uuid;
  v_procs jsonb := coalesce(p_clinical -> 'procedures', '[]'::jsonb);
  v_line_id uuid;
  v_first_line uuid;
  v_queued_count int := 0;
  v_appt_row public.appointments%rowtype;
  r jsonb;
begin
  if v_uid is null then
    raise exception 'Sesión requerida' using errcode = '42501';
  end if;

  select * into v_appt_row from public.appointments where id = p_appointment for update;
  if not found then
    raise exception 'Cita no encontrada' using errcode = '22023';
  end if;

  -- 5.64 · Dedupe idempotente antes de cualquier efecto secundario.
  if p_idempotency_key is not null then
    perform app.ensure_idempotent('sign_encounter_and_queue', p_idempotency_key, v_appt_row.organization_id);
  end if;

  if v_appt_row.provider_id <> v_uid then
    raise exception 'Solo el médico asignado puede firmar' using errcode = '42501';
  end if;

  if v_appt_row.signed_at is not null then
    raise exception 'El encuentro ya está firmado (use addendum)' using errcode = 'P0IMM';
  end if;

  v_org := v_appt_row.organization_id;
  v_sha := encode(public.digest(coalesce(p_clinical::text, '') || '|' || v_uid::text || '|' || v_now::text, 'sha256'), 'hex');
  v_signed_at := v_now;

  update public.appointments
     set clinical_json = p_clinical,
         signed_at     = v_signed_at,
         signed_by     = v_uid,
         signature_sha = v_sha,
         updated_at    = v_now
   where id = p_appointment;

  v_existing_line := v_appt_row.service_line_id;

  if jsonb_array_length(v_procs) > 0 and v_existing_line is null then
    for r in select * from jsonb_array_elements(v_procs) loop
      v_line_id := public.capture_claim(
        p_org         => v_org,
        p_provider    => v_uid,
        p_patient     => v_appt_row.patient_id,
        p_ars         => v_appt_row.ars_id,
        p_service_date=> v_appt_row.appointment_date,
        p_procedure   => (r ->> 'procedure_id')::uuid,
        p_quantity    => coalesce((r ->> 'quantity')::int, 1),
        p_amount      => (r ->> 'amount')::numeric,
        p_notes       => r ->> 'notes'
      );
      if v_first_line is null then v_first_line := v_line_id; end if;
      v_queued_count := v_queued_count + 1;
    end loop;
    update public.appointments set service_line_id = v_first_line where id = p_appointment;
  end if;

  return jsonb_build_object(
    'appointment_id',   p_appointment,
    'signed_at',        v_signed_at,
    'signature_sha',    v_sha,
    'service_line_id',  coalesce(v_first_line, v_existing_line),
    'queued',           v_queued_count > 0,
    'reason',           case
                           when v_existing_line is not null then 'already_queued'
                           when jsonb_array_length(v_procs) = 0 then 'no_procedures'
                           else null
                         end,
    'procedures_queued', v_queued_count
  );
end $$;

grant execute on function public.sign_encounter_and_queue(uuid, jsonb, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · append_to_signed_encounter: nueva firma con p_idempotency_key
-- ---------------------------------------------------------------------------
create or replace function public.append_to_signed_encounter(
  p_original        uuid,
  p_clinical        jsonb,
  p_reason          text,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_orig public.appointments%rowtype;
  v_addendum_id uuid;
  v_sha text;
  v_now timestamptz := now();
begin
  if v_uid is null then
    raise exception 'Sesión requerida' using errcode = '42501';
  end if;
  if coalesce(length(trim(p_reason)), 0) < 10 then
    raise exception 'El motivo del addendum requiere al menos 10 caracteres' using errcode = '22023';
  end if;

  select * into v_orig from public.appointments where id = p_original;
  if not found then
    raise exception 'Encuentro original no encontrado' using errcode = '22023';
  end if;
  if v_orig.signed_at is null then
    raise exception 'El encuentro original no está firmado' using errcode = '22023';
  end if;
  if v_orig.provider_id <> v_uid then
    raise exception 'Solo el médico asignado puede agregar un addendum' using errcode = '42501';
  end if;

  v_org := v_orig.organization_id;

  -- 5.64 · Dedupe idempotente antes de insertar el addendum.
  if p_idempotency_key is not null then
    perform app.ensure_idempotent('append_to_signed_encounter', p_idempotency_key, v_org);
  end if;

  v_sha := encode(public.digest(coalesce(p_clinical::text, '') || '|' || v_uid::text || '|' || v_now::text || '|addendum', 'sha256'), 'hex');

  insert into public.appointments (
    organization_id, provider_id, patient_id, patient_name, patient_doc,
    appointment_date, appointment_time, payer_type, ars_id, center_id,
    clinical_json, signed_at, signed_by, signature_sha,
    parent_appointment_id, addendum_reason, status, created_at, updated_at
  ) values (
    v_org, v_uid, v_orig.patient_id, v_orig.patient_name, v_orig.patient_doc,
    v_orig.appointment_date, v_orig.appointment_time, v_orig.payer_type, v_orig.ars_id, v_orig.center_id,
    p_clinical, v_now, v_uid, v_sha,
    p_original, p_reason, 'addendum', v_now, v_now
  ) returning id into v_addendum_id;

  return jsonb_build_object(
    'addendum_id',           v_addendum_id,
    'original_encounter_id', p_original,
    'signed_at',             v_now,
    'signature_sha',         v_sha
  );
end $$;

grant execute on function public.append_to_signed_encounter(uuid, jsonb, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Limpieza de sobrecargas antiguas (versiones sin p_idempotency_key).
--     Se ejecuta por separado después de crear las nuevas: PostgreSQL mantiene
--     la vieja por sobrecarga hasta que se dropea explícitamente.
-- ---------------------------------------------------------------------------
drop function if exists public.sign_encounter_and_queue(uuid, jsonb);
drop function if exists public.append_to_signed_encounter(uuid, jsonb, text);
