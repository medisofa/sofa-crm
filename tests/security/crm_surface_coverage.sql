-- SOFA · Cobertura del CRM (Etapa 06 Fase A del audit SOFA-UX-2026).
--
-- La superficie CRM de SOFA (prospectos, oportunidades, contactos,
-- actividades, tareas, notas de inteligencia comercial, actividades de
-- marketing) es DATA STAFF. Los operadores de la plataforma lo ven,
-- pero los clientes NO.
--
-- Todas las tablas CRM usan `app.can_operator(operator_id, roles)` como
-- gate de escritura y como parte del gate de lectura. **La función
-- `can_operator` carece de `app.mfa_ok()`** — mismo gap que el fix de
-- PR #266 (MFA en `can_operator` y `hab_staff_reader`). Una vez PR #266
-- se aplique, toda la superficie CRM queda MFA-gated.
--
-- Este test verifica DOS invariantes que ya pasan hoy:
--   1. Aislamiento tenant: sin JWT, ninguna tabla CRM devuelve filas.
--   2. Cobertura de policies: cada tabla CRM accesible al role
--      authenticated tiene al menos una policy que usa `can_operator`
--      (o `is_staff`, que sí es MFA-gated).
--
-- Cómo correr:
--   psql $DATABASE_URL -f tests/security/crm_surface_coverage.sql
--
-- Resultado esperado:
--   - Invariante 1: 0 filas filtradas en las 8 tablas con SELECT grant.
--   - Invariante 2: 0 filas fuera del allowlist de patrón de gate.

\echo '== Invariante 1: aislamiento tenant del CRM (sin JWT, 0 filas) =='
begin;
set local role authenticated;
-- auth.uid() = NULL → ningún can_operator ni visible_org_ids devuelve filas
select 'leads' as tbl, count(*) as leaked_rows from public.leads
union all select 'contacts',             count(*) from public.contacts
union all select 'opportunities',        count(*) from public.opportunities
union all select 'activities',           count(*) from public.activities
union all select 'tasks',                count(*) from public.tasks
union all select 'lead_users',           count(*) from public.lead_users
union all select 'intel_entity_notes',   count(*) from public.intel_entity_notes
union all select 'marketing_activities', count(*) from public.marketing_activities;
rollback;

\echo ''
\echo '== Invariante 2: toda tabla CRM gatida por can_operator o is_staff =='

WITH crm_tables AS (
  SELECT unnest(ARRAY[
    'leads','contacts','opportunities','activities','tasks',
    'lead_users','intel_entity_notes','marketing_activities'
  ]) AS tbl
),
policy_patterns AS (
  SELECT c.relname AS tbl,
         bool_or(
           COALESCE(pg_get_expr(p.polqual, p.polrelid), '') ILIKE '%can_operator%'
           OR COALESCE(pg_get_expr(p.polqual, p.polrelid), '') ILIKE '%is_staff%'
           OR COALESCE(pg_get_expr(p.polqual, p.polrelid), '') ILIKE '%visible_org_ids%'
           OR COALESCE(pg_get_expr(p.polwithcheck, p.polrelid), '') ILIKE '%can_operator%'
           OR COALESCE(pg_get_expr(p.polwithcheck, p.polrelid), '') ILIKE '%is_staff%'
         ) AS has_crm_gate
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  LEFT JOIN pg_policy p ON p.polrelid = c.oid
  WHERE n.nspname = 'public'
    AND c.relname IN (SELECT tbl FROM crm_tables)
  GROUP BY c.relname
)
SELECT ct.tbl AS crm_table_without_staff_gate
FROM crm_tables ct
LEFT JOIN policy_patterns pp ON pp.tbl = ct.tbl
WHERE COALESCE(pp.has_crm_gate, false) = false
ORDER BY ct.tbl;

\echo ''
\echo '== Invariante 3: can_operator debe incluir app.mfa_ok() (bloqueado por PR #266) =='

-- Este check es INFORMATIVO hasta que PR #266 se aplique.
-- Devuelve 1 fila con el cuerpo actual de can_operator si NO incluye mfa_ok.
-- Después de PR #266 devolverá 0 filas.
SELECT 'can_operator SIN app.mfa_ok' AS status
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'app' AND p.proname = 'can_operator'
  AND pg_get_functiondef(p.oid) NOT ILIKE '%app.mfa_ok%';
