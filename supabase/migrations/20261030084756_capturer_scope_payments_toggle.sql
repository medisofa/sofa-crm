-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030084756  name: capturer_scope_payments_toggle

-- set_capturer_scope ya gestiona qué médicos ve una secretaria; agregamos set_capturer_payments
-- para que el propio médico autorice (o retire) el permiso de registrar pagos, por secretaria y
-- por médico, sin tocar la asignación de médicos en sí.
create or replace function public.set_capturer_payments(p_user uuid, p_provider uuid, p_can boolean)
returns void
language plpgsql security definer
set search_path to ''
as $function$
declare v_org uuid;
begin
  select organization_id into v_org from public.providers where id = p_provider;
  if v_org is null then raise exception 'Médico no encontrado.' using errcode = '22023'; end if;
  if not app.can(v_org, array['super_admin','admin','client']) then raise exception 'Solo el médico o un administrador autoriza este permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.capturer_scopes where user_id = p_user and provider_id = p_provider) then
    raise exception 'Esa secretaria no está asignada a ese médico todavía.' using errcode = '22023';
  end if;
  update public.capturer_scopes set can_payments = p_can where user_id = p_user and provider_id = p_provider;
end
$function$;
