-- SOFA · Invariantes de pg_cron (Etapa 10 del audit SOFA-UX-2026).
--
-- SOFA tiene 29 jobs activos en `cron.job`, todos corriendo como
-- `postgres` superuser. Cada job invoca una función SECURITY DEFINER
-- en `public.*` o `app.*`. La seguridad depende de:
--   - El usuario del job es `postgres` (nunca `authenticated` ni
--     un rol de aplicación).
--   - El comando apunta a `public.*` o `app.*`, nunca a esquemas
--     de extensiones ni a SQL inline con parámetros libres.
--   - Las funciones invocadas tienen `SET search_path = ''` para
--     no depender del search_path de la sesión del cron worker.
--
-- Cómo correr (con permisos de postgres):
--   psql $DATABASE_URL -f tests/security/cron_jobs_invariants.sql

\echo '== Invariante 1: todos los cron jobs activos corren como postgres =='

SELECT jobid, jobname, username AS unexpected_user, command
FROM cron.job
WHERE active AND username <> 'postgres'
ORDER BY jobid;

\echo ''
\echo '== Invariante 2: todos los comandos apuntan a public.* o app.* =='

SELECT jobid, jobname, command AS unexpected_command
FROM cron.job
WHERE active
  AND command !~* '^\s*select\s+(public|app)\.\w+\s*\('
ORDER BY jobid;

\echo ''
\echo '== Invariante 3: las funciones invocadas por cron tienen search_path endurecido =='

-- Extrae el nombre de la función del command y verifica proconfig.
WITH jobs AS (
  SELECT jobid, jobname,
         (regexp_match(command, '^\s*select\s+(public|app)\.(\w+)\s*\(', 'i'))[1] AS fn_schema,
         (regexp_match(command, '^\s*select\s+(public|app)\.(\w+)\s*\(', 'i'))[2] AS fn_name
  FROM cron.job
  WHERE active
)
SELECT j.jobid, j.jobname, j.fn_schema || '.' || j.fn_name AS fn_without_search_path
FROM jobs j
JOIN pg_proc p ON p.proname = j.fn_name
JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = j.fn_schema
WHERE j.fn_schema IS NOT NULL
  AND (p.proconfig IS NULL OR NOT EXISTS (
    SELECT 1 FROM unnest(p.proconfig) c WHERE c ILIKE 'search_path=%'
  ))
ORDER BY j.jobid;
