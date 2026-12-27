-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230801  name: operations_manage_assigned_provider_centers

create or replace function public.save_health_center(p_id uuid,p_org uuid,p_name text,p_tax_id text default null,p_active boolean default true)
returns uuid language plpgsql security definer set search_path='' as $f$
declare v_id uuid;
begin
 if exists(select 1 from public.support_view_active()) then raise exception 'El modo soporte es de solo lectura.' using errcode='42501';end if;
 if not app.can(p_org,array['super_admin','admin','client','operations']) then raise exception 'Solo el médico, Administración u Operaciones pueden registrar centros.' using errcode='42501';end if;
 if p_name is null or length(trim(p_name))<3 then raise exception 'Escriba el nombre del centro (mínimo 3 letras).' using errcode='22023';end if;
 if p_id is null then
  insert into public.health_centers(organization_id,name,tax_id,is_active,created_by) values(p_org,trim(p_name),nullif(trim(coalesce(p_tax_id,'')),''),coalesce(p_active,true),auth.uid()) returning id into v_id;
 else
  update public.health_centers set name=trim(p_name),tax_id=nullif(trim(coalesce(p_tax_id,'')),''),is_active=coalesce(p_active,true) where id=p_id and organization_id=p_org returning id into v_id;
  if v_id is null then raise exception 'El centro no existe en este cliente. Actualice la lista.' using errcode='P0002';end if;
 end if;
 return v_id;
exception when unique_violation then raise exception 'Ya existe un centro con ese nombre.' using errcode='23505';
end $f$;
create or replace function public.set_provider_centers(p_provider uuid,p_centers uuid[],p_primary uuid default null)
returns void language plpgsql security definer set search_path='' as $f$
declare v_org uuid;
begin
 if exists(select 1 from public.support_view_active()) then raise exception 'El modo soporte es de solo lectura.' using errcode='42501';end if;
 select organization_id into v_org from public.providers where id=p_provider;
 if v_org is null then raise exception 'El médico no existe.' using errcode='P0002';end if;
 if not app.can(v_org,array['super_admin','admin','client','operations']) then raise exception 'Solo el médico, Administración u Operaciones pueden asignar centros.' using errcode='42501';end if;
 p_centers:=coalesce(p_centers,'{}'::uuid[]);
 if exists(select 1 from unnest(p_centers) x(id) where not exists(select 1 from public.health_centers c where c.id=x.id and c.organization_id=v_org and c.is_active)) then raise exception 'Alguno de los centros no pertenece al cliente o está inactivo.' using errcode='22023';end if;
 if p_primary is not null and not(p_primary=any(p_centers)) then raise exception 'El centro principal debe estar entre los asignados.' using errcode='22023';end if;
 delete from public.provider_centers where provider_id=p_provider;
 insert into public.provider_centers(provider_id,center_id,is_primary) select p_provider,x.id,coalesce(x.id=p_primary,false) from unnest(p_centers) x(id);
end $f$;


notify pgrst,'reload schema';
