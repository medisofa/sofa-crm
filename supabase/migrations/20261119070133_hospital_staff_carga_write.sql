-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119070133  name: hospital_staff_carga_write

-- 241 (parte 2) · Carga de hospitalización por el personal de SoFa — escritura (manual + Excel).
-- Ya aplicado en producción (2026-11-19).

create or replace function app.hospital_staff_line_insert(p_report uuid, p_provider uuid, p_procedure uuid, p_service_date date, p_quantity numeric, p_unit_amount numeric)
returns void language plpgsql security definer set search_path to '' as $f$
declare v_price numeric;
begin
  if p_procedure is null or p_service_date is null then raise exception 'Indica el servicio y la fecha del servicio.' using errcode='22023'; end if;
  if coalesce(p_quantity,0) <= 0 then raise exception 'La cantidad debe ser mayor que cero.' using errcode='22023'; end if;
  v_price := coalesce(p_unit_amount, app.private_tariff_for(p_provider, p_procedure, p_service_date));
  if v_price is null then raise exception 'Ese servicio no tiene precio en el tarifario del médico para esa fecha. Pon el precio o agrégalo al tarifario.' using errcode='22023'; end if;
  if v_price < 0 then raise exception 'El precio no puede ser negativo.' using errcode='22023'; end if;
  insert into public.hospital_report_lines(report_id, service_date, procedure_id, quantity, unit_amount)
  values(p_report, p_service_date, p_procedure, p_quantity, v_price);
end $f$;

create or replace function app.hospital_staff_report_save(p_provider uuid, p_center uuid, p_patient_name text, p_patient_doc text default null, p_ars uuid default null, p_admission date default null, p_discharge date default null, p_phone text default null, p_id uuid default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_org uuid; v_id uuid; r public.hospital_reports;
begin
  if auth.uid() is null then raise exception 'Inicia sesión.' using errcode='42501'; end if;
  if coalesce(btrim(p_patient_name),'')='' then raise exception 'Indica el nombre del paciente.' using errcode='22023'; end if;
  if length(coalesce(p_phone,'')) > 20 then raise exception 'El teléfono debe tener como máximo 20 caracteres.' using errcode='22023'; end if;
  select organization_id into v_org from public.health_centers where id=p_center and is_active;
  if v_org is null then raise exception 'Centro no válido o inactivo.' using errcode='22023'; end if;
  if not app.hospital_staff_can_load(v_org) then raise exception 'No tienes permiso para cargar reportes de este consultorio.' using errcode='42501'; end if;
  if not exists(select 1 from public.providers where id=p_provider and organization_id=v_org and is_active) then
    raise exception 'El médico no pertenece a la organización del centro o está inactivo.' using errcode='22023'; end if;
  if not exists(select 1 from public.provider_centers where provider_id=p_provider and center_id=p_center) then
    raise exception 'Ese centro no está en la ficha del médico. Agrégalo antes de cargar.' using errcode='22023'; end if;
  if p_ars is not null and not exists(select 1 from public.ars where id=p_ars) then raise exception 'ARS no válida.' using errcode='22023'; end if;
  if p_id is null then
    insert into public.hospital_reports(provider_id,center_id,patient_name,patient_doc,ars_id,admission_date,discharge_date,patient_phone,status,created_by)
    values(p_provider,p_center,btrim(p_patient_name),nullif(btrim(coalesce(p_patient_doc,'')),''),p_ars,p_admission,p_discharge,nullif(btrim(coalesce(p_phone,'')),''),'borrador',auth.uid())
    returning id into v_id;
  else
    select * into r from public.hospital_reports where id=p_id for update;
    if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002'; end if;
    if r.status <> 'borrador' then raise exception 'Solo se editan reportes en borrador.' using errcode='42501'; end if;
    if not app.hospital_staff_can_load((select organization_id from public.health_centers where id=r.center_id)) then
      raise exception 'No tienes permiso para editar este reporte.' using errcode='42501'; end if;
    update public.hospital_reports set provider_id=p_provider,center_id=p_center,patient_name=btrim(p_patient_name),
      patient_doc=nullif(btrim(coalesce(p_patient_doc,'')),''),ars_id=p_ars,admission_date=p_admission,discharge_date=p_discharge,
      patient_phone=nullif(btrim(coalesce(p_phone,'')),'') where id=p_id;
    v_id := p_id;
  end if;
  return app.hospital_staff_payload(v_id);
end $f$;

create or replace function app.hospital_staff_line_add(p_report uuid, p_procedure uuid, p_service_date date, p_quantity numeric default 1, p_unit_amount numeric default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare r public.hospital_reports; v_org uuid;
begin
  if auth.uid() is null then raise exception 'Inicia sesión.' using errcode='42501'; end if;
  select * into r from public.hospital_reports where id=p_report for update;
  if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002'; end if;
  select organization_id into v_org from public.health_centers where id=r.center_id;
  if not app.hospital_staff_can_load(v_org) then raise exception 'Sin permiso sobre este reporte.' using errcode='42501'; end if;
  if r.status <> 'borrador' then raise exception 'El reporte ya fue enviado: no se le agregan servicios.' using errcode='42501'; end if;
  perform app.hospital_staff_line_insert(p_report, r.provider_id, p_procedure, p_service_date, p_quantity, p_unit_amount);
  return app.hospital_staff_payload(p_report);
end $f$;

create or replace function app.hospital_staff_line_remove(p_line uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_report uuid; r public.hospital_reports; v_org uuid;
begin
  if auth.uid() is null then raise exception 'Inicia sesión.' using errcode='42501'; end if;
  select report_id into v_report from public.hospital_report_lines where id=p_line;
  if v_report is null then raise exception 'Línea no encontrada.' using errcode='P0002'; end if;
  select * into r from public.hospital_reports where id=v_report for update;
  select organization_id into v_org from public.health_centers where id=r.center_id;
  if not app.hospital_staff_can_load(v_org) then raise exception 'Sin permiso sobre este reporte.' using errcode='42501'; end if;
  if r.status <> 'borrador' then raise exception 'El reporte ya fue enviado: no se editan sus servicios.' using errcode='42501'; end if;
  delete from public.hospital_report_lines where id=p_line;
  return app.hospital_staff_payload(v_report);
end $f$;

create or replace function app.hospital_staff_report_submit(p_report uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare r public.hospital_reports; v_org uuid;
begin
  if auth.uid() is null then raise exception 'Inicia sesión.' using errcode='42501'; end if;
  select * into r from public.hospital_reports where id=p_report for update;
  if r.id is null then raise exception 'Reporte no encontrado.' using errcode='P0002'; end if;
  select organization_id into v_org from public.health_centers where id=r.center_id;
  if not app.hospital_staff_can_load(v_org) then raise exception 'Sin permiso sobre este reporte.' using errcode='42501'; end if;
  if r.status <> 'borrador' then raise exception 'Este reporte ya fue enviado.' using errcode='42501'; end if;
  if r.admission_date is null then raise exception 'Indica la fecha de ingreso antes de enviar el reporte.' using errcode='22023'; end if;
  if not exists(select 1 from public.hospital_report_lines where report_id=p_report) then
    raise exception 'Agrega al menos un servicio antes de enviar el reporte.' using errcode='22023'; end if;
  update public.hospital_reports set status='enviado' where id=p_report;
  return app.hospital_staff_payload(p_report);
end $f$;

create or replace function app.hospital_staff_import(p_provider uuid, p_center uuid, p_patient_name text, p_patient_doc text default null, p_ars uuid default null, p_admission date default null, p_discharge date default null, p_phone text default null, p_lines jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v jsonb; v_id uuid; e jsonb; i int := 0; v_proc uuid; v_code text;
begin
  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines)=0 then
    raise exception 'El archivo no trae líneas de servicio.' using errcode='22023'; end if;
  v := app.hospital_staff_report_save(p_provider,p_center,p_patient_name,p_patient_doc,p_ars,p_admission,p_discharge,p_phone,null);
  v_id := (v->>'id')::uuid;
  for e in select value from jsonb_array_elements(p_lines) loop
    i := i + 1;
    v_proc := nullif(e->>'procedure_id','')::uuid;
    if v_proc is null then
      v_code := nullif(btrim(e->>'codigo'),'');
      if v_code is null then raise exception 'Fila %: falta el código o el servicio.', i using errcode='22023'; end if;
      select id into v_proc from public.procedures where internal_code=v_code limit 1;
      if v_proc is null then raise exception 'Fila %: el código "%" no existe en el catálogo.', i, v_code using errcode='22023'; end if;
    end if;
    begin
      perform app.hospital_staff_line_insert(v_id, p_provider, v_proc, (e->>'service_date')::date,
        coalesce(nullif(e->>'quantity','')::numeric, 1), nullif(e->>'unit_amount','')::numeric);
    exception when others then raise exception 'Fila %: %', i, sqlerrm using errcode='22023';
    end;
  end loop;
  return app.hospital_staff_payload(v_id);
end $f$;

-- Envoltorios públicos (PostgREST expone el esquema public).
create or replace function public.hospital_staff_targets() returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_targets() $$;
create or replace function public.hospital_staff_drafts() returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_drafts() $$;
create or replace function public.hospital_staff_report_save(p_provider uuid,p_center uuid,p_patient_name text,p_patient_doc text default null,p_ars uuid default null,p_admission date default null,p_discharge date default null,p_phone text default null,p_id uuid default null)
  returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_report_save(p_provider,p_center,p_patient_name,p_patient_doc,p_ars,p_admission,p_discharge,p_phone,p_id) $$;
create or replace function public.hospital_staff_line_add(p_report uuid,p_procedure uuid,p_service_date date,p_quantity numeric default 1,p_unit_amount numeric default null)
  returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_line_add(p_report,p_procedure,p_service_date,p_quantity,p_unit_amount) $$;
create or replace function public.hospital_staff_line_remove(p_line uuid) returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_line_remove(p_line) $$;
create or replace function public.hospital_staff_report_submit(p_report uuid) returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_report_submit(p_report) $$;
create or replace function public.hospital_staff_import(p_provider uuid,p_center uuid,p_patient_name text,p_patient_doc text default null,p_ars uuid default null,p_admission date default null,p_discharge date default null,p_phone text default null,p_lines jsonb default '[]'::jsonb)
  returns jsonb language sql set search_path to '' as $$ select app.hospital_staff_import(p_provider,p_center,p_patient_name,p_patient_doc,p_ars,p_admission,p_discharge,p_phone,p_lines) $$;

grant execute on function app.hospital_staff_line_insert(uuid,uuid,uuid,date,numeric,numeric) to authenticated, service_role;
grant execute on function app.hospital_staff_report_save(uuid,uuid,text,text,uuid,date,date,text,uuid) to authenticated, service_role;
grant execute on function app.hospital_staff_line_add(uuid,uuid,date,numeric,numeric) to authenticated, service_role;
grant execute on function app.hospital_staff_line_remove(uuid) to authenticated, service_role;
grant execute on function app.hospital_staff_report_submit(uuid) to authenticated, service_role;
grant execute on function app.hospital_staff_import(uuid,uuid,text,text,uuid,date,date,text,jsonb) to authenticated, service_role;
revoke all on function public.hospital_staff_targets() from public, anon;
revoke all on function public.hospital_staff_drafts() from public, anon;
revoke all on function public.hospital_staff_report_save(uuid,uuid,text,text,uuid,date,date,text,uuid) from public, anon;
revoke all on function public.hospital_staff_line_add(uuid,uuid,date,numeric,numeric) from public, anon;
revoke all on function public.hospital_staff_line_remove(uuid) from public, anon;
revoke all on function public.hospital_staff_report_submit(uuid) from public, anon;
revoke all on function public.hospital_staff_import(uuid,uuid,text,text,uuid,date,date,text,jsonb) from public, anon;
grant execute on function public.hospital_staff_targets() to authenticated;
grant execute on function public.hospital_staff_drafts() to authenticated;
grant execute on function public.hospital_staff_report_save(uuid,uuid,text,text,uuid,date,date,text,uuid) to authenticated;
grant execute on function public.hospital_staff_line_add(uuid,uuid,date,numeric,numeric) to authenticated;
grant execute on function public.hospital_staff_line_remove(uuid) to authenticated;
grant execute on function public.hospital_staff_report_submit(uuid) to authenticated;
grant execute on function public.hospital_staff_import(uuid,uuid,text,text,uuid,date,date,text,jsonb) to authenticated;
