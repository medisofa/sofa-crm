-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119070343  name: hospital_staff_report_get

-- 241 (parte 4) · Getter del payload de un reporte para reabrir borradores en la carga del staff.
-- Ya aplicado en producción (2026-11-19).
create or replace function public.hospital_staff_report_get(p_report uuid)
  returns jsonb language sql stable set search_path to '' as $$ select app.hospital_staff_payload(p_report) $$;
revoke all on function public.hospital_staff_report_get(uuid) from public, anon;
grant execute on function public.hospital_staff_report_get(uuid) to authenticated;
