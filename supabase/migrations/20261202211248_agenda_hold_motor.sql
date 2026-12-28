-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261202211248  name: agenda_hold_motor


alter table public.appointments add column if not exists held_until timestamptz;
alter table public.appointments add column if not exists held_by uuid references auth.users(id);
create index if not exists appointments_held_until_ix on public.appointments(held_until) where held_until is not null;
