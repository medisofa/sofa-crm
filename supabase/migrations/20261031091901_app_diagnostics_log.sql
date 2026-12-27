-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261031091901  name: app_diagnostics_log


create table if not exists public.app_diagnostics_log (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  user_id uuid not null references auth.users(id) on delete cascade,
  email text,
  role_code text,
  organization_id uuid,
  aal text,
  route text,
  event_type text not null,
  table_name text,
  message text not null,
  details jsonb
);
create index if not exists app_diagnostics_log_created_idx on public.app_diagnostics_log (created_at desc);

alter table public.app_diagnostics_log enable row level security;

create policy app_diagnostics_log_insert on public.app_diagnostics_log
  for insert to authenticated
  with check (user_id = auth.uid());

create policy app_diagnostics_log_select on public.app_diagnostics_log
  for select to authenticated
  using (app.is_staff(array['super_admin']));
