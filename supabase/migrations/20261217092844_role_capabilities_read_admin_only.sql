-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261217092844  name: role_capabilities_read_admin_only


-- PR #332: restringir role_capabilities_read a admin+
begin;
set local lock_timeout = '15s';
set local statement_timeout = '30s';

alter policy role_capabilities_read on public.role_capabilities
  using (app.rbac_admin_ok(array['super_admin','admin']));

commit;
