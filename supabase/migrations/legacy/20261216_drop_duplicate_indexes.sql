-- SOFA · Barrida de perf · Dropear 7 índices duplicados detectados por advisor
-- YA APLICADA EN PRODUCCIÓN (2026-12-16, sesión claude).
-- Verificación post-apply:
--   7/7 índices duplicados dropeados (0 sobrevivientes de la lista)
--   7/7 gemelos conservados intactos
--   Ningún a-dropear respaldaba constraint (verificado contra pg_constraint)
--
-- CONTEXTO
-- El advisor de performance de Supabase (2026-12-16) reportó 7 pares de índices
-- con definición idéntica en el schema public. Cada par gasta disco (double writes)
-- y encarece INSERT/UPDATE/DELETE sin dar beneficio alguno al planificador.
--
-- REGLA DE ELECCIÓN DEL SUPERVIVIENTE
--   1. Si uno respalda una CONSTRAINT (PK/UNIQUE/FK), ese se queda; el otro se dropea.
--   2. Si ambos son plain btree, se conserva el que sigue la convención dominante
--      del repo: sufijo "_idx" (277 ocurrencias) sobre prefijo "idx_" (25).
--   3. Para el partial index de sofa_fees se conserva el nombre que describe la
--      condición ("uninvoiced") en vez del que describe solo las columnas.
--
-- Todos los pares fueron verificados idénticos en pg_indexes ANTES de preparar
-- esta migración (misma tabla, mismo método btree, misma lista de columnas,
-- mismo WHERE si aplica). Todos los índices a dropear son no-únicos y no
-- respaldan ninguna constraint (comprobado contra pg_constraint).
--
-- IMPACTO ESPERADO
--   * Recupera disco (7 índices redundantes).
--   * Reduce latencia de escrituras en glosa_items, service_lines,
--     payment_line_allocations, habilitation_requirements, sofa_fees.
--   * Ningún impacto en SELECT: el planificador seguirá usando el gemelo
--     conservado.
--
-- PLAN POST-APPLY
--   1. mcp__Supabase__apply_migration.
--   2. Verificar que los 7 índices sobrevivientes existen:
--        SELECT indexname FROM pg_indexes WHERE schemaname='public'
--         AND indexname IN ('glosa_items_glosa_idx','glosa_items_line_idx',
--                          'habilitation_requirements_code_key','pla_submission_idx',
--                          'service_lines_org_idx','service_lines_submission_idx',
--                          'sofa_fees_uninvoiced_idx');
--      Esperado: 7 filas.
--   3. Re-ejecutar advisor performance: duplicate_index debería bajar a 0.
--   4. Actualizar header a "Ya aplicada en producción (YYYY-MM-DD)".
--
-- ROLLBACK
--   Recrear cada índice dropeado (todos son recreables sin bloqueo prolongado
--   con CREATE INDEX CONCURRENTLY si aplica).

-- ──────────────────────────────────────────────────────────────────────────────
-- glosa_items (2 pares)
-- ──────────────────────────────────────────────────────────────────────────────
DROP INDEX IF EXISTS public.idx_glosa_items_glosa;        -- gemelo de glosa_items_glosa_idx
DROP INDEX IF EXISTS public.idx_glosa_items_line;         -- gemelo de glosa_items_line_idx

-- ──────────────────────────────────────────────────────────────────────────────
-- habilitation_requirements (1 par; el "_key" respalda constraint UNIQUE)
-- ──────────────────────────────────────────────────────────────────────────────
DROP INDEX IF EXISTS public.habilitation_requirements_code_uq;

-- ──────────────────────────────────────────────────────────────────────────────
-- payment_line_allocations (1 par)
-- ──────────────────────────────────────────────────────────────────────────────
DROP INDEX IF EXISTS public.idx_payment_line_alloc_submission;   -- gemelo de pla_submission_idx

-- ──────────────────────────────────────────────────────────────────────────────
-- service_lines (2 pares)
-- ──────────────────────────────────────────────────────────────────────────────
DROP INDEX IF EXISTS public.idx_service_lines_org;               -- gemelo de service_lines_org_idx
DROP INDEX IF EXISTS public.idx_service_lines_submission;        -- gemelo de service_lines_submission_idx

-- ──────────────────────────────────────────────────────────────────────────────
-- sofa_fees (1 par; partial index con WHERE sofa_invoice_id IS NULL)
-- ──────────────────────────────────────────────────────────────────────────────
DROP INDEX IF EXISTS public.sofa_fees_org_period_idx;            -- gemelo de sofa_fees_uninvoiced_idx
