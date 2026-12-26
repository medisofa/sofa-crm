-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 4 tablas del dominio de
--                   hospitalizacion ya estan aplicadas alli; este archivo
--                   las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 14c - dominio
--                   hospitalizacion.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 14c DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270114000000_core_domain_hospitalization_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 14c - hospitalizacion)
--
-- QUE ES ESTO
-- -----------
-- 4 tablas del dominio de HOSPITALIZACION (pacientes ingresados por
-- emergencia, hospitalizacion, cirugia o UCI). El medico/clinica reporta
-- lo que se brindo por dia y SOFA lo convierte en reclamaciones.
--
-- 4 TABLAS:
--   hospital_reports (18 cols)   - reporte por paciente/estancia
--   hospital_stays (8 cols)      - estancias por area (DEFINER-only)
--   hospital_report_lines (16)   - servicios brindados por dia (DEFINER-only)
--   hospital_report_log (9 cols) - comentarios del equipo con permisos
--                                    especiales (TO PUBLIC author-based)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. hospital_stays PARTIAL UNIQUE "one open" por reporte
--
--      CREATE UNIQUE INDEX hospital_stays_one_open ON hospital_stays
--        (report_id) WHERE (ended_on IS NULL)
--
--    Garantiza una sola estancia abierta por reporte a la vez. Igual
--    patron que organization_plans del PR 12c y subscription_export_
--    requests del PR 12b. Pattern "one open via partial unique"
--    consolidado.
--
-- B. hospital_stays area 4-enum clinico
--
--    emergencia | hospitalizacion | cirugia | uci
--
--    Modelo del flujo real: un paciente puede pasar de emergencia a
--    hospitalizacion a cirugia a UCI. Cada estancia es un area.
--
-- C. hospital_report_lines review_status 5-enum workflow
--
--    reported | in_review | validated | rejected | converted
--
--    'converted' = la linea paso a ser una service_line radicable. Nuevo
--    estado terminal que marca cuando se materializa como reclamacion.
--
-- D. projected_pct CHECK solo 100 o 50
--
--      CHECK (projected_pct = ANY (ARRAY[100, 50]))
--
--    Dos valores permitidos: proyeccion completa (100%) o media (50%).
--    Patron de negocio especifico: cuando el servicio es parcial (50%)
--    o completo (100%). No se aceptan otros porcentajes.
--
-- E. repeat_reason requerido si repeat_authorized
--
--      CHECK (repeat_authorized = false OR NULLIF(btrim(repeat_reason), '') IS NOT NULL)
--
--    Si se autoriza repetir el mismo procedimiento el mismo dia, DEBE
--    haber una razon. Patron XOR-like enforced-by-check.
--
-- F. PARTIAL UNIQUE anti-duplicado medico
--
--      CREATE UNIQUE INDEX hospital_lines_distinct_service_day_uq
--        ON hospital_report_lines (report_id, service_date, procedure_id)
--        WHERE (repeat_authorized = false)
--
--    No se puede registrar el mismo procedimiento el mismo dia para el
--    mismo paciente, A MENOS QUE se autorice explicitamente repeat_
--    authorized=true (con repeat_reason). Pattern anti-fraude clinico.
--
-- G. PARTIAL UNIQUE service_line_link_uq
--
--      CREATE UNIQUE INDEX hospital_lines_service_line_link_uq
--        ON hospital_report_lines (service_line_id)
--        WHERE (service_line_id IS NOT NULL)
--
--    Una linea de hospital se convierte en UNA sola service_line. No se
--    puede duplicar la conversion. Preserva integridad del pipeline
--    reporte->reclamacion.
--
-- H. hospital_report_log con 2 policies TO PUBLIC
--
--    INSERT: author-based (auth.uid() = author_id)
--    SELECT: 3-way OR (author OR is_staff OR (shared+admin_org))
--
--    Patron chat-like: cada usuario escribe sus propios comentarios y
--    los ve, staff ve todos, admin de la org ve los compartidos. El
--    AUTOR puede marcar un comentario como "shared_with_admin=true"
--    para que lo vea el admin de la organizacion.
--
-- I. INSERT policy enforce author_id = auth.uid() (anti-suplantacion)
--
--    Un usuario no puede escribir un comentario a nombre de otro. La
--    policy WITH CHECK rechaza el insert si author_id no coincide.
--
-- J. hospital_report_log kind 3-enum tipo de nota
--
--    proceso | hallazgo | observacion
--
--    - proceso: nota operativa del flujo (estoy esperando algo)
--    - hallazgo: descubrimiento clinico relevante
--    - observacion: comentario general
--
-- K. hospital_reports con 2 numerics (total + projected_total)
--
--    total = facturacion real al cerrar el reporte
--    projected_total = estimacion mientras el paciente esta activo
--
--    Permite proyectar flujo de caja antes de cerrar.
--
-- L. hospital_reports workflow 3-enum
--
--    borrador | enviado | cerrado
--
--    Se envia al ARS para autorizacion previa, se cierra al alta.
--
-- M. hospital_reports length defensivos
--
--    patient_name 1-160, patient_doc 0-40, phone 0-20, notes 0-1000
--
-- N. FKs a health_centers (tabla no versionada, Pfinal)
--
-- O. hospital_report_log.content 1-4000 chars + author_name_cached
--
--    Snapshot del nombre del autor en el momento de escribir (si el
--    profile cambia nombre, el comentario antiguo mantiene el nombre
--    original).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 14c de #360) - no ejecutable '
    'en limpio todavia. Versiona 4 tablas del dominio hospitalizacion. '
    'Ver hallazgos F (PARTIAL UNIQUE anti-duplicado medico), H (policy '
    'TO PUBLIC chat-like) y I (anti-suplantacion de autor).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.hospital_reports - reporte por paciente/estancia
--    status 3-enum (L). 2 numerics total/projected (K). length defensivos (M).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.hospital_reports (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  provider_id     uuid NOT NULL,
  center_id       uuid NOT NULL,
  patient_name    text NOT NULL,
  patient_doc     text,
  ars_id          uuid,
  admission_date  date,
  discharge_date  date,
  status          text NOT NULL DEFAULT 'borrador'::text,
  notes           text,
  total           numeric(14,2) NOT NULL DEFAULT 0,
  created_by      uuid DEFAULT auth.uid(),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  patient_phone   text,
  projected_total numeric NOT NULL DEFAULT 0,
  notified_at     timestamptz,
  discharged_by   uuid,
  CONSTRAINT hospital_reports_pkey PRIMARY KEY (id),
  CONSTRAINT hospital_reports_check CHECK (((discharge_date IS NULL) OR (admission_date IS NULL) OR (discharge_date >= admission_date))),
  CONSTRAINT hospital_reports_notes_check CHECK (((notes IS NULL) OR (length(notes) <= 1000))),
  CONSTRAINT hospital_reports_patient_doc_check CHECK (((patient_doc IS NULL) OR (length(btrim(patient_doc)) <= 40))),
  CONSTRAINT hospital_reports_patient_name_check CHECK (((length(btrim(patient_name)) >= 1) AND (length(btrim(patient_name)) <= 160))),
  CONSTRAINT hospital_reports_phone_length CHECK (((patient_phone IS NULL) OR (length(TRIM(BOTH FROM patient_phone)) <= 20))),
  CONSTRAINT hospital_reports_status_check CHECK ((status = ANY (ARRAY['borrador'::text, 'enviado'::text, 'cerrado'::text]))),
  CONSTRAINT hospital_reports_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT hospital_reports_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT hospital_reports_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS hospital_reports_center_idx ON public.hospital_reports USING btree (center_id);
CREATE INDEX IF NOT EXISTS hospital_reports_provider_idx ON public.hospital_reports USING btree (provider_id, status);
CREATE INDEX IF NOT EXISTS idx_hospital_reports_ars_id ON public.hospital_reports USING btree (ars_id);
ALTER TABLE public.hospital_reports ENABLE ROW LEVEL SECURITY;

CREATE POLICY hospital_reports_clinica_propio ON public.hospital_reports FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id));


-- ============================================================================
-- 2. public.hospital_stays - estancias por area
--    DEFINER-only. PARTIAL UNIQUE one_open (A). area 4-enum (B).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.hospital_stays (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  report_id   uuid NOT NULL,
  area        text NOT NULL,
  started_on  date NOT NULL,
  ended_on    date,
  auth_number text,
  created_by  uuid DEFAULT auth.uid(),
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT hospital_stays_pkey PRIMARY KEY (id),
  CONSTRAINT hospital_stays_area_check CHECK ((area = ANY (ARRAY['emergencia'::text, 'hospitalizacion'::text, 'cirugia'::text, 'uci'::text]))),
  CONSTRAINT hospital_stays_auth_number_check CHECK (((auth_number IS NULL) OR ((length(btrim(auth_number)) >= 1) AND (length(btrim(auth_number)) <= 40)))),
  CONSTRAINT hospital_stays_check CHECK (((ended_on IS NULL) OR (ended_on >= started_on))),
  CONSTRAINT hospital_stays_report_id_fkey FOREIGN KEY (report_id) REFERENCES public.hospital_reports(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS hospital_stays_one_open ON public.hospital_stays USING btree (report_id) WHERE (ended_on IS NULL);
CREATE INDEX IF NOT EXISTS hospital_stays_report ON public.hospital_stays USING btree (report_id, started_on);
ALTER TABLE public.hospital_stays ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.hospital_stays IS '[rls: DEFINER-only] Hospitalizacion (lineas de reporte, estancias). Acceso via RPCs hospital_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 3. public.hospital_report_lines - servicios brindados por dia (DEFINER-only)
--    review_status 5-enum con 'converted' (C). projected_pct 100 o 50 (D).
--    repeat_reason XOR (E). PARTIAL UNIQUE anti-duplicado (F) + service_line
--    link (G).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.hospital_report_lines (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  report_id         uuid NOT NULL,
  service_date      date NOT NULL,
  procedure_id      uuid NOT NULL,
  quantity          numeric(10,2) NOT NULL DEFAULT 1,
  unit_amount       numeric(14,2) NOT NULL,
  amount            numeric(14,2) NOT NULL DEFAULT 0,
  notes             text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  center_id         uuid,
  service_line_id   uuid,
  review_status     text NOT NULL DEFAULT 'reported'::text,
  repeat_authorized boolean NOT NULL DEFAULT false,
  repeat_reason     text,
  projected_pct     numeric NOT NULL DEFAULT 100,
  projected_amount  numeric NOT NULL DEFAULT 0,
  CONSTRAINT hospital_report_lines_pkey PRIMARY KEY (id),
  CONSTRAINT hospital_lines_repeat_reason_chk CHECK (((repeat_authorized = false) OR (NULLIF(btrim(repeat_reason), ''::text) IS NOT NULL))),
  CONSTRAINT hospital_lines_review_status_chk CHECK ((review_status = ANY (ARRAY['reported'::text, 'in_review'::text, 'validated'::text, 'rejected'::text, 'converted'::text]))),
  CONSTRAINT hospital_report_lines_notes_check CHECK (((notes IS NULL) OR (length(notes) <= 300))),
  CONSTRAINT hospital_report_lines_projected_pct_check CHECK ((projected_pct = ANY (ARRAY[(100)::numeric, (50)::numeric]))),
  CONSTRAINT hospital_report_lines_quantity_check CHECK ((quantity > (0)::numeric)),
  CONSTRAINT hospital_report_lines_unit_amount_check CHECK ((unit_amount >= (0)::numeric)),
  CONSTRAINT hospital_report_lines_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id),
  CONSTRAINT hospital_report_lines_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id),
  CONSTRAINT hospital_report_lines_report_id_fkey FOREIGN KEY (report_id) REFERENCES public.hospital_reports(id) ON DELETE CASCADE,
  CONSTRAINT hospital_report_lines_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id)
);
CREATE INDEX IF NOT EXISTS hospital_lines_center_date_idx ON public.hospital_report_lines USING btree (center_id, service_date);
CREATE UNIQUE INDEX IF NOT EXISTS hospital_lines_distinct_service_day_uq ON public.hospital_report_lines USING btree (report_id, service_date, procedure_id) WHERE (repeat_authorized = false);
CREATE UNIQUE INDEX IF NOT EXISTS hospital_lines_service_line_link_uq ON public.hospital_report_lines USING btree (service_line_id) WHERE (service_line_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS hospital_report_lines_report_idx ON public.hospital_report_lines USING btree (report_id);
CREATE INDEX IF NOT EXISTS idx_hospital_report_lines_procedure_id ON public.hospital_report_lines USING btree (procedure_id);
ALTER TABLE public.hospital_report_lines ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.hospital_report_lines IS '[rls: DEFINER-only] Hospitalizacion (lineas de reporte, estancias). Acceso via RPCs hospital_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 4. public.hospital_report_log - comentarios del equipo (chat-like)
--    2 policies TO PUBLIC (H). anti-suplantacion (I). kind 3-enum (J).
--    author_name_cached snapshot (O).
-- ============================================================================
CREATE SEQUENCE IF NOT EXISTS public.hospital_report_log_id_seq AS bigint;

CREATE TABLE IF NOT EXISTS public.hospital_report_log (
  id                 bigint NOT NULL DEFAULT nextval('hospital_report_log_id_seq'::regclass),
  report_id          uuid NOT NULL,
  organization_id    uuid NOT NULL,
  kind               text NOT NULL,
  content            text NOT NULL,
  shared_with_admin  boolean NOT NULL DEFAULT false,
  author_id          uuid NOT NULL,
  author_name_cached text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT hospital_report_log_pkey PRIMARY KEY (id),
  CONSTRAINT hospital_report_log_content_check CHECK (((length(content) >= 1) AND (length(content) <= 4000))),
  CONSTRAINT hospital_report_log_kind_check CHECK ((kind = ANY (ARRAY['proceso'::text, 'hallazgo'::text, 'observacion'::text]))),
  CONSTRAINT hospital_report_log_report_id_fkey FOREIGN KEY (report_id) REFERENCES public.hospital_reports(id) ON DELETE CASCADE
);
ALTER SEQUENCE public.hospital_report_log_id_seq OWNED BY public.hospital_report_log.id;
CREATE INDEX IF NOT EXISTS idx_hospital_report_log_org ON public.hospital_report_log USING btree (organization_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_hospital_report_log_report ON public.hospital_report_log USING btree (report_id, created_at DESC);
ALTER TABLE public.hospital_report_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY hospital_report_log_insert ON public.hospital_report_log FOR INSERT TO PUBLIC
  WITH CHECK ((( SELECT auth.uid() AS uid) = author_id));
CREATE POLICY hospital_report_log_select ON public.hospital_report_log FOR SELECT TO PUBLIC
  USING ((( SELECT auth.uid() AS uid) = author_id) OR app.is_staff() OR ((shared_with_admin = true) AND (EXISTS ( SELECT 1
   FROM public.organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND (ou.organization_id = hospital_report_log.organization_id) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text])))))));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 14c DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 248 objetos versionados
-- (244 anteriores + 4 tablas).
--
-- Siguiente: PR 14d - procedures + patients + providers (3 tablas
-- catalogo medico, cierra PR 14).
