-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030092345  name: fix_habilitation_view_security_invoker_regression

-- Regresión real: la migración de renewal_of_case_id/renewal_seq (PR #93) recreó esta vista con
-- CREATE OR REPLACE VIEW sin conservar security_invoker=true, revirtiendo silenciosamente la
-- corrección de PR #89 (fuga de datos entre clientes vía vistas BI con privilegios de owner).
-- Detectado por el auditor de seguridad de Supabase (ERROR: Security Definer View).
alter view public.v_habilitation_cases set (security_invoker = true);
