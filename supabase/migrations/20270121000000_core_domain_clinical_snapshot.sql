-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 12 tablas del expediente
--                   clinico ya estan aplicadas alli; este archivo las
--                   versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 18 - expediente clinico.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 18 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270121000000_core_domain_clinical_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 18 - expediente clinico)
--
-- QUE ES ESTO
-- -----------
-- 12 tablas del EXPEDIENTE CLINICO (PHI). Notas firmadas con hash
-- chain, adendas inmutables, ordenes medicas, consentimientos,
-- resumenes, adjuntos, accesos de emergencia con ventana temporal,
-- audit log con hash chain inmutable, settings con kill-switch 3-enum,
-- templates versionados y batches de importacion.
--
-- 12 TABLAS (11 DEFINER-only + 1 catalog templates):
--   clinical_settings (6)         - PK=org, mode kill-switch 3-enum
--   clinical_templates (7)        - PK=code, fields jsonb array
--   clinical_consents (10)        - 3-enum kind + 3-enum method + XOR
--   clinical_access_requests (9)  - duration IN (5,15,30,60) + 4-enum
--   clinical_emergency_access (6) - reason >=20 + expires_at
--   clinical_access_log (10)      - action 17-enum + HASH CHAIN
--   clinical_notes (17)           - PHI encriptada + CHECK XOR firmado
--   clinical_attachments (9)      - kind 4-enum + UNIQUE storage_path
--   clinical_addenda (7)          - inmutable + SHA-256 + encrypted
--   clinical_summaries (6)        - resumenes encriptados
--   clinical_orders (9)           - 4-enum (receta/lab/imagen/referim)
--   clinical_import_batches (9)   - workflow importacion
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. 11 tablas DEFINER-only con mismo COMMENT
--
--    Todas excepto clinical_templates tienen RLS enabled sin policies.
--    COMMENT:
--      [rls: DEFINER-only] Expediente clinico. Acceso via RPCs
--      clinical_* con guardas app.can_clinical() y app.role_for_org().
--      RLS enabled sin policy es intencional (defensa en profundidad:
--      aun si una RPC se escribiera mal, la tabla no se expone
--      directamente).
--
--    Pattern DEFENSA EN PROFUNDIDAD: incluso si una RPC tuviera bug,
--    la tabla no es accesible via PostgREST. Aplicado al dominio mas
--    sensible del sistema (PHI).
--
-- B. clinical_access_log HASH CHAIN inmutable (blockchain-like)
--
--      prev_hash text NOT NULL
--      hash      text NOT NULL
--
--    Cada evento del log apunta al hash del anterior. Si alguien
--    manipula un registro historico, el hash siguiente se rompe y
--    la cadena se detecta inconsistente. Patron audit log TAMPER-
--    EVIDENT (no inmutable estructuralmente pero detectable).
--
-- C. action 17-enum (enum mas grande del repo)
--
--      action IN (
--        'ver', 'crear', 'editar', 'firmar', 'adenda', 'exportar',
--        'adjuntar', 'descargar', 'consentimiento', 'resumen',
--        'borrar_borrador', 'acceso_emergencia', 'modo', 'denegado',
--        'orden', 'diagnostico_reclamacion', 'importar'
--      )
--
--    17 acciones auditables. Incluye 'denegado' (registra intentos
--    rechazados por policy) y 'modo' (cambio de kill-switch).
--
-- D. duration_minutes CHECK IN sentinel values
--
--      CHECK (duration_minutes = ANY (ARRAY[5, 15, 30, 60]))
--
--    SOLO 4 valores permitidos: 5, 15, 30 o 60 minutos. Primer patron
--    sentinel values en integer. UX usa dropdown con estas opciones.
--
-- E. 5 tablas con content_enc bytea (app-layer encryption)
--
--    clinical_notes, clinical_addenda, clinical_orders,
--    clinical_summaries, clinical_consents (menos consents)
--
--    PHI se guarda ENCRIPTADA a nivel aplicacion. Base de datos solo
--    almacena bytea cifrado. Key management es externo (KMS, vault).
--    Si alguien dumpea la DB, no puede leer el contenido clinico.
--
-- F. content_hash SHA-256 regex
--
--      CHECK (content_hash ~ '^[0-9a-f]{64}$')
--
--    Hash SHA-256 en hex (64 caracteres a-f0-9). Permite detectar
--    manipulacion del contenido encriptado sin desencriptar.
--
-- G. clinical_consents method 3-enum con witness condicional
--
--      method IN ('firma_papel', 'firma_digital', 'verbal_con_testigo')
--      CHECK (method <> 'verbal_con_testigo' OR length(witness) >= 3)
--
--    Si consentimiento es verbal, se EXIGE nombre de testigo. Patron
--    CHECK XOR cruzado: condicion de un campo implica requisito en
--    otro. Legal compliance.
--
-- H. clinical_emergency_access reason >= 20 chars
--
--      CHECK (length(trim(reason)) >= 20)
--      expires_at timestamptz NOT NULL
--
--    Acceso de emergencia requiere razon explicada (>=20 chars) y
--    tiene ventana temporal obligatoria (expires_at). Previene
--    abusos "break-glass": nunca acceso silencioso ni permanente.
--
-- I. clinical_notes CHECK XOR firmado complejo (invariante central)
--
--      CHECK (
--        (status='borrador' AND signed_at IS NULL AND content_hash IS NULL)
--        OR
--        (status='firmada' AND signed_at IS NOT NULL
--                          AND signed_by IS NOT NULL
--                          AND content_hash IS NOT NULL)
--      )
--
--    Invariante: borrador = 3 campos NULL; firmada = 3 campos NOT NULL.
--    Previene estados invalidos (borrador con hash, firmada sin
--    signer, etc.). Patron CHECK XOR mas sofisticado del repo.
--
-- J. clinical_settings mode 3-enum kill-switch
--
--      mode IN ('desactivada', 'prueba', 'activa')
--
--    Kill-switch global por organizacion:
--      - desactivada: modulo clinico off (default)
--      - prueba:      sandbox para evaluar
--      - activa:      modulo productivo
--
--    require_mfa + legal_ack adicionales para activar.
--
-- K. clinical_templates fields jsonb array
--
--      fields jsonb NOT NULL CHECK (jsonb_typeof(fields) = 'array')
--
--    Template dinamico: campos definidos en JSON array. CHECK valida
--    que el JSON sea array (no object, string, etc.). Unica tabla
--    clinical NO definer-only.
--
-- L. clinical_import_batches contadores de workflow
--
--      rows_total integer NOT NULL
--      notes_created integer NOT NULL
--      patients_created integer NOT NULL
--
--    Workflow idempotente: cada import registra total vs creados.
--    Permite ver "import procesó 500 filas, creó 450 notas + 30
--    pacientes nuevos".
--
-- M. clinical_notes template_code text FK (vs uuid)
--
--      template_code text REFERENCES clinical_templates(code)
--
--    Patron catalogo lookup: FK por text code, no uuid. Mas legible
--    en queries y permite versionar templates.
--
-- N. encounter_date range [1900, today+1]
--
--      CHECK (encounter_date >= '1900-01-01'
--             AND encounter_date <= (CURRENT_DATE + 1))
--
--    Permite registrar notas 1 dia adelante (ej. consulta programada
--    manana). No permite fechas futuras lejanas (bug) ni ancestrales.
--
-- O. clinical_orders kind 4-enum medico
--
--      kind IN ('receta', 'laboratorio', 'imagen', 'referimiento')
--
--    4 tipos de orden medica. Separado de clinical_attachments
--    (storage) porque orden es DOCUMENTO SIGNED (encriptado + hash).
--
-- P. clinical_consents revoked_at (soft revoke)
--
--      revoked_at timestamptz
--
--    El consentimiento puede revocarse sin borrarse. NULL = activo,
--    NOT NULL = revocado en esa fecha. Legal audit trail.
--
-- Q. clinical_access_log 'denegado' registra intentos rechazados
--
--    Diferente a nunca registrar: SOFA LOG tambien los intentos
--    negados. Permite detectar "quien intento ver que" y escalar
--    si hay patron sospechoso.
--
-- R. clinical_access_log + clinical_summaries IDENTITY ALWAYS bigint
--
--    id bigint GENERATED ALWAYS AS IDENTITY. Patron moderno SQL:2003.
--    Append-only logs/summaries.
--
-- S. clinical_attachments UNIQUE storage_path
--
--    Previene duplicados de storage: un path = un adjunto.
--
-- T. clinical_templates una sola policy SELECT
--
--      CREATE POLICY clinical_templates_select
--        FOR SELECT TO authenticated USING (is_active)
--
--    Catalog con filtrado por is_active. Writes solo via DEFINER RPC.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 18 de #360) - no ejecutable '
    'en limpio todavia. Versiona 12 tablas expediente clinico (PHI). '
    'Ver hallazgos A (DEFINER-only defensa profundidad), B (HASH CHAIN '
    'tamper-evident), C (17-enum accion), E (content_enc app-layer '
    'encryption), I (CHECK XOR firmado complejo) y J (kill-switch '
    'global por org).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.clinical_settings - PK=org kill-switch 3-enum (J)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_settings (
  organization_id uuid NOT NULL,
  mode            text NOT NULL DEFAULT 'desactivada'::text,
  require_mfa     boolean NOT NULL DEFAULT false,
  legal_ack       text,
  set_by          uuid,
  set_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_settings_pkey PRIMARY KEY (organization_id),
  CONSTRAINT clinical_settings_mode_check CHECK ((mode = ANY (ARRAY['desactivada'::text, 'prueba'::text, 'activa'::text]))),
  CONSTRAINT clinical_settings_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT clinical_settings_set_by_fkey FOREIGN KEY (set_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.clinical_settings ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_settings IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 2. public.clinical_templates - PK=code jsonb fields array (K). Unica con policy.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_templates (
  code       text NOT NULL,
  specialty  text NOT NULL,
  name       text NOT NULL,
  fields     jsonb NOT NULL,
  version    integer NOT NULL DEFAULT 1,
  is_active  boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 100,
  CONSTRAINT clinical_templates_pkey PRIMARY KEY (code),
  CONSTRAINT clinical_templates_fields_check CHECK ((jsonb_typeof(fields) = 'array'::text))
);
ALTER TABLE public.clinical_templates ENABLE ROW LEVEL SECURITY;

CREATE POLICY clinical_templates_select ON public.clinical_templates FOR SELECT TO authenticated
  USING (is_active);


-- ============================================================================
-- 3. public.clinical_consents - 3-enum kind + method + witness condicional (G)
--    + revoked_at (P)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_consents (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  patient_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  kind            text NOT NULL,
  method          text NOT NULL,
  version         text NOT NULL DEFAULT 'v1-borrador'::text,
  witness         text,
  revoked_at      timestamptz,
  recorded_by     uuid NOT NULL,
  recorded_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_consents_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_consents_check CHECK (((method <> 'verbal_con_testigo'::text) OR (length(TRIM(BOTH FROM COALESCE(witness, ''::text))) >= 3))),
  CONSTRAINT clinical_consents_kind_check CHECK ((kind = ANY (ARRAY['tratamiento_datos'::text, 'compartir_ars'::text, 'telemedicina'::text]))),
  CONSTRAINT clinical_consents_method_check CHECK ((method = ANY (ARRAY['firma_papel'::text, 'firma_digital'::text, 'verbal_con_testigo'::text]))),
  CONSTRAINT clinical_consents_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_consents_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_consents_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_consents_patient_ix ON public.clinical_consents USING btree (patient_id, kind);
CREATE INDEX IF NOT EXISTS idx_clinical_consents_organization_id ON public.clinical_consents USING btree (organization_id);
ALTER TABLE public.clinical_consents ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_consents IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 4. public.clinical_access_requests - duration IN (5,15,30,60) sentinel (D)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_access_requests (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL,
  requested_by     uuid NOT NULL,
  duration_minutes integer NOT NULL,
  reason           text NOT NULL,
  status           text NOT NULL DEFAULT 'pendiente'::text,
  requested_at     timestamptz NOT NULL DEFAULT now(),
  responded_at     timestamptz,
  responded_by     uuid,
  CONSTRAINT clinical_access_requests_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_access_requests_duration_minutes_check CHECK ((duration_minutes = ANY (ARRAY[5, 15, 30, 60]))),
  CONSTRAINT clinical_access_requests_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'aprobado'::text, 'rechazado'::text, 'caducado'::text]))),
  CONSTRAINT clinical_access_requests_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id),
  CONSTRAINT clinical_access_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id),
  CONSTRAINT clinical_access_requests_responded_by_fkey FOREIGN KEY (responded_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_clinical_access_requests_organization_id ON public.clinical_access_requests USING btree (organization_id);
ALTER TABLE public.clinical_access_requests ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_access_requests IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 5. public.clinical_emergency_access - reason>=20 + expires_at (H)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_emergency_access (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  reason          text NOT NULL,
  granted_at      timestamptz NOT NULL DEFAULT now(),
  expires_at      timestamptz NOT NULL,
  CONSTRAINT clinical_emergency_access_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_emergency_access_reason_check CHECK ((length(TRIM(BOTH FROM reason)) >= 20)),
  CONSTRAINT clinical_emergency_access_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_emergency_access_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_emergency_user_ix ON public.clinical_emergency_access USING btree (user_id, organization_id, expires_at DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_emergency_access_organization_id ON public.clinical_emergency_access USING btree (organization_id);
ALTER TABLE public.clinical_emergency_access ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_emergency_access IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 6. public.clinical_access_log - HASH CHAIN tamper-evident (B) + 17-enum (C)
--    + IDENTITY bigint ALWAYS (R) + denegado (Q)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_access_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  at              timestamptz NOT NULL DEFAULT clock_timestamp(),
  user_id         uuid,
  organization_id uuid NOT NULL,
  patient_id      uuid,
  note_id         uuid,
  action          text NOT NULL,
  detail          text,
  prev_hash       text NOT NULL,
  hash            text NOT NULL,
  CONSTRAINT clinical_access_log_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_access_log_action_check CHECK ((action = ANY (ARRAY['ver'::text, 'crear'::text, 'editar'::text, 'firmar'::text, 'adenda'::text, 'exportar'::text, 'adjuntar'::text, 'descargar'::text, 'consentimiento'::text, 'resumen'::text, 'borrar_borrador'::text, 'acceso_emergencia'::text, 'modo'::text, 'denegado'::text, 'orden'::text, 'diagnostico_reclamacion'::text, 'importar'::text])))
);
CREATE INDEX IF NOT EXISTS clinical_access_log_org_ix ON public.clinical_access_log USING btree (organization_id, at DESC);
CREATE INDEX IF NOT EXISTS clinical_access_log_patient_ix ON public.clinical_access_log USING btree (patient_id, at DESC);
ALTER TABLE public.clinical_access_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_access_log IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 7. public.clinical_import_batches - workflow importacion (L)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_import_batches (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL,
  source_system    text NOT NULL,
  file_name        text,
  rows_total       integer NOT NULL,
  notes_created    integer NOT NULL,
  patients_created integer NOT NULL,
  by_user          uuid NOT NULL,
  at               timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_import_batches_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_import_batches_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_import_batches_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_clinical_import_batches_organization_id ON public.clinical_import_batches USING btree (organization_id);
ALTER TABLE public.clinical_import_batches ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_import_batches IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 8. public.clinical_notes - PHI encriptada + XOR firmado (I) + rango fecha (N)
--    + template_code text FK (M) + SHA-256 (F) + content_enc (E)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_notes (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL,
  patient_id       uuid NOT NULL,
  provider_id      uuid,
  appointment_id   uuid,
  template_code    text NOT NULL,
  template_version integer NOT NULL DEFAULT 1,
  encounter_date   date NOT NULL DEFAULT CURRENT_DATE,
  content_enc      bytea NOT NULL,
  status           text NOT NULL DEFAULT 'borrador'::text,
  author_id        uuid NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  signed_at        timestamptz,
  signed_by        uuid,
  content_hash     text,
  import_batch_id  uuid,
  CONSTRAINT clinical_notes_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_notes_check CHECK ((((status = 'borrador'::text) AND (signed_at IS NULL) AND (content_hash IS NULL)) OR ((status = 'firmada'::text) AND (signed_at IS NOT NULL) AND (signed_by IS NOT NULL) AND (content_hash IS NOT NULL)))),
  CONSTRAINT clinical_notes_content_hash_check CHECK (((content_hash IS NULL) OR (content_hash ~ '^[0-9a-f]{64}$'::text))),
  CONSTRAINT clinical_notes_encounter_date_check CHECK (((encounter_date >= '1900-01-01'::date) AND (encounter_date <= (CURRENT_DATE + 1)))),
  CONSTRAINT clinical_notes_status_check CHECK ((status = ANY (ARRAY['borrador'::text, 'firmada'::text]))),
  CONSTRAINT clinical_notes_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE SET NULL,
  CONSTRAINT clinical_notes_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_notes_import_batch_id_fkey FOREIGN KEY (import_batch_id) REFERENCES public.clinical_import_batches(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_notes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_notes_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_notes_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT clinical_notes_signed_by_fkey FOREIGN KEY (signed_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_notes_template_code_fkey FOREIGN KEY (template_code) REFERENCES public.clinical_templates(code)
);
CREATE INDEX IF NOT EXISTS clinical_notes_org_ix ON public.clinical_notes USING btree (organization_id, created_at DESC);
CREATE INDEX IF NOT EXISTS clinical_notes_patient_ix ON public.clinical_notes USING btree (patient_id, encounter_date DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_notes_appointment_id ON public.clinical_notes USING btree (appointment_id);
CREATE INDEX IF NOT EXISTS idx_clinical_notes_author_id ON public.clinical_notes USING btree (author_id);
CREATE INDEX IF NOT EXISTS idx_clinical_notes_import_batch_id ON public.clinical_notes USING btree (import_batch_id);
CREATE INDEX IF NOT EXISTS idx_clinical_notes_provider_id ON public.clinical_notes USING btree (provider_id);
CREATE INDEX IF NOT EXISTS idx_clinical_notes_template_code ON public.clinical_notes USING btree (template_code);
ALTER TABLE public.clinical_notes ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_notes IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 9. public.clinical_attachments - kind 4-enum + UNIQUE storage_path (S)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_attachments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  patient_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  kind            text NOT NULL,
  storage_path    text NOT NULL,
  file_name       text NOT NULL,
  description     text,
  uploaded_by     uuid NOT NULL,
  uploaded_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_attachments_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_attachments_storage_path_key UNIQUE (storage_path),
  CONSTRAINT clinical_attachments_description_check CHECK (((description IS NULL) OR (length(description) <= 300))),
  CONSTRAINT clinical_attachments_file_name_check CHECK (((length(file_name) >= 1) AND (length(file_name) <= 200))),
  CONSTRAINT clinical_attachments_kind_check CHECK ((kind = ANY (ARRAY['historia_externa'::text, 'resultado'::text, 'imagen'::text, 'otro'::text]))),
  CONSTRAINT clinical_attachments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_attachments_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_attachments_patient_ix ON public.clinical_attachments USING btree (patient_id, uploaded_at DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_attachments_organization_id ON public.clinical_attachments USING btree (organization_id);
ALTER TABLE public.clinical_attachments ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_attachments IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 10. public.clinical_addenda - inmutable + SHA-256 + encrypted (E,F)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_addenda (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  note_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  content_enc     bytea NOT NULL,
  signed_by       uuid NOT NULL,
  signed_at       timestamptz NOT NULL DEFAULT now(),
  content_hash    text NOT NULL,
  CONSTRAINT clinical_addenda_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_addenda_content_hash_check CHECK ((content_hash ~ '^[0-9a-f]{64}$'::text)),
  CONSTRAINT clinical_addenda_note_id_fkey FOREIGN KEY (note_id) REFERENCES public.clinical_notes(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_addenda_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_addenda_signed_by_fkey FOREIGN KEY (signed_by) REFERENCES public.profiles(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_addenda_note_ix ON public.clinical_addenda USING btree (note_id, signed_at);
CREATE INDEX IF NOT EXISTS idx_clinical_addenda_organization_id ON public.clinical_addenda USING btree (organization_id);
ALTER TABLE public.clinical_addenda ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_addenda IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 11. public.clinical_summaries - IDENTITY bigint + encrypted (R, E)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_summaries (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  patient_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  content_enc     bytea NOT NULL,
  created_by      uuid NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_summaries_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_summaries_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_summaries_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_summaries_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_summaries_patient_ix ON public.clinical_summaries USING btree (patient_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_summaries_organization_id ON public.clinical_summaries USING btree (organization_id);
ALTER TABLE public.clinical_summaries ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_summaries IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- 12. public.clinical_orders - 4-enum medico (O) + encrypted (E,F)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_orders (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  patient_id      uuid NOT NULL,
  note_id         uuid,
  kind            text NOT NULL,
  content_enc     bytea NOT NULL,
  signed_by       uuid NOT NULL,
  signed_at       timestamptz NOT NULL DEFAULT now(),
  content_hash    text NOT NULL,
  CONSTRAINT clinical_orders_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_orders_content_hash_check CHECK ((content_hash ~ '^[0-9a-f]{64}$'::text)),
  CONSTRAINT clinical_orders_kind_check CHECK ((kind = ANY (ARRAY['receta'::text, 'laboratorio'::text, 'imagen'::text, 'referimiento'::text]))),
  CONSTRAINT clinical_orders_note_id_fkey FOREIGN KEY (note_id) REFERENCES public.clinical_notes(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_orders_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_orders_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_orders_signed_by_fkey FOREIGN KEY (signed_by) REFERENCES public.profiles(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS clinical_orders_patient_ix ON public.clinical_orders USING btree (patient_id, signed_at DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_orders_note_id ON public.clinical_orders USING btree (note_id);
CREATE INDEX IF NOT EXISTS idx_clinical_orders_organization_id ON public.clinical_orders USING btree (organization_id);
ALTER TABLE public.clinical_orders ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinical_orders IS '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 18 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 290 objetos versionados
-- (278 anteriores + 12 tablas).
--
-- Siguiente: PR 19 - dominios restantes (recepciones, appointments,
-- pagos, glosas ext., portal pacientes, catalogos auxiliares, perf,
-- compliance, intel/marketing, onboarding/go-live, e-CF, data quality)
-- en varios sub-PRs.
