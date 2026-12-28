-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109210454  name: ars_identifiers_first_registration_guard

-- Registro privado persistente: borrar una fila no habilita nuevamente el primer registro.
create table app.ars_identifier_registry(kind text not null,scope_key text not null,value text not null,initialized_at timestamptz not null default now(),updated_by uuid,primary key(kind,scope_key));
revoke all on app.ars_identifier_registry from public,anon,authenticated;
insert into app.ars_identifier_registry(kind,scope_key,value)
 select 'pss',provider_id::text||':'||ars_id::text,trim(code) from public.provider_ars_codes where nullif(trim(code),'') is not null;
insert into app.ars_identifier_registry(kind,scope_key,value)
 select distinct on (coalesce(provider_id::text,organization_id::text,'global'),ars_id,plan_id)
 'contract',coalesce(provider_id::text,organization_id::text,'global')||':'||ars_id::text||':'||coalesce(plan_id::text,'general'),trim(contract_ref)
 from public.tariffs where nullif(trim(contract_ref),'') is not null
 order by coalesce(provider_id::text,organization_id::text,'global'),ars_id,plan_id,lower(valid_during) desc,created_at desc,id;
insert into app.ars_identifier_registry(kind,scope_key,value)
 select 'pss',c.provider_id::text||':'||c.ars_id::text,'[registro previo]' from public.provider_ars_codes c where exists(select 1 from public.provider_ars_code_events e where e.code_id=c.id and e.to_status='codificado') on conflict do nothing;
create function app.guard_ars_identifier() returns trigger language plpgsql security definer set search_path='' as $f$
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
 if v_value is not null then
  insert into app.ars_identifier_registry(kind,scope_key,value,updated_by) values(v_kind,v_scope,v_value,auth.uid())
   on conflict(kind,scope_key) do update set value=excluded.value,updated_by=excluded.updated_by;
 end if;
 return new;
end $f$;
revoke all on function app.guard_ars_identifier() from public,anon,authenticated;
create trigger provider_ars_identifier_guard before insert or update or delete on public.provider_ars_codes for each row execute function app.guard_ars_identifier();
create trigger tariff_contract_identifier_guard before insert or update on public.tariffs for each row execute function app.guard_ars_identifier();

create function app.ars_identifier_context(p_provider uuid,p_ars uuid,p_plan uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare v_org uuid;v_role text;v_pss public.provider_ars_codes;v_contract text;v_pss_once boolean;v_contract_once boolean;
begin
 select organization_id into v_org from public.providers where id=p_provider and is_active;
 if auth.uid() is null or app.claim_access_role(v_org,p_provider) is null then raise exception 'Sin acceso al médico seleccionado.' using errcode='42501';end if;
 v_role:=app.role_for_org(v_org);
 select * into v_pss from public.provider_ars_codes where provider_id=p_provider and ars_id=p_ars;
 select value into v_contract from app.ars_identifier_registry where kind='contract' and scope_key=p_provider::text||':'||p_ars::text||':'||coalesce(p_plan::text,'general');v_contract_once:=found;
 select exists(select 1 from app.ars_identifier_registry where kind='pss' and scope_key=p_provider::text||':'||p_ars::text) into v_pss_once;
 return jsonb_build_object('code',v_pss.code,'status',coalesce(v_pss.status,'sin_codigo'),'contract_ref',v_contract,'pss_registered',v_pss_once,'contract_registered',v_contract_once,
 'can_edit_pss',v_role in ('super_admin','admin') or (not v_pss_once and v_role in ('assistant','operations','billing')),
 'can_edit_contract',v_role in ('super_admin','admin') or (not v_contract_once and v_role in ('assistant','operations','billing')));
end $f$;
revoke all on function app.ars_identifier_context(uuid,uuid,uuid) from public,anon;
grant execute on function app.ars_identifier_context(uuid,uuid,uuid) to authenticated;
create function public.ars_identifier_context(p_provider uuid,p_ars uuid,p_plan uuid default null) returns jsonb language sql security invoker set search_path='' as $$select app.ars_identifier_context(p_provider,p_ars,p_plan);$$;
revoke all on function public.ars_identifier_context(uuid,uuid,uuid) from public,anon;grant execute on function public.ars_identifier_context(uuid,uuid,uuid) to authenticated;

-- Inicialización de la referencia desde la captura: solo la tarifa seleccionada, sin alterar montos ni vigencias.
create function app.set_capture_contract_reference(p_tariff uuid,p_reference text) returns boolean language plpgsql security definer set search_path='' as $f$
declare t public.tariffs;v_org uuid;
begin
 select * into t from public.tariffs where id=p_tariff for update;
 select coalesce(t.organization_id,p.organization_id) into v_org from (select 1) x left join public.providers p on p.id=t.provider_id;
 if t.id is null or auth.uid() is null or not app.can(v_org,array['super_admin','admin','operations','billing','assistant']) then raise exception 'Sin permiso para registrar la referencia contractual.' using errcode='42501';end if;
 if length(trim(coalesce(p_reference,''))) not between 1 and 120 then raise exception 'Indique la referencia del contrato (máximo 120 caracteres).' using errcode='22023';end if;
 update public.tariffs set contract_ref=trim(p_reference),updated_by=auth.uid() where id=p_tariff;
 return true;
end $f$;
revoke all on function app.set_capture_contract_reference(uuid,text) from public,anon;grant execute on function app.set_capture_contract_reference(uuid,text) to authenticated;
create function public.set_capture_contract_reference(p_tariff uuid,p_reference text) returns boolean language sql security invoker set search_path='' as $$select app.set_capture_contract_reference(p_tariff,p_reference);$$;
revoke all on function public.set_capture_contract_reference(uuid,text) from public,anon;grant execute on function public.set_capture_contract_reference(uuid,text) to authenticated;
notify pgrst,'reload schema';
