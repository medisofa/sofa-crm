-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030085745  name: mis_secretarias_can_payments_v2

create or replace function public.list_assistants(p_provider uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_org uuid;
begin
  select organization_id into v_org from public.providers where id = p_provider;
  if v_org is null then
    raise exception 'El médico no existe. Elija un médico de la lista.' using errcode = 'P0002';
  end if;
  if not app.can(v_org, array['super_admin','admin','client']) then
    raise exception 'Solo el médico o el Administrador pueden ver los permisos de las secretarias.' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('user_id', cs.user_id, 'name', pr.full_name, 'active', pr.is_active,
                                                      'can_book', cs.can_book, 'can_whatsapp', cs.can_whatsapp, 'can_payments', cs.can_payments) order by pr.full_name)
                     from public.capturer_scopes cs join public.profiles pr on pr.id = cs.user_id
                    where cs.provider_id = p_provider), '[]'::jsonb);
end
$function$;

create or replace function public.set_assistant_permissions(p_user uuid, p_provider uuid, p_can_book boolean, p_can_whatsapp boolean, p_can_payments boolean default null)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_org uuid;
begin
  select organization_id into v_org from public.providers where id = p_provider;
  if v_org is null then
    raise exception 'El médico no existe. Elija un médico de la lista.' using errcode = 'P0002';
  end if;
  if not app.can(v_org, array['super_admin','admin','client']) then
    raise exception 'Solo el médico o el Administrador pueden cambiar los permisos de la secretaria.' using errcode = '42501';
  end if;
  if p_can_book is null or p_can_whatsapp is null then
    raise exception 'Indique cada permiso como sí o no.' using errcode = '22023';
  end if;
  update public.capturer_scopes set can_book = p_can_book, can_whatsapp = p_can_whatsapp, can_payments = coalesce(p_can_payments, can_payments)
   where user_id = p_user and provider_id = p_provider;
  if not found then
    raise exception 'Esa secretaria no está asignada a este médico. Asígnela primero desde Usuarios.' using errcode = 'P0002';
  end if;
end
$function$;
