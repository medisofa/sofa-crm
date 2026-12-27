-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230950  name: hospital_submit

create or replace function public.hospital_report_submit(p_report uuid) returns jsonb language plpgsql security definer set search_path='' as $f$
declare v_p uuid:=app.hospital_my_provider();v_org uuid;r public.hospital_reports;
begin
 select organization_id into v_org from public.providers where id=v_p;
 if auth.uid() is null or v_p is null or coalesce(app.role_for_org(v_org),'')<>'client' or exists(select 1 from public.support_view_active()) then raise exception 'Solo el médico puede enviar su reporte fuera del modo soporte.' using errcode='42501';end if;
 select * into r from public.hospital_reports where id=p_report for update;
 if r.id is null or r.provider_id is distinct from v_p then raise exception 'Reporte no encontrado o no es tuyo.' using errcode='P0002';end if;
 if r.admission_date is null then raise exception 'Indica la fecha de ingreso antes de enviar el reporte.' using errcode='22023';end if;
 if r.status<>'borrador' then raise exception 'Este reporte ya fue enviado.' using errcode='42501';end if;
 if not exists(select 1 from public.hospital_report_lines where report_id=p_report) then raise exception 'Agrega al menos un servicio antes de enviar el reporte.' using errcode='22023';end if;
 update public.hospital_reports set status='enviado' where id=p_report;
 return public.hospital_report_get(p_report);
end $f$;


notify pgrst,'reload schema';
