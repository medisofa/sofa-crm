-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230946  name: hospital_save_contact

create function app.hospital_report_save_contact(p_center uuid,p_patient_name text,p_phone text default null,p_patient_doc text default null,p_ars uuid default null,p_admission date default null,p_discharge date default null,p_notes text default null,p_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $f$
declare j jsonb;v_provider uuid:=app.hospital_my_provider();v_org uuid;
begin
 select organization_id into v_org from public.providers where id=v_provider;
 if v_provider is null or coalesce(app.role_for_org(v_org),'')<>'client' or exists(select 1 from public.support_view_active()) then raise exception 'Solo el médico puede guardar su reporte fuera del modo soporte.' using errcode='42501';end if;
 if length(trim(coalesce(p_phone,'')))>20 then raise exception 'El teléfono debe tener como máximo 20 caracteres.' using errcode='22023';end if;
 j:=public.hospital_report_save(p_center,p_patient_name,p_patient_doc,p_ars,p_admission,p_discharge,p_notes,p_id);
 return app.hospital_report_set_contact((j->>'id')::uuid,p_phone);
end $f$;
revoke all on function app.hospital_report_save_contact(uuid,text,text,text,uuid,date,date,text,uuid) from public,anon;
grant execute on function app.hospital_report_save_contact(uuid,text,text,text,uuid,date,date,text,uuid) to authenticated;
create function public.hospital_report_save_contact(p_center uuid,p_patient_name text,p_phone text default null,p_patient_doc text default null,p_ars uuid default null,p_admission date default null,p_discharge date default null,p_notes text default null,p_id uuid default null)
returns jsonb language sql security invoker set search_path='' as $$select app.hospital_report_save_contact(p_center,p_patient_name,p_phone,p_patient_doc,p_ars,p_admission,p_discharge,p_notes,p_id);$$;
revoke all on function public.hospital_report_save_contact(uuid,text,text,text,uuid,date,date,text,uuid) from public,anon;
grant execute on function public.hospital_report_save_contact(uuid,text,text,text,uuid,date,date,text,uuid) to authenticated;


notify pgrst,'reload schema';
