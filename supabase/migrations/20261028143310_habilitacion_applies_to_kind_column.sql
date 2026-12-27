-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028143310  name: habilitacion_applies_to_kind_column

alter table public.habilitation_requirements
  add column if not exists applies_to_kind text[] not null default array['apertura','renovacion','actualizacion'];
