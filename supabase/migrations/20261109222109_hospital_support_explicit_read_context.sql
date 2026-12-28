-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109222109  name: hospital_support_explicit_read_context

-- Hospitalización en soporte: lectura explícita del consultorio objetivo.
-- No concede acceso directo a las tablas ni cambia la identidad del médico.
create function app.hospital_support_context(p_org uuid,p_provider uuid default null,p_report uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $f$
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
 select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'centro',r.center_name,'patient_name',r.patient_name,'admission_date',r.admission_date,'status',r.status,'total',r.total) order by r.created_at desc,r.id),'[]'::jsonb)
 into v_reports from (
  select r.id,hc.name center_name,r.patient_name,r.admission_date,r.status,r.total,r.created_at
  from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
  where r.provider_id=v_provider and hc.organization_id=p_org order by r.created_at desc,r.id limit 100
 ) r;
 if p_report is not null then
  select jsonb_build_object('id',r.id,'provider_id',r.provider_id,'centro',hc.name,'patient_name',r.patient_name,
   'admission_date',r.admission_date,'discharge_date',r.discharge_date,'status',r.status,'total',r.total,'puede_editar',false,
   'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'servicio',pr.description,'codigo',pr.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount) order by l.service_date,l.id)
    from public.hospital_report_lines l join public.procedures pr on pr.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb))
  into v_report from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
  where r.id=p_report and r.provider_id=v_provider and hc.organization_id=p_org;
  if v_report is null then raise exception 'Reporte no encontrado en el médico y consultorio seleccionados.' using errcode='42501';end if;
 end if;
 return jsonb_build_object('providers',v_providers,'provider_id',v_provider,'centros',v_centers,'reportes',v_reports,'report_count',v_count,'report',v_report);
end $f$;
revoke all on function app.hospital_support_context(uuid,uuid,uuid) from public,anon;
grant execute on function app.hospital_support_context(uuid,uuid,uuid) to authenticated;
create function public.hospital_support_context(p_org uuid,p_provider uuid default null,p_report uuid default null)
returns jsonb language sql stable security invoker set search_path='' as $$ select app.hospital_support_context(p_org,p_provider,p_report); $$;
revoke all on function public.hospital_support_context(uuid,uuid,uuid) from public,anon;
grant execute on function public.hospital_support_context(uuid,uuid,uuid) to authenticated;
notify pgrst,'reload schema';
