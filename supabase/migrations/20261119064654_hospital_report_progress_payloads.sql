-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119064654  name: hospital_report_progress_payloads

-- 240 (parte 2) · Expone `avance` en los payloads de reportes de hospitalización.
-- Copias fieles de las funciones vigentes + el único campo `avance`. Ya aplicado en producción.

create or replace function public.hospital_report_get(p_report uuid)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_p uuid:=app.hospital_my_provider();r public.hospital_reports;v_sup boolean;
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode='42501';end if;
 select * into r from public.hospital_reports where id=p_report;
 if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002';end if;
 v_sup:=exists(select 1 from public.health_centers hc where hc.id=r.center_id and hc.organization_id in(select app.visible_org_ids()) and coalesce(app.role_for_org(hc.organization_id),'') in('super_admin','admin','operations'));
 if not(coalesce(r.provider_id=v_p,false) or v_sup) then raise exception 'Este reporte no es tuyo.' using errcode='42501';end if;
 return jsonb_build_object('id',r.id,'provider_id',r.provider_id,'center_id',r.center_id,'centro',(select name from public.health_centers where id=r.center_id),'medico',(select full_name from public.providers where id=r.provider_id),
  'patient_name',r.patient_name,'patient_doc',r.patient_doc,'patient_phone',r.patient_phone,'ars_id',r.ars_id,'ars',(select name from public.ars where id=r.ars_id),'admission_date',r.admission_date,'discharge_date',r.discharge_date,
  'status',r.status,'notes',r.notes,'total',r.total,'avance',app.hospital_report_progress(r.id),'puede_editar',coalesce(r.status='borrador' and r.provider_id=v_p,false),
  'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'procedure_id',l.procedure_id,'servicio',pr.description,'codigo',pr.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount,'notes',l.notes) order by l.service_date,pr.internal_code) from public.hospital_report_lines l join public.procedures pr on pr.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb));
end $function$;

create or replace function public.hospital_report_list(p_status text default null, p_center uuid default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_p uuid := app.hospital_my_provider();
begin
  if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('borrador','enviado','cerrado') then
    raise exception 'Estado no válido. Usa borrador, enviado o cerrado (o déjalo vacío para todos).' using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'centro', hc.name,
             'medico', pr.full_name, 'patient_name', r.patient_name, 'admission_date', r.admission_date,
             'status', r.status, 'total', r.total, 'avance', app.hospital_report_progress(r.id)) order by r.created_at desc)
      from public.hospital_reports r
      join public.health_centers hc on hc.id = r.center_id
      join public.providers pr on pr.id = r.provider_id
     where (p_status is null or r.status = p_status)
       and (p_center is null or r.center_id = p_center)
       and (
         (v_p is not null and r.provider_id = v_p)
         or (hc.organization_id in (select app.visible_org_ids()) and coalesce(app.role_for_org(hc.organization_id),'') in ('super_admin','admin','operations'))
       )), '[]'::jsonb);
end $function$;

create or replace function app.hospital_staff_context(p_report uuid default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_reports jsonb;v_report jsonb;v_count integer;
begin
 if auth.uid() is null or not app.is_staff(array['super_admin','admin','operations','billing']) then raise exception 'Sin acceso a la supervisión de Hospitalización.' using errcode='42501';end if;
 select count(*) into v_count from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
 where r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']);
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id),'[]'::jsonb) into v_reports from (
   select r.id,r.provider_id,pr.full_name medico,r.patient_name,r.admission_date,r.status,r.total,app.hospital_report_progress(r.id) avance,r.created_at,hc.name centro,o.legal_name cliente
   from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id join public.organizations o on o.id=hc.organization_id join public.providers pr on pr.id=r.provider_id
   where r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']) order by r.created_at desc,r.id limit 100
 )x;
 if p_report is not null then
  select jsonb_build_object('id',r.id,'provider_id',r.provider_id,'centro',hc.name,'medico',pr.full_name,'patient_name',r.patient_name,'patient_phone',r.patient_phone,'ars',(select name from public.ars where id=r.ars_id),'admission_date',r.admission_date,'discharge_date',r.discharge_date,'status',r.status,'total',r.total,'avance',app.hospital_report_progress(r.id),'puede_editar',false,
    'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'servicio',p.description,'codigo',p.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount) order by l.service_date,l.id) from public.hospital_report_lines l join public.procedures p on p.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb))
  into v_report from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id join public.providers pr on pr.id=r.provider_id
  where r.id=p_report and r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']);
  if v_report is null then raise exception 'Reporte no disponible dentro de tu acceso de supervisión.' using errcode='42501';end if;
 end if;
 return jsonb_build_object('reportes',v_reports,'report_count',v_count,'report',v_report);
end $function$;

create or replace function app.hospital_support_context(p_org uuid, p_provider uuid default null, p_report uuid default null)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare s record;v_provider uuid;v_providers jsonb;v_centers jsonb;v_reports jsonb;v_report jsonb;v_count integer;
begin
 if auth.uid() is null or not app.is_staff(array['super_admin']) or coalesce(app.role_for_org(p_org),'') <> 'super_admin' then
  raise exception 'Sin permiso para consultar Hospitalización en modo soporte.' using errcode='42501';
 end if;
 select * into s from public.support_view_active();
 if s.session_id is null or s.org_id is distinct from p_org or s.target_user_id is not null or s.role_code is distinct from 'client'
    or not exists(select 1 from app.visible_org_ids() visible(id) where visible.id=p_org) then
  raise exception 'Abre el modo soporte general del consultorio antes de consultar Hospitalización.' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'full_name',p.full_name) order by p.full_name,p.id),'[]'::jsonb)
   into v_providers from public.providers p where p.organization_id=p_org and p.is_active;
 if p_provider is not null then
  if not exists(select 1 from public.providers p where p.id=p_provider and p.organization_id=p_org and p.is_active) then
   raise exception 'El médico no pertenece al consultorio seleccionado.' using errcode='42501';
  end if;
  v_provider:=p_provider;
 elsif jsonb_array_length(v_providers)=1 then v_provider:=(v_providers->0->>'id')::uuid;
 end if;
 if v_provider is null then
  if p_report is not null then raise exception 'Selecciona el médico antes de abrir el reporte.' using errcode='22023';end if;
  return jsonb_build_object('providers',v_providers,'provider_id',null,'centros','[]'::jsonb,'reportes','[]'::jsonb,'report_count',0,'report',null);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('center_id',hc.id,'nombre',hc.name,'principal',pc.is_primary) order by pc.is_primary desc,hc.name),'[]'::jsonb)
 into v_centers from public.provider_centers pc join public.health_centers hc on hc.id=pc.center_id
 where pc.provider_id=v_provider and hc.organization_id=p_org and hc.is_active;
 select count(*) into v_count from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
 where r.provider_id=v_provider and hc.organization_id=p_org;
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'centro',r.center_name,'patient_name',r.patient_name,'admission_date',r.admission_date,'status',r.status,'total',r.total,'avance',app.hospital_report_progress(r.id)) order by r.created_at desc,r.id),'[]'::jsonb)
 into v_reports from (
  select r.id,hc.name center_name,r.patient_name,r.admission_date,r.status,r.total,r.created_at
  from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
  where r.provider_id=v_provider and hc.organization_id=p_org order by r.created_at desc,r.id limit 100
 ) r;
 if p_report is not null then
  select jsonb_build_object('id',r.id,'provider_id',r.provider_id,'centro',hc.name,'patient_name',r.patient_name,
   'admission_date',r.admission_date,'discharge_date',r.discharge_date,'status',r.status,'total',r.total,'avance',app.hospital_report_progress(r.id),'puede_editar',false,
   'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'servicio',pr.description,'codigo',pr.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount) order by l.service_date,l.id)
    from public.hospital_report_lines l join public.procedures pr on pr.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb))
  into v_report from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
  where r.id=p_report and r.provider_id=v_provider and hc.organization_id=p_org;
  if v_report is null then raise exception 'Reporte no encontrado en el médico y consultorio seleccionados.' using errcode='42501';end if;
 end if;
 return jsonb_build_object('providers',v_providers,'provider_id',v_provider,'centros',v_centers,'reportes',v_reports,'report_count',v_count,'report',v_report);
end $function$;
