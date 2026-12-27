-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028232003  name: rls_providers_organizations_asistente

-- providers_select/organizations_select ya excluyen a 'asistente' de visible_org_ids() (mismo motivo que
-- capturer: acceso acotado por médico, no por organización completa). Sin estas políticas gemelas a las
-- de capturer, el Asistente no vería ni su propio médico en providers ni el nombre del consultorio.

create function app.assistant_org_ids()
 returns setof uuid language sql stable security definer set search_path = ''
as $$
  select distinct asg.organization_id from public.assistant_scopes asg where asg.user_id = app.view_as_user() and asg.provider_id in (select app.assistant_providers())
$$;
revoke all on function app.assistant_org_ids() from public, anon, authenticated;
grant execute on function app.assistant_org_ids() to authenticated;

create policy providers_select_asistente on public.providers for select
  using (id in (select app.assistant_providers()));

create policy organizations_select_asistente on public.organizations for select
  using (id in (select app.assistant_org_ids()));

notify pgrst, 'reload schema';
