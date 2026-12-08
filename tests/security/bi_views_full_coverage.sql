-- SOFA · Cobertura completa de vistas BI en modo INVOKER (Etapa 09 del audit SOFA-UX-2026).
--
-- SOFA tiene 42 vistas en `public.v_*`, de las cuales 10 ya están
-- cubiertas por `tests/security/views_security_invoker.sql`. Este test
-- extiende la verificación a TODAS las vistas BI para atrapar una
-- regresión en cualquier vista, no solo las 10 críticas.
--
-- Cómo correr:
--   psql $DATABASE_URL -f tests/security/bi_views_full_coverage.sql
--
-- Resultado esperado: 0 filas (todas las vistas en modo INVOKER).
-- Si aparece una fila, hay que ejecutar inmediatamente:
--   alter view public.<vista> set (security_invoker = true);

\echo '== Invariante: las 42 vistas públicas están en modo INVOKER =='

SELECT c.relname AS view_name,
       CASE WHEN array_to_string(c.reloptions, ',') ILIKE '%security_invoker%true%'
            THEN 'INVOKER'
            ELSE 'DEFINER (default) · FUGA'
       END AS mode
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind = 'v'
  AND c.relname LIKE 'v_%'
  -- Solo las vistas que siguen el patrón v_* (BI / dashboard)
  AND array_to_string(c.reloptions, ',') NOT ILIKE '%security_invoker%true%'
ORDER BY c.relname;
