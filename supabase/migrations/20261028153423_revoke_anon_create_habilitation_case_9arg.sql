-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028153423  name: revoke_anon_create_habilitation_case_9arg

revoke all on function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text, text) from public, anon;
grant execute on function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text, text) to authenticated;
