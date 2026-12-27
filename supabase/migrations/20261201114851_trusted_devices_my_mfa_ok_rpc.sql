-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261201114851  name: trusted_devices_my_mfa_ok_rpc


-- Wrapper trivial para que el frontend pueda preguntar "¿esta sesión puede
-- saltarse MFA?" antes de enviar al usuario a pedir el código TOTP.
create or replace function public.my_mfa_ok()
returns boolean language sql stable security definer set search_path to '' as $$
  select app.mfa_ok();
$$;
grant execute on function public.my_mfa_ok() to authenticated;
