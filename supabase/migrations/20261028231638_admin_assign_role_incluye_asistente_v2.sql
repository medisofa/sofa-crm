-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028231638  name: admin_assign_role_incluye_asistente_v2

create or replace function public.admin_assign_role(p_actor uuid, p_user uuid, p_role text, p_org uuid default null::uuid, p_dry_run boolean default false)
 returns text language plpgsql security definer set search_path = ''
as $$
declare v_op uuid; v_actor_role text; v_staff boolean; v_org uuid; v_kind text; v_target_super boolean;
begin
  select ou.organization_id, ou.role_code into v_op, v_actor_role
    from public.organization_users ou join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
    join public.profiles p on p.id = ou.user_id and p.is_active
   where ou.user_id = p_actor and ou.is_active and ou.role_code in ('super_admin','admin')
   order by (ou.role_code = 'super_admin') desc limit 1;
  if v_op is null then raise exception 'Solo el Super Admin o un Administrador SOFA pueden invitar usuarios' using errcode = '42501'; end if;
  select is_staff into v_staff from public.roles where code = p_role;
  if v_staff is null then raise exception 'Rol desconocido: %', p_role using errcode = '22023'; end if;
  if p_role = 'super_admin' and v_actor_role <> 'super_admin' then
    raise exception 'Solo el Super Admin puede asignar el rol Super Admin' using errcode = '42501';
  end if;
  if p_role = 'admin' and v_actor_role <> 'super_admin' then
    raise exception 'Solo el Super Admin puede nombrar Administradores. Pídale al Super Admin que haga este cambio.' using errcode = '42501';
  end if;
  if v_staff then
    v_org := v_op;
  else
    select kind into v_kind from public.organizations where id = p_org and operator_id = v_op;
    if v_kind is distinct from 'client' then raise exception 'Para el rol Cliente / PSS indique una organización cliente de SOFA' using errcode = '22023'; end if;
    v_org := p_org;
    if p_role in ('client','capturer','asistente') and app.clinical_mode(v_org) <> 'desactivada' and v_actor_role <> 'super_admin' then
      raise exception 'Este consultorio tiene la historia clínica activa: solo el Super Admin agrega Médicos, Secretarias o Asistentes. Pídale al Super Admin que lo haga.' using errcode = '42501';
    end if;
  end if;
  if p_user is not null then
    if v_staff and exists (select 1 from public.organization_users where user_id = p_user and role_code in ('client','capturer','asistente') and is_active) then
      raise exception 'Ese usuario ya es Médico, Secretaria o Asistente de un cliente y no puede ser personal de SOFA. Use «Corregir asignación» desde su ficha si fue un error, o cree una cuenta nueva para el personal.' using errcode = '42501';
    end if;
    if p_user = p_actor then raise exception 'No puede cambiar su propio rol' using errcode = '22023'; end if;
    select exists (select 1 from public.organization_users where user_id = p_user and role_code = 'super_admin' and is_active) into v_target_super;
    if v_target_super and v_actor_role <> 'super_admin' then
      raise exception 'Solo el Super Admin puede modificar a otro Super Admin' using errcode = '42501';
    end if;
  end if;
  if p_dry_run or p_user is null then return 'ok'; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', p_actor, 'role', 'authenticated')::text, true);
  insert into public.profiles (id, full_name) values (p_user, 'Usuario') on conflict (id) do update set is_active = true;
  insert into public.organization_users (organization_id, user_id, role_code, is_active)
  values (v_org, p_user, p_role, true)
  on conflict (organization_id, user_id) do update set role_code = excluded.role_code, is_active = true;
  perform set_config('request.jwt.claims', '', true);
  return format('Rol %s asignado', (select name from public.roles where code = p_role));
end
$$;
notify pgrst, 'reload schema';
