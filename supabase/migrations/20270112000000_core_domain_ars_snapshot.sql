-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 5 tablas del dominio ARS ya
--                   estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 14a - dominio ARS.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 14a DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270112000000_core_domain_ars_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 14a - dominio ARS)
--
-- QUE ES ESTO
-- -----------
-- 5 tablas del dominio ARS (Aseguradoras de Riesgos de Salud): catalogo
-- de aseguradoras, sus planes, ventanas de radicacion, directorio de
-- contactos y log de comunicaciones.
--
-- 5 TABLAS:
--   ars (18 cols)                 - catalogo de aseguradoras
--   ars_plans (10 cols)           - planes comerciales por ARS
--   ars_submission_windows (6)    - ventanas (dias) para radicar
--   ars_contacts (12 cols)        - directorio DEFINER-only
--   ars_contact_log (23 cols)     - log con soft delete + partial indexes
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. ars.code regex snake_case enforced
--
--      CHECK (code ~ '^[a-z0-9_]+$')
--
--    ID canonico: lowercase + digits + underscore. Garantiza stability
--    para FKs y JOINs sin case-sensitivity issues. Patron uniforme para
--    catalogos del CORE.
--
-- B. ars.portal_url https-only regex
--
--      CHECK (portal_url IS NULL OR portal_url ~ '^https://[^[:space:]]+$')
--
--    URL del portal ARS SOLO acepta https (no http, no otros protocolos).
--    Defensa contra portales expuestos con http inseguro.
--
-- C. ars.kind 2-enum (ars|arl)
--
--    ars    = Aseguradora de Riesgos de Salud (SFS Contributivo)
--    arl    = Administradora de Riesgos Laborales (SFS Laboral)
--
--    El sistema soporta ambos regimenes dominicanos.
--
-- D. ars.requires_simon flag
--
--    Marca si la ARS requiere codigo SIMON (nomenclador SISALRIL) en
--    service_lines. Consumido por guard_service_line del PR 11 para
--    exigir simon_code_snapshot al radicar.
--
-- E. ars_plans.regime 7-enum SFS dominicano
--
--    Contributivo | Subsidiado | Pensionados | Plan voluntario |
--    Riesgos laborales | Internacional | Complementario
--
--    Sigue el catalogo oficial SISALRIL. No es un ENUM libre sino un
--    CHECK literal con los 7 valores reglamentados.
--
-- F. ars_submission_windows.day_from/day_to CHECK 1-31
--
--    Ventanas mensuales de radicacion. Patron: "Humano puede radicar
--    del dia N al dia M del mes". Multiples ventanas por ARS permitidas
--    (ejemplo: 1-15 y 20-28). Consumido por guard_submission del PR 11.
--
-- G. ars_contacts medio_chk XOR nullable
--
--      CHECK (phone IS NOT NULL OR email IS NOT NULL)
--
--    Un contacto debe tener AL MENOS phone o email (puede tener ambos).
--    No se permite un contacto sin forma de contactar. Patron "require
--    at least one of" enforced-by-check.
--
-- H. ars_contacts.area 7-enum funcional
--
--    radicacion | glosas | autorizaciones | pagos | servicio_cliente |
--    habilitacion | otro
--
--    Clasifica el contacto por area ARS. Permite contactar directo con
--    el area correcta en vez de pasar por centralita.
--
-- I. ars_contacts es DEFINER-only (RLS sin policies)
--
--    Acceso via RPCs ars_contact_* y via vista ars_contacts_overview
--    (para medicos de la org). Edicion solo staff. Confidencialidad
--    maxima de contactos ARS.
--
-- J. ars_contact_log con SOFT DELETE pattern
--
--    Columnas: deleted_at, deleted_by (FK a auth.users directo).
--    Policy ars_contact_log_hide_soft_deleted: USING (deleted_at IS NULL)
--    oculta sin borrar. Patron audit-trail-forever.
--
-- K. ars_contact_log 6 indexes + 3 partiales
--
--    - ars_contact_log_not_deleted_idx: partial WHERE deleted_at IS NULL
--    - ars_contact_log_open_idx: partial WHERE status = 'abierto'
--    - ars_contact_log_rep_idx: partial WHERE hospital_report_id IS NOT NULL
--
--    Performance-first para consultas comunes (ver abiertos, ver
--    activos, ver ligados a hospital report).
--
-- L. ars_contact_log acopla ARS con HOSPITALIZACION
--
--      FOREIGN KEY (hospital_report_id) REFERENCES hospital_reports(id)
--        ON DELETE SET NULL
--
--    Un log de comunicacion puede estar ligado a un reporte hospitalario
--    especifico. Preview de la relacion que sera formal en PR 14c.
--
-- M. ars_contact_log seguimiento_chk condicional
--
--      CHECK (next_action_date IS NULL OR status = 'abierto' OR closed_at IS NOT NULL)
--
--    Si hay fecha de proxima accion, debe estar abierto O ya cerrado.
--    No se permite un log con fecha futura pero sin estado coherente.
--
-- N. ars_contact_log length defensivos multi-campo
--
--    subject: 2-160, summary: 2-4000, next_action: 0-300, case_ref: 0-120,
--    author_name/role: TEXT, notes: 0-1000. Previene datos basura.
--
-- O. ars_contact_log outcome 5-enum workflow
--
--    resuelto | en_espera | sin_respuesta | escalado | informativo
--
--    Modela el resultado final de la comunicacion. 'escalado' permite
--    rastrear casos que subieron a gerencia o superintendencia.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 14a de #360) - no ejecutable '
    'en limpio todavia. Versiona 5 tablas del dominio ARS. Ver hallazgos '
    'A (snake_case code), B (https-only), G (medio_chk XOR), J (soft '
    'delete), K (partial indexes).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.ars - catalogo de aseguradoras
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  code                 text NOT NULL,
  name                 text NOT NULL,
  regime_default       text,
  submission_channel   text,
  notes                text,
  is_active            boolean NOT NULL DEFAULT true,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz,
  updated_by           uuid,
  kind                 text NOT NULL DEFAULT 'ars'::text,
  portal_url           text,
  uses_society_tariff  boolean NOT NULL DEFAULT false,
  society_tariff_notes text,
  phone                text,
  whatsapp             text,
  contact_email        text,
  requires_simon       boolean NOT NULL DEFAULT false,
  CONSTRAINT ars_pkey PRIMARY KEY (id),
  CONSTRAINT ars_code_key UNIQUE (code),
  CONSTRAINT ars_name_key UNIQUE (name),
  CONSTRAINT ars_code_check CHECK ((code ~ '^[a-z0-9_]+$'::text)),
  CONSTRAINT ars_contact_email_check CHECK (((contact_email IS NULL) OR (contact_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text))),
  CONSTRAINT ars_kind_ck CHECK ((kind = ANY (ARRAY['ars'::text, 'arl'::text]))),
  CONSTRAINT ars_phone_check CHECK (((phone IS NULL) OR (length(btrim(phone)) <= 40))),
  CONSTRAINT ars_portal_url_https_only CHECK (((portal_url IS NULL) OR (portal_url ~ '^https://[^[:space:]]+$'::text))),
  CONSTRAINT ars_whatsapp_check CHECK (((whatsapp IS NULL) OR (length(btrim(whatsapp)) <= 40))),
  CONSTRAINT ars_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.ars ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_delete ON public.ars FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY ars_insert ON public.ars FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_select ON public.ars FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY ars_update ON public.ars FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. public.ars_plans - planes comerciales por ARS
--    regime 7-enum SFS dominicano (hallazgo E).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars_plans (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id     uuid NOT NULL,
  name       text NOT NULL,
  regime     text,
  is_active  boolean NOT NULL DEFAULT true,
  notes      text,
  sort_order integer NOT NULL DEFAULT 100,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz,
  updated_by uuid,
  CONSTRAINT ars_plans_pkey PRIMARY KEY (id),
  CONSTRAINT ars_plans_ars_id_name_key UNIQUE (ars_id, name),
  CONSTRAINT ars_plans_regime_check CHECK ((regime = ANY (ARRAY['Contributivo'::text, 'Subsidiado'::text, 'Pensionados'::text, 'Plan voluntario'::text, 'Riesgos laborales'::text, 'Internacional'::text, 'Complementario'::text]))),
  CONSTRAINT ars_plans_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT ars_plans_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.ars_plans ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_plans_delete ON public.ars_plans FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY ars_plans_insert ON public.ars_plans FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_plans_select ON public.ars_plans FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY ars_plans_update ON public.ars_plans FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. public.ars_submission_windows - ventanas de radicacion (hallazgo F)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars_submission_windows (
  id       uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id   uuid NOT NULL,
  day_from smallint NOT NULL,
  day_to   smallint NOT NULL,
  channel  text,
  notes    text,
  CONSTRAINT ars_submission_windows_pkey PRIMARY KEY (id),
  CONSTRAINT ars_submission_windows_day_from_check CHECK (((day_from >= 1) AND (day_from <= 31))),
  CONSTRAINT ars_submission_windows_day_to_check CHECK (((day_to >= 1) AND (day_to <= 31))),
  CONSTRAINT ars_submission_windows_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ars_submission_windows_ars_id_fk_idx ON public.ars_submission_windows USING btree (ars_id);
ALTER TABLE public.ars_submission_windows ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_submission_windows_delete ON public.ars_submission_windows FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY ars_submission_windows_insert ON public.ars_submission_windows FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_submission_windows_select ON public.ars_submission_windows FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY ars_submission_windows_update ON public.ars_submission_windows FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 4. public.ars_contacts - DEFINER-only (hallazgo I)
--    medio_chk XOR (G). area 7-enum (H).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars_contacts (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id     uuid NOT NULL,
  area       text NOT NULL DEFAULT 'otro'::text,
  name       text NOT NULL,
  job_title  text,
  phone      text,
  email      text,
  notes      text,
  is_active  boolean NOT NULL DEFAULT true,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ars_contacts_pkey PRIMARY KEY (id),
  CONSTRAINT ars_contacts_area_check CHECK ((area = ANY (ARRAY['radicacion'::text, 'glosas'::text, 'autorizaciones'::text, 'pagos'::text, 'servicio_cliente'::text, 'habilitacion'::text, 'otro'::text]))),
  CONSTRAINT ars_contacts_email_check CHECK (((email IS NULL) OR (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text))),
  CONSTRAINT ars_contacts_job_title_check CHECK (((job_title IS NULL) OR (length(job_title) <= 120))),
  CONSTRAINT ars_contacts_medio_chk CHECK (((phone IS NOT NULL) OR (email IS NOT NULL))),
  CONSTRAINT ars_contacts_name_check CHECK (((length(btrim(name)) >= 2) AND (length(btrim(name)) <= 160))),
  CONSTRAINT ars_contacts_notes_check CHECK (((notes IS NULL) OR (length(notes) <= 1000))),
  CONSTRAINT ars_contacts_phone_check CHECK (((phone IS NULL) OR (length(btrim(phone)) <= 40))),
  CONSTRAINT ars_contacts_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ars_contacts_ars_idx ON public.ars_contacts USING btree (ars_id, is_active);
ALTER TABLE public.ars_contacts ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.ars_contacts IS '[rls: DEFINER-only] Contactos de ARS (directorio). Acceso via RPCs ars_contact_*. Edicion staff; lectura por medicos de la org via ars_contacts_overview. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 5. public.ars_contact_log - log con SOFT DELETE y partials
--    soft delete (J). partial indexes (K). acopla con hospital_reports (L).
--    seguimiento_chk (M). length defensivos (N). outcome 5-enum (O).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars_contact_log (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id             uuid NOT NULL,
  contact_id         uuid,
  hospital_report_id uuid,
  case_ref           text,
  channel            text NOT NULL,
  direction          text NOT NULL DEFAULT 'saliente'::text,
  subject            text NOT NULL,
  summary            text NOT NULL,
  outcome            text NOT NULL DEFAULT 'informativo'::text,
  next_action        text,
  next_action_date   date,
  status             text NOT NULL DEFAULT 'cerrado'::text,
  occurred_at        timestamptz NOT NULL DEFAULT now(),
  author_id          uuid DEFAULT auth.uid(),
  author_name        text,
  author_role        text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  closed_at          timestamptz,
  closed_by          uuid,
  deleted_at         timestamptz,
  deleted_by         uuid,
  CONSTRAINT ars_contact_log_pkey PRIMARY KEY (id),
  CONSTRAINT ars_contact_log_case_ref_check CHECK (((case_ref IS NULL) OR (length(case_ref) <= 120))),
  CONSTRAINT ars_contact_log_channel_check CHECK ((channel = ANY (ARRAY['llamada'::text, 'correo'::text, 'whatsapp'::text, 'portal'::text, 'presencial'::text, 'otro'::text]))),
  CONSTRAINT ars_contact_log_direction_check CHECK ((direction = ANY (ARRAY['saliente'::text, 'entrante'::text]))),
  CONSTRAINT ars_contact_log_next_action_check CHECK (((next_action IS NULL) OR (length(next_action) <= 300))),
  CONSTRAINT ars_contact_log_outcome_check CHECK ((outcome = ANY (ARRAY['resuelto'::text, 'en_espera'::text, 'sin_respuesta'::text, 'escalado'::text, 'informativo'::text]))),
  CONSTRAINT ars_contact_log_seguimiento_chk CHECK (((next_action_date IS NULL) OR (status = 'abierto'::text) OR (closed_at IS NOT NULL))),
  CONSTRAINT ars_contact_log_status_check CHECK ((status = ANY (ARRAY['abierto'::text, 'cerrado'::text]))),
  CONSTRAINT ars_contact_log_subject_check CHECK (((length(btrim(subject)) >= 2) AND (length(btrim(subject)) <= 160))),
  CONSTRAINT ars_contact_log_summary_check CHECK (((length(btrim(summary)) >= 2) AND (length(btrim(summary)) <= 4000))),
  CONSTRAINT ars_contact_log_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT ars_contact_log_contact_id_fkey FOREIGN KEY (contact_id) REFERENCES public.ars_contacts(id) ON DELETE SET NULL,
  CONSTRAINT ars_contact_log_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES auth.users(id),
  CONSTRAINT ars_contact_log_hospital_report_id_fkey FOREIGN KEY (hospital_report_id) REFERENCES public.hospital_reports(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS ars_contact_log_ars_idx ON public.ars_contact_log USING btree (ars_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS ars_contact_log_not_deleted_idx ON public.ars_contact_log USING btree (ars_id, occurred_at DESC) WHERE (deleted_at IS NULL);
CREATE INDEX IF NOT EXISTS ars_contact_log_open_idx ON public.ars_contact_log USING btree (next_action_date) WHERE (status = 'abierto'::text);
CREATE INDEX IF NOT EXISTS ars_contact_log_rep_idx ON public.ars_contact_log USING btree (hospital_report_id) WHERE (hospital_report_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_ars_contact_log_contact_id ON public.ars_contact_log USING btree (contact_id);
ALTER TABLE public.ars_contact_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_contact_log_hide_soft_deleted ON public.ars_contact_log FOR SELECT TO authenticated
  USING ((deleted_at IS NULL));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 14a DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 239 objetos versionados
-- (234 anteriores + 5 tablas).
--
-- Siguiente: PR 14b - 5 tablas tariff_* (motor de tarifas con GiST,
-- discrepancias, import log y renewal reminders).
