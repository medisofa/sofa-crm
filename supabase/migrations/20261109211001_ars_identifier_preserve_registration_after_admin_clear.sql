-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109211001  name: ars_identifier_preserve_registration_after_admin_clear

alter table app.ars_identifier_registry alter column value drop not null;
create or replace function app.guard_ars_identifier() returns trigger language plpgsql security definer set search_path='' as $f$
declare v_kind text;v_scope text;v_value text;v_old text;v_org uuid;v_role text;v_registered app.ars_identifier_registry;v_provider uuid;v_ars uuid;v_plan uuid;
begin
 if tg_table_name='provider_ars_codes' then
  v_kind:='pss';v_provider:=coalesce(new.provider_id,old.provider_id);v_ars:=coalesce(new.ars_id,old.ars_id);
  v_scope:=v_provider::text||':'||v_ars::text;
  if tg_op<>'DELETE' then v_value:=nullif(trim(new.code),'');end if;
  if tg_op<>'INSERT' then v_old:=nullif(trim(old.code),'');end if;
  select organization_id into v_org from public.providers where id=v_provider;
  if tg_op='UPDATE' and (new.provider_id,new.ars_id,new.organization_id) is distinct from (old.provider_id,old.ars_id,old.organization_id) then raise exception 'No cambie el médico, ARS o cliente de un código existente.' using errcode='23514';end if;
  if tg_op<>'DELETE' and new.organization_id is distinct from v_org then raise exception 'El código debe pertenecer al cliente del médico.' using errcode='23514';end if;
 else
  if tg_op='DELETE' then return old;end if;
  v_kind:='contract';v_provider:=new.provider_id;v_ars:=new.ars_id;v_plan:=new.plan_id;
  v_scope:=coalesce(v_provider::text,new.organization_id::text,'global')||':'||v_ars::text||':'||coalesce(v_plan::text,'general');
  v_value:=nullif(trim(new.contract_ref),'');if tg_op='UPDATE' then v_old:=nullif(trim(old.contract_ref),'');end if;
  select coalesce(new.organization_id,p.organization_id) into v_org from (select 1) x left join public.providers p on p.id=v_provider;
 end if;
 if tg_op='UPDATE' and v_value is not distinct from v_old then return new;end if;
 if tg_op='INSERT' and v_value is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended('ars-identifier:'||v_kind||':'||v_scope,0));
 select * into v_registered from app.ars_identifier_registry where kind=v_kind and scope_key=v_scope;
 v_role:=app.role_for_org(v_org);
 if v_org is null and app.is_staff(array['super_admin','admin']) then v_role:='admin';end if;
 if auth.uid() is not null then
  if v_org is null then
   if not app.is_staff(array['super_admin','admin']) then raise exception 'Solo Administración modifica referencias globales de la ARS.' using errcode='42501';end if;
  elsif coalesce(v_role,'') not in ('super_admin','admin','assistant','operations','billing') then
   raise exception 'El código PSS y la referencia de contrato los registra personal autorizado de SOFA.' using errcode='42501';
  end if;
  if coalesce(v_role,'') not in ('super_admin','admin') and v_registered.scope_key is not null then
   -- Varias tarifas del mismo contrato pueden reutilizar la referencia vigente.
   if not (v_kind='contract' and v_value is not distinct from v_registered.value) then
    raise exception 'Ya hubo un primer registro. Solo Administrador o Super Admin puede cambiar o retirar este código o contrato.' using errcode='42501';
   end if;
  end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 if v_value is not null or v_registered.scope_key is not null then
  insert into app.ars_identifier_registry(kind,scope_key,value,updated_by) values(v_kind,v_scope,v_value,auth.uid())
   on conflict(kind,scope_key) do update set value=excluded.value,updated_by=excluded.updated_by;
 end if;
 return new;
end $f$;
