-- SOFA · Invariante de inmutabilidad del NCF (Etapa 08 Fase A del audit SOFA-UX-2026).
--
-- En RD, un NCF (Número de Comprobante Fiscal) emitido no puede
-- cambiarse. La función `public.set_sofa_invoice_ncf` debe rechazar
-- cualquier intento de sobrescribir el NCF ya asignado.
--
-- Este test verifica DOS invariantes:
--   1. La función `set_sofa_invoice_ncf` contiene la verificación
--      `i.ncf is not null` que bloquea la sobrescritura.
--   2. No hay otras RPCs que hagan UPDATE sobre `sofa_invoices.ncf`
--      sin pasar por esta función.
--
-- Cómo correr:
--   psql $DATABASE_URL -f tests/security/invoice_ncf_immutability.sql
--
-- Resultado esperado después de aplicar la migración 20261208:
--   - Invariante 1: 0 filas (la función contiene el check).
--   - Invariante 2: 0 filas fuera del allowlist auditado.
--
-- Hoy (antes de aplicar la migración): invariante 1 devuelve 1 fila
-- (la función actual NO tiene el check). Se queda así hasta que el
-- usuario autorice la migración (classifier bloquea apply_migration
-- para cambios de autorización/compliance, mismo patrón que #266 y #272).

\echo '== Invariante 1: set_sofa_invoice_ncf bloquea sobrescritura de NCF =='

SELECT 'set_sofa_invoice_ncf SIN check de inmutabilidad' AS status
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname = 'set_sofa_invoice_ncf'
  AND pg_get_functiondef(p.oid) NOT ILIKE '%i.ncf is not null%';

\echo ''
\echo '== Invariante 2: ninguna otra RPC pública hace UPDATE directo sobre sofa_invoices.ncf =='

WITH audited_rpcs AS (
  -- RPCs autorizadas a tocar sofa_invoices.ncf. Última revisión: 2026-12-08.
  SELECT unnest(ARRAY[
    'set_sofa_invoice_ncf'
  ]) AS fn
)
SELECT p.proname AS unaudited_fn_touches_ncf
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND pg_get_functiondef(p.oid) ~* 'update\s+public\.sofa_invoices\s+set[^;]*\bncf\b'
  AND p.proname NOT IN (SELECT fn FROM audited_rpcs)
ORDER BY p.proname;

\echo ''
\echo '== Invariante 3: sofa_invoices.ncf NO se puede UPDATE desde role authenticated =='

-- Verifica que no haya policies permissive UPDATE sobre sofa_invoices
-- que permitan tocar la columna ncf. Idealmente no hay policy UPDATE
-- permissive ninguna: los cambios van por DEFINER RPCs.
SELECT c.relname AS table_name, p.polname AS unexpected_update_policy,
       pg_get_expr(p.polqual, p.polrelid) AS using_expr
FROM pg_policy p
JOIN pg_class c ON c.oid = p.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'sofa_invoices'
  AND p.polpermissive
  AND p.polcmd = 'w';   -- UPDATE
