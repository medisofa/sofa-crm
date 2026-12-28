-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030085219  name: supply_save_reorder_point

create or replace function public.supply_save(p_org uuid, p_id uuid, p_code text, p_name text, p_unit text DEFAULT 'unidad'::text, p_unit_cost numeric DEFAULT NULL::numeric, p_billable boolean DEFAULT true, p_procedure uuid DEFAULT NULL::uuid, p_active boolean DEFAULT true, p_reorder_point numeric DEFAULT NULL::numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  perform app.supply_access(p_org, 'admin');
  if length(trim(coalesce(p_code, ''))) < 1 or length(trim(coalesce(p_name, ''))) < 2 then raise exception 'Escriba el código y el nombre del insumo.' using errcode = '22023'; end if;
  if coalesce(p_billable, true) and p_procedure is null then
    raise exception 'Un insumo facturable necesita el servicio del catálogo con que se reclama a la ARS (o márquelo como no facturable).' using errcode = '22023';
  end if;
  if p_reorder_point is not null and p_reorder_point < 0 then raise exception 'El punto de reorden no puede ser negativo.' using errcode = '22023'; end if;
  if exists (select 1 from public.supplies where organization_id = p_org and lower(code) = lower(trim(p_code)) and id is distinct from p_id) then
    raise exception 'Ya existe un insumo con el código %.', trim(p_code) using errcode = '23505';
  end if;
  if p_id is null then
    insert into public.supplies (organization_id, code, name, unit, unit_cost, billable, procedure_id, is_active, reorder_point)
    values (p_org, trim(p_code), trim(p_name), coalesce(nullif(trim(p_unit), ''), 'unidad'), p_unit_cost, coalesce(p_billable, true), case when coalesce(p_billable, true) then p_procedure end, coalesce(p_active, true), coalesce(p_reorder_point, 0))
    returning id into v_id;
  else
    update public.supplies set code = trim(p_code), name = trim(p_name), unit = coalesce(nullif(trim(p_unit), ''), 'unidad'), unit_cost = p_unit_cost,
           billable = coalesce(p_billable, true), procedure_id = case when coalesce(p_billable, true) then p_procedure end, is_active = coalesce(p_active, true),
           reorder_point = coalesce(p_reorder_point, reorder_point)
     where id = p_id and organization_id = p_org returning id into v_id;
    if v_id is null then raise exception 'Insumo no encontrado.' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end
$function$;
