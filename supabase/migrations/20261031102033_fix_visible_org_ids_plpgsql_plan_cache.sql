-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261031102033  name: fix_visible_org_ids_plpgsql_plan_cache


create or replace function app.visible_org_ids()
returns setof uuid
language sql
stable
security definer
set search_path to ''
as $function$
  with override as (
    select s.target_org_id as id
      from public.support_view_sessions s
     where s.actor_id = auth.uid() and s.ended_at is null
     order by s.started_at desc limit 1
  )
  select id from override
  union all
  select ou.organization_id
    from public.organization_users ou
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
    join public.roles r0 on r0.code = ou.role_code
   where not exists (select 1 from override)
     and ou.user_id = auth.uid() and ou.is_active and ou.role_code not in ('capturer', 'asistente')
     and (not r0.is_staff or app.mfa_ok())
  union
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = auth.uid() and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where not exists (select 1 from override)
     and c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = auth.uid() and a.client_org_id = c.id) );
$function$;
