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
    'v_claims'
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
union all select 'work_queue()',            count(*) from public.work_queue();
rollback;
