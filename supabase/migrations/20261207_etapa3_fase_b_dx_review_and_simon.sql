-- SOFA · Etapa 3 Fase B — Regla CIE-10↔procedimiento + SIMON MVP.
-- Fecha: 2026-12-07
-- Estado: ya aplicado en producción antes de este commit.
--
-- Decisiones del usuario (grabadas antes de implementar):
--   1. Severidad CIE-10↔procedimiento: "Advertir + marcar en facturación"
--      → se añade service_lines.requires_dx_review y se setea dentro de la RPC
--        de firma. NO se bloquea la firma.
--   2. SIMON MVP: "Diseñar desde cero y generar al firmar" con UI mínima.
--      → nueva tabla public.simon_requests con RLS por org y bandeja #/simon.
--   3. Criterio SIMON: "Columna requires_simon nueva en ars".
--      → ars.requires_simon boolean not null default false.
--
-- Hallazgo real del catálogo (motivó rediseñar la función de matching):
--   Las 16 reglas activas de public.cie10_suggestion_rules son TODAS de
--   nutrición y usan `procedure_keyword` (una usa `cups`). NINGUNA usa
--   `service_type_code`. Una función que matchee sólo por service_type_code
--   devolvería "sin match" para cualquier procedimiento fuera de nutrición
--   → falso positivo masivo en requires_dx_review → facturación ignora el
--   flag y el control se pierde. Por eso `app.encounter_dx_review_state`
--   no marca cuando no hay reglas candidatas para el procedimiento.
--
-- Qué NO cambia:
--   - El idempotency guard de Fase A (app.ensure_idempotent) sigue
--     ejecutándose primero.
--   - El cuerpo original de sign_encounter_and_queue (sign_encounter +
--     capture_claim + link_appointment_claim) permanece intacto; los dos
--     hooks de Fase B (dx_review, simon_request) se añaden por línea tras
--     capture_claim.
--
-- Qué NO cubre (etapa 4):
--   - Envío automático a MISPAS (API o portal). La bandeja #/simon
--     mueve estados manualmente por ahora.
--   - Reintentos, timeouts, anexos.
--   - Dashboard / métricas de SIMON.

-- ---------------------------------------------------------------------------
-- 1 · Columnas nuevas
-- ---------------------------------------------------------------------------
alter table public.ars
  add column if not exists requires_simon boolean not null default false;

alter table public.service_lines
  add column if not exists requires_dx_review boolean not null default false;

create index if not exists ix_service_lines_dx_review
  on public.service_lines(organization_id)
  where requires_dx_review = true;

-- ---------------------------------------------------------------------------
-- 2 · Tabla simon_requests + RLS + trigger de updated_at
-- ---------------------------------------------------------------------------
create table if not exists public.simon_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  appointment_id uuid references public.appointments(id) on delete set null,
  service_line_id uuid references public.service_lines(id) on delete set null,
  provider_id uuid references auth.users(id),
  patient_id uuid references public.patients(id) on delete set null,
  ars_id uuid references public.ars(id),
  procedure_id uuid references public.procedures(id),
  simon_code text not null,
  cie10_codes text[] not null default '{}',
  status text not null default 'pendiente_envio'
    check (status in ('pendiente_envio','enviado','aprobado','rechazado','anulado')),
  payload_jsonb jsonb,
  response_jsonb jsonb,
  external_reference text,
  sent_at timestamptz,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid default auth.uid(),
  note text
);

create index if not exists ix_simon_requests_org_status
  on public.simon_requests(organization_id, status, created_at desc);
create index if not exists ix_simon_requests_appointment
  on public.simon_requests(appointment_id)
  where appointment_id is not null;

alter table public.simon_requests enable row level security;

drop policy if exists simon_requests_select on public.simon_requests;
create policy simon_requests_select on public.simon_requests for select
  using (organization_id in (select app.visible_org_ids()));

drop policy if exists simon_requests_insert on public.simon_requests;
create policy simon_requests_insert on public.simon_requests for insert
  with check (
    organization_id in (select app.visible_org_ids())
    and app.is_staff(array['owner','medico','admin','facturacion','codificador'])
  );

drop policy if exists simon_requests_update on public.simon_requests;
create policy simon_requests_update on public.simon_requests for update
  using (
    organization_id in (select app.visible_org_ids())
    and app.is_staff(array['owner','admin','facturacion','codificador'])
  )
  with check (
    organization_id in (select app.visible_org_ids())
    and app.is_staff(array['owner','admin','facturacion','codificador'])
  );
-- No DELETE desde UI; uso 'anulado' en status para retirar sin perder traza.

create or replace function public.simon_requests_touch() returns trigger
language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

drop trigger if exists trg_simon_requests_touch on public.simon_requests;
create trigger trg_simon_requests_touch before update on public.simon_requests
  for each row execute function public.simon_requests_touch();

-- ---------------------------------------------------------------------------
-- 3 · Función de evaluación CIE-10 ↔ procedimiento
--     Devuelve: 'ok' | 'mismatch' | 'missing' | 'no_rules' | 'no_procedure'.
--     Semántica: "revisar" aplica SÓLO cuando hay reglas candidatas y los dxs
--     no las cubren. 'no_rules' y 'no_procedure' no deben marcar la línea.
-- ---------------------------------------------------------------------------
create or replace function app.encounter_dx_review_state(
  p_procedure uuid,
  p_diagnoses text[]
) returns text
language plpgsql
stable
security invoker
set search_path to ''
as $$
declare
  v_pr public.procedures;
  v_haystack text;
  v_rule_count int := 0;
  v_match_count int := 0;
  v_dx text[];
begin
  if p_procedure is null then return 'no_procedure'; end if;
  select * into v_pr from public.procedures where id = p_procedure;
  if not found then return 'no_procedure'; end if;

  v_haystack := lower(coalesce(v_pr.description,'') || ' ' || coalesce(v_pr.long_description,'') || ' ' || coalesce(v_pr.internal_code,''));

  v_dx := case
    when coalesce(cardinality(p_diagnoses), 0) = 0 then '{}'::text[]
    else (select coalesce(array_agg(upper(trim(x))), '{}'::text[])
            from unnest(p_diagnoses) t(x) where x is not null and trim(x) <> '')
  end;

  with candidate as (
    select r.cie10_code
      from public.cie10_suggestion_rules r
     where r.is_active = true
       and (
         (r.service_type_code is not null and r.service_type_code = v_pr.service_type_code)
         or (r.procedure_keyword is not null and v_haystack like '%' || lower(r.procedure_keyword) || '%')
         or (r.cups is not null and r.cups = v_pr.internal_code)
       )
  )
  select count(*),
         count(*) filter (where upper(candidate.cie10_code) = any (v_dx))
    into v_rule_count, v_match_count
    from candidate;

  if v_rule_count = 0 then return 'no_rules'; end if;
  if cardinality(v_dx) = 0 then return 'missing'; end if;
  if v_match_count > 0 then return 'ok'; end if;
  return 'mismatch';
end $$;

grant execute on function app.encounter_dx_review_state(uuid, text[]) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · sign_encounter_and_queue (Fase B): tras capture_claim por procedimiento,
--     (a) marca requires_dx_review si el estado dx es 'missing' o 'mismatch', y
--     (b) genera simon_request si el ARS tiene requires_simon y hay mapping
--         SIMON para el procedimiento vía cie10_suggestion_rules.
--     Retorna dx_review_count y simon_requests_created en el jsonb.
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
  v_requires_simon boolean := false;
  v_simon_code text;
  v_simon_created int := 0;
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
      'dx_review_count', 0, 'simon_requests_created', 0
    );
  end if;

  v_procs := coalesce(p_clinical->'procedures', '[]'::jsonb);
  if jsonb_typeof(v_procs) <> 'array' or jsonb_array_length(v_procs) = 0 then
    return jsonb_build_object(
      'appointment_id', v_sign.appointment_id, 'signed_at', v_sign.signed_at, 'signature_sha', v_sign.signature_sha,
      'service_line_id', null, 'queued', false, 'reason', 'no_procedures',
      'dx_review_count', 0, 'simon_requests_created', 0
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

  select requires_simon into v_requires_simon from public.ars where id = a.ars_id;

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

    -- Fase B · marca requires_dx_review sólo cuando HAY reglas candidatas y los dx no las cubren.
    v_dx_state := app.encounter_dx_review_state(v_proc_id, v_diagnoses);
    if v_dx_state in ('mismatch','missing') then
      update public.service_lines set requires_dx_review = true where id = v_line_id;
      v_dx_review_count := v_dx_review_count + 1;
    end if;

    -- Fase B · genera simon_request si el ARS lo requiere y hay mapping SIMON para el procedure.
    if v_requires_simon = true then
      select r.simon into v_simon_code
        from public.procedures pr
        join public.cie10_suggestion_rules r
          on (r.service_type_code = pr.service_type_code
              or (r.procedure_keyword is not null and lower(coalesce(pr.description,'')||' '||coalesce(pr.long_description,'')) like '%'||lower(r.procedure_keyword)||'%')
              or (r.cups is not null and r.cups = pr.internal_code))
         and r.is_active = true
         and r.simon is not null
       where pr.id = v_proc_id
       order by r.priority desc, r.id
       limit 1;
      if v_simon_code is not null then
        insert into public.simon_requests(
          organization_id, appointment_id, service_line_id, provider_id, patient_id,
          ars_id, procedure_id, simon_code, cie10_codes, status, payload_jsonb, created_by
        ) values (
          a.organization_id, p_appointment, v_line_id, a.provider_id, a.patient_id,
          a.ars_id, v_proc_id, v_simon_code, coalesce(v_diagnoses, '{}'::text[]),
          'pendiente_envio',
          jsonb_build_object(
            'simon_code', v_simon_code,
            'service_date', a.appointment_date,
            'member_number', a.member_number,
            'authorization_number', a.authorization_number,
            'diagnoses', coalesce(to_jsonb(v_diagnoses), '[]'::jsonb),
            'origin', 'sign_encounter_and_queue/5.65'
          ),
          v_uid
        );
        v_simon_created := v_simon_created + 1;
      end if;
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
    'dx_review_count', v_dx_review_count,
    'simon_requests_created', v_simon_created
  );
end $function$;

grant execute on function public.sign_encounter_and_queue(uuid, jsonb, text) to authenticated;
