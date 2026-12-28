-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028054455  name: admin_assign_role_closes_previous_side

-- SOFA · "Revertir asignación": al cambiar de rol a un usuario, si cambia de lado
-- (personal SOFA <-> Médico/Secretaria de un cliente), se cierra automáticamente
-- la membresía anterior del otro lado en el mismo movimiento, en vez de bloquear
-- con un error (como antes en un sentido) o dejarla huérfana (como en el otro,
-- causa raíz del caso de la cuenta gustavoespaillat que veía 5 clientes).
-- Un médico dueño de varias clínicas conserva sus otras membresías de cliente:
-- solo se cierra el cruce SOFA <-> cliente/secretaria, nunca entre dos clientes.

CREATE OR REPLACE FUNCTION public.admin_assign_role(p_actor uuid, p_user uuid, p_role text, p_org uuid DEFAULT NULL::uuid, p_dry_run boolean DEFAULT false)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_op uuid; v_actor_role text; v_staff boolean; v_org uuid; v_kind text; v_target_super boolean;
        v_closed_org text; v_closed_count int := 0;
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
    if p_role in ('client','capturer') and app.clinical_mode(v_org) <> 'desactivada' and v_actor_role <> 'super_admin' then
      raise exception 'Este consultorio tiene la historia clínica activa: solo el Super Admin agrega Médicos o Secretarias. Pídale al Super Admin que lo haga.' using errcode = '42501';
    end if;
  end if;
  if p_user is not null then
    if p_user = p_actor then raise exception 'No puede cambiar su propio rol' using errcode = '22023'; end if;
    select exists (select 1 from public.organization_users where user_id = p_user and role_code = 'super_admin' and is_active) into v_target_super;
    if v_target_super and v_actor_role <> 'super_admin' then
      raise exception 'Solo el Super Admin puede modificar a otro Super Admin' using errcode = '42501';
    end if;
  end if;
  if p_dry_run or p_user is null then return 'ok'; end if;

  -- El registro de auditoría queda a nombre de quien invitó
  perform set_config('request.jwt.claims', json_build_object('sub', p_actor, 'role', 'authenticated')::text, true);

  if v_staff then
    select string_agg(o.legal_name, ', '), count(*) into v_closed_org, v_closed_count
      from public.organization_users ou join public.organizations o on o.id = ou.organization_id
     where ou.user_id = p_user and ou.role_code in ('client','capturer') and ou.is_active and ou.organization_id <> v_org;
    update public.organization_users set is_active = false
     where user_id = p_user and role_code in ('client','capturer') and is_active and organization_id <> v_org;
  else
    select string_agg(o.legal_name, ', '), count(*) into v_closed_org, v_closed_count
      from public.organization_users ou join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
     where ou.user_id = p_user and ou.role_code not in ('client','capturer') and ou.is_active;
    update public.organization_users set is_active = false
     where user_id = p_user and organization_id in (select id from public.organizations where kind = 'operator') and is_active;
  end if;

  insert into public.profiles (id, full_name) values (p_user, 'Usuario') on conflict (id) do update set is_active = true;
  insert into public.organization_users (organization_id, user_id, role_code, is_active)
  values (v_org, p_user, p_role, true)
  on conflict (organization_id, user_id) do update set role_code = excluded.role_code, is_active = true;
  perform set_config('request.jwt.claims', '', true);
  return format('Rol %s asignado%s', (select name from public.roles where code = p_role),
                case when v_closed_count > 0 then format('. Se cerró su acceso anterior en %s.', v_closed_org) else '' end);
end $function$;
