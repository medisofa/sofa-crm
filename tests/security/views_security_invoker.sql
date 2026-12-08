-- SOFA · Test regresivo del hallazgo crítico de Etapa 02 (CLAUDE.md §1).
--
-- Comprueba que las cuatro vistas públicas que ya han regresionado al menos
-- una vez a SECURITY DEFINER mantienen security_invoker = true en producción.
-- scripts/check-view-security-invoker.js revisa el código de migraciones; este
-- SQL revisa el ESTADO EFECTIVO de la base para atrapar la regresión incluso
-- si viniera de un cambio aplicado fuera de migraciones commiteadas (consola
-- de Supabase, script ad-hoc, etc.).
--
-- Cómo correr (contra la base objetivo, con una cuenta de solo lectura):
--   psql $DATABASE_URL -f tests/security/views_security_invoker.sql
--
-- Resultado esperado: todas las filas con mode = 'INVOKER'. Si alguna aparece
-- con mode = 'DEFINER (default)', la fuga que CLAUDE.md §1 cita como "ya
-- ocurrió una vez" ha vuelto a abrirse y hay que ejecutar inmediatamente:
--   alter view public.<vista> set (security_invoker = true);

\echo '== Vistas que tienen que estar en modo INVOKER =='
select
  c.relname as view_name,
  case when array_to_string(c.reloptions, ',') ilike '%security_invoker%true%'
       then 'INVOKER'
       else 'DEFINER (default) · FUGA'
  end as mode
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'v'
  and c.relname in (
    'v_submissions',
    'v_submission_balance',
    'v_encounter_feed',
    'v_encounter_family',
    'v_habilitation_cases',
    'v_habilitation_case_forms',
    'v_habilitation_case_services',
    'v_habilitation_services_catalog',
    'v_claims',
    -- Etapa 05 Fase A: resto del money path
    'v_claim_milestones',
    'v_financial_events',
    'v_service_mix',
    'v_collection_days'
  )
order by c.relname;

\echo ''
\echo '== Prueba empírica (ROLE authenticated, sin JWT): cada vista tiene que dar 0 =='
begin;
set local role authenticated;
-- auth.uid() = NULL en esta sesión, ninguna RLS debería dejar leer nada.
-- Si alguna cuenta > 0, el bypass está activo y hay fuga entre organizaciones.
select 'v_submissions'           as view, count(*) as leaked_rows from public.v_submissions
union all select 'v_submission_balance',    count(*) from public.v_submission_balance
union all select 'v_encounter_feed',        count(*) from public.v_encounter_feed
union all select 'v_encounter_family',      count(*) from public.v_encounter_family
union all select 'v_habilitation_cases',    count(*) from public.v_habilitation_cases
union all select 'v_claims',                count(*) from public.v_claims
-- work_queue es la cola de pendientes (función INVOKER STABLE); tiene que
-- devolver 0 sin JWT porque lee de v_submissions y otras vistas INVOKER:
union all select 'work_queue()',            count(*) from public.work_queue()
-- Etapa 05 Fase A: resto del money path
union all select 'v_claim_milestones',      count(*) from public.v_claim_milestones
union all select 'v_financial_events',      count(*) from public.v_financial_events
union all select 'v_service_mix',           count(*) from public.v_service_mix
union all select 'v_collection_days',       count(*) from public.v_collection_days
-- Tablas base de habilitación: cada una tiene su RLS propia (verificada en
-- Etapa 03 Fase A/B). Sin JWT ninguna debe devolver filas.
union all select 'habilitation_cases',             count(*) from public.habilitation_cases
union all select 'habilitation_items',             count(*) from public.habilitation_items
union all select 'habilitation_case_services',     count(*) from public.habilitation_case_services
union all select 'habilitation_case_inspection_forms', count(*) from public.habilitation_case_inspection_forms
-- Tablas base del money path: sin JWT ninguna debe devolver filas.
union all select 'submissions',             count(*) from public.submissions
union all select 'service_lines',           count(*) from public.service_lines
union all select 'payments',                count(*) from public.payments
union all select 'payment_allocations',     count(*) from public.payment_allocations;
rollback;

\echo ''
\echo '== Cobertura clinica_propio: tablas con provider_id FK a providers que no tienen policy RESTRICTIVE =='
-- Añadido en Etapa 04 Fase B (SOFA-UX-2026). Contrato clinica_propio:
-- toda tabla con `provider_id uuid REFERENCES providers(id)` que el cliente
-- pueda leer debe tener una policy RESTRICTIVE que filtre por
-- `client_provider_ok(provider_id)` cuando el cliente está en modo limitado.
-- Las excepciones legítimas son tablas con 0 policies (RLS las bloquea
-- completo al acceso directo) o cuya policy PERMISSIVE ya usa un predicado
-- compuesto como `consultorio_access` / `appointment_access` que encapsula
-- la restricción.
select t.table_name,
       (select count(*) from pg_policies pp
          where pp.schemaname='public' and pp.tablename=t.table_name) as n_policies,
       exists (select 1 from pg_policies pp
          where pp.schemaname='public' and pp.tablename=t.table_name
            and pp.permissive='RESTRICTIVE'
            and (pp.qual like '%client_provider_ok%' or pp.qual like '%client_limited%')) as has_clinica_propio,
       exists (select 1 from pg_policies pp
          where pp.schemaname='public' and pp.tablename=t.table_name
            and (pp.qual like '%consultorio_access%' or pp.qual like '%appointment_access%')) as uses_access_wrapper
from (
  select distinct c.table_name
  from information_schema.columns c
  join information_schema.table_constraints tc on tc.table_schema=c.table_schema and tc.table_name=c.table_name
  join information_schema.key_column_usage kcu on kcu.constraint_name=tc.constraint_name and kcu.column_name=c.column_name
  join information_schema.constraint_column_usage ccu on ccu.constraint_name=tc.constraint_name
  where c.table_schema='public' and c.column_name='provider_id'
    and tc.constraint_type='FOREIGN KEY'
    and ccu.table_name='providers'
) t
order by t.table_name;
-- Si una tabla aparece con n_policies>0, has_clinica_propio=false y
-- uses_access_wrapper=false, su policy permite al cliente leer sin filtrar
-- por provider_id → candidata a fuga entre médicos del mismo cliente.
