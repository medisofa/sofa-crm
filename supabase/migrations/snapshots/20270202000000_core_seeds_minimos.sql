-- aplicada-primero: no aplica (idempotente ON CONFLICT DO NOTHING).
--                   Seeds minimos para que supabase db reset ejecute sin
--                   violar FKs. Parte de Pfinal-B de ETAPA 02 (#360).
--
-- ============================================================================
-- SEEDS MINIMOS - CATALOGOS PUBLICOS FK-ROOT
-- ============================================================================
-- Contiene solo datos publicos del sistema (roles, modulos, servicios SOFA,
-- razones de glosa estandar, checks DQ basicos, CIE-10 nutricion, feriados
-- RD 2026-2027). No incluye PII, no incluye datos de clientes, no incluye
-- credenciales. Datos extraidos desde produccion (proyecto bpwjhgpzhzhiocoxrvzq).
--
-- Todas las tablas usan ON CONFLICT DO NOTHING porque en produccion ya
-- existen todas las filas: el INSERT es idempotente y solo tiene efecto
-- en reset limpio.
-- ============================================================================


-- ============================================================================
-- 1. roles (11 filas) - FK target de role_capabilities, role_menu,
--    role_modules, user_requests, user_training_progress
-- ============================================================================
INSERT INTO public.roles (code, name, is_staff, sort_order, description) VALUES
  ('super_admin',  'Super Admin SOFA',               true,  1,  'Gobierno completo del sistema, seguridad, usuarios, parámetros y datos críticos.'),
  ('admin',        'Administrador SOFA',             true,  2,  'Administración general de SOFA y supervisión operativa; sin sustituir controles exclusivos del Super Admin.'),
  ('operations',   'Operaciones SOFA',               true,  3,  'Recepción, retiro físico, validación, pre-radicación, calidad y puesta en marcha.'),
  ('billing',      'Facturación y Radicación',       true,  4,  'Facturación y radicación de reclamaciones validadas; no registra pagos ARS ni administra glosas.'),
  ('glosas',       'Cobros, Conciliación y Glosas',  true,  5,  'Pagos ARS, conciliación, distribución, glosas, reconsideraciones y recuperación.'),
  ('assistant',    'Comercial / Onboarding',         true,  6,  'CRM, propuestas, onboarding y seguimiento comercial; sin operación financiera ARS.'),
  ('auditor',      'Auditor de Expedientes',         true,  7,  'Auditoría de expedientes, evidencia, trazabilidad y controles; preferentemente solo lectura.'),
  ('asistente',    'Asistente de consulta',          false, 0,  NULL),
  ('client',       'Médico / Cliente',               false, 90, 'Médico o dueño de la práctica: consulta y gestiona su operación dentro del alcance contratado.'),
  ('prospect',     'Prospecto',                      false, 90, 'Futuro cliente: incorporación comercial; no es miembro operativo de una organización cliente.'),
  ('capturer',     'Secretaria / Capturista',        false, 91, 'Secretaria o capturista: agenda, pacientes y captura de reclamaciones de médicos asignados.')
ON CONFLICT (code) DO NOTHING;


-- ============================================================================
-- 2. app_modules (8 filas) - FK target de role_modules + module_usage
-- ============================================================================
INSERT INTO public.app_modules (code, label, sort_order) VALUES
  ('dashboard',       'Dashboard',       1),
  ('trabajo_hoy',     'Trabajo de hoy',  2),
  ('nueva_cita',      'Nueva cita',      3),
  ('captura_rapida',  'Captura rápida',  4),
  ('reclamaciones',   'Reclamaciones',   5),
  ('retiros_fisicos', 'Retiros físicos', 6),
  ('radicacion',      'Radicación',      7),
  ('agenda',          'Agenda',          8)
ON CONFLICT (code) DO NOTHING;


-- ============================================================================
-- 3. sofa_services (10 filas) - FK target de sofa_service_cases
-- ============================================================================
INSERT INTO public.sofa_services (code, name, sort_order) VALUES
  ('facturacion',            'Facturación médica',                1),
  ('glosas',                 'Gestión de glosas',                 2),
  ('codificacion',           'Codificación ARS',                  3),
  ('contable',               'Gestión contable',                  4),
  ('administrativa',         'Gestión administrativa',            5),
  ('habilitacion',           'Habilitación',                      6),
  ('redes',                  'Redes sociales',                    7),
  ('asistente_virtual',      'Asistente virtual',                 8),
  ('renegociacion',          'Renegociación de tarifarios',       35),
  ('auditoria_expedientes',  'Auditoría preventiva de expedientes', 36)
ON CONFLICT (code) DO NOTHING;


-- ============================================================================
-- 4. glosa_reasons (15 filas) - FK target de dq_capture_error_reasons
-- ============================================================================
INSERT INTO public.glosa_reasons (code, name, category, is_active) VALUES
  ('afiliado_no_vigente',    'Afiliado no vigente',                            'cobertura',      true),
  ('codificacion',           'Error en codificación',                          'administrativa', true),
  ('datos_ilegibles',        'Datos del afiliado ilegibles o incompletos',     'documental',     true),
  ('documentacion',          'Documentación incompleta',                       'documental',     true),
  ('duplicidad',             'Duplicidad',                                     'administrativa', true),
  ('fuera_plazo',            'Radicada fuera de plazo',                        'administrativa', true),
  ('no_cubierto',            'Servicio no cubierto',                           'cobertura',      true),
  ('otro',                   'Otro',                                           'administrativa', true),
  ('pago_menor',             'Pago menor al facturado',                        'tarifaria',      true),
  ('pertinencia',            'Pertinencia médica',                             'medica',         true),
  ('rechazada_ars',          'Rechazada en la relación de pago',               'administrativa', true),
  ('sin_autorizacion',       'Falta de autorización',                          'administrativa', true),
  ('sin_codigo_prestador',   'Sin código de prestador',                        'administrativa', true),
  ('sin_sello_firma',        'Sin sello o firma del prestador',                'documental',     true),
  ('tarifa_superior',        'Tarifa superior a la contratada',                'tarifaria',      true)
ON CONFLICT (code) DO NOTHING;


-- ============================================================================
-- 5. dq_basic_checks (3 filas) - reglas DQ transversales
-- ============================================================================
INSERT INTO public.dq_basic_checks (code, label, mode, status) VALUES
  ('cedula_digito', 'Dígito verificador de la cédula del paciente', 'advertir', 'activa'),
  ('nss_formato',   'Formato del NSS o número de afiliado',          'advertir', 'activa'),
  ('dx_formato',    'Formato del diagnóstico (código CIE-10)',       'advertir', 'activa')
ON CONFLICT (code) DO NOTHING;


-- ============================================================================
-- 6. holidays (16 filas, 2026-2027) - calendario laboral RD
-- ============================================================================
INSERT INTO public.holidays (day, name, note) VALUES
  ('2026-01-01', 'Año Nuevo',               NULL),
  ('2026-01-21', 'Día de la Altagracia',    NULL),
  ('2026-02-27', 'Día de la Independencia', NULL),
  ('2026-04-03', 'Viernes Santo',           NULL),
  ('2026-06-04', 'Corpus Christi',          NULL),
  ('2026-08-16', 'Día de la Restauración',  NULL),
  ('2026-09-24', 'Día de las Mercedes',     NULL),
  ('2026-12-25', 'Navidad',                 NULL),
  ('2027-01-01', 'Año Nuevo',               NULL),
  ('2027-01-21', 'Día de la Altagracia',    NULL),
  ('2027-02-27', 'Día de la Independencia', NULL),
  ('2027-03-26', 'Viernes Santo',           NULL),
  ('2027-05-27', 'Corpus Christi',          NULL),
  ('2027-08-16', 'Día de la Restauración',  NULL),
  ('2027-09-24', 'Día de las Mercedes',     NULL),
  ('2027-12-25', 'Navidad',                 NULL)
ON CONFLICT (day) DO NOTHING;


-- ============================================================================
-- 7. cie10_catalog (11 filas de nutricion/metabolico) - FK target
--    de cie10_suggestion_rules
-- ============================================================================
INSERT INTO public.cie10_catalog (code, title_es, title_en, chapter) VALUES
  ('E11.9', 'Diabetes mellitus tipo 2 sin complicaciones',           'Type 2 diabetes mellitus without complications', 'IV'),
  ('E43',   'Desnutrición proteico-calórica severa no especificada', 'Unspecified severe protein-energy malnutrition', 'IV'),
  ('E46',   'Desnutrición proteico-calórica no especificada',        'Unspecified protein-energy malnutrition',        'IV'),
  ('E66.9', 'Obesidad, no especificada',                             'Obesity, unspecified',                           'IV'),
  ('E78.5', 'Hiperlipidemia, no especificada',                       'Hyperlipidaemia, unspecified',                   'IV'),
  ('F50.9', 'Trastorno de la conducta alimentaria, no especificado', 'Eating disorder, unspecified',                   'V'),
  ('I10',   'Hipertensión esencial (primaria)',                      'Essential (primary) hypertension',               'IX'),
  ('R13',   'Disfagia',                                              'Dysphagia',                                      'XVIII'),
  ('R63.3', 'Dificultades para la alimentación',                     'Feeding difficulties',                           'XVIII'),
  ('Z13.2', 'Examen especial de pesquisa para trastornos nutricionales', 'Special screening examination for nutritional disorders', 'XXI'),
  ('Z71.3', 'Consejo y vigilancia dietética',                        'Dietary counselling and surveillance',           'XXI')
ON CONFLICT (code) DO NOTHING;


-- Totales: 74 filas de catalogos basicos (11 roles + 8 modulos +
-- 10 sofa_services + 15 glosa_reasons + 3 dq_checks + 16 holidays + 11 cie10).
