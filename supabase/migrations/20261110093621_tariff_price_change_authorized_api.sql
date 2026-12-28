-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110093621  name: tariff_price_change_authorized_api

create function app.change_contract_tariff_price(p_tariff uuid,p_amount numeric,p_effective date,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $f$
declare t public.tariffs;v_org uuid;
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicie sesión para cambiar un precio.' using errcode='42501';end if;
 if exists(select 1 from public.support_view_active()) then raise exception 'Salga del modo soporte para cambiar un precio.' using errcode='42501';end if;
 select * into t from public.tariffs where id=p_tariff;
 if t.id is null then raise exception 'Tarifa no encontrada o sin acceso.' using errcode='42501';end if;
 select coalesce(t.organization_id,p.organization_id) into v_org from (select 1)x left join public.providers p on p.id=t.provider_id;
 if (v_org is null and not app.is_staff(array['super_admin','admin','billing'])) or (v_org is not null and not app.can(v_org,array['super_admin','admin','billing'])) then
  raise exception 'Solo Administración o Facturación autorizadas pueden cambiar este precio.' using errcode='42501';
 end if;
 return app.change_tariff_price_core(p_tariff,p_amount,p_effective,p_reason,auth.uid());
end $f$;
revoke all on function app.change_contract_tariff_price(uuid,numeric,date,text) from public,anon;
grant execute on function app.change_contract_tariff_price(uuid,numeric,date,text) to authenticated;
create function public.change_contract_tariff_price(p_tariff uuid,p_amount numeric,p_effective date,p_reason text)
returns uuid language sql security invoker set search_path='' as $$select app.change_contract_tariff_price(p_tariff,p_amount,p_effective,p_reason);$$;
revoke all on function public.change_contract_tariff_price(uuid,numeric,date,text) from public,anon;
grant execute on function public.change_contract_tariff_price(uuid,numeric,date,text) to authenticated;
notify pgrst,'reload schema';
