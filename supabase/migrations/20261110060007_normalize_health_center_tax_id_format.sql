-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110060007  name: normalize_health_center_tax_id_format

create or replace function public.save_health_center(p_id uuid,p_org uuid,p_name text,p_tax_id text default null,p_active boolean default true)
returns uuid language plpgsql security definer set search_path='' as $f$
declare v_id uuid;v_tax text:=nullif(trim(coalesce(p_tax_id,'')),'');
begin
 if exists(select 1 from public.support_view_active()) then raise exception 'El modo soporte es de solo lectura.' using errcode='42501';end if;
 if not app.can(p_org,array['super_admin','admin','client','operations']) then raise exception 'Solo el médico, Administración u Operaciones pueden registrar centros.' using errcode='42501';end if;
 if p_name is null or length(trim(p_name))<3 then raise exception 'Escriba el nombre del centro (mínimo 3 letras).' using errcode='22023';end if;
 if v_tax is not null then
  v_tax:=regexp_replace(translate(v_tax,'-‐‑‒–—―−',''),'[[:space:]]','','g');
  if v_tax !~ '^([0-9]{9}|[0-9]{11})$' then raise exception 'El RNC debe tener 9 dígitos o la cédula 11. Puede escribir guiones y espacios.' using errcode='22023';end if;
 end if;
 if p_id is null then
  insert into public.health_centers(organization_id,name,tax_id,is_active,created_by) values(p_org,trim(p_name),v_tax,coalesce(p_active,true),auth.uid()) returning id into v_id;
 else
  update public.health_centers set name=trim(p_name),tax_id=v_tax,is_active=coalesce(p_active,true) where id=p_id and organization_id=p_org returning id into v_id;
  if v_id is null then raise exception 'El centro no existe en este cliente. Actualice la lista.' using errcode='P0002';end if;
 end if;
 return v_id;
exception when unique_violation then raise exception 'Ya existe un centro con ese nombre.' using errcode='23505';
end $f$;

notify pgrst,'reload schema';
