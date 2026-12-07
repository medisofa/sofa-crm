-- Etapa 02 · corrección de regresión de seguridad.
-- Ya aplicado en producción (2026-12-07) vía mcp__Supabase__apply_migration.
--
-- Cuatro vistas públicas habían vuelto silenciosamente a SECURITY DEFINER por
-- CREATE OR REPLACE VIEW posteriores a la primera corrección (la fuga que
-- CLAUDE.md §1 cita como "ya ocurrió una vez"):
--   · v_submissions           → radicaciones de todas las organizaciones
--   · v_submission_balance    → balance financiero por radicación
--   · v_encounter_feed        → citas firmadas, clinical_json, patient_doc
--   · v_encounter_family      → familia de encuentros (adendas)
--
-- En ese estado, un usuario con rol authenticated consulta la vista como el
-- dueño (postgres), lo cual salta por encima de la RLS de las tablas base.
--
-- Evidencia empírica reproducible (sesión con SET LOCAL ROLE authenticated y
-- sin JWT, auth.uid() = NULL) ANTES del fix:
--   SELECT COUNT(*) FROM submissions           → 0       (RLS funcionando)
--   SELECT COUNT(*) FROM v_submissions         → 15      (filas de 2 orgs)
--   SELECT COUNT(*) FROM v_submission_balance  → 15      (idem)
--   SELECT COUNT(*) FROM v_encounter_feed      → 17      (incluye clinical_json)
--   SELECT COUNT(*) FROM v_encounter_family    → 0       (expuesta, sin datos)
--
-- Después del fix, las mismas consultas devuelven 0 en las cuatro vistas.
--
-- Esta migración activa security_invoker = true en las cuatro vistas. Las
-- tablas base (submissions, organizations, providers, ars, submission_statuses,
-- provider_ars_codes, validation_runs, appointments, patients, service_lines)
-- ya tienen RLS habilitada con políticas definidas, así que la consulta queda
-- filtrada por organización desde la primera lectura.
--
-- No cambia definición, columnas ni semántica de consulta. Solo cierra el
-- bypass de RLS. Coordinada con tests/security/views_security_invoker.sql,
-- que ejecuta la misma verificación como test regresivo.

alter view public.v_submissions         set (security_invoker = true);
alter view public.v_submission_balance  set (security_invoker = true);
alter view public.v_encounter_feed      set (security_invoker = true);
alter view public.v_encounter_family    set (security_invoker = true);
