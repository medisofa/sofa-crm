-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028060626  name: clinical_access_revoke_by_medico

-- SOFA · El médico puede revocar un acceso temporal ya aprobado antes de que venza
-- (requisito de la especificación aprobada: "Revocación por médico; validar vigencia
-- y alcance en cada lectura"). app.clinical_role() ya valida expires_at > now() en
-- cada lectura, así que basta con adelantar expires_at a "ahora" para cortarlo.

create or replace function public.clinical_access_active(p_org uuid)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
begin
  if not coalesce(app.role_for_org(p_org) = 'client' or app.is_staff(array['super_admin']), false) then
    raise exception 'Solo el médico del consultorio o el Super Admin consultan esto.' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', e.id, 'user', pr.full_name, 'reason', e.reason, 'granted_at', e.granted_at, 'expires_at', e.expires_at)
    order by e.granted_at desc)
    from public.clinical_emergency_access e left join public.profiles pr on pr.id = e.user_id
    where e.organization_id = p_org and e.expires_at > now()), '[]'::jsonb);
end $function$;

create or replace function public.clinical_access_revoke(p_access uuid)
 returns void language plpgsql security definer set search_path to ''
as $function$
declare v_org uuid;
begin
  select organization_id into v_org from public.clinical_emergency_access where id = p_access and expires_at > now();
  if v_org is null then raise exception 'El acceso no existe o ya venció.' using errcode = '22023'; end if;
  if app.role_for_org(v_org) <> 'client' then raise exception 'Solo el médico del consultorio puede revocar este acceso.' using errcode = '42501'; end if;
  update public.clinical_emergency_access set expires_at = now() where id = p_access;
  perform app.clinical_log(v_org, null, null, 'revocacion_acceso', 'El médico revocó el acceso antes de que venciera.');
end $function$;
