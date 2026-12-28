-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028231339  name: set_assistant_scope_rpc

create function public.set_assistant_scope(p_user uuid, p_providers uuid[])
 returns int language plpgsql security definer set search_path = ''
as $$
declare v_org uuid; v_n int;
begin
  select organization_id into v_org from public.organization_users where user_id = p_user and role_code = 'asistente' and is_active limit 1;
  if v_org is null then raise exception 'El usuario no tiene el rol Asistente de consulta' using errcode = '23514'; end if;
  if coalesce(app.role_for_org(v_org), '') not in ('super_admin', 'admin') then raise exception 'Solo un administrador asigna médicos a un asistente' using errcode = '42501'; end if;
  if exists (select 1 from unnest(coalesce(p_providers, '{}')) x(id) left join public.providers p on p.id = x.id where p.id is null or p.organization_id <> v_org) then
    raise exception 'Todos los médicos deben pertenecer al mismo cliente del asistente' using errcode = '23514';
  end if;
  delete from public.assistant_scopes where user_id = p_user and not (provider_id = any (coalesce(p_providers, '{}')));
  insert into public.assistant_scopes (user_id, provider_id, organization_id, created_by)
  select p_user, x.id, v_org, auth.uid() from unnest(coalesce(p_providers, '{}')) x(id) on conflict do nothing;
  select count(*) into v_n from public.assistant_scopes where user_id = p_user;
  return v_n;
end $$;
revoke all on function public.set_assistant_scope(uuid, uuid[]) from public, anon;
grant execute on function public.set_assistant_scope(uuid, uuid[]) to authenticated;
notify pgrst, 'reload schema';
