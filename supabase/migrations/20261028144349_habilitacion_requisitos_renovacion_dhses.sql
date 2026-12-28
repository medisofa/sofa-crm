-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028144349  name: habilitacion_requisitos_renovacion_dhses

insert into public.habilitation_requirements
  (code, area, requirement, evidence_hint, applies_to, applies_to_kind, is_critical, sort_order, is_active, confirmed_with_mispas, source, source_version)
values
  ('HAB-REN-01', 'Renovación · Documentos generales', 'Duplicado de los planos arquitectónicos aprobados por el Ministerio de Salud', null,
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 1, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-02', 'Renovación · Documentos generales', 'Certificación de No Objeción a la construcción de un establecimiento de salud', 'Copia',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 2, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-03', 'Renovación · Documentos generales', 'Certificado de Registro Nacional de Contribuyente (RNC) actualizado del establecimiento', 'Copia',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 3, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-04', 'Renovación · Documentos generales', 'Certificado de Registro de Nombre Comercial (ONAPI) actualizado', 'Copia. El titular del ONAPI debe coincidir con el RNC o figurar en el Registro Mercantil',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 4, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-05', 'Renovación · Documentos generales', 'Certificado de Registro Mercantil actualizado', 'Copia',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 5, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-06', 'Renovación · Documentos generales', 'Reporte de Equipos Médicos del establecimiento actualizado', 'Según modelo DHSES-RE-005 (descargable en dhses.msp.gob.do)',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 6, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-07', 'Renovación · Documentos generales', 'Documentos del personal de salud (RR.HH.) actualizados', 'Por cada profesional, en el orden del Reporte de RR.HH.: cédula, título de grado (No. de registro y folio legibles), exequátur, título de especialidad si aplica, certificación del colegio correspondiente o carta de colegiatura activa (Médicos, Odontólogos, Psicólogos, Bioanalistas). Títulos emitidos por hospitales desde 2004 no son válidos: debe ser el de la universidad. Títulos del extranjero desde 2004 deben estar legalizados e incluir certificación del MESCYT',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 7, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-08', 'Renovación · Documentos generales', 'Reporte de Recursos Humanos de Salud y Administrativos actualizado', 'Según modelo DHSES-RE-004. Debe cubrir los servicios que ofrece el establecimiento: un servicio especializado sin su especialista queda sin cobertura en la Cartera de Servicios aprobada',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 8, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-09', 'Renovación · Documentos generales', 'Formulario de datos del establecimiento, director médico y propietario', 'Según modelo; lo completan exclusivamente el propietario y el director médico',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 9, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-10', 'Renovación · Documentos generales', 'Original de la última licencia vencida o Certificación de Estatus emitida por la Dirección', null,
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 10, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-11', 'Renovación · Documentos generales', 'Carta de solicitud según el tipo de renovación', 'Según modelo',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 11, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-12', 'Renovación · Documentos generales', 'Constancia de Recepción de Solicitud y Constancia de Pago', 'Emitidas por la Ventanilla Única de Servicios del MSP',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 12, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022'),
  ('HAB-REN-13', 'Renovación · Documentos generales', 'Cartera de listado de servicios ofertados', 'En papel timbrado, fechado, sellado y firmado por el propietario/presidente o director técnico/médico, con nombre del establecimiento, ubicación, teléfono y correo electrónico',
    array['Centro diagnóstico','Centro médico','Clínica','Consultorio','Laboratorio','Otro'], array['renovacion'], true, 13, true, true, 'MSP-DHSES', 'DHSES-REQ-003 V16 05-10-2022');

create or replace function public.create_habilitation_case(p_name text, p_type text, p_org uuid DEFAULT NULL::uuid, p_lead uuid DEFAULT NULL::uuid, p_kind text DEFAULT 'apertura'::text, p_fee numeric DEFAULT 0, p_target date DEFAULT NULL::date, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_op uuid; v_id uuid := gen_random_uuid(); v_kind text := coalesce(p_kind, 'apertura');
begin
  select id into v_op from app.my_operator_ids() as t(id) limit 1;
  if v_op is null then raise exception 'Solo el personal de SOFA abre casos de habilitación' using errcode = '42501'; end if;
  if length(trim(coalesce(p_name, ''))) < 3 then raise exception 'Indique el nombre del establecimiento' using errcode = '22023'; end if;
  insert into public.habilitation_cases (id, operator_id, organization_id, lead_id, establishment_name, establishment_type, case_kind, fee_amount, target_date, notes)
  values (v_id, v_op, p_org, p_lead, trim(p_name), p_type, v_kind, coalesce(p_fee, 0), p_target, nullif(trim(coalesce(p_notes, '')), ''));
  insert into public.habilitation_items (case_id, area, requirement_id, requirement, is_critical, sort_order, status)
  select v_id, r.area, r.id, r.requirement, r.is_critical, r.sort_order, 'pendiente'
    from public.habilitation_requirements r
   where r.is_active and p_type = any (r.applies_to) and v_kind = any (r.applies_to_kind);
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  values (v_op, p_org, 'habilitation', v_id, 'sistema', format('Caso de habilitación abierto: %s (%s, %s)', trim(p_name), p_type, v_kind));
  return v_id;
end $function$;
