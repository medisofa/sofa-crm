-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261029211948  name: ver_como_asistente_de_consulta

create or replace function public.support_view_start(p_org uuid, p_target_user uuid default null)
 returns uuid language plpgsql security definer set search_path to ''
as $function$
declare v_id uuid; v_kind text; v_role text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede usar "Ver como"' using errcode = '42501';
  end if;
  select kind into v_kind from public.organizations where id = p_org;
  if v_kind is distinct from 'client' then raise exception 'Solo se puede "ver como" una organización cliente' using errcode = '22023'; end if;
  if p_target_user is not null then
    select role_code into v_role from public.organization_users
     where user_id = p_target_user and organization_id = p_org and is_active;
    if v_role is null or v_role not in ('client','capturer','asistente') then
      raise exception 'Esa persona no tiene un acceso activo de Médico, Secretaria o Asistente de consulta en este consultorio' using errcode = '22023';
    end if;
  end if;
  insert into public.support_view_sessions (actor_id, target_org_id, target_user_id) values (auth.uid(), p_org, p_target_user) returning id into v_id;
  return v_id;
end $function$;
NOTIFY pgrst,'reload schema';
