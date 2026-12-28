-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119065645  name: hospital_staff_carga_core

-- 241 (parte 1) · Carga de hospitalización por el personal de SoFa — núcleo (payload, objetivos, borradores).
-- Roles de escritura (WR): super_admin, admin, operations. 'billing' conserva solo lectura.
-- Ya aplicado en producción (2026-11-19).

-- Permiso de carga sobre un centro/organización.
create or replace function app.hospital_staff_can_load(p_org uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select app.is_staff(array['super_admin','admin','operations'])
     and app.can(p_org, array['super_admin','admin','operations']);
$$;

-- Payload uniforme de un reporte para la carga del staff (incluye avance y puede_editar).
create or replace function app.hospital_staff_payload(p_report uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare r public.hospital_reports; v_org uuid;
begin
  select * into r from public.hospital_reports where id=p_report;
  if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002'; end if;
  select organization_id into v_org from public.health_centers where id=r.center_id;
  if not app.hospital_staff_can_load(v_org) then
    raise exception 'No tienes permiso para cargar reportes de este consultorio.' using errcode='42501';
  end if;
  return jsonb_build_object(
    'id',r.id,'provider_id',r.provider_id,'center_id',r.center_id,
    'centro',(select name from public.health_centers where id=r.center_id),
    'medico',(select full_name from public.providers where id=r.provider_id),
    'patient_name',r.patient_name,'patient_doc',r.patient_doc,'patient_phone',r.patient_phone,
    'ars_id',r.ars_id,'ars',(select name from public.ars where id=r.ars_id),
    'admission_date',r.admission_date,'discharge_date',r.discharge_date,
    'status',r.status,'notes',r.notes,'total',r.total,'avance',app.hospital_report_progress(r.id),
    'puede_editar',(r.status='borrador'),'carga_staff',true,
    'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'procedure_id',l.procedure_id,
        'servicio',pr.description,'codigo',pr.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount)
      order by l.service_date,pr.internal_code) from public.hospital_report_lines l join public.procedures pr on pr.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb));
end $function$;

-- Objetivos de carga: médicos de las organizaciones que el staff gestiona, cada uno con sus centros (ficha).
create or replace function app.hospital_staff_targets()
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare v jsonb;
begin
  if not app.is_staff(array['super_admin','admin','operations']) then
    raise exception 'Sin acceso a la carga de Hospitalización.' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(t order by t->>'full_name'),'[]'::jsonb) into v from (
    select jsonb_build_object('provider_id',p.id,'full_name',p.full_name,'org_id',o.id,'org_name',o.legal_name,
      'centros',coalesce((select jsonb_agg(jsonb_build_object('center_id',hc.id,'nombre',hc.name,'principal',pc.is_primary) order by pc.is_primary desc,hc.name)
        from public.provider_centers pc join public.health_centers hc on hc.id=pc.center_id
        where pc.provider_id=p.id and hc.organization_id=o.id and hc.is_active),'[]'::jsonb)) as t
    from public.providers p join public.organizations o on o.id=p.organization_id
    where p.is_active and o.id in (select app.visible_org_ids()) and app.hospital_staff_can_load(o.id)
      and exists (select 1 from public.provider_centers pc join public.health_centers hc on hc.id=pc.center_id
                  where pc.provider_id=p.id and hc.organization_id=o.id and hc.is_active)
    limit 500
  ) s;
  return v;
end $function$;

-- Borradores de carga que el staff puede continuar (en sus organizaciones).
create or replace function app.hospital_staff_drafts()
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
declare v jsonb;
begin
  if not app.is_staff(array['super_admin','admin','operations']) then
    raise exception 'Sin acceso a la carga de Hospitalización.' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'centro',hc.name,'medico',pr.full_name,'patient_name',r.patient_name,
      'status',r.status,'total',r.total,'avance',app.hospital_report_progress(r.id)) order by r.created_at desc),'[]'::jsonb)
    into v from public.hospital_reports r
    join public.health_centers hc on hc.id=r.center_id
    join public.providers pr on pr.id=r.provider_id
   where r.status='borrador' and hc.organization_id in (select app.visible_org_ids())
     and app.hospital_staff_can_load(hc.organization_id)
   limit 200;
  return v;
end $function$;

grant execute on function app.hospital_staff_can_load(uuid) to authenticated, service_role;
grant execute on function app.hospital_staff_payload(uuid) to authenticated, service_role;
grant execute on function app.hospital_staff_targets() to authenticated, service_role;
grant execute on function app.hospital_staff_drafts() to authenticated, service_role;
