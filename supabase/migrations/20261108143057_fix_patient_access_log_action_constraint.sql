-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261108143057  name: fix_patient_access_log_action_constraint


-- Ampliar el constraint patient_access_log_action_check para incluir 'usar_registro_universal'
-- Valor insertado por attach_global_patient al vincular un paciente del Registro Universal SOFA.
ALTER TABLE public.patient_access_log
  DROP CONSTRAINT patient_access_log_action_check;

ALTER TABLE public.patient_access_log
  ADD CONSTRAINT patient_access_log_action_check
  CHECK (action = ANY (ARRAY['ver'::text, 'crear'::text, 'editar'::text, 'usar_registro_universal'::text]));
