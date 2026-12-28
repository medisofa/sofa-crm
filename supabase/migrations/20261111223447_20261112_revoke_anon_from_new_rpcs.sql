-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261111223447  name: 20261112_revoke_anon_from_new_rpcs

-- SOFA · 5.32.3 · Advisor cleanup: revocación explícita a anon de las dos RPCs agregadas hoy.
-- El REVOKE ALL ... FROM public ya las deja inaccesibles al rol anon en la práctica, pero el
-- advisor `anon_security_definer_function_executable` solo pasa cuando la revocación es explícita.
revoke execute on function public.admin_update_user_profile(uuid, text, text) from anon;
revoke execute on function public.client_account_detail(uuid) from anon;
