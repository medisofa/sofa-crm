-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119070322  name: hospital_staff_tariff

-- 241 (parte 3) · Tarifario de un médico visible para el staff (para la carga manual de líneas).
-- Ya aplicado en producción (2026-11-19).
create or replace function app.hospital_staff_tariff(p_provider uuid, p_date date default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare v_org uuid; v_d date := coalesce(p_date, (now() at time zone 'America/Santo_Domingo')::date);
begin
  if auth.uid() is null then raise exception 'Inicia sesión.' using errcode='42501'; end if;
  select organization_id into v_org from public.providers where id=p_provider;
  if v_org is null or not app.hospital_staff_can_load(v_org) then
    raise exception 'Sin permiso para ver el tarifario de este médico.' using errcode='42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('procedure_id', t.procedure_id, 'codigo', pr.internal_code,
             'servicio', pr.description, 'amount', t.amount) order by pr.internal_code)
            from public.private_tariffs t join public.procedures pr on pr.id = t.procedure_id
           where t.provider_id = p_provider and t.status = 'vigente' and t.valid_during @> v_d), '[]'::jsonb);
end $f$;

create or replace function public.hospital_staff_tariff(p_provider uuid, p_date date default null)
  returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_tariff(p_provider, p_date) $$;

grant execute on function app.hospital_staff_tariff(uuid,date) to authenticated, service_role;
revoke all on function public.hospital_staff_tariff(uuid,date) from public, anon;
grant execute on function public.hospital_staff_tariff(uuid,date) to authenticated;
