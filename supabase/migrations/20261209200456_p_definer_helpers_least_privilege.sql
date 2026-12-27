-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209200456  name: p_definer_helpers_least_privilege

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
