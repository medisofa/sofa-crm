-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 6 tablas (submissions +
--                   service_lines + sus satelites de estado) ya estan
--                   aplicadas alli; este archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 13a - radicacion y
--                   reclamaciones.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 13a DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270107000000_core_domain_submissions_claims_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 13a - radicacion y reclamaciones)
--
-- QUE ES ESTO
-- -----------
-- 6 tablas del CORE del motor de radicacion y reclamaciones. Las dos
-- tablas mas grandes del sistema: submissions (47 cols) y service_lines
-- (44 cols). Primer tercio de PR 13.
--
-- 6 TABLAS:
--   submission_statuses       - catalogo de estados de radicacion (6 cols)
--   submission_transitions    - transiciones permitidas entre estados (4 cols)
--   submissions (47 cols)     - lotes de radicacion ARS, MONSTRUO del CORE
--   submission_status_history - log de cambios de estado de submission
--   service_lines (44 cols)   - reclamaciones individuales, MONSTRUO del CORE
--   line_document_checks      - expediente requerido por cada reclamacion
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. submissions (47 cols) + service_lines (44 cols) = 91 cols de dominio
--
--    Las dos tablas mas complejas del CORE. submissions es un LOTE ARS
--    con workflow, e-CF, delivery, fiscal, cancelacion. service_lines es
--    una RECLAMACION individual con fotografia contractual, paciente,
--    tarifa congelada, autorizacion, snapshots de procedimiento.
--
--    Juntas definen el modelo de datos de la operacion diaria.
--
-- B. Estado de dos capas: catalogo + transiciones + log
--
--    Patron state machine versionado:
--      submission_statuses       - catalogo de los estados
--      submission_transitions    - que transicion de A a B es valida y
--                                  bajo que rol
--      submission_status_history - log de cada cambio real
--
--    Es un patron state-machine-as-data aplicado al CORE. Permite
--    modificar las transiciones sin cambiar codigo. Protegido por
--    guard_submission del PR 11.
--
-- C. service_lines tiene FK compuesta a submissions(id, organization_id)
--
--    Garantiza coherencia cross-tenant: una service_line no puede
--    pertenecer a una submission de otra org. Patron consolidado (igual
--    que documents, receptions, sofa_invoices).
--
-- D. line_document_checks protegido por 2 guards de PR 11
--
--    - guard_line_check (afirmativo: solo editable si submission editable)
--    - guard_line_check_manual (checa que present=true no lo pongan
--      clientes/capturers sin documento real)
--
--    Pattern defense-in-depth.
--
-- E. service_lines tiene 44 cols porque modela la FOTOGRAFIA CONTRACTUAL:
--    tariff_id, tariff_amount, contracted, amount_ok,
--    service_name_snapshot, simon_code_snapshot, cups_code_snapshot,
--    contract_ref_snapshot, tariff_valid_from, tariff_valid_to,
--    captured_via, claim_status, location_code, custodian_*,
--    status_changed_at, claim_folio, contract_override_reason/by,
--    authorization_date, authorization_number, patient_*, center_id,
--    service_date, procedure_id, plan_id, member_number...
--
--    Patron "fat record with embedded snapshot" para preservar la
--    informacion tal cual estaba al momento de capturar la reclamacion,
--    aunque el contrato o tarifa cambie despues.
--
-- F. submissions.status y service_lines.claim_status son enum TEXT
--    validados con subset de los catalogos (via FK/CHECK)
--
--    No usan tipo ENUM de Postgres (modificable sin DDL). Usan text con
--    FK a submission_statuses.code para validar.
--
-- G. 47 cols de submissions casi todas opcionales
--
--    En varios estados del workflow (borrador, radicada, glosada, etc.)
--    distintos campos son requeridos. En vez de multiples tablas o
--    strict NOT NULL, usa CHECKs condicionales y guards de workflow
--    para asegurar coherencia en cada transicion.
--
-- H. Policies muy complejas en submissions (5 policies) y service_lines (5)
--
--    SELECT con filtro de visibilidad por organizacion, INSERT con check
--    de rol, UPDATE/DELETE con guard de workflow + rol, + policy
--    clinica_propio (ALL) especial para clientes limitados.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 13a de #360) - no ejecutable '
    'en limpio todavia. Versiona 6 tablas del motor de radicacion (las 2 '
    'mas grandes del CORE: submissions 47 cols + service_lines 44 cols). '
    'Ver hallazgos B (state machine as data) y E (fotografia contractual).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.submission_statuses
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submission_statuses (
  code                           text NOT NULL,
  name                           text NOT NULL,
  sort_order                     smallint NOT NULL,
  is_pre_submission              boolean DEFAULT false NOT NULL,
  is_terminal                    boolean DEFAULT false NOT NULL,
  is_derived                     boolean DEFAULT false NOT NULL,
  CONSTRAINT submission_statuses_pkey PRIMARY KEY (code)
);
ALTER TABLE public.submission_statuses ENABLE ROW LEVEL SECURITY;
CREATE POLICY submission_statuses_delete ON public.submission_statuses FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY submission_statuses_insert ON public.submission_statuses FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY submission_statuses_select ON public.submission_statuses FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY submission_statuses_update ON public.submission_statuses FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 2. public.submission_transitions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submission_transitions (
  from_code                      text NOT NULL,
  to_code                        text NOT NULL,
  allowed_roles                  text[] NOT NULL,
  requires_validation            boolean DEFAULT false NOT NULL,
  CONSTRAINT submission_transitions_pkey PRIMARY KEY (from_code, to_code),
  CONSTRAINT submission_transitions_check CHECK ((from_code <> to_code)),
  CONSTRAINT submission_transitions_from_code_fkey FOREIGN KEY (from_code) REFERENCES public.submission_statuses(code),
  CONSTRAINT submission_transitions_to_code_fkey FOREIGN KEY (to_code) REFERENCES public.submission_statuses(code)
);
CREATE INDEX IF NOT EXISTS submission_transitions_to_code_fk_idx ON public.submission_transitions USING btree (to_code);
ALTER TABLE public.submission_transitions ENABLE ROW LEVEL SECURITY;
CREATE POLICY submission_transitions_delete ON public.submission_transitions FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY submission_transitions_insert ON public.submission_transitions FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY submission_transitions_select ON public.submission_transitions FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY submission_transitions_update ON public.submission_transitions FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 3. public.submissions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submissions (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  organization_id                uuid NOT NULL,
  provider_id                    uuid NOT NULL,
  ars_id                         uuid NOT NULL,
  plan_id                        uuid,
  period                         date NOT NULL,
  sequence                       smallint DEFAULT 1 NOT NULL,
  folio                          text,
  status                         text DEFAULT 'borrador'::text NOT NULL,
  reception_id                   uuid,
  ncf                            text,
  invoice_date                   date,
  ars_receipt_number             text,
  submitted_on                   date,
  submitted_by                   uuid,
  notes                          text,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  fiscal_invoice_number          text,
  fiscal_amount                  numeric(14,2),
  accountant_name                text,
  fiscal_requested_on            date,
  fiscal_received_on             date,
  fiscal_document_id             uuid,
  fiscal_exception_expected      numeric(14,2),
  fiscal_exception_amount        numeric(14,2),
  fiscal_exception_reason        text,
  fiscal_exception_by            uuid,
  fiscal_exception_at            timestamptz,
  delivery_method                text,
  delivery_batch                 text,
  delivery_evidence_id           uuid,
  sent_on                        date,
  sent_by                        uuid,
  sent_via                       text,
  sent_tracking                  text,
  sent_evidence_id               uuid,
  parent_submission_id           uuid,
  is_complementary               boolean DEFAULT false NOT NULL,
  ecf_security_code              text,
  ecf_signed_on                  date,
  ecf_dgii_status                text,
  ecf_checked_on                 date,
  period_from                    date,
  legal_retention_amount         numeric(14,2) DEFAULT 0 NOT NULL,
  legal_retention_notes          text,
  CONSTRAINT submissions_pkey PRIMARY KEY (id),
  CONSTRAINT submissions_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT submissions_organization_id_folio_key UNIQUE (organization_id, folio),
  CONSTRAINT submissions_provider_id_ars_id_period_sequence_key UNIQUE (provider_id, ars_id, period, sequence),
  CONSTRAINT submissions_delivery_method_chk CHECK (((delivery_method IS NULL) OR (delivery_method = ANY (ARRAY['plataforma'::text, 'fisico'::text, 'correo'::text, 'otro'::text])))),
  CONSTRAINT submissions_ecf_status_check CHECK (((ecf_dgii_status IS NULL) OR (ecf_dgii_status = ANY (ARRAY['en_proceso'::text, 'aceptado'::text, 'aceptado_condicional'::text, 'rechazado'::text])))),
  CONSTRAINT submissions_fiscal_amount_check CHECK (((fiscal_amount IS NULL) OR (fiscal_amount > (0)::numeric))),
  CONSTRAINT submissions_legal_retention_amount_check CHECK ((legal_retention_amount >= (0)::numeric)),
  CONSTRAINT submissions_ncf_check CHECK (((ncf IS NULL) OR (ncf ~ '^(B\d{10}|E\d{12})$'::text))),
  CONSTRAINT submissions_period_check CHECK ((period = (date_trunc('month'::text, (period)::timestamp with time zone))::date)),
  CONSTRAINT submissions_period_from_ck CHECK (((period_from IS NULL) OR ((period_from = (date_trunc('month'::text, (period_from)::timestamp with time zone))::date) AND (period_from < period)))),
  CONSTRAINT submissions_sequence_check CHECK (((sequence >= 1) AND (sequence <= 9))),
  CONSTRAINT submissions_submitted_chk CHECK (((status <> ALL (ARRAY['radicada'::text, 'en_auditoria_ars'::text])) OR ((submitted_on IS NOT NULL) AND (ars_receipt_number IS NOT NULL) AND (ncf IS NOT NULL)))),
  CONSTRAINT submissions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT submissions_delivery_evidence_id_fkey FOREIGN KEY (delivery_evidence_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT submissions_fiscal_document_id_fkey FOREIGN KEY (fiscal_document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT submissions_fiscal_exception_by_fkey FOREIGN KEY (fiscal_exception_by) REFERENCES public.profiles(id),
  CONSTRAINT submissions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT submissions_parent_submission_id_fkey FOREIGN KEY (parent_submission_id) REFERENCES public.submissions(id) ON DELETE RESTRICT,
  CONSTRAINT submissions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id),
  CONSTRAINT submissions_provider_id_organization_id_fkey FOREIGN KEY (provider_id, organization_id) REFERENCES public.providers(id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT submissions_reception_id_organization_id_fkey FOREIGN KEY (reception_id, organization_id) REFERENCES public.receptions(id, organization_id) ON DELETE SET NULL (reception_id),
  CONSTRAINT submissions_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.profiles(id),
  CONSTRAINT submissions_sent_evidence_id_fkey FOREIGN KEY (sent_evidence_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT submissions_status_fkey FOREIGN KEY (status) REFERENCES public.submission_statuses(code),
  CONSTRAINT submissions_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_submissions_ars_period ON public.submissions USING btree (ars_id, period);
CREATE INDEX IF NOT EXISTS idx_submissions_org_status ON public.submissions USING btree (organization_id, status);
CREATE INDEX IF NOT EXISTS idx_submissions_provider_id_organization_id ON public.submissions USING btree (provider_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_submissions_reception_id_organization_id ON public.submissions USING btree (reception_id, organization_id);
CREATE INDEX IF NOT EXISTS submissions_ars_idx ON public.submissions USING btree (ars_id, status);
CREATE INDEX IF NOT EXISTS submissions_delivery_ev_idx ON public.submissions USING btree (delivery_evidence_id);
CREATE INDEX IF NOT EXISTS submissions_fiscal_doc_idx ON public.submissions USING btree (fiscal_document_id);
CREATE INDEX IF NOT EXISTS submissions_fiscal_exc_by_idx ON public.submissions USING btree (fiscal_exception_by);
CREATE UNIQUE INDEX IF NOT EXISTS submissions_org_ecf_ncf_uidx ON public.submissions USING btree (organization_id, ncf) WHERE (ncf ~~ 'E%'::text);
CREATE INDEX IF NOT EXISTS submissions_org_period_idx ON public.submissions USING btree (organization_id, period DESC);
CREATE INDEX IF NOT EXISTS submissions_parent_idx ON public.submissions USING btree (parent_submission_id);
CREATE INDEX IF NOT EXISTS submissions_plan_id_fk_idx ON public.submissions USING btree (plan_id);
CREATE INDEX IF NOT EXISTS submissions_sent_by_idx ON public.submissions USING btree (sent_by);
CREATE INDEX IF NOT EXISTS submissions_sent_evidence_idx ON public.submissions USING btree (sent_evidence_id);
CREATE INDEX IF NOT EXISTS submissions_status_idx ON public.submissions USING btree (status);
CREATE INDEX IF NOT EXISTS submissions_submitted_by_fk_idx ON public.submissions USING btree (submitted_by);
CREATE INDEX IF NOT EXISTS submissions_submitted_idx ON public.submissions USING btree (submitted_on) WHERE (submitted_on IS NOT NULL);
ALTER TABLE public.submissions ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.submissions IS 'Radicación = desglose de los servicios prestados en el período por un prestador ante una ARS.';
CREATE POLICY submissions_clinica_propio ON public.submissions FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)));
CREATE POLICY submissions_delete ON public.submissions FOR DELETE TO authenticated
  USING ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]) AND (status = 'borrador'::text)));
CREATE POLICY submissions_insert ON public.submissions FOR INSERT TO authenticated
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text))));
CREATE POLICY submissions_select ON public.submissions FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (provider_id IN ( SELECT app.capturer_providers() AS capturer_providers))));
CREATE POLICY submissions_update ON public.submissions FOR UPDATE TO authenticated
  USING ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text))))
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text))));

-- ============================================================================
-- 4. public.submission_status_history
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submission_status_history (
  id                             bigint NOT NULL,
  submission_id                  uuid NOT NULL,
  organization_id                uuid NOT NULL,
  from_status                    text,
  to_status                      text NOT NULL,
  changed_by                     uuid,
  changed_at                     timestamptz DEFAULT now() NOT NULL,
  comment                        text,
  is_override                    boolean DEFAULT false NOT NULL,
  CONSTRAINT submission_status_history_pkey PRIMARY KEY (id),
  CONSTRAINT submission_status_history_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_submission_status_history_submission_id_organization_id ON public.submission_status_history USING btree (submission_id, organization_id);
CREATE INDEX IF NOT EXISTS submission_history_sub_idx ON public.submission_status_history USING btree (submission_id, changed_at DESC);
ALTER TABLE public.submission_status_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY submission_status_history_clinica_propio ON public.submission_status_history FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));
CREATE POLICY submission_status_history_select ON public.submission_status_history FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- ============================================================================
-- 5. public.service_lines
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_lines (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  submission_id                  uuid NOT NULL,
  organization_id                uuid NOT NULL,
  service_date                   date NOT NULL,
  patient_name                   text NOT NULL,
  patient_doc                    text,
  member_number                  text,
  authorization_number           text,
  procedure_id                   uuid NOT NULL,
  quantity                       numeric(10,2) DEFAULT 1 NOT NULL,
  unit_amount                    numeric(14,2) NOT NULL,
  amount                         numeric(14,2) DEFAULT round((quantity * unit_amount), 2),
  tariff_id                      uuid,
  tariff_amount                  numeric(14,2),
  notes                          text,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  claim_folio                    text,
  claim_status                   text DEFAULT 'capturada'::text NOT NULL,
  status_changed_at              timestamptz DEFAULT now() NOT NULL,
  location_code                  text DEFAULT 'consultorio'::text NOT NULL,
  custodian_id                   uuid,
  custodian_label                text,
  care_mode                      text,
  clinic_name                    text,
  contracted                     boolean DEFAULT false NOT NULL,
  amount_ok                      boolean DEFAULT false NOT NULL,
  service_name_snapshot          text,
  simon_code_snapshot            text,
  cups_code_snapshot             text,
  contract_ref_snapshot          text,
  tariff_valid_from              date,
  tariff_valid_to                date,
  updated_by                     uuid,
  contract_override_reason       text,
  contract_override_by           uuid,
  captured_via                   text DEFAULT 'manual'::text NOT NULL,
  authorization_date             date,
  center_id                      uuid,
  patient_id                     uuid,
  plan_id                        uuid,
  billing_channel                text DEFAULT 'directo'::text NOT NULL,
  requires_dx_review             boolean DEFAULT false NOT NULL,
  CONSTRAINT service_lines_pkey PRIMARY KEY (id),
  CONSTRAINT service_lines_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT service_lines_billing_channel_check CHECK ((billing_channel = ANY (ARRAY['directo'::text, 'via_clinica'::text]))),
  CONSTRAINT service_lines_care_mode_chk CHECK (((care_mode IS NULL) OR (care_mode = ANY (ARRAY['ambulatorio'::text, 'emergencia'::text, 'internamiento'::text, 'consultorio'::text, 'hospitalizacion'::text, 'cirugia'::text, 'uci'::text])))),
  CONSTRAINT service_lines_patient_doc_check CHECK (((patient_doc IS NULL) OR (patient_doc ~ '^\d{11}$'::text))),
  CONSTRAINT service_lines_patient_name_check CHECK ((length(TRIM(BOTH FROM patient_name)) >= 3)),
  CONSTRAINT service_lines_quantity_check CHECK ((quantity > (0)::numeric)),
  CONSTRAINT service_lines_unit_amount_check CHECK ((unit_amount >= (0)::numeric)),
  CONSTRAINT service_lines_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE SET NULL,
  CONSTRAINT service_lines_claim_status_fkey FOREIGN KEY (claim_status) REFERENCES public.claim_statuses(code),
  CONSTRAINT service_lines_contract_override_by_fkey FOREIGN KEY (contract_override_by) REFERENCES public.profiles(id),
  CONSTRAINT service_lines_custodian_id_fkey FOREIGN KEY (custodian_id) REFERENCES public.profiles(id),
  CONSTRAINT service_lines_location_code_fkey FOREIGN KEY (location_code) REFERENCES public.claim_locations(code),
  CONSTRAINT service_lines_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL,
  CONSTRAINT service_lines_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  CONSTRAINT service_lines_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  CONSTRAINT service_lines_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT service_lines_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE RESTRICT,
  CONSTRAINT service_lines_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_service_lines_submission_id_organization_id ON public.service_lines USING btree (submission_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_service_lines_via_clinica ON public.service_lines USING btree (organization_id, billing_channel) WHERE (billing_channel = 'via_clinica'::text);
CREATE INDEX IF NOT EXISTS ix_service_lines_dx_review ON public.service_lines USING btree (organization_id) WHERE (requires_dx_review = true);
CREATE INDEX IF NOT EXISTS service_lines_auth_idx ON public.service_lines USING btree (authorization_number) WHERE (authorization_number IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_center_ix ON public.service_lines USING btree (center_id) WHERE (center_id IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS service_lines_claim_folio_uq ON public.service_lines USING btree (claim_folio) WHERE (claim_folio IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_claim_status_fk_idx ON public.service_lines USING btree (claim_status);
CREATE INDEX IF NOT EXISTS service_lines_claim_status_idx ON public.service_lines USING btree (organization_id, claim_status);
CREATE INDEX IF NOT EXISTS service_lines_custodian_idx ON public.service_lines USING btree (custodian_id);
CREATE INDEX IF NOT EXISTS service_lines_dup_auth_date_idx ON public.service_lines USING btree (organization_id, authorization_date);
CREATE INDEX IF NOT EXISTS service_lines_dup_auth_number_idx ON public.service_lines USING btree (organization_id, authorization_number);
CREATE INDEX IF NOT EXISTS service_lines_dup_idx ON public.service_lines USING btree (member_number, service_date, procedure_id);
CREATE INDEX IF NOT EXISTS service_lines_dup_lookup_idx ON public.service_lines USING btree (organization_id, member_number, service_date);
CREATE INDEX IF NOT EXISTS service_lines_duplicate_probe_idx ON public.service_lines USING btree (organization_id, regexp_replace(lower(TRIM(BOTH FROM COALESCE(member_number, ''::text))), '[^0-9a-z]'::text, ''::text, 'g'::text), service_date, authorization_date) WHERE ((NULLIF(TRIM(BOTH FROM COALESCE(member_number, ''::text)), ''::text) IS NOT NULL) AND (authorization_date IS NOT NULL));
CREATE INDEX IF NOT EXISTS service_lines_location_idx ON public.service_lines USING btree (location_code);
CREATE INDEX IF NOT EXISTS service_lines_org_idx ON public.service_lines USING btree (organization_id);
CREATE INDEX IF NOT EXISTS service_lines_override_by_idx ON public.service_lines USING btree (contract_override_by);
CREATE INDEX IF NOT EXISTS service_lines_patient_ix ON public.service_lines USING btree (patient_id) WHERE (patient_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_patient_trgm_idx ON public.service_lines USING gin (patient_name gin_trgm_ops);
CREATE INDEX IF NOT EXISTS service_lines_plan_ix ON public.service_lines USING btree (plan_id) WHERE (plan_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_procedure_id_fk_idx ON public.service_lines USING btree (procedure_id);
CREATE INDEX IF NOT EXISTS service_lines_submission_idx ON public.service_lines USING btree (submission_id);
CREATE INDEX IF NOT EXISTS service_lines_tariff_id_fk_idx ON public.service_lines USING btree (tariff_id);
CREATE INDEX IF NOT EXISTS service_lines_updated_by_idx ON public.service_lines USING btree (updated_by);
ALTER TABLE public.service_lines ENABLE ROW LEVEL SECURITY;
CREATE POLICY service_lines_clinica_propio ON public.service_lines FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));
CREATE POLICY service_lines_delete ON public.service_lines FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'client'::text]));
CREATE POLICY service_lines_insert ON public.service_lines FOR INSERT TO authenticated
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR app.can(organization_id, ARRAY['client'::text])));
CREATE POLICY service_lines_select ON public.service_lines FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_submission_ok(submission_id))));
CREATE POLICY service_lines_update ON public.service_lines FOR UPDATE TO authenticated
  USING ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR app.can(organization_id, ARRAY['client'::text]) OR app.capturer_submission_ok(submission_id)))
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text]) OR app.can(organization_id, ARRAY['client'::text]) OR app.capturer_submission_ok(submission_id)));

-- ============================================================================
-- 6. public.line_document_checks
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.line_document_checks (
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  document_type_code             text NOT NULL,
  present                        boolean DEFAULT true NOT NULL,
  checked_by                     uuid DEFAULT auth.uid(),
  checked_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT line_document_checks_pkey PRIMARY KEY (service_line_id, document_type_code),
  CONSTRAINT line_document_checks_document_type_code_fkey FOREIGN KEY (document_type_code) REFERENCES public.document_types(code),
  CONSTRAINT line_document_checks_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_line_document_checks_service_line_id_organization_id ON public.line_document_checks USING btree (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS line_document_checks_document_type_code_fk_idx ON public.line_document_checks USING btree (document_type_code);
CREATE INDEX IF NOT EXISTS line_document_checks_org_idx ON public.line_document_checks USING btree (organization_id);
ALTER TABLE public.line_document_checks ENABLE ROW LEVEL SECURITY;
CREATE POLICY line_document_checks_clinica_propio ON public.line_document_checks FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY line_document_checks_delete ON public.line_document_checks FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'client'::text, 'operations'::text]));
CREATE POLICY line_document_checks_insert ON public.line_document_checks FOR INSERT TO authenticated
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text]) OR app.can(organization_id, ARRAY['client'::text]) OR app.capturer_line_ok(service_line_id)));
CREATE POLICY line_document_checks_select ON public.line_document_checks FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));
CREATE POLICY line_document_checks_update ON public.line_document_checks FOR UPDATE TO authenticated
  USING ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text]) OR app.can(organization_id, ARRAY['client'::text]) OR app.capturer_line_ok(service_line_id)))
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text]) OR app.can(organization_id, ARRAY['client'::text]) OR app.capturer_line_ok(service_line_id)));

-- ============================================================================
-- FIN DEL SNAPSHOT (PR 13a DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 205 objetos versionados
-- (199 anteriores + 6 tablas).
--
-- Siguiente: PR 13b - 10 tablas claim_* (satelites de service_lines con
-- diagnosticos, duplicados, dossier, auditorias, reenvios).
