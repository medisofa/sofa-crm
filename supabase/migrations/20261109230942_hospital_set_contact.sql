-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230942  name: hospital_set_contact

create function app.hospital_report_set_contact(p_report uuid,p_phone text)
returns jsonb language plpgsql security definer set search_path='' as $f$
declare r public.hospital_reports;v_org uuid;v_phone text:=nullif(trim(coalesce(p_phone,'')),'');
begin
 if auth.uid() is null or exists(select 1 from public.support_view_active()) then raise exception 'No se permite editar en modo soporte.' using errcode='42501';end if;
 select * into r from public.hospital_reports where id=p_report for update;
 select organization_id into v_org from public.providers where id=r.provider_id;
 if r.id is null or app.hospital_my_provider() is distinct from r.provider_id or coalesce(app.role_for_org(v_org),'')<>'client' or r.status<>'borrador' then raise exception 'Solo el médico puede actualizar el contacto de su reporte en borrador.' using errcode='42501';end if;
 if length(coalesce(v_phone,''))>20 then raise exception 'El teléfono debe tener como máximo 20 caracteres.' using errcode='22023';end if;
 update public.hospital_reports set patient_phone=v_phone where id=p_report;
 return public.hospital_report_get(p_report);
end $f$;
revoke all on function app.hospital_report_set_contact(uuid,text) from public,anon;
grant execute on function app.hospital_report_set_contact(uuid,text) to authenticated;
create function public.hospital_report_set_contact(p_report uuid,p_phone text) returns jsonb language sql security invoker set search_path='' as $$select app.hospital_report_set_contact(p_report,p_phone);$$;
revoke all on function public.hospital_report_set_contact(uuid,text) from public,anon;
grant execute on function public.hospital_report_set_contact(uuid,text) to authenticated;


notify pgrst,'reload schema';
