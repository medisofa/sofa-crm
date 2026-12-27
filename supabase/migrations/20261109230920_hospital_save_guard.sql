-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230920  name: hospital_save_guard

CREATE OR REPLACE FUNCTION public.hospital_report_save(p_center uuid, p_patient_name text, p_patient_doc text DEFAULT NULL::text, p_ars uuid DEFAULT NULL::uuid, p_admission date DEFAULT NULL::date, p_discharge date DEFAULT NULL::date, p_notes text DEFAULT NULL::text, p_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_p uuid := app.hospital_my_provider(); v_id uuid; v_name text := nullif(btrim(coalesce(p_patient_name,'')), '');
begin
  perform app.hospital_require_reporter();
  if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode = '42501'; end if;
  if v_p is null then raise exception 'Este reporte lo llena el médico. Tu usuario no está ligado a un médico en SOFA.' using errcode = '42501'; end if;
  if not app.hospital_can_report(v_p, p_center) then
    raise exception 'Ese centro no está en tu ficha. Elige un centro donde trabajas, o pide que te agreguen al centro.' using errcode = '42501';
  end if;
  if v_name is null then raise exception 'Escribe el nombre del paciente.' using errcode = '22023'; end if;
  if p_discharge is not null and p_admission is not null and p_discharge < p_admission then
    raise exception 'La fecha de alta no puede ser anterior a la de ingreso.' using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.hospital_reports (provider_id, center_id, patient_name, patient_doc, ars_id, admission_date, discharge_date, notes)
    values (v_p, p_center, v_name, nullif(btrim(coalesce(p_patient_doc,'')),''), p_ars, p_admission, p_discharge, nullif(btrim(coalesce(p_notes,'')),''))
    returning id into v_id;
  else
    update public.hospital_reports set center_id = p_center, patient_name = v_name,
           patient_doc = nullif(btrim(coalesce(p_patient_doc,'')),''), ars_id = p_ars,
           admission_date = p_admission, discharge_date = p_discharge, notes = nullif(btrim(coalesce(p_notes,'')),'')
     where id = p_id and provider_id = v_p and status = 'borrador' returning id into v_id;
    if v_id is null then raise exception 'Reporte no encontrado, no es tuyo o ya fue enviado (no se edita).' using errcode = 'P0002'; end if;
  end if;
  return public.hospital_report_get(v_id);
end $function$
;


notify pgrst,'reload schema';
