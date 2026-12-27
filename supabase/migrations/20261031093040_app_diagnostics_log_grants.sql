-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261031093040  name: app_diagnostics_log_grants

grant select, insert on public.app_diagnostics_log to authenticated;
