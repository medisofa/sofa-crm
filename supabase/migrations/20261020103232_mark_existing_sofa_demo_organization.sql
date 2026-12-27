-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261020103232  name: mark_existing_sofa_demo_organization

alter table public.organizations add column if not exists is_demo boolean not null default false;
update public.organizations set is_demo=true where id='00000000-0000-4000-8000-0000000000de'::uuid and kind='client';
create index if not exists organizations_demo_operator_idx on public.organizations(operator_id,is_demo) where kind='client';
create or replace view public.sofa_real_client_organizations with (security_invoker=true) as
select id,operator_id,legal_name,status from public.organizations where kind='client' and is_demo=false;
create or replace view public.sofa_demo_client_organizations with (security_invoker=true) as
select id,operator_id,legal_name,status from public.organizations where kind='client' and is_demo=true;
revoke all on public.sofa_real_client_organizations,public.sofa_demo_client_organizations from anon;
grant select on public.sofa_real_client_organizations,public.sofa_demo_client_organizations to authenticated;
