-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261202234535  name: encounter_addendum_model
-- security_invoker: no aplica, snapshot historico pull desde prod (una migracion posterior restaura security_invoker=on)


-- 5.59 · Modelo de addendum médico-legal sobre un encuentro firmado.
--
-- Principio: un encuentro firmado es INMUTABLE (triggers del PR #D). Para
-- corregir, ampliar o agregar hallazgos posteriores, el médico crea un
-- addendum: una fila nueva de appointments ligada al original, también
-- firmada (nace firmada), con un motivo obligatorio.

alter table public.appointments add column if not exists original_encounter_id uuid references public.appointments(id);
alter table public.appointments add column if not exists addendum_reason text;
create index if not exists appointments_original_encounter_ix
  on public.appointments(original_encounter_id)
  where original_encounter_id is not null;

-- La vista v_encounter_feed ya existe (PR #D). La re-creamos para exponer
-- original_encounter_id y addendum_reason sin romper los consumidores
-- (es ADD-ONLY: todas las columnas anteriores siguen en el mismo orden).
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
  sl.amount              as line_amount_dop,
  a.original_encounter_id,
  a.addendum_reason
from public.appointments a
left join public.patients p         on p.id = a.patient_id
left join public.ars ars            on ars.id = a.ars_id
left join public.service_lines sl   on sl.id = a.service_line_id;

grant select on public.v_encounter_feed to authenticated;

-- RPC append_to_signed_encounter: crea un addendum FIRMADO en el acto.
-- - El original debe existir y estar firmado.
-- - Solo el médico asignado del original puede hacer un addendum.
-- - El motivo es obligatorio (≥10 caracteres) para dejar trazabilidad.
-- - El addendum hereda: patient_*, provider_id, center_id, ars_id,
--   payer_type, organization_id. Fecha/hora = now (no se falsifica).
-- - Si original_encounter_id del "original" NO es null (sería un addendum
--   de un addendum), apuntamos al bisabuelo: la cadena se aplana al
--   verdadero original. Convencion médica estándar.
create or replace function public.append_to_signed_encounter(
  p_original uuid,
  p_clinical jsonb,
  p_reason text
) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  v_uid uuid := auth.uid();
  o public.appointments;
  v_root uuid;
  v_new_id uuid := gen_random_uuid();
  v_sha text;
  v_now timestamptz := now();
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_original is null then raise exception 'p_original requerido' using errcode='22023'; end if;
  if p_clinical is null or jsonb_typeof(p_clinical) <> 'object' then
    raise exception 'p_clinical debe ser objeto JSONB' using errcode='22023';
  end if;
  if p_reason is null or length(trim(p_reason)) < 10 then
    raise exception 'El motivo del addendum es obligatorio (mín. 10 caracteres)' using errcode='22023';
  end if;

  select * into o from public.appointments where id = p_original for share;
  if not found then raise exception 'Encuentro original no encontrado' using errcode='P0002'; end if;
  if o.signed_at is null then
    raise exception 'Solo se puede hacer addendum sobre un encuentro firmado' using errcode='22023';
  end if;
  if o.provider_id <> v_uid then
    raise exception 'Solo el médico del encuentro original puede hacer addendum' using errcode='42501';
  end if;

  -- Aplanar la cadena: si el "original" es ya un addendum, usar su raíz.
  v_root := coalesce(o.original_encounter_id, o.id);

  v_sha := encode(public.digest(v_new_id::text || '|' || v_uid::text || '|' || v_now::text || '|' || p_clinical::text, 'sha256'), 'hex');

  insert into public.appointments (
    id, organization_id, provider_id, center_id,
    patient_id, patient_name, patient_doc, member_number, phone,
    payer_type, ars_id,
    appointment_date, appointment_time, duration_min,
    status, status_changed_at,
    modality,
    clinical_json, signed_at, signature_sha, signed_by,
    original_encounter_id, addendum_reason,
    created_by
  ) values (
    v_new_id, o.organization_id, o.provider_id, o.center_id,
    o.patient_id, o.patient_name, o.patient_doc, o.member_number, o.phone,
    o.payer_type, o.ars_id,
    (v_now at time zone 'America/Santo_Domingo')::date,
    (v_now at time zone 'America/Santo_Domingo')::time,
    coalesce(o.duration_min, 15),
    'atendida', v_now,
    coalesce(o.modality, 'presencial'),
    p_clinical, v_now, v_sha, v_uid,
    v_root, trim(p_reason),
    v_uid
  );

  return jsonb_build_object(
    'addendum_id', v_new_id,
    'original_encounter_id', v_root,
    'signed_at', v_now,
    'signature_sha', v_sha
  );
end $$;

grant execute on function public.append_to_signed_encounter(uuid, jsonb, text) to authenticated;

-- Vista auxiliar para pintar la "familia" de un encuentro: original + addendums.
create or replace view public.v_encounter_family as
select
  coalesce(a.original_encounter_id, a.id) as root_id,
  a.id as appointment_id,
  a.organization_id,
  a.provider_id,
  a.patient_id,
  a.signed_at,
  a.signature_sha is not null as is_signed,
  a.clinical_json,
  a.addendum_reason,
  (a.original_encounter_id is not null) as is_addendum,
  a.status
from public.appointments a
where a.signed_at is not null;

grant select on public.v_encounter_family to authenticated;
