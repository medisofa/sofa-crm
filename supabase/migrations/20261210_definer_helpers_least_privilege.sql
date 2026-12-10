-- P-DEFINER · Menor privilegio sobre helpers DEFINER internos.
--
-- Audit del catálogo de SECURITY DEFINER (945 funciones totales) identificó 4
-- helpers de `app.*` que son WRITE, están sin guard interno de sesión/rol, y
-- tienen EXECUTE granteado a `authenticated` o `public` por default:
--
--   * app.email_enqueue_external     — inserta en public.email_queue
--   * app.hospital_staff_line_insert — inserta en public.hospital_report_lines
--   * app.hospital_recalc_projections — actualiza totales de hospital_reports
--   * app.release_expired_holds      — borra citas held vencidas
--
-- Estos cuatro NO están destinados a ser llamados directamente por el frontend:
-- son helpers que usa el resto del catálogo DEFINER (hospital_staff_import,
-- hospital_staff_line_add, email_queue_operational, el cron de citas). Mientras
-- el schema `app` no está expuesto en PostgREST por defecto, estructuralmente
-- el patrón correcto —idéntico al aplicado en P5 a admin_user_id_by_email,
-- mark_password_reset, register_new_user, register_prospect_user,
-- complete_user_request— es REVOKE EXECUTE de authenticated/anon/public y
-- dejar que solo las funciones DEFINER padre (que corren como postgres) las
-- invoquen.
--
-- Defensa en profundidad:
--   - Si una futura migración expone el schema `app` a PostgREST, estos helpers
--     seguirán sin ser reach-ables.
--   - Si alguien añade un wrapper `public.*` que delegue sin guardián, el helper
--     sigue siendo callable solo desde DEFINER-with-owner.
--   - Ya es la invariante que fijan los tests A/B de P5; aquí se extiende.
--
-- YA APLICADO EN PRODUCCIÓN 2026-12-10 — ver PR #300.

revoke execute on function app.email_enqueue_external(
  text, text, text, jsonb, text, uuid, timestamptz, text) from public, authenticated, anon;

revoke execute on function app.hospital_staff_line_insert(
  uuid, uuid, uuid, date, numeric, numeric) from public, authenticated, anon;

revoke execute on function app.hospital_recalc_projections(uuid)
  from public, authenticated, anon;

revoke execute on function app.release_expired_holds()
  from public, authenticated, anon;

comment on function app.email_enqueue_external(
  text, text, text, jsonb, text, uuid, timestamptz, text) is
  'P-DEFINER · Helper interno; EXECUTE revocado de authenticated/anon/public. Lo llaman otras funciones DEFINER (app.email_queue_operational, crons) como postgres.';
comment on function app.hospital_staff_line_insert(
  uuid, uuid, uuid, date, numeric, numeric) is
  'P-DEFINER · Helper interno; EXECUTE revocado de authenticated/anon/public. Lo llaman hospital_staff_import y hospital_staff_line_add que SÍ verifican auth.uid() + app.hospital_staff_can_load.';
comment on function app.hospital_recalc_projections(uuid) is
  'P-DEFINER · Helper interno de recálculo; EXECUTE revocado. Lo dispara el trigger hospital_report_retotal cuando cambian las líneas de un reporte.';
comment on function app.release_expired_holds() is
  'P-DEFINER · Cron de limpieza de citas held vencidas; EXECUTE revocado. Lo invoca pg_cron (postgres) y los wrappers DEFINER de hold/confirm/release.';
