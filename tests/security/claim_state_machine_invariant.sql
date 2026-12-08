-- SOFA · Invariante del state machine de reclamaciones (Etapa 05 Fase B).
--
-- Las guards `app.guard_service_line`, `app.log_glosa_status` y
-- `app.guard_submission` usan variables de sesión como marker de
-- "cambio autorizado":
--   - app.claim_change  → cambio de estado/ubicación/responsable de una línea
--   - app.claim_resubmit → traslado controlado a radicación complementaria
--   - app.claim_merge   → unión de radicaciones
--   - app.claim_admin_authorization → corrección administrativa de autorización
--   - app.claim_authdate → cambio de fecha de autorización
--   - app.claim_recheck → recálculo de tarifa
--   - app.claim_reprice → re-precio de línea
--   - app.claim_capture → captura rápida
--   - app.glosa_change  → cambio de estado/datos de glosa
--   - app.status_change → cambio de estado de radicación
--
-- Estos markers son seguros SOLO porque PostgREST (role `authenticated`)
-- no puede ejecutar `set_config()` arbitrariamente: una REST request es
-- una sola sentencia, y `set_config(..., true)` sería transaction-local.
--
-- **El riesgo es futuro**: si alguien añade una RPC pública que haga
-- `set_config('app.claim_change','on',true)` seguida de un `UPDATE`
-- sobre service_lines/glosas/submissions con parámetros arbitrarios,
-- un cliente malicioso podría saltarse completamente el state machine
-- sin dejar rastro en `claim_status_history` / `glosa_status_history` /
-- `submission_status_history`.
--
-- Este test mantiene un ALLOWLIST auditado de RPCs públicas que
-- legítimamente usan set_config de los markers protegidos (todas
-- validan rol y transición antes). Si aparece una NUEVA RPC fuera
-- del allowlist, se devuelve como fila — hay que auditarla antes de
-- añadirla aquí.
--
-- Cómo correr:
--   psql $DATABASE_URL -f tests/security/claim_state_machine_invariant.sql
--
-- Resultado esperado: 0 filas en el primer bloque. Si aparece una fila,
-- hay que leer su cuerpo y verificar que valida rol + transición antes
-- de hacer `set_config + UPDATE`. Si pasa la revisión, añadirla al
-- allowlist. Si no, es un hueco en el state machine y hay que cerrarlo.

\echo '== Invariante 1: solo RPCs auditadas usan markers del state machine =='

WITH protected_markers AS (
  SELECT unnest(ARRAY[
    'app.claim_change','app.claim_resubmit','app.claim_merge',
    'app.claim_admin_authorization','app.claim_authdate','app.claim_recheck',
    'app.claim_reprice','app.claim_capture','app.glosa_change','app.status_change'
  ]) AS marker
),
audited_rpcs AS (
  -- RPCs públicas auditadas. CADA UNA valida rol y transición antes del set_config.
  -- Fecha de la revisión: 2026-12-08 (Etapa 05 Fase B del audit SOFA-UX-2026).
  SELECT unnest(ARRAY[
    'annul_submission',              -- admin + validación de estado
    'capture_claim_dx',              -- captura rápida, INSERT no UPDATE
    'change_glosa_status',           -- valida transición + rol glosas
    'change_submission_status',      -- valida transición + rol
    'merge_submissions',             -- admin only
    'recheck_claim_contract',        -- admin only, recalcula tarifa
    'resolve_glosa',                 -- glosas + validación de items
    'resubmit_claims',               -- billing + validaciones exhaustivas
    'set_claim_authorization_date',  -- valida fechas + rol
    'set_submission_ecf'             -- ecf update + validación de rol
  ]) AS fn
)
SELECT p.proname AS unaudited_fn, m.marker AS marker_used
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN protected_markers m
WHERE n.nspname = 'public'
  AND pg_get_functiondef(p.oid) ILIKE '%set_config(''' || m.marker || '''%'
  AND p.proname NOT IN (SELECT fn FROM audited_rpcs)
ORDER BY p.proname, m.marker;

\echo ''
\echo '== Invariante 2: claim_statuses / claim_transitions solo las escribe super_admin =='

SELECT c.relname AS table_name, p.polname AS policy, p.polcmd AS cmd,
       pg_get_expr(p.polqual, p.polrelid) AS using_expr
FROM pg_policy p
JOIN pg_class c ON c.oid = p.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('claim_statuses','claim_transitions')
  AND p.polcmd <> 'r'
  AND pg_get_expr(COALESCE(p.polqual, p.polwithcheck), p.polrelid) NOT ILIKE '%is_staff%'
ORDER BY c.relname;

\echo ''
\echo '== Invariante 3: ninguna policy permissive deja escribir en las bitácoras *_status_history =='

SELECT c.relname AS table_name, p.polname AS policy, p.polcmd AS cmd,
       pg_get_expr(p.polqual, p.polrelid) AS using_expr,
       pg_get_expr(p.polwithcheck, p.polrelid) AS check_expr
FROM pg_policy p
JOIN pg_class c ON c.oid = p.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('claim_status_history','glosa_status_history','submission_status_history')
  AND p.polpermissive
  AND p.polcmd IN ('a','w','d','*')
ORDER BY c.relname, p.polname;
