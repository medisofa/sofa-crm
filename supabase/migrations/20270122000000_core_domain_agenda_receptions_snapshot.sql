-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 14 tablas de agenda y recepciones
--                   ya estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 19 - agenda + recepciones.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 19 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270122000000_core_domain_agenda_receptions_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 19 - agenda + recepciones)
--
-- QUE ES ESTO
-- -----------
-- 14 tablas del corazon operativo: agenda (appointments 42 cols),
-- catalogos de horarios (schedules, blocks, centers, calendar_feeds,
-- care_modes, specialties, specialty_care_modes), y recepciones
-- (receptions, reception_items, reception_scopes) + variante office
-- (office_receptions, lines, claims).
--
-- 14 TABLAS:
--   care_modes (5)                    - 3-enum base (ambul/emer/intern)
--   specialties (4)                   - PK=code text + FK template
--   specialty_care_modes (2)          - PK compuesta + CHECK lowercase
--   provider_centers (4)              - PK compuesta + PARTIAL UNIQ primary
--   provider_schedules (10)           - slot 5-240 + weekday 1-7
--   provider_blocks (10)              - XOR time + end>start
--   provider_calendar_feeds (10)      - token SHA-256 + PARTIAL UNIQ activo
--   appointments (42)                 - 9 CHECKs + 13 FKs + self-FK addendum
--   receptions (19)                   - folio org-unique + channel 4-enum
--   reception_items (5)               - PK compuesta + FK COMPUESTA tenant
--   reception_scopes (7)              - PK (user,center) + can_book
--   office_receptions (14)            - folio ROF-YYYY-NNNNNN + request_hash
--   office_reception_lines (6)        - declared 1-100000 + amount<1e12
--   office_reception_claims (4)       - PK=service_line_id = 1 claim/linea
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. appointments.status 8-enum (el 2do enum mas grande del repo)
--
--      status IN ('held','programada','confirmada','en_espera',
--                 'en_consulta','atendida','no_asistio','cancelada')
--
--    'held' = slot reservado temporalmente (ver held_until + held_by)
--    sin confirmar aun. Patron HOLD/CONFIRM (como booking de hoteles).
--
-- B. appointments virtual_link con regex HTTPS estricto
--
--      virtual_link ~ '^https://[^[:space:]<>"]+$'
--      length(virtual_link) <= 500
--      virtual => payer_type='privado' (virtual_private_check)
--
--    Telemedicina SOLO para privados (no ARS). URL debe ser https sin
--    espacios ni caracteres HTML peligrosos. Regla de negocio DO.
--
-- C. appointments XOR payer_type vs ars_id
--
--      CHECK (payer_type='privado' OR ars_id IS NOT NULL)
--
--    Si no es privado, ars_id obligatorio. Previene cita ARS sin ARS.
--
-- D. appointments 9 CHECK constraints
--
--    duration_min 5-480 (8h max), eligibility 3-enum, modality 2-enum,
--    status 8-enum, payer_type 2-enum, patient_name >=3, virtual_link
--    regex, virtual_private XOR, payer_ars XOR.
--
--    Tabla con mas CHECK CONSTRAINTS del repo.
--
-- E. appointments.original_encounter_id SELF-FK addendum
--
--      original_encounter_id uuid REFERENCES appointments(id)
--      addendum_reason text
--
--    Permite registrar correcciones a un encuentro anterior sin
--    perder el original (append-only clinico).
--
-- F. appointments 13 FKs = tabla central del repo
--
--    organization/provider/ars/service_line/private_charge/patient/
--    center/created_by/eligibility_checked_by/attended_by/held_by/
--    signed_by/original_encounter. Juntura hub de reclamaciones
--    (service_line), finanzas (private_charge), clinico (patient_id,
--    signature_sha/signed_at/clinical_json).
--
-- G. appointments HOLD con TTL
--
--      held_until timestamptz
--      held_by uuid REFERENCES auth.users(id)
--      PARTIAL INDEX held_until_ix WHERE held_until IS NOT NULL
--
--    Reserva temporal (ej. 10 min) mientras el paciente confirma.
--    PARTIAL INDEX optimiza barrido de expiraciones.
--
-- H. provider_calendar_feeds token hash SHA-256 + PARTIAL UNIQUE activo
--
--      token_hash ~ '^[0-9a-f]{64}$'  (SHA-256 hex)
--      PARTIAL UNIQ (provider_id) WHERE revoked_at IS NULL
--      access_count integer DEFAULT 0
--
--    Patron PARTIAL UNIQUE "una activa": cada provider tiene maximo
--    un feed iCal activo. Al rotar: revocar la anterior, crear nueva.
--    Solo hash en DB (defensa contra fuga en dump). access_count
--    telemetrea uso real.
--
-- I. provider_centers PARTIAL UNIQ one_primary
--
--      PARTIAL UNIQ (provider_id) WHERE is_primary
--
--    Patron "uno es principal": un provider trabaja en N centros pero
--    solo uno es su "primario". Patron reutilizado en el repo.
--
-- J. provider_blocks XOR time all-null XOR all-notnull + end>start
--
--      CHECK (
--        (start_time IS NULL AND end_time IS NULL)
--        OR
--        (start_time IS NOT NULL AND end_time IS NOT NULL
--                                AND end_time > start_time)
--      )
--
--    Bloqueo DIA ENTERO (ambos null) o RANGO HORARIO (ambos + orden).
--    Previene bloqueo mal armado (solo uno de los dos).
--
-- K. provider_schedules slot_min 5-240 + weekday 1-7
--
--      slot_min >= 5 AND slot_min <= 240
--      weekday >= 1 AND weekday <= 7  (ISO: lunes=1, domingo=7)
--
--    Slots entre 5min y 4h. Weekday ISO-8601 (no 0-6 de JS).
--
-- L. care_modes base_mode 3-enum fundacional
--
--      base_mode IN ('ambulatorio','emergencia','internamiento')
--
--    3 modos de atencion fundamentales. care_modes.code puede ser
--    especifico (ej. 'ambulatorio_general', 'emergencia_pediatrica')
--    mapeando al base_mode. legacy flag marca los deprecated.
--
-- M. specialty_care_modes CHECK lowercase trim
--
--      specialty = lower(trim(specialty)) AND length(specialty) >= 3
--
--    Garantiza normalizacion: no 'Cardiologia' ni ' cardio '. 3 chars
--    minimos evita codes vacios.
--
-- N. receptions folio PATRON TENANT con UNIQUE compuesto
--
--      UNIQUE (organization_id, folio)
--      UNIQUE (id, organization_id)   -- para FK compuesta desde items
--
--    folio NO globalmente unico, sino por org. Doble UNIQUE: el
--    (id, org) habilita FK COMPUESTA desde reception_items. Patron
--    TENANT ISOLATION a nivel referencial.
--
-- O. reception_items FK COMPUESTA tenant-safe
--
--      FOREIGN KEY (service_line_id, organization_id)
--        REFERENCES service_lines(id, organization_id)
--
--    La FK incluye org_id. Imposible linkear item a service_line de
--    otro consultorio (cross-tenant FK esta prohibido). Defensa en
--    profundidad adicional al RLS.
--
-- P. office_receptions folio con TZ Santo_Domingo
--
--      folio DEFAULT 'ROF-' || to_char(now() AT TIME ZONE
--                     'America/Santo_Domingo', 'YYYY') || '-' ||
--                     lpad(nextval('office_reception_number'::regclass),
--                          6, '0')
--
--    Pattern ROF-YYYY-NNNNNN. Año en TZ DO (no UTC) para evitar
--    corte de año a las 8pm EST. request_hash columna idempotency
--    (text NOT NULL) distingue requests duplicados.
--
-- Q. office_reception_lines rangos integer + numeric estrictos
--
--      declared_count BETWEEN 1 AND 100000
--      declared_amount BETWEEN 0 AND <1 trillion
--
--    Rangos de sanidad para integer (hasta 100k items) y numeric
--    (hasta 1 trillon pesos, nunca negativo). Patron bounds-check.
--
-- R. office_reception_claims PK=service_line_id (uno a uno)
--
--      PRIMARY KEY (service_line_id)
--
--    PK en la FK = patron "max 1 claim por service_line". Previene
--    duplicados a nivel estructural. UNIQUE implicito.
--
-- S. receptions status TRANSICIONES borrador→confirmado→anulado
--
--      status IN ('borrador','confirmado','anulado')
--
--    Workflow 3 estados + folio null hasta confirmar (folio DEFAULT
--    NULL, no genera numero hasta confirmar).
--
-- T. receptions channel 4-enum INPUT CHANNELS
--
--      channel IN ('fisico','whatsapp','correo','portal')
--
--    4 canales por los que se reciben solicitudes/papeles.
--
-- U. receptions period CHECK date_trunc mes
--
--      CHECK (period IS NULL OR
--             period = date_trunc('month', period)::date)
--
--    Si viene period, debe ser dia 1 del mes. Garantiza granularidad
--    mes (nunca mezclar 15-oct con 1-oct).
--
-- V. appointments.eligibility_status 3-enum ARS
--
--      eligibility_status IN ('no_verificada','verificada','no_elegible')
--      DEFAULT 'no_verificada'
--      eligibility_source/reference/checked_at/checked_by
--
--    Workflow verificacion elegibilidad con ARS. Default conservador
--    (nunca asumir verificada). 5 campos tracking (quien, cuando,
--    fuente, referencia externa, status).
--
-- W. appointments CLINICAL FIELDS en cita (shortcut)
--
--      clinical_json jsonb
--      signed_at + signature_sha + signed_by
--
--    appointments duplica algunos campos de clinical_notes para
--    "cita atendida con nota corta". signature_sha != content_hash
--    (otro algoritmo o campo diferente).
--
-- X. office_receptions policy clinica_propio PERMISSIVE AND
--
--      clinica_propio (ALL) + office_receptions_read (SELECT)
--
--    Cliente limitado solo ve sus propias ofc_receptions
--    (via client_provider_ok). SELECT general exige rol en 7-enum
--    (super_admin, admin, operations, billing, assistant, auditor,
--    client). Doble policy PERMISSIVE AND combinan.
--
-- Y. reception_scopes patron can_book
--
--      can_book boolean NOT NULL DEFAULT true
--      is_active boolean NOT NULL DEFAULT true
--
--    Separa dos flags: can_book (puede agendar en ese centro) y
--    is_active (scope habilitado). Un usuario puede tener scope
--    activo sin permiso de booking (solo ver).
--
-- Z. appointments 13 indices (incluido PARTIAL)
--
--    Tabla con mas indices del repo. 3 PARTIAL (held_until, patient_id,
--    original_encounter_id) + 2 compuestos (center_date, provider_date,
--    day_full) + indices FK estandar.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 19 de #360) - no ejecutable '
    'en limpio todavia. Versiona 14 tablas agenda + recepciones. '
    'Ver hallazgos A (status 8-enum HOLD/CONFIRM), B (telemed virtual_link '
    'regex HTTPS + solo privado), D (9 CHECKs appointments), H (SHA-256 '
    'token + PARTIAL UNIQUE activo), N-O (folio TENANT UNIQUE compuesto '
    '+ FK COMPUESTA tenant-safe) y P (folio TZ Santo_Domingo).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;

-- Secuencia usada por office_receptions.folio (ya existe en produccion;
-- declarada aqui para reproducibilidad en `supabase db reset`).
CREATE SEQUENCE IF NOT EXISTS public.office_reception_number;


-- ============================================================================
-- 1. public.care_modes - 3-enum fundacional (L)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.care_modes (
  code       text NOT NULL,
  label      text NOT NULL,
  base_mode  text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 0,
  legacy     boolean NOT NULL DEFAULT false,
  CONSTRAINT care_modes_pkey PRIMARY KEY (code),
  CONSTRAINT care_modes_base_mode_check CHECK ((base_mode = ANY (ARRAY['ambulatorio'::text, 'emergencia'::text, 'internamiento'::text])))
);
ALTER TABLE public.care_modes ENABLE ROW LEVEL SECURITY;

CREATE POLICY care_modes_select ON public.care_modes FOR SELECT TO authenticated USING (true);


-- ============================================================================
-- 2. public.specialties - PK=code text + FK template_code (M)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.specialties (
  code          text NOT NULL,
  name          text NOT NULL,
  template_code text,
  sort_order    integer NOT NULL DEFAULT 100,
  CONSTRAINT specialties_pkey PRIMARY KEY (code),
  CONSTRAINT specialties_template_code_fkey FOREIGN KEY (template_code) REFERENCES public.clinical_templates(code)
);
CREATE INDEX IF NOT EXISTS idx_specialties_template_code ON public.specialties USING btree (template_code);
ALTER TABLE public.specialties ENABLE ROW LEVEL SECURITY;

CREATE POLICY specialties_read ON public.specialties FOR SELECT TO authenticated USING (true);


-- ============================================================================
-- 3. public.specialty_care_modes - PK compuesta + CHECK lowercase trim (M)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.specialty_care_modes (
  specialty text NOT NULL,
  care_mode text NOT NULL,
  CONSTRAINT specialty_care_modes_pkey PRIMARY KEY (specialty, care_mode),
  CONSTRAINT specialty_care_modes_specialty_check CHECK (((specialty = lower(TRIM(BOTH FROM specialty))) AND (length(specialty) >= 3))),
  CONSTRAINT specialty_care_modes_care_mode_fkey FOREIGN KEY (care_mode) REFERENCES public.care_modes(code) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_specialty_care_modes_care_mode ON public.specialty_care_modes USING btree (care_mode);
ALTER TABLE public.specialty_care_modes ENABLE ROW LEVEL SECURITY;

CREATE POLICY specialty_care_modes_select ON public.specialty_care_modes FOR SELECT TO authenticated USING (true);


-- ============================================================================
-- 4. public.provider_centers - PK compuesta + PARTIAL UNIQ one_primary (I)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_centers (
  provider_id uuid NOT NULL,
  center_id   uuid NOT NULL,
  is_primary  boolean NOT NULL DEFAULT false,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT provider_centers_pkey PRIMARY KEY (provider_id, center_id),
  CONSTRAINT provider_centers_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT provider_centers_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS provider_centers_center_ix ON public.provider_centers USING btree (center_id);
CREATE UNIQUE INDEX IF NOT EXISTS provider_centers_one_primary_uq ON public.provider_centers USING btree (provider_id) WHERE is_primary;
ALTER TABLE public.provider_centers ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_centers_select ON public.provider_centers FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- 5. public.provider_schedules - slot 5-240 + weekday 1-7 (K)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_schedules (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  center_id       uuid NOT NULL,
  weekday         smallint NOT NULL,
  start_time      time NOT NULL,
  end_time        time NOT NULL,
  slot_min        smallint NOT NULL DEFAULT 30,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT provider_schedules_pkey PRIMARY KEY (id),
  CONSTRAINT provider_schedules_check CHECK ((end_time > start_time)),
  CONSTRAINT provider_schedules_slot_min_check CHECK (((slot_min >= 5) AND (slot_min <= 240))),
  CONSTRAINT provider_schedules_weekday_check CHECK (((weekday >= 1) AND (weekday <= 7))),
  CONSTRAINT provider_schedules_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT provider_schedules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_schedules_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_schedules_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_provider_schedules_center_id ON public.provider_schedules USING btree (center_id);
CREATE INDEX IF NOT EXISTS idx_provider_schedules_organization_id ON public.provider_schedules USING btree (organization_id);
CREATE INDEX IF NOT EXISTS provider_schedules_provider_idx ON public.provider_schedules USING btree (provider_id, weekday);
ALTER TABLE public.provider_schedules ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_schedules_select ON public.provider_schedules FOR SELECT TO PUBLIC
  USING (app.consultorio_access(provider_id, false) OR (center_id IN ( SELECT app.reception_centers() AS reception_centers)));


-- ============================================================================
-- 6. public.provider_blocks - XOR time + end>start (J)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_blocks (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  block_date      date NOT NULL,
  start_time      time,
  end_time        time,
  reason          text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT provider_blocks_pkey PRIMARY KEY (id),
  CONSTRAINT provider_blocks_check CHECK ((((start_time IS NULL) AND (end_time IS NULL)) OR ((start_time IS NOT NULL) AND (end_time IS NOT NULL) AND (end_time > start_time)))),
  CONSTRAINT provider_blocks_reason_check CHECK (((reason IS NULL) OR (length(reason) <= 120))),
  CONSTRAINT provider_blocks_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_blocks_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_blocks_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_provider_blocks_organization_id ON public.provider_blocks USING btree (organization_id);
CREATE INDEX IF NOT EXISTS provider_blocks_provider_idx ON public.provider_blocks USING btree (provider_id, block_date) WHERE is_active;
ALTER TABLE public.provider_blocks ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_blocks_select ON public.provider_blocks FOR SELECT TO PUBLIC
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- 7. public.provider_calendar_feeds - SHA-256 + PARTIAL UNIQ activo (H)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_calendar_feeds (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  token_hash      text NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  revoked_at      timestamptz,
  revoked_by      uuid,
  last_access_at  timestamptz,
  access_count    integer NOT NULL DEFAULT 0,
  CONSTRAINT provider_calendar_feeds_pkey PRIMARY KEY (id),
  CONSTRAINT provider_calendar_feeds_token_hash_key UNIQUE (token_hash),
  CONSTRAINT provider_calendar_feeds_token_hash_check CHECK ((token_hash ~ '^[0-9a-f]{64}$'::text)),
  CONSTRAINT provider_calendar_feeds_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_calendar_feeds_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_calendar_feeds_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT provider_calendar_feeds_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_provider_calendar_feeds_organization_id ON public.provider_calendar_feeds USING btree (organization_id);
CREATE UNIQUE INDEX IF NOT EXISTS provider_calendar_feeds_activo_uq ON public.provider_calendar_feeds USING btree (provider_id) WHERE (revoked_at IS NULL);
ALTER TABLE public.provider_calendar_feeds ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.provider_calendar_feeds IS '[rls: DEFINER-only] Feeds iCal del medico. Acceso via RPCs + token por URL. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 8. public.appointments - TABLA CENTRAL 42 cols, 9 CHECKs, 13 FKs
--    (A, B, C, D, E, F, G, V, W, Z)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.appointments (
  id                     uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id        uuid NOT NULL,
  provider_id            uuid NOT NULL,
  appointment_date       date NOT NULL,
  appointment_time       time,
  patient_name           text NOT NULL,
  patient_doc            text,
  member_number          text,
  phone                  text,
  payer_type             text NOT NULL DEFAULT 'ars'::text,
  ars_id                 uuid,
  authorization_number   text,
  reason                 text,
  status                 text NOT NULL DEFAULT 'programada'::text,
  service_line_id        uuid,
  private_charge_id      uuid,
  notes                  text,
  status_changed_at      timestamptz NOT NULL DEFAULT now(),
  created_at             timestamptz NOT NULL DEFAULT now(),
  created_by             uuid DEFAULT auth.uid(),
  eligibility_status     text NOT NULL DEFAULT 'no_verificada'::text,
  eligibility_source     text,
  eligibility_reference  text,
  eligibility_checked_at timestamptz,
  eligibility_checked_by uuid,
  authorization_date     date,
  patient_id             uuid,
  room                   text,
  consult_started_at     timestamptz,
  attended_by            uuid,
  center_id              uuid,
  duration_min           smallint NOT NULL DEFAULT 30,
  modality               text NOT NULL DEFAULT 'presencial'::text,
  virtual_link           text,
  held_until             timestamptz,
  held_by                uuid,
  clinical_json          jsonb,
  signed_at              timestamptz,
  signature_sha          text,
  signed_by              uuid,
  original_encounter_id  uuid,
  addendum_reason        text,
  CONSTRAINT appointments_pkey PRIMARY KEY (id),
  CONSTRAINT appointments_duration_check CHECK (((duration_min >= 5) AND (duration_min <= 480))),
  CONSTRAINT appointments_eligibility_check CHECK ((eligibility_status = ANY (ARRAY['no_verificada'::text, 'verificada'::text, 'no_elegible'::text]))),
  CONSTRAINT appointments_modality_check CHECK ((modality = ANY (ARRAY['presencial'::text, 'virtual'::text]))),
  CONSTRAINT appointments_patient_name_check CHECK ((length(TRIM(BOTH FROM patient_name)) >= 3)),
  CONSTRAINT appointments_payer_ars CHECK (((payer_type = 'privado'::text) OR (ars_id IS NOT NULL))),
  CONSTRAINT appointments_payer_type_check CHECK ((payer_type = ANY (ARRAY['ars'::text, 'privado'::text]))),
  CONSTRAINT appointments_status_check CHECK ((status = ANY (ARRAY['held'::text, 'programada'::text, 'confirmada'::text, 'en_espera'::text, 'en_consulta'::text, 'atendida'::text, 'no_asistio'::text, 'cancelada'::text]))),
  CONSTRAINT appointments_virtual_link_check CHECK (((virtual_link IS NULL) OR ((modality = 'virtual'::text) AND (length(virtual_link) <= 500) AND (virtual_link ~ '^https://[^[:space:]<>"]+$'::text)))),
  CONSTRAINT appointments_virtual_private_check CHECK (((modality <> 'virtual'::text) OR (payer_type = 'privado'::text))),
  CONSTRAINT appointments_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT appointments_attended_by_fkey FOREIGN KEY (attended_by) REFERENCES public.profiles(id),
  CONSTRAINT appointments_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE SET NULL,
  CONSTRAINT appointments_charge_fk FOREIGN KEY (private_charge_id) REFERENCES public.private_charges(id) ON DELETE SET NULL,
  CONSTRAINT appointments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT appointments_eligibility_checked_by_fkey FOREIGN KEY (eligibility_checked_by) REFERENCES public.profiles(id),
  CONSTRAINT appointments_held_by_fkey FOREIGN KEY (held_by) REFERENCES auth.users(id),
  CONSTRAINT appointments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT appointments_original_encounter_id_fkey FOREIGN KEY (original_encounter_id) REFERENCES public.appointments(id),
  CONSTRAINT appointments_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL,
  CONSTRAINT appointments_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT appointments_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL,
  CONSTRAINT appointments_signed_by_fkey FOREIGN KEY (signed_by) REFERENCES auth.users(id)
);
CREATE INDEX IF NOT EXISTS appointments_ars_idx ON public.appointments USING btree (ars_id);
CREATE INDEX IF NOT EXISTS appointments_by_idx ON public.appointments USING btree (created_by);
CREATE INDEX IF NOT EXISTS appointments_center_date_idx ON public.appointments USING btree (center_id, appointment_date);
CREATE INDEX IF NOT EXISTS appointments_charge_idx ON public.appointments USING btree (private_charge_id);
CREATE INDEX IF NOT EXISTS appointments_day_idx ON public.appointments USING btree (provider_id, appointment_date, appointment_time);
CREATE INDEX IF NOT EXISTS appointments_elig_by_idx ON public.appointments USING btree (eligibility_checked_by);
CREATE INDEX IF NOT EXISTS appointments_held_until_ix ON public.appointments USING btree (held_until) WHERE (held_until IS NOT NULL);
CREATE INDEX IF NOT EXISTS appointments_line_idx ON public.appointments USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS appointments_org_idx ON public.appointments USING btree (organization_id, appointment_date);
CREATE INDEX IF NOT EXISTS appointments_original_encounter_ix ON public.appointments USING btree (original_encounter_id) WHERE (original_encounter_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS appointments_patient_ix ON public.appointments USING btree (patient_id) WHERE (patient_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS appointments_provider_date_idx ON public.appointments USING btree (provider_id, appointment_date);
ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;

CREATE POLICY appointments_select ON public.appointments FOR SELECT TO PUBLIC
  USING (app.appointment_access(provider_id, center_id, false));


-- ============================================================================
-- 9. public.receptions - folio TENANT UNIQUE compuesto + 4-enum (N, S, T, U)
--    Nota: columnas 11-28 fueron eliminadas (dropped) en el ciclo
--    historico de la tabla; solo se replican las 19 vigentes.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.receptions (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id    uuid NOT NULL,
  folio              text,
  received_on        date NOT NULL DEFAULT CURRENT_DATE,
  received_by        uuid DEFAULT auth.uid(),
  delivered_by       text,
  channel            text NOT NULL DEFAULT 'fisico'::text,
  period             date,
  notes              text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  provider_id        uuid,
  status             text NOT NULL DEFAULT 'confirmado'::text,
  expected_count     integer,
  received_count     integer,
  received_by_label  text,
  confirmed_at       timestamptz,
  confirmed_by       uuid,
  differences        text,
  created_by         uuid DEFAULT auth.uid(),
  CONSTRAINT receptions_pkey PRIMARY KEY (id),
  CONSTRAINT receptions_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT receptions_organization_id_folio_key UNIQUE (organization_id, folio),
  CONSTRAINT receptions_channel_check CHECK ((channel = ANY (ARRAY['fisico'::text, 'whatsapp'::text, 'correo'::text, 'portal'::text]))),
  CONSTRAINT receptions_period_check CHECK (((period IS NULL) OR (period = (date_trunc('month'::text, (period)::timestamptz))::date))),
  CONSTRAINT receptions_status_chk CHECK ((status = ANY (ARRAY['borrador'::text, 'confirmado'::text, 'anulado'::text]))),
  CONSTRAINT receptions_confirmed_by_fkey FOREIGN KEY (confirmed_by) REFERENCES public.profiles(id),
  CONSTRAINT receptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT receptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT receptions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT,
  CONSTRAINT receptions_received_by_fkey FOREIGN KEY (received_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_receptions_provider_status ON public.receptions USING btree (provider_id, status);
CREATE INDEX IF NOT EXISTS receptions_confirmed_by_idx ON public.receptions USING btree (confirmed_by);
CREATE INDEX IF NOT EXISTS receptions_created_by_idx ON public.receptions USING btree (created_by);
CREATE INDEX IF NOT EXISTS receptions_org_idx ON public.receptions USING btree (organization_id, received_on DESC);
CREATE INDEX IF NOT EXISTS receptions_provider_idx ON public.receptions USING btree (provider_id);
CREATE INDEX IF NOT EXISTS receptions_received_by_fk_idx ON public.receptions USING btree (received_by);
ALTER TABLE public.receptions ENABLE ROW LEVEL SECURITY;

CREATE POLICY receptions_clinica_propio ON public.receptions AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)));

CREATE POLICY receptions_select ON public.receptions FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 10. public.reception_items - PK compuesta + FK COMPUESTA tenant-safe (O)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reception_items (
  reception_id    uuid NOT NULL,
  service_line_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  received        boolean,
  observation     text,
  CONSTRAINT reception_items_pkey PRIMARY KEY (reception_id, service_line_id),
  CONSTRAINT reception_items_reception_id_fkey FOREIGN KEY (reception_id) REFERENCES public.receptions(id) ON DELETE CASCADE,
  CONSTRAINT reception_items_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_reception_items_service_line_id_organization_id ON public.reception_items USING btree (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS reception_items_line_idx ON public.reception_items USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS reception_items_org_idx ON public.reception_items USING btree (organization_id);
ALTER TABLE public.reception_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY reception_items_clinica_propio ON public.reception_items AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));

CREATE POLICY reception_items_select ON public.reception_items FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 11. public.reception_scopes - PK (user,center) + can_book (Y)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reception_scopes (
  user_id         uuid NOT NULL,
  center_id       uuid NOT NULL,
  organization_id uuid NOT NULL,
  can_book        boolean NOT NULL DEFAULT true,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT reception_scopes_pkey PRIMARY KEY (user_id, center_id),
  CONSTRAINT reception_scopes_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT reception_scopes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT reception_scopes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT reception_scopes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_reception_scopes_center_id ON public.reception_scopes USING btree (center_id);
CREATE INDEX IF NOT EXISTS idx_reception_scopes_organization_id ON public.reception_scopes USING btree (organization_id);
ALTER TABLE public.reception_scopes ENABLE ROW LEVEL SECURITY;

CREATE POLICY reception_scopes_select ON public.reception_scopes FOR SELECT TO PUBLIC
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text]) AS can_orgs))));


-- ============================================================================
-- 12. public.office_receptions - folio TZ Santo_Domingo + request_hash (P, X)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_receptions (
  id                 uuid NOT NULL,
  organization_id    uuid NOT NULL,
  provider_id        uuid,
  folio              text NOT NULL DEFAULT ((('ROF-'::text || to_char((now() AT TIME ZONE 'America/Santo_Domingo'::text), 'YYYY'::text)) || '-'::text) || lpad((nextval('office_reception_number'::regclass))::text, 6, '0'::text)),
  received_on        date NOT NULL,
  service_period     date,
  delivered_by       text NOT NULL,
  received_by_label  text NOT NULL,
  notes              text NOT NULL DEFAULT ''::text,
  status             text NOT NULL DEFAULT 'recibida'::text,
  cancelled_reason   text,
  created_by         uuid NOT NULL,
  created_at         timestamptz NOT NULL DEFAULT now(),
  request_hash       text NOT NULL,
  CONSTRAINT office_receptions_pkey PRIMARY KEY (id),
  CONSTRAINT office_receptions_folio_key UNIQUE (folio),
  CONSTRAINT office_receptions_delivered_by_check CHECK (((length(TRIM(BOTH FROM delivered_by)) >= 1) AND (length(TRIM(BOTH FROM delivered_by)) <= 160))),
  CONSTRAINT office_receptions_notes_check CHECK ((length(notes) <= 2000)),
  CONSTRAINT office_receptions_received_by_label_check CHECK (((length(TRIM(BOTH FROM received_by_label)) >= 1) AND (length(TRIM(BOTH FROM received_by_label)) <= 160))),
  CONSTRAINT office_receptions_status_check CHECK ((status = ANY (ARRAY['recibida'::text, 'anulada'::text]))),
  CONSTRAINT office_receptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id),
  CONSTRAINT office_receptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id),
  CONSTRAINT office_receptions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id)
);
CREATE INDEX IF NOT EXISTS office_receptions_creator ON public.office_receptions USING btree (created_by);
CREATE INDEX IF NOT EXISTS office_receptions_org_date ON public.office_receptions USING btree (organization_id, received_on DESC, id);
CREATE INDEX IF NOT EXISTS office_receptions_provider ON public.office_receptions USING btree (provider_id);
ALTER TABLE public.office_receptions ENABLE ROW LEVEL SECURITY;

CREATE POLICY office_receptions_clinica_propio ON public.office_receptions AS PERMISSIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

CREATE POLICY office_receptions_read ON public.office_receptions FOR SELECT TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text, 'assistant'::text, 'auditor'::text, 'client'::text]));


-- ============================================================================
-- 13. public.office_reception_lines - rangos integer + numeric estrictos (Q)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_reception_lines (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  reception_id    uuid NOT NULL,
  ars_id          uuid NOT NULL,
  service_label   text NOT NULL,
  declared_count  integer NOT NULL,
  declared_amount numeric(14,2) NOT NULL,
  CONSTRAINT office_reception_lines_pkey PRIMARY KEY (id),
  CONSTRAINT office_reception_lines_declared_amount_check CHECK (((declared_amount >= (0)::numeric) AND (declared_amount < ('1000000000000'::bigint)::numeric))),
  CONSTRAINT office_reception_lines_declared_count_check CHECK (((declared_count >= 1) AND (declared_count <= 100000))),
  CONSTRAINT office_reception_lines_service_label_check CHECK (((length(TRIM(BOTH FROM service_label)) >= 2) AND (length(TRIM(BOTH FROM service_label)) <= 160))),
  CONSTRAINT office_reception_lines_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT office_reception_lines_reception_id_fkey FOREIGN KEY (reception_id) REFERENCES public.office_receptions(id)
);
CREATE INDEX IF NOT EXISTS office_reception_lines_ars ON public.office_reception_lines USING btree (ars_id);
CREATE INDEX IF NOT EXISTS office_reception_lines_header ON public.office_reception_lines USING btree (reception_id);
ALTER TABLE public.office_reception_lines ENABLE ROW LEVEL SECURITY;

CREATE POLICY office_reception_lines_read ON public.office_reception_lines FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1 FROM public.office_reception_lines)));


-- ============================================================================
-- 14. public.office_reception_claims - PK=service_line_id 1 claim/linea (R)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_reception_claims (
  service_line_id   uuid NOT NULL,
  reception_line_id uuid NOT NULL,
  linked_by         uuid NOT NULL,
  linked_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT office_reception_claims_pkey PRIMARY KEY (service_line_id),
  CONSTRAINT office_reception_claims_linked_by_fkey FOREIGN KEY (linked_by) REFERENCES auth.users(id),
  CONSTRAINT office_reception_claims_reception_line_id_fkey FOREIGN KEY (reception_line_id) REFERENCES public.office_reception_lines(id),
  CONSTRAINT office_reception_claims_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id)
);
CREATE INDEX IF NOT EXISTS office_reception_claims_actor ON public.office_reception_claims USING btree (linked_by);
CREATE INDEX IF NOT EXISTS office_reception_claims_item ON public.office_reception_claims USING btree (reception_line_id);
ALTER TABLE public.office_reception_claims ENABLE ROW LEVEL SECURITY;

CREATE POLICY office_reception_claims_read ON public.office_reception_claims FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1 FROM public.office_reception_lines l WHERE (l.id = office_reception_claims.reception_line_id))));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 19 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 304 objetos versionados
-- (290 anteriores + 14 tablas).
--
-- Siguiente: PR 20 - dominios restantes (pagos ext., glosas ext.,
-- portal pacientes, catalogos auxiliares, perf, compliance, intel,
-- onboarding/go-live, e-CF, data quality, SOFA interno, insumos).
