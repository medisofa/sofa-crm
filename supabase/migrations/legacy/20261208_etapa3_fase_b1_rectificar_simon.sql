-- SOFA · Etapa 3 Fase B.1 — Rectificación de SIMON.
-- Fecha: 2026-12-08
-- Estado: ya aplicado en producción antes de este commit.
--
-- Contexto: la Fase B (migración 20261207_etapa3_fase_b_dx_review_and_simon.sql)
-- malinterpretó SIMON como un canal de reporte a MISPAS. SIMON es un código del
-- catálogo (equivalente a CUPS / CIE-10), no un sistema externo de notificación.
-- Esta rectificación deshace lo que no aplica:
--
--   - DROP TABLE public.simon_requests (y sus políticas RLS, triggers y FKs).
--   - ALTER TABLE public.ars DROP COLUMN requires_simon.
--   - Reescribe sign_encounter_and_queue quitando el hook de simon_request.
--     Preserva idempotencia (Fase A) y el marcado requires_dx_review (Fase B).
--
-- Qué queda intacto:
--   - service_lines.simon_code_snapshot: el DATO REAL que facturación usa.
--     Se popula via capture_claim al firmar. La nueva pantalla #/simon lee
--     directamente de ahí.
--   - service_lines.requires_dx_review + app.encounter_dx_review_state: útiles,
--     se mantienen tal cual.
--   - Etapas 1, 2 y Fase A (idempotencia, inmutabilidad, pre-validación ARS,
--     autocomplete CIE-10): intactas.
--
-- Verificación previa (ejecutada antes de este commit):
--   - public.simon_requests: 0 filas
--   - public.ars where requires_simon=true: 0 filas
--   - service_lines.requires_dx_review=true: 0 filas
--   Es decir, nada que preservar.

-- ---------------------------------------------------------------------------
-- 1 · Drop tabla simon_requests (y políticas, triggers, FKs en cascada).
-- ---------------------------------------------------------------------------
drop table if exists public.simon_requests cascade;

-- ---------------------------------------------------------------------------
-- 2 · Drop columna requires_simon en ars.
-- ---------------------------------------------------------------------------
alter table public.ars drop column if exists requires_simon;

-- ---------------------------------------------------------------------------
-- 3 · Reescribir sign_encounter_and_queue sin el hook de simon_request.
--     Preserva el cuerpo de Fase B completo salvo esa sección.
-- ---------------------------------------------------------------------------
create or replace function public.sign_encounter_and_queue(
  p_appointment uuid,
  p_clinical jsonb,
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
  v_diagnoses text[];
  v_proc_id uuid;
  v_dx_state text;
  v_dx_review_count int := 0;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;

  if p_idempotency_key is not null then
    select organization_id into a.organization_id from public.appointments where id = p_appointment;
    perform app.ensure_idempotent('sign_encounter_and_queue', p_idempotency_key, a.organization_id);
  end if;

  select appointment_id, signed_at, signature_sha into v_sign
    from public.sign_encounter(p_appointment, p_clinical);

  select * into a from public.appointments where id = p_appointment;
  if not found then raise exception 'Encuentro no encontrado' using errcode='P0002'; end if;

  if a.service_line_id is not null then
    return jsonb_build_object(
      'appointment_id', v_sign.appointment_id, 'signed_at', v_sign.signed_at, 'signature_sha', v_sign.signature_sha,
      'service_line_id', a.service_line_id, 'queued', false, 'reason', 'already_queued',
      'dx_review_count', 0
    );
  end if;

  v_procs := coalesce(p_clinical->'procedures', '[]'::jsonb);
  if jsonb_typeof(v_procs) <> 'array' or jsonb_array_length(v_procs) = 0 then
    return jsonb_build_object(
      'appointment_id', v_sign.appointment_id, 'signed_at', v_sign.signed_at, 'signature_sha', v_sign.signature_sha,
      'service_line_id', null, 'queued', false, 'reason', 'no_procedures',
      'dx_review_count', 0
    );
  end if;

  if a.payer_type <> 'ars' or a.ars_id is null then
    raise exception 'Solo citas con pagador ARS pueden encolarse por este RPC' using errcode='22023';
  end if;

  v_diagnoses := case
    when jsonb_typeof(p_clinical->'diagnoses') = 'array' then
      (select array_agg(upper(trim(x))) from jsonb_array_elements_text(p_clinical->'diagnoses') t(x) where x is not null and trim(x) <> '')
    else null
  end;

  for v_proc in select * from jsonb_array_elements(v_procs) loop
    if (v_proc->>'procedure_id') is null then
      raise exception 'Cada procedimiento requiere procedure_id' using errcode='22023';
    end if;
    v_proc_id := (v_proc->>'procedure_id')::uuid;
    v_capture := public.capture_claim(
      p_provider => a.provider_id, p_ars => a.ars_id, p_procedure => v_proc_id,
      p_service_date => a.appointment_date, p_patient_name => a.patient_name,
      p_member => a.member_number, p_authorization => a.authorization_number,
      p_patient_doc => a.patient_doc,
      p_amount => nullif(v_proc->>'amount','')::numeric,
      p_quantity => coalesce(nullif(v_proc->>'quantity','')::numeric, 1),
      p_care_mode => null, p_clinic => null, p_notes => v_proc->>'notes',
      p_discrepancy_reason => null, p_not_contracted => 'bloquear',
      p_exception_reason => null, p_allow_duplicate => false, p_center => a.center_id
    );
    v_line_id := (v_capture->>'service_line_id')::uuid;
    if v_line_id is null then v_line_id := (v_capture->>'id')::uuid; end if;
    if v_line_id is null then
      raise exception 'capture_claim no devolvió service_line_id: %', v_capture using errcode='P0001';
    end if;
    if v_first_line is null then v_first_line := v_line_id; end if;

    v_dx_state := app.encounter_dx_review_state(v_proc_id, v_diagnoses);
    if v_dx_state in ('mismatch','missing') then
      update public.service_lines set requires_dx_review = true where id = v_line_id;
      v_dx_review_count := v_dx_review_count + 1;
    end if;
  end loop;

  perform public.link_appointment_claim(p_appointment, v_first_line);

  return jsonb_build_object(
    'appointment_id', v_sign.appointment_id,
    'signed_at', v_sign.signed_at,
    'signature_sha', v_sign.signature_sha,
    'service_line_id', v_first_line,
    'queued', true,
    'procedures_queued', jsonb_array_length(v_procs),
    'dx_review_count', v_dx_review_count
  );
end $function$;

grant execute on function public.sign_encounter_and_queue(uuid, jsonb, text) to authenticated;
