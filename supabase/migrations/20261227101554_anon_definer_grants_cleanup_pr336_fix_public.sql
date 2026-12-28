-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261227101554  name: anon_definer_grants_cleanup_pr336_fix_public


-- PR #336 fix: tambien revoke FROM PUBLIC (anon hereda de PUBLIC, el revoke anon solo no basta)
revoke execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) from public;
revoke execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) from public;
revoke execute on function public.release_held_slot(uuid) from public;
