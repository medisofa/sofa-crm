-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109231001  name: hospital_staff_reader

create function app.hospital_staff_context(p_report uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare v_reports jsonb;v_report jsonb;v_count integer;
begin
 if auth.uid() is null or not app.is_staff(array['super_admin','admin','operations','billing']) then raise exception 'Sin acceso a la supervisión de Hospitalización.' using errcode='42501';end if;
 select count(*) into v_count from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id
 where r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']);
 select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id),'[]'::jsonb) into v_reports from (
 select r.id,r.provider_id,pr.full_name medico,r.patient_name,r.admission_date,r.status,r.total,r.created_at,hc.name centro,o.legal_name cliente
 from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id join public.organizations o on o.id=hc.organization_id join public.providers pr on pr.id=r.provider_id
 where r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']) order by r.created_at desc,r.id limit 100
 )x;
 if p_report is not null then
  select jsonb_build_object('id',r.id,'provider_id',r.provider_id,'centro',hc.name,'medico',pr.full_name,'patient_name',r.patient_name,'patient_phone',r.patient_phone,'ars',(select name from public.ars where id=r.ars_id),'admission_date',r.admission_date,'discharge_date',r.discharge_date,'status',r.status,'total',r.total,'puede_editar',false,
   'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'servicio',p.description,'codigo',p.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount) order by l.service_date,l.id) from public.hospital_report_lines l join public.procedures p on p.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb))
  into v_report from public.hospital_reports r join public.health_centers hc on hc.id=r.center_id join public.providers pr on pr.id=r.provider_id
  where r.id=p_report and r.status in('enviado','cerrado') and hc.organization_id in(select app.visible_org_ids()) and app.can(hc.organization_id,array['super_admin','admin','operations','billing']);
  if v_report is null then raise exception 'Reporte no disponible dentro de tu acceso de supervisión.' using errcode='42501';end if;
 end if;
 return jsonb_build_object('reportes',v_reports,'report_count',v_count,'report',v_report);
end $f$;
revoke all on function app.hospital_staff_context(uuid) from public,anon;
grant execute on function app.hospital_staff_context(uuid) to authenticated;
create function public.hospital_staff_context(p_report uuid default null) returns jsonb language sql stable security invoker set search_path='' as $$select app.hospital_staff_context(p_report);$$;
revoke all on function public.hospital_staff_context(uuid) from public,anon;
grant execute on function public.hospital_staff_context(uuid) to authenticated;
notify pgrst,'reload schema';


notify pgrst,'reload schema';
