-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030094940  name: fix_v_submissions_security_definer

-- [CRÍTICO] v_submissions es SECURITY DEFINER (sin security_invoker) y tiene SELECT otorgado a
-- authenticated: cualquier usuario autenticado podía consultarla con privilegios de owner,
-- viendo radicado/pagado/saldo/glosas de TODAS las organizaciones, saltándose las políticas RLS
-- de "submissions" (organization_id in visible_org_ids()). Misma clase de fuga ya corregida antes
-- en las 4 vistas BI y en v_habilitation_cases. Su vista base v_submission_balance ya tenía
-- security_invoker=true; a esta le faltaba.
alter view public.v_submissions set (security_invoker = true);
