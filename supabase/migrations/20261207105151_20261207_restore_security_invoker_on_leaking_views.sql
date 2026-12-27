-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261207105151  name: 20261207_restore_security_invoker_on_leaking_views

-- Etapa 02 · corrección de regresión de seguridad: cuatro vistas públicas
-- (v_submissions, v_submission_balance, v_encounter_feed, v_encounter_family)
-- habían vuelto silenciosamente a SECURITY DEFINER por CREATE OR REPLACE VIEW
-- posteriores a la primera corrección (la fuga que CLAUDE.md §1 cita como
-- "ya ocurrió una vez"). En ese estado, un usuario con JWT "authenticated"
-- consulta la vista como el dueño (postgres), lo cual salta por encima de la
-- RLS de las tablas base.
--
-- Evidencia empírica (sesión con SET LOCAL ROLE authenticated, sin JWT, auth.uid() = NULL):
--   SELECT COUNT(*) FROM submissions           → 0       (RLS funcionando)
--   SELECT COUNT(*) FROM v_submissions         → 15      (filas de 2 organizaciones)
--   SELECT COUNT(*) FROM v_submission_balance  → 15      (idem)
--   SELECT COUNT(*) FROM v_encounter_feed      → 17      (incluye clinical_json y patient_doc)
--
-- Este fix activa security_invoker=true en las cuatro vistas. Las tablas base
-- (submissions, organizations, providers, ars, submission_statuses,
--  provider_ars_codes, validation_runs, appointments, patients, service_lines)
-- ya tienen RLS habilitada con políticas definidas, así que la consulta queda
-- filtrada por organización desde la primera lectura.
--
-- No cambia la definición de las vistas, no cambia columnas ni semántica de
-- consulta. Solo cierra el bypass de RLS.

alter view public.v_submissions         set (security_invoker = true);
alter view public.v_submission_balance  set (security_invoker = true);
alter view public.v_encounter_feed      set (security_invoker = true);
alter view public.v_encounter_family    set (security_invoker = true);
