-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230938  name: hospital_getter

-- Conserva el contrato del getter y añade los dos campos administrativos.
create or replace function public.hospital_report_get(p_report uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $f$
declare v_p uuid:=app.hospital_my_provider();r public.hospital_reports;v_sup boolean;
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode='42501';end if;
 select * into r from public.hospital_reports where id=p_report;
 if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002';end if;
 v_sup:=exists(select 1 from public.health_centers hc where hc.id=r.center_id and hc.organization_id in(select app.visible_org_ids()) and coalesce(app.role_for_org(hc.organization_id),'') in('super_admin','admin','operations'));
 if not(coalesce(r.provider_id=v_p,false) or v_sup) then raise exception 'Este reporte no es tuyo.' using errcode='42501';end if;
 return jsonb_build_object('id',r.id,'provider_id',r.provider_id,'center_id',r.center_id,'centro',(select name from public.health_centers where id=r.center_id),'medico',(select full_name from public.providers where id=r.provider_id),
 'patient_name',r.patient_name,'patient_doc',r.patient_doc,'patient_phone',r.patient_phone,'ars_id',r.ars_id,'ars',(select name from public.ars where id=r.ars_id),'admission_date',r.admission_date,'discharge_date',r.discharge_date,
 'status',r.status,'notes',r.notes,'total',r.total,'puede_editar',coalesce(r.status='borrador' and r.provider_id=v_p,false),
 'lineas',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'service_date',l.service_date,'procedure_id',l.procedure_id,'servicio',pr.description,'codigo',pr.internal_code,'quantity',l.quantity,'unit_amount',l.unit_amount,'amount',l.amount,'notes',l.notes) order by l.service_date,pr.internal_code) from public.hospital_report_lines l join public.procedures pr on pr.id=l.procedure_id where l.report_id=r.id),'[]'::jsonb));
end $f$;


notify pgrst,'reload schema';
