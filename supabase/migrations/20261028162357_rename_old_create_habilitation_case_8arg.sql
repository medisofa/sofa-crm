-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028162357  name: rename_old_create_habilitation_case_8arg

alter function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text) rename to create_habilitation_case_deprecated_8arg;
revoke all on function public.create_habilitation_case_deprecated_8arg(text, text, uuid, uuid, text, numeric, date, text) from public, anon, authenticated;
