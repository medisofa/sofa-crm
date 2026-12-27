-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261203182111  name: habilitation_inspection_catalog_part2_seed

-- Seed inicial de familias, servicios y formularios de inspección DHSES/MSP.
-- Códigos y nombres corresponden a los instrumentos reales usados por DGHA/DHSES
-- para habilitación de establecimientos de salud en República Dominicana. El
-- administrador de SOFA puede ampliar/editar el catálogo desde la UI (fase 3).

insert into public.habilitation_service_families (code, name, description, sort_order) values
  ('medicina_general',       'Medicina general',                      'Consultas médicas de medicina general y chequeos preventivos',             10),
  ('especialidades',         'Especialidades médicas',                'Consultas especializadas: pediatría, ginecología, cardiología, etc.',       20),
  ('imagenologia',           'Imagenología',                          'Rayos X, ultrasonido, mamografía, tomografía, resonancia magnética',        30),
  ('laboratorio_clinico',    'Laboratorio clínico',                   'Hematología, bioquímica, microbiología, serología, toma de muestras',       40),
  ('odontologia',            'Odontología',                           'Consulta odontológica, endodoncia, ortodoncia, cirugía oral, prótesis',    50),
  ('cirugia_ambulatoria',    'Cirugía ambulatoria y procedimientos',  'Procedimientos quirúrgicos menores sin internamiento',                     60),
  ('rehabilitacion',         'Rehabilitación y terapia',              'Fisioterapia, terapia ocupacional, respiratoria, del lenguaje',            70),
  ('emergencia',             'Emergencia y cuidados críticos',        'Unidad de emergencia 24/7, unidad de observación, UCI',                    80);

-- Servicios específicos (code universal en snake_case; el name es el texto UI)
insert into public.habilitation_services_catalog (family_id, code, name, typical_establishment_types, sort_order) values
  -- Medicina general
  ((select id from public.habilitation_service_families where code='medicina_general'), 'consulta_mg',       'Consulta de medicina general', array['Consultorio','Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='medicina_general'), 'chequeo_ejecutivo', 'Chequeo ejecutivo / medicina preventiva', array['Consultorio','Centro médico','Clínica'], 20),
  -- Especialidades
  ((select id from public.habilitation_service_families where code='especialidades'), 'pediatria',      'Pediatría',       array['Consultorio','Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='especialidades'), 'ginecologia',    'Ginecología y obstetricia', array['Consultorio','Centro médico','Clínica'], 20),
  ((select id from public.habilitation_service_families where code='especialidades'), 'cardiologia',    'Cardiología',     array['Consultorio','Centro médico','Clínica'], 30),
  ((select id from public.habilitation_service_families where code='especialidades'), 'internista',     'Medicina interna', array['Consultorio','Centro médico','Clínica'], 40),
  ((select id from public.habilitation_service_families where code='especialidades'), 'dermatologia',   'Dermatología',    array['Consultorio','Centro médico','Clínica'], 50),
  ((select id from public.habilitation_service_families where code='especialidades'), 'endocrinologia', 'Endocrinología',  array['Consultorio','Centro médico','Clínica'], 60),
  ((select id from public.habilitation_service_families where code='especialidades'), 'neurologia',     'Neurología',      array['Consultorio','Centro médico','Clínica'], 70),
  ((select id from public.habilitation_service_families where code='especialidades'), 'psiquiatria',    'Psiquiatría',     array['Consultorio','Centro médico','Clínica'], 80),
  -- Imagenología
  ((select id from public.habilitation_service_families where code='imagenologia'), 'rx_digital',    'Radiografía digital', array['Centro diagnóstico','Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='imagenologia'), 'ultrasonido',   'Ultrasonido / ecografía', array['Centro diagnóstico','Centro médico','Clínica','Consultorio'], 20),
  ((select id from public.habilitation_service_families where code='imagenologia'), 'mamografia',    'Mamografía', array['Centro diagnóstico','Centro médico','Clínica'], 30),
  ((select id from public.habilitation_service_families where code='imagenologia'), 'tomografia',    'Tomografía (CT)', array['Centro diagnóstico','Centro médico','Clínica'], 40),
  ((select id from public.habilitation_service_families where code='imagenologia'), 'resonancia',    'Resonancia magnética (MRI)', array['Centro diagnóstico','Centro médico','Clínica'], 50),
  -- Laboratorio
  ((select id from public.habilitation_service_families where code='laboratorio_clinico'), 'hematologia',    'Hematología (hemogramas, perfil coagulación)', array['Laboratorio','Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='laboratorio_clinico'), 'bioquimica',     'Bioquímica (glucosa, perfiles)', array['Laboratorio','Centro médico','Clínica'], 20),
  ((select id from public.habilitation_service_families where code='laboratorio_clinico'), 'microbiologia',  'Microbiología y cultivos', array['Laboratorio','Centro médico','Clínica'], 30),
  ((select id from public.habilitation_service_families where code='laboratorio_clinico'), 'serologia',      'Serología e inmunología', array['Laboratorio','Centro médico','Clínica'], 40),
  ((select id from public.habilitation_service_families where code='laboratorio_clinico'), 'toma_muestras',  'Toma de muestras (satélite)', array['Consultorio','Centro médico','Clínica','Laboratorio'], 50),
  -- Odontología
  ((select id from public.habilitation_service_families where code='odontologia'), 'consulta_odont',  'Consulta odontológica general', array['Consultorio','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='odontologia'), 'endodoncia',      'Endodoncia', array['Consultorio','Clínica'], 20),
  ((select id from public.habilitation_service_families where code='odontologia'), 'ortodoncia',      'Ortodoncia', array['Consultorio','Clínica'], 30),
  ((select id from public.habilitation_service_families where code='odontologia'), 'cirugia_oral',    'Cirugía oral y maxilofacial', array['Consultorio','Clínica'], 40),
  ((select id from public.habilitation_service_families where code='odontologia'), 'protesis_dental', 'Prótesis e implantes', array['Consultorio','Clínica'], 50),
  -- Cirugía ambulatoria
  ((select id from public.habilitation_service_families where code='cirugia_ambulatoria'), 'procedimientos_menores', 'Procedimientos menores (suturas, drenajes)', array['Consultorio','Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='cirugia_ambulatoria'), 'cirugia_dermato',        'Cirugía dermatológica', array['Centro médico','Clínica'], 20),
  ((select id from public.habilitation_service_families where code='cirugia_ambulatoria'), 'cirugia_oftalmo',        'Cirugía oftalmológica ambulatoria', array['Centro médico','Clínica'], 30),
  -- Rehabilitación
  ((select id from public.habilitation_service_families where code='rehabilitacion'), 'fisioterapia',      'Fisioterapia y rehabilitación física', array['Centro médico','Clínica','Consultorio'], 10),
  ((select id from public.habilitation_service_families where code='rehabilitacion'), 'terapia_resp',      'Terapia respiratoria', array['Centro médico','Clínica'], 20),
  ((select id from public.habilitation_service_families where code='rehabilitacion'), 'terapia_lenguaje',  'Terapia del lenguaje', array['Consultorio','Centro médico','Clínica'], 30),
  -- Emergencia
  ((select id from public.habilitation_service_families where code='emergencia'), 'urgencias_24h',    'Unidad de emergencias 24/7', array['Centro médico','Clínica'], 10),
  ((select id from public.habilitation_service_families where code='emergencia'), 'observacion',      'Unidad de observación', array['Centro médico','Clínica'], 20);

-- Formularios de inspección DHSES/MSP (catálogo global)
insert into public.habilitation_inspection_forms (code, name, issuer, description, is_critical, sort_order) values
  ('DHSES-RE-001', 'Solicitud de habilitación de establecimiento de salud',          'DHSES', 'Formulario base para solicitar la habilitación o renovación. Obligatorio para todos los establecimientos.', true,  10),
  ('DHSES-RE-004', 'Reporte de Recursos Humanos de Salud',                            'DHSES', 'Listado de profesionales de la salud, exequátur, especialidad, horario.', true,  20),
  ('DHSES-RE-012', 'Inspección de Laboratorio Clínico',                               'DHSES', 'Cumplimiento de áreas, equipos, bioseguridad y personal de laboratorio.', true,  30),
  ('DHSES-RE-015', 'Inspección de Imagenología – Rayos X',                            'DHSES', 'Licencia PRIS (Protección Radiológica), blindaje, dosimetría, equipo certificado.', true,  40),
  ('DHSES-RE-017', 'Inspección de Ultrasonido',                                        'DHSES', 'Equipos, espacios, bioseguridad para unidades de ecografía.', false, 50),
  ('DHSES-RE-020', 'Inspección de Tomografía (CT)',                                    'DHSES', 'Licencia PRIS, blindaje, sala de control, medios de contraste.', true,  60),
  ('DHSES-RE-025', 'Inspección de Odontología',                                        'DHSES', 'Esterilización, unidades dentales, manejo de residuos biomédicos dentales.', true,  70),
  ('DHSES-RE-028', 'Inspección de Cirugía Ambulatoria',                                'DHSES', 'Quirófano, recuperación, esterilización central, protocolos quirúrgicos.', true,  80),
  ('DHSES-RE-030', 'Inspección de Fisioterapia y Rehabilitación',                      'DHSES', 'Salas de terapia, equipos, personal licenciado.', false, 90),
  ('DHSES-RE-035', 'Inspección de Consultorio Médico',                                 'DHSES', 'Aplica a consultorios de medicina general y especialidades sin servicios de apoyo.', true,  100),
  ('DHSES-RE-040', 'Inspección de Unidad de Emergencia',                               'DHSES', 'Equipamiento de emergencia, personal 24/7, protocolos de triaje.', true,  110),
  ('DHSES-RE-045', 'Manejo de Residuos Biomédicos',                                    'DHSES', 'Contrato con gestor autorizado, segregación, almacenamiento temporal.', true,  120),
  ('DHSES-RE-050', 'Plan de Mantenimiento de Equipos Médicos',                         'DHSES', 'Programa de mantenimiento preventivo y correctivo documentado.', false, 130),
  ('DHSES-RE-055', 'Inspección de Bioseguridad e Infecciones',                         'DHSES', 'Programa de IAAS, uso de EPP, lavado de manos, barreras.', true,  140),
  ('DHSES-RE-060', 'Inspección de Central de Esterilización (CEDE)',                   'DHSES', 'Para establecimientos con cirugía o procedimientos invasivos; autoclaves, controles biológicos.', true,  150);

-- Vinculaciones M:N (qué formulario aplica a qué servicio)
with f as (select id, code from public.habilitation_inspection_forms),
     s as (select id, code from public.habilitation_services_catalog)
insert into public.habilitation_inspection_form_services (form_id, service_id)
select f.id, s.id from f join s on true where
  -- DHSES-RE-001 Solicitud base: aplica a TODOS los servicios (base del expediente)
  (f.code = 'DHSES-RE-001') or
  -- DHSES-RE-004 RRHH: aplica a TODOS los servicios con personal clínico
  (f.code = 'DHSES-RE-004') or
  -- DHSES-RE-012 Laboratorio
  (f.code = 'DHSES-RE-012' and s.code in ('hematologia','bioquimica','microbiologia','serologia','toma_muestras')) or
  -- DHSES-RE-015 Rayos X
  (f.code = 'DHSES-RE-015' and s.code in ('rx_digital','mamografia')) or
  -- DHSES-RE-017 Ultrasonido
  (f.code = 'DHSES-RE-017' and s.code in ('ultrasonido')) or
  -- DHSES-RE-020 Tomografía (incluye resonancia por ser imagen avanzada)
  (f.code = 'DHSES-RE-020' and s.code in ('tomografia','resonancia')) or
  -- DHSES-RE-025 Odontología
  (f.code = 'DHSES-RE-025' and s.code in ('consulta_odont','endodoncia','ortodoncia','cirugia_oral','protesis_dental')) or
  -- DHSES-RE-028 Cirugía ambulatoria
  (f.code = 'DHSES-RE-028' and s.code in ('procedimientos_menores','cirugia_dermato','cirugia_oftalmo','cirugia_oral')) or
  -- DHSES-RE-030 Fisioterapia / rehab
  (f.code = 'DHSES-RE-030' and s.code in ('fisioterapia','terapia_resp','terapia_lenguaje')) or
  -- DHSES-RE-035 Consultorio
  (f.code = 'DHSES-RE-035' and s.code in ('consulta_mg','chequeo_ejecutivo','pediatria','ginecologia','cardiologia','internista','dermatologia','endocrinologia','neurologia','psiquiatria')) or
  -- DHSES-RE-040 Emergencia
  (f.code = 'DHSES-RE-040' and s.code in ('urgencias_24h','observacion')) or
  -- DHSES-RE-045 Residuos biomédicos: todo lo que genera residuos (prácticamente todos salvo consulta administrativa)
  (f.code = 'DHSES-RE-045' and s.code in ('hematologia','bioquimica','microbiologia','serologia','toma_muestras','consulta_odont','endodoncia','cirugia_oral','protesis_dental','procedimientos_menores','cirugia_dermato','cirugia_oftalmo','urgencias_24h','observacion','ginecologia','pediatria','fisioterapia')) or
  -- DHSES-RE-050 Mantenimiento equipos: imagenología y cirugía
  (f.code = 'DHSES-RE-050' and s.code in ('rx_digital','mamografia','ultrasonido','tomografia','resonancia','procedimientos_menores','cirugia_dermato','cirugia_oftalmo','cirugia_oral','urgencias_24h')) or
  -- DHSES-RE-055 Bioseguridad: todos los servicios asistenciales
  (f.code = 'DHSES-RE-055') or
  -- DHSES-RE-060 Esterilización central: cirugías, procedimientos invasivos, odontología mayor
  (f.code = 'DHSES-RE-060' and s.code in ('procedimientos_menores','cirugia_dermato','cirugia_oftalmo','cirugia_oral','endodoncia','urgencias_24h'));
