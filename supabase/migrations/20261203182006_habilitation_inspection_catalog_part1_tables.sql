-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261203182006  name: habilitation_inspection_catalog_part1_tables

-- Catálogos globales: familias, servicios, formularios y sus vínculos M:N.
-- Patrón RLS: SELECT abierto a usuarios activos (como habilitation_requirements),
-- WRITE solo super_admin/admin (app.is_staff).

create table public.habilitation_service_families (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  description text,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.habilitation_services_catalog (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.habilitation_service_families(id) on delete restrict,
  code text not null unique,
  name text not null,
  description text,
  typical_establishment_types text[],
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.habilitation_inspection_forms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  issuer text not null default 'DHSES',
  version text,
  description text,
  reference_url text,
  is_critical boolean not null default false,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.habilitation_inspection_form_services (
  form_id uuid not null references public.habilitation_inspection_forms(id) on delete cascade,
  service_id uuid not null references public.habilitation_services_catalog(id) on delete cascade,
  primary key (form_id, service_id)
);

-- Datos por caso
create table public.habilitation_case_services (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.habilitation_cases(id) on delete cascade,
  service_id uuid not null references public.habilitation_services_catalog(id) on delete restrict,
  notes text,
  added_by uuid default auth.uid(),
  added_at timestamptz not null default now(),
  unique (case_id, service_id)
);

create table public.habilitation_case_inspection_forms (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.habilitation_cases(id) on delete cascade,
  form_id uuid not null references public.habilitation_inspection_forms(id) on delete restrict,
  status text not null default 'pendiente' check (status in ('pendiente','en_proceso','completado','aprobado','observaciones')),
  notes text,
  document_id uuid references public.documents(id) on delete set null,
  added_by uuid default auth.uid(),
  added_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (case_id, form_id)
);

-- RLS: catálogos globales (SELECT para todos los usuarios activos; WRITE admin)
alter table public.habilitation_service_families enable row level security;
alter table public.habilitation_services_catalog enable row level security;
alter table public.habilitation_inspection_forms enable row level security;
alter table public.habilitation_inspection_form_services enable row level security;

create policy p_sf_select on public.habilitation_service_families for select to authenticated using ((select app.is_active_user()));
create policy p_sf_write  on public.habilitation_service_families for all   to authenticated using (app.is_staff(array['super_admin','admin'])) with check (app.is_staff(array['super_admin','admin']));
create policy p_sc_select on public.habilitation_services_catalog for select to authenticated using ((select app.is_active_user()));
create policy p_sc_write  on public.habilitation_services_catalog for all   to authenticated using (app.is_staff(array['super_admin','admin'])) with check (app.is_staff(array['super_admin','admin']));
create policy p_if_select on public.habilitation_inspection_forms for select to authenticated using ((select app.is_active_user()));
create policy p_if_write  on public.habilitation_inspection_forms for all   to authenticated using (app.is_staff(array['super_admin','admin'])) with check (app.is_staff(array['super_admin','admin']));
create policy p_ifs_select on public.habilitation_inspection_form_services for select to authenticated using ((select app.is_active_user()));
create policy p_ifs_write  on public.habilitation_inspection_form_services for all   to authenticated using (app.is_staff(array['super_admin','admin'])) with check (app.is_staff(array['super_admin','admin']));

-- RLS: datos por caso (replica el patrón de habilitation_items)
alter table public.habilitation_case_services enable row level security;
alter table public.habilitation_case_inspection_forms enable row level security;

create policy p_cs_select on public.habilitation_case_services for select to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id));
create policy p_cs_insert on public.habilitation_case_services for insert to authenticated with check (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));
create policy p_cs_update on public.habilitation_case_services for update to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant']))) with check (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));
create policy p_cs_delete on public.habilitation_case_services for delete to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));

create policy p_cif_select on public.habilitation_case_inspection_forms for select to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id));
create policy p_cif_insert on public.habilitation_case_inspection_forms for insert to authenticated with check (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));
create policy p_cif_update on public.habilitation_case_inspection_forms for update to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant']))) with check (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));
create policy p_cif_delete on public.habilitation_case_inspection_forms for delete to authenticated using (exists (select 1 from public.habilitation_cases c where c.id = case_id and app.can_operator(c.operator_id, array['super_admin','admin','assistant'])));

-- Trigger updated_at
create trigger habilitation_case_inspection_forms_updated_at
  before update on public.habilitation_case_inspection_forms
  for each row execute function app.set_updated_at();

-- Indexes
create index idx_svc_cat_family on public.habilitation_services_catalog(family_id);
create index idx_ifs_service on public.habilitation_inspection_form_services(service_id);
create index idx_case_services_case on public.habilitation_case_services(case_id);
create index idx_case_forms_case on public.habilitation_case_inspection_forms(case_id);
