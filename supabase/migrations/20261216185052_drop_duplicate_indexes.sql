-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216185052  name: drop_duplicate_indexes

-- perf: dropear 7 índices duplicados detectados por advisor — PR #323

DROP INDEX IF EXISTS public.idx_glosa_items_glosa;
DROP INDEX IF EXISTS public.idx_glosa_items_line;
DROP INDEX IF EXISTS public.habilitation_requirements_code_uq;
DROP INDEX IF EXISTS public.idx_payment_line_alloc_submission;
DROP INDEX IF EXISTS public.idx_service_lines_org;
DROP INDEX IF EXISTS public.idx_service_lines_submission;
DROP INDEX IF EXISTS public.sofa_fees_org_period_idx;
