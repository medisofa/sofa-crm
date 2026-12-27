-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028181235  name: fix_habilitacion_review_findings

-- Hallazgo 1: las filas ya existentes (apertura) quedaron con applies_to_kind por defecto
-- incluyendo 'renovacion' y 'actualizacion', así que una renovación terminaba sumando el
-- checklist viejo de apertura ENCIMA de los 13 requisitos nuevos — justo lo que la migración
-- decía corregir. Se acotan a 'apertura' las que no son de renovación/modificación.
update public.habilitation_requirements
   set applies_to_kind = array['apertura']
 where code not like 'HAB-REN-%' and code not like 'HAB-MOD-%';

-- Hallazgo 3: p_subkind no se validaba contra los 6 motivos reales; un valor mal escrito
-- creaba el caso igual, pero sin ninguno de los 20 requisitos de Modificación, sin avisar.
create or replace function public.create_habilitation_case(p_name text, p_type text, p_org uuid DEFAULT NULL::uuid, p_lead uuid DEFAULT NULL::uuid, p_kind text DEFAULT 'apertura'::text, p_fee numeric DEFAULT 0, p_target date DEFAULT NULL::date, p_notes text DEFAULT NULL::text, p_subkind text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_op uuid; v_id uuid := gen_random_uuid(); v_kind text := coalesce(p_kind, 'apertura'); v_subkind text := nullif(trim(coalesce(p_subkind, '')), '');
begin
  select id into v_op from app.my_operator_ids() as t(id) limit 1;
  if v_op is null then raise exception 'Solo el personal de SOFA abre casos de habilitación' using errcode = '42501'; end if;
  if length(trim(coalesce(p_name, ''))) < 3 then raise exception 'Indique el nombre del establecimiento' using errcode = '22023'; end if;
  if v_kind = 'actualizacion' then
    if v_subkind is null then raise exception 'Indique el motivo de la modificación' using errcode = '22023'; end if;
    if v_subkind not in ('ampliacion_servicios','cambio_nivel','cambio_nombre','cambio_propietario','cambio_director','cambio_razon_social') then
      raise exception 'Motivo de modificación no reconocido: %', v_subkind using errcode = '22023';
    end if;
  end if;
  insert into public.habilitation_cases (id, operator_id, organization_id, lead_id, establishment_name, establishment_type, case_kind, case_subkind, fee_amount, target_date, notes)
  values (v_id, v_op, p_org, p_lead, trim(p_name), p_type, v_kind, v_subkind, coalesce(p_fee, 0), p_target, nullif(trim(coalesce(p_notes, '')), ''));
  insert into public.habilitation_items (case_id, area, requirement_id, requirement, is_critical, sort_order, status)
  select v_id, r.area, r.id, r.requirement, r.is_critical, r.sort_order, 'pendiente'
    from public.habilitation_requirements r
   where r.is_active and p_type = any (r.applies_to) and v_kind = any (r.applies_to_kind)
     and (r.applies_to_subkind is null or v_subkind = any (r.applies_to_subkind));
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  values (v_op, p_org, 'habilitation', v_id, 'sistema', format('Caso de habilitación abierto: %s (%s, %s)', trim(p_name), p_type, v_kind));
  return v_id;
end $function$;
