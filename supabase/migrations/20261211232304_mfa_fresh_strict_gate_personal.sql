-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261211232304  name: mfa_fresh_strict_gate_personal


-- Grupo 1: personal / roles.
-- Añade app.require_mfa_fresh('<op>') al inicio de cada función. El resto del
-- cuerpo se preserva exactamente igual.

create or replace function public.admin_assign_role(p_actor uuid, p_user uuid, p_role text, p_org uuid default null::uuid, p_dry_run boolean default false)
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_op uuid; v_actor_role text; v_staff boolean; v_org uuid; v_kind text; v_target_super boolean;
begin
  perform app.require_mfa_fresh('admin_assign_role');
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
$function$;

create or replace function public.admin_access_revoke_apply(p_user uuid, p_orgs uuid[], p_reason text, p_expected text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare ctx jsonb; actor uuid:=auth.uid(); audit_id uuid; after_entries jsonb;
begin
 perform app.require_mfa_fresh('admin_access_revoke_apply');
 ctx:=app.access_revoke_context(p_user,p_orgs);
 perform p.id from public.profiles p where p.id in(actor,p_user) order by p.id for update;
 perform o.id from public.organizations o where o.id=any(p_orgs) or o.id in (
  select x.operator_id from public.organizations x where x.id=any(p_orgs)
 ) order by o.id for update;
 perform m.user_id from public.organization_users m where m.user_id in(actor,p_user)
 order by m.user_id,m.organization_id for update;
 ctx:=app.access_revoke_context(p_user,p_orgs);
 if not (ctx->>'can_revoke')::boolean then
  raise exception 'No se puede revocar automáticamente: %',ctx->'blockers' using errcode='23514';
 end if;
 if p_expected is null or p_expected is distinct from ctx->>'expected' then
  raise exception 'Los accesos cambiaron. Revise una nueva vista previa.' using errcode='40001';
 end if;
 if length(btrim(coalesce(p_reason,''))) not between 12 and 1000 then
  raise exception 'Indique un motivo entre 12 y 1000 caracteres' using errcode='22023';
 end if;
 update public.organization_users set is_active=false where user_id=p_user and organization_id=any(p_orgs);
 select jsonb_agg(jsonb_build_object('organization_id',m.organization_id,'role_code',m.role_code,'is_active',m.is_active) order by m.organization_id)
 into after_entries from public.organization_users m where m.user_id=p_user and m.organization_id=any(p_orgs);
 insert into public.user_access_revocation_audit(actor_id,user_id,organization_ids,reason,before_access,after_access)
 values(actor,p_user,p_orgs,btrim(p_reason),ctx->'accesses',after_entries) returning id into audit_id;
 return jsonb_build_object('ok',true,'audit_id',audit_id,'user_id',p_user,'accesses',after_entries);
end $function$;

create or replace function public.admin_repair_user_access(p_user uuid, p_org uuid, p_reason text, p_confirm_email text, p_expected text, p_promote_admin boolean default false)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare context jsonb; actor uuid := auth.uid(); audit_id uuid; old_member jsonb; new_member jsonb;
begin
  perform app.require_mfa_fresh('admin_repair_user_access');
  context := app.user_access_repair_context(p_user, p_org);
  perform p.id from public.profiles p where p.id in (actor, p_user) order by p.id for update;
  perform u.id from auth.users u where u.id = p_user for update;
  perform o.id from public.organizations o where o.id = p_org for update;
  perform m.user_id from public.organization_users m
    where m.user_id in (actor, p_user) order by m.user_id, m.organization_id for update;
  context := app.user_access_repair_context(p_user, p_org);
  if not (context->>'can_repair')::boolean then
    raise exception 'No se puede corregir automáticamente: %', context->'blockers' using errcode = '23514';
  end if;
  if p_expected is null or p_expected is distinct from context->>'expected' then
    raise exception 'Los accesos cambiaron. Revise una nueva vista previa.' using errcode = '40001';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 12 then raise exception 'Indique un motivo de al menos 12 caracteres' using errcode = '22023'; end if;
  if p_confirm_email is null or lower(btrim(p_confirm_email)) is distinct from lower(context->>'email') then
    raise exception 'El correo de confirmación no coincide' using errcode = '22023';
  end if;
  old_member := context->'before_access';
  update public.organization_users set is_active = false where user_id = p_user and organization_id = p_org;
  if p_promote_admin then
    insert into public.organization_users(organization_id, user_id, role_code, is_active)
      values ((context->>'operator_id')::uuid, p_user, 'admin', (context->>'profile_active')::boolean)
      on conflict (organization_id, user_id) do update set role_code = 'admin', is_active = excluded.is_active;
    select to_jsonb(m) into new_member from public.organization_users m
      where m.user_id = p_user and m.organization_id = (context->>'operator_id')::uuid;
  else
    select to_jsonb(m) into new_member from public.organization_users m
      where m.user_id = p_user and m.organization_id = p_org;
  end if;
  insert into public.user_access_repair_audit(actor_id, user_id, client_org_id, operator_id, reason, before_access, before_staff, after_access)
    values (actor, p_user, p_org, (context->>'operator_id')::uuid, btrim(p_reason), old_member, context->'before_staff', new_member)
    returning id into audit_id;
  return jsonb_build_object('ok', true, 'audit_id', audit_id, 'user_id', p_user, 'promoted_admin', p_promote_admin,
    'profile_active', (context->>'profile_active')::boolean,
    'message', case when p_promote_admin
      then 'Asociación corregida y Administrador SOFA asignado. Se conservan la cuenta, el correo y el historial.'
      else 'Asociación errónea desactivada. No se otorgó ningún rol nuevo. Se conservan la cuenta, el correo y el historial.' end);
end $function$;

create or replace function public.admin_update_user_profile(p_user uuid, p_full_name text default null::text, p_phone text default null::text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_old record;
  v_new_name text;
  v_new_phone text;
begin
  perform app.require_mfa_fresh('admin_update_user_profile');
  if v_actor is null then raise exception 'Debe iniciar sesion.'; end if;
  if p_user is null then raise exception 'Indique el usuario.'; end if;

  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede editar el perfil de otros usuarios.'
      using errcode = '42501';
  end if;

  select full_name, phone into v_old from public.profiles where id = p_user;
  if v_old is null then raise exception 'No existe el usuario %', p_user; end if;

  v_new_name  := coalesce(nullif(trim(p_full_name), ''), v_old.full_name);
  v_new_phone := coalesce(nullif(trim(p_phone),     ''), v_old.phone);

  if length(v_new_name) < 3 then raise exception 'El nombre completo debe tener al menos 3 caracteres.'; end if;
  if length(v_new_name) > 120 then raise exception 'El nombre completo no puede superar 120 caracteres.'; end if;
  if v_new_phone is not null and length(v_new_phone) > 40 then raise exception 'El telefono es demasiado largo.'; end if;

  update public.profiles
     set full_name = v_new_name,
         phone     = v_new_phone
   where id = p_user
     and (full_name is distinct from v_new_name or phone is distinct from v_new_phone);

  return jsonb_build_object('ok', true, 'id', p_user, 'full_name', v_new_name, 'phone', v_new_phone);
end
$function$;

create or replace function public.set_user_active(p_user uuid, p_active boolean)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  perform app.require_mfa_fresh('set_user_active');
  if not app.is_staff(array['super_admin']) then raise exception 'Solo el Super Admin activa o desactiva usuarios' using errcode = '42501'; end if;
  if p_user = auth.uid() and not p_active then raise exception 'No puede desactivar su propio usuario' using errcode = '22023'; end if;
  update public.profiles set is_active = p_active where id = p_user;
end $function$;
