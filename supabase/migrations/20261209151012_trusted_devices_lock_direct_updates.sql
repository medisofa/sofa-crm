-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209151012  name: trusted_devices_lock_direct_updates


-- P1 (SOFA-UX-2026, 2026-12-09): endurecer trusted_devices.
-- Dropea policy de UPDATE directo y revoca grants INSERT/UPDATE/DELETE al rol
-- authenticated. Los RPCs SECURITY DEFINER siguen operando. Reversión al pie.

drop policy if exists td_update_own on public.trusted_devices;

revoke insert, update, delete on public.trusted_devices from authenticated;
