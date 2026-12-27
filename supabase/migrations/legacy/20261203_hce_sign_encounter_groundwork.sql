-- SOFA · 5.55 · Groundwork para HCE con firma médico-legal.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (hce_sign_encounter_groundwork).
--
-- Decisión de diseño (ver análisis del PR #C → hallazgos CRÍTICO 1, 2, 3):
--   NO creamos tablas sofa_encounters / sofa_claims paralelas.
--   Añadimos clinical_json + signed_at + signature_sha + signed_by al
--   appointments existente. La firma crea solo la cadena de custodia
--   médico-legal; la facturación la encadena capture_claim (ya existente)
--   que calcula montos server-side con lookup_tariff.
--
-- Qué queda bloqueado para siempre tras firmar (triggers):
--   - UPDATE de clinical_json, signature_sha o signed_at → excepción 23514
--     Un error médico-legal se corrige con un ADDENDUM: una fila nueva de
--     appointments ligada a la original (relación a modelar en PR posterior).
--   - DELETE de un appointment con signed_at IS NOT NULL → excepción 23514.
--   El resto de columnas (phone, notes, status, …) siguen mutables como hoy.
--
-- Por qué el SHA se calcula server-side:
--   El código HCE+ARS adjunto (ver análisis, CRÍTICO 2) permitía que el
--   cliente mandara el SHA. Eso rompe la cadena: un cliente malicioso
--   firma un JSON y adjunta el SHA de OTRO JSON. Aquí el SHA cubre
--   (appointment_id, user_id, timestamp, clinical_json), todos conocidos
--   solo dentro del RPC.

alter table public.appointments add column if not exists clinical_json jsonb;
alter table public.appointments add column if not exists signed_at timestamptz;
alter table public.appointments add column if not exists signature_sha text;
alter table public.appointments add column if not exists signed_by uuid references auth.users(id);

-- Vista para la pantalla HCE: feed por paciente sin exponer *.
create or replace view public.v_encounter_feed as
select
  a.id                   as appointment_id,
  a.organization_id,
  a.provider_id,
  a.patient_id,
  coalesce(p.full_name, a.patient_name) as patient_display,
  a.patient_doc,
  a.ars_id,
  ars.name               as ars_name,
  a.appointment_date,
  a.appointment_time,
  a.modality,
  a.status               as appointment_status,
  a.signed_at,
  a.signature_sha is not null as is_signed,
  a.clinical_json,
  a.service_line_id,
  sl.claim_status,
  sl.claim_folio,
  sl.amount              as line_amount_dop
from public.appointments a
left join public.patients p         on p.id = a.patient_id
left join public.ars ars            on ars.id = a.ars_id
left join public.service_lines sl   on sl.id = a.service_line_id;

grant select on public.v_encounter_feed to authenticated;

create or replace function app.enforce_signed_encounter_immutability()
returns trigger language plpgsql as $$
begin
  if OLD.signed_at is null then return NEW; end if;
  if NEW.clinical_json  is distinct from OLD.clinical_json
  or NEW.signature_sha  is distinct from OLD.signature_sha
  or NEW.signed_at      is distinct from OLD.signed_at then
    raise exception 'Encuentro firmado inmutable (appointment %). Use un addendum.', OLD.id
      using errcode = '23514';
  end if;
  return NEW;
end $$;

drop trigger if exists trg_enforce_signed_encounter_immutability on public.appointments;
create trigger trg_enforce_signed_encounter_immutability
  before update of clinical_json, signature_sha, signed_at on public.appointments
  for each row execute function app.enforce_signed_encounter_immutability();

create or replace function app.block_delete_signed_encounter()
returns trigger language plpgsql as $$
begin
  if OLD.signed_at is not null then
    raise exception 'No se puede eliminar un encuentro firmado (appointment %)', OLD.id
      using errcode = '23514';
  end if;
  return OLD;
end $$;

drop trigger if exists trg_block_delete_signed_encounter on public.appointments;
create trigger trg_block_delete_signed_encounter
  before delete on public.appointments
  for each row execute function app.block_delete_signed_encounter();

create or replace function public.sign_encounter(
  p_appointment uuid,
  p_clinical jsonb
) returns table (appointment_id uuid, signed_at timestamptz, signature_sha text)
language plpgsql security definer set search_path to '' as $$
declare
  v_uid uuid := auth.uid();
  v_sha text;
  v_now timestamptz := now();
  a public.appointments;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_appointment is null then raise exception 'appointment_id requerido' using errcode='22023'; end if;
  if p_clinical is null or jsonb_typeof(p_clinical) <> 'object' then
    raise exception 'clinical_json debe ser un objeto JSONB' using errcode='22023';
  end if;
  select * into a from public.appointments where id = p_appointment for update;
  if not found then raise exception 'Encuentro no encontrado' using errcode='P0002'; end if;
  if a.provider_id <> v_uid then
    raise exception 'Solo el médico asignado puede firmar el encuentro' using errcode='42501';
  end if;
  if a.signed_at is not null then
    return query select a.id, a.signed_at, a.signature_sha;
    return;
  end if;
  v_sha := encode(public.digest(a.id::text || '|' || v_uid::text || '|' || v_now::text || '|' || p_clinical::text, 'sha256'), 'hex');
  update public.appointments set
    clinical_json  = p_clinical,
    signature_sha  = v_sha,
    signed_at      = v_now,
    signed_by      = v_uid,
    status_changed_at = v_now
  where id = p_appointment;
  return query select p_appointment, v_now, v_sha;
end $$;

grant execute on function public.sign_encounter(uuid, jsonb) to authenticated;
