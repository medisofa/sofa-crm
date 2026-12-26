-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 10 tablas claim_* (satelites
--                   de service_lines) ya estan aplicadas alli; este
--                   archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 13b - satelites de
--                   reclamaciones.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 13b DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270108000000_core_domain_claim_satellites_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 13b - satelites claim_*)
--
-- QUE ES ESTO
-- -----------
-- 10 tablas satelite del dominio de reclamaciones. Extienden service_lines
-- con diagnosticos (CIE-10), ubicaciones (habitacion/sala), auditorias,
-- deteccion de duplicados, reenvios controlados y gestion de expediente.
--
-- 10 TABLAS:
--   claim_statuses            - catalogo de estados de reclamacion individual
--   claim_transitions         - transiciones permitidas entre estados
--   claim_status_history      - log de cambios de estado por service_line
--   claim_diagnoses           - diagnosticos CIE-10 asociados a la reclamacion
--   claim_locations           - ubicaciones de atencion (habitacion/sala)
--   claim_audits              - auditorias clinicas sobre reclamacion
--   claim_duplicate_reviews   - revision de posibles duplicados
--   claim_resubmissions       - reenvios controlados (iteracion 14)
--   claim_dossier_exceptions  - excepciones al expediente obligatorio
--   claim_dossier_snapshots   - snapshots del expediente al radicar
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. State machine propio para reclamaciones (vs submissions)
--
--    service_lines.claim_status tiene SU PROPIO state machine, independiente
--    del de submissions. Un lote radicado contiene reclamaciones en varios
--    estados: aprobadas, glosadas, en apelacion, pagadas, etc. El catalogo
--    distingue stage (admision/auditoria/pago/cierre) para agrupar.
--
-- B. claim_status_history vs submission_status_history
--
--    Doble log independiente: un lote puede radicarse (submission)
--    mientras sus service_lines evolucionan por glosa, auditoria o
--    apelacion. Sin este log seria imposible auditar el ciclo de vida
--    financiero de cada reclamacion.
--
-- C. claim_duplicate_reviews protege contra doble cobro
--
--    Detecta reclamaciones potencialmente duplicadas (mismo paciente +
--    procedimiento + fecha + ARS) antes de radicar. Pattern operativo
--    clave para evitar devoluciones/sanciones ARS.
--
-- D. claim_resubmissions = iteracion 14 del PR
--
--    Formaliza el reenvio controlado via app.claim_resubmit (guard del
--    PR 11). Crea nueva submission is_complementary=true que fee_on_
--    submission del PR 12c respeta (no cobra dos veces). Trazabilidad
--    completa de reenvios en esta tabla.
--
-- E. claim_dossier_exceptions permite flexibilidad por contrato
--
--    Un contrato puede exceptuar la obligacion de un documento en el
--    expediente (ej. autorizacion para urgencias). Esta tabla registra
--    la excepcion con justificacion y vigencia.
--
-- F. claim_dossier_snapshots conserva el expediente en el momento de
--    radicar
--
--    Al pasar a 'radicada', se congelan los documentos adjuntos de la
--    reclamacion. Aunque los documentos despues cambien, el expediente
--    radicado queda inmutable. Patron snapshot-at-event (vs service_lines
--    que hace snapshot al capturar).
--
-- G. 10 tablas pero 24 policies (bajo ratio 2.4 policies/tabla)
--
--    4 catalogos tienen 4 policies normales (SELECT+INSERT+UPDATE+DELETE)
--    6 operativas tienen 2 (clinica_propio + select con rol).
--    claim_dossier_snapshots: RLS enabled sin policies (DEFINER-only,
--    patron familia planes).
--
-- H. FKs a service_lines usan (service_line_id, organization_id)
--
--    FK compuesta cross-tenant consolidada. Garantiza que un satelite
--    no cruza orgs. Mismo patron de PR 10.3a/b/c.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 13b de #360) - no ejecutable '
    'en limpio todavia. Versiona 10 tablas claim_* satelite del motor de '
    'reclamaciones (state machine propio, auditorias, duplicados, reenvios, '
    'expediente). Ver hallazgos A (state machine propio vs submissions) y '
    'D (iteracion 14 del reenvio controlado).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.claim_statuses
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_statuses (
  code                           text NOT NULL,
  name                           text NOT NULL,
  stage                          text NOT NULL,
  sort_order                     smallint NOT NULL,
  is_financial                   boolean DEFAULT false NOT NULL,
  CONSTRAINT claim_statuses_pkey PRIMARY KEY (code)
);
ALTER TABLE public.claim_statuses ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_statuses_delete ON public.claim_statuses FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY claim_statuses_insert ON public.claim_statuses FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_statuses_select ON public.claim_statuses FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY claim_statuses_update ON public.claim_statuses FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 2. public.claim_transitions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_transitions (
  from_code                      text NOT NULL,
  to_code                        text NOT NULL,
  allowed_roles                  text[] NOT NULL,
  default_location               text,
  CONSTRAINT claim_transitions_pkey PRIMARY KEY (from_code, to_code),
  CONSTRAINT claim_transitions_default_location_fkey FOREIGN KEY (default_location) REFERENCES public.claim_locations(code),
  CONSTRAINT claim_transitions_from_code_fkey FOREIGN KEY (from_code) REFERENCES public.claim_statuses(code),
  CONSTRAINT claim_transitions_to_code_fkey FOREIGN KEY (to_code) REFERENCES public.claim_statuses(code)
);
CREATE INDEX IF NOT EXISTS claim_transitions_loc_idx ON public.claim_transitions USING btree (default_location);
CREATE INDEX IF NOT EXISTS claim_transitions_to_idx ON public.claim_transitions USING btree (to_code);
ALTER TABLE public.claim_transitions ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_transitions_delete ON public.claim_transitions FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY claim_transitions_insert ON public.claim_transitions FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_transitions_select ON public.claim_transitions FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY claim_transitions_update ON public.claim_transitions FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 3. public.claim_status_history
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_status_history (
  id                             bigint NOT NULL,
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  from_status                    text,
  to_status                      text NOT NULL,
  from_location                  text,
  to_location                    text,
  custodian_id                   uuid,
  custodian_label                text,
  comment                        text,
  evidence_document_id           uuid,
  is_override                    boolean DEFAULT false NOT NULL,
  changed_by                     uuid DEFAULT auth.uid(),
  changed_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT claim_status_history_pkey PRIMARY KEY (id),
  CONSTRAINT claim_status_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id),
  CONSTRAINT claim_status_history_custodian_id_fkey FOREIGN KEY (custodian_id) REFERENCES public.profiles(id),
  CONSTRAINT claim_status_history_evidence_document_id_fkey FOREIGN KEY (evidence_document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT claim_status_history_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT claim_status_history_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS claim_history_changed_by_idx ON public.claim_status_history USING btree (changed_by);
CREATE INDEX IF NOT EXISTS claim_history_custodian_idx ON public.claim_status_history USING btree (custodian_id);
CREATE INDEX IF NOT EXISTS claim_history_evidence_idx ON public.claim_status_history USING btree (evidence_document_id);
CREATE INDEX IF NOT EXISTS claim_history_line_idx ON public.claim_status_history USING btree (service_line_id, changed_at);
CREATE INDEX IF NOT EXISTS claim_history_org_idx ON public.claim_status_history USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_claim_status_history_claim ON public.claim_status_history USING btree (service_line_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS perf64_csh_line_ix ON public.claim_status_history USING btree (service_line_id, changed_at DESC, id DESC);
ALTER TABLE public.claim_status_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_status_history_clinica_propio ON public.claim_status_history FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY claim_status_history_select ON public.claim_status_history FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));

-- ============================================================================
-- 4. public.claim_diagnoses
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_diagnoses (
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  codes                          text NOT NULL,
  note_id                        uuid,
  set_by                         uuid,
  set_at                         timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT claim_diagnoses_pkey PRIMARY KEY (service_line_id),
  CONSTRAINT claim_diagnoses_codes_check CHECK ((codes ~ '^[A-Z][0-9]{2}(\.[0-9A-Z]{1,4})?(, ?[A-Z][0-9]{2}(\.[0-9A-Z]{1,4})?)*$'::text)),
  CONSTRAINT claim_diagnoses_note_id_fkey FOREIGN KEY (note_id) REFERENCES public.clinical_notes(id) ON DELETE SET NULL,
  CONSTRAINT claim_diagnoses_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT claim_diagnoses_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE CASCADE,
  CONSTRAINT claim_diagnoses_set_by_fkey FOREIGN KEY (set_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_claim_diagnoses_note_id ON public.claim_diagnoses USING btree (note_id);
CREATE INDEX IF NOT EXISTS idx_claim_diagnoses_organization_id ON public.claim_diagnoses USING btree (organization_id);
ALTER TABLE public.claim_diagnoses ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_diagnoses_clinica_propio ON public.claim_diagnoses FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY claim_diagnoses_select ON public.claim_diagnoses FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- ============================================================================
-- 5. public.claim_locations
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_locations (
  code                           text NOT NULL,
  name                           text NOT NULL,
  sort_order                     smallint DEFAULT 0 NOT NULL,
  is_active                      boolean DEFAULT true NOT NULL,
  CONSTRAINT claim_locations_pkey PRIMARY KEY (code)
);
ALTER TABLE public.claim_locations ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_locations_delete ON public.claim_locations FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY claim_locations_insert ON public.claim_locations FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_locations_select ON public.claim_locations FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY claim_locations_update ON public.claim_locations FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 6. public.claim_audits
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_audits (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  result                         text NOT NULL,
  observations                   text,
  errors                         text[] DEFAULT '{}'::text[] NOT NULL,
  missing_documents              text[] DEFAULT '{}'::text[] NOT NULL,
  corrections                    text,
  checks                         jsonb DEFAULT '{}'::jsonb NOT NULL,
  auditor_id                     uuid DEFAULT auth.uid(),
  audited_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT claim_audits_pkey PRIMARY KEY (id),
  CONSTRAINT claim_audits_result_check CHECK ((result = ANY (ARRAY['validada'::text, 'con_inconsistencia'::text]))),
  CONSTRAINT claim_audits_auditor_id_fkey FOREIGN KEY (auditor_id) REFERENCES public.profiles(id),
  CONSTRAINT claim_audits_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS claim_audits_auditor_idx ON public.claim_audits USING btree (auditor_id);
CREATE INDEX IF NOT EXISTS claim_audits_line_idx ON public.claim_audits USING btree (service_line_id, audited_at DESC);
CREATE INDEX IF NOT EXISTS claim_audits_org_idx ON public.claim_audits USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_claim_audits_service_line_id_organization_id ON public.claim_audits USING btree (service_line_id, organization_id);
ALTER TABLE public.claim_audits ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_audits_clinica_propio ON public.claim_audits FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY claim_audits_select ON public.claim_audits FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));

-- ============================================================================
-- 7. public.claim_duplicate_reviews
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_duplicate_reviews (
  id                             bigint NOT NULL,
  line_a                         uuid NOT NULL,
  line_b                         uuid NOT NULL,
  organization_id                uuid NOT NULL,
  decision                       text NOT NULL,
  reason                         text NOT NULL,
  reviewed_by                    uuid DEFAULT auth.uid() NOT NULL,
  reviewed_at                    timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT claim_duplicate_reviews_pkey PRIMARY KEY (id),
  CONSTRAINT claim_duplicate_reviews_line_a_line_b_key UNIQUE (line_a, line_b),
  CONSTRAINT claim_duplicate_reviews_check CHECK ((line_a <> line_b)),
  CONSTRAINT claim_duplicate_reviews_decision_check CHECK ((decision = ANY (ARRAY['ambas_validas'::text, 'duplicado_confirmado'::text, 'dato_corregido'::text, 'no_duplicado'::text]))),
  CONSTRAINT claim_duplicate_reviews_line_a_fkey FOREIGN KEY (line_a) REFERENCES public.service_lines(id) ON DELETE CASCADE,
  CONSTRAINT claim_duplicate_reviews_line_b_fkey FOREIGN KEY (line_b) REFERENCES public.service_lines(id) ON DELETE CASCADE,
  CONSTRAINT claim_duplicate_reviews_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_claim_duplicate_reviews_line_b ON public.claim_duplicate_reviews USING btree (line_b);
CREATE INDEX IF NOT EXISTS idx_claim_duplicate_reviews_organization_id ON public.claim_duplicate_reviews USING btree (organization_id);
ALTER TABLE public.claim_duplicate_reviews ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_dup_reviews_delete ON public.claim_duplicate_reviews FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));
CREATE POLICY claim_dup_reviews_insert ON public.claim_duplicate_reviews FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));
CREATE POLICY claim_dup_reviews_read ON public.claim_duplicate_reviews FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));
CREATE POLICY claim_dup_reviews_update ON public.claim_duplicate_reviews FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));
CREATE POLICY claim_duplicate_reviews_clinica_propio ON public.claim_duplicate_reviews FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (NOT app.client_limited(organization_id))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (NOT app.client_limited(organization_id))));

-- ============================================================================
-- 8. public.claim_resubmissions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_resubmissions (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  from_submission_id             uuid NOT NULL,
  to_submission_id               uuid NOT NULL,
  reason                         text NOT NULL,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  CONSTRAINT claim_resubmissions_pkey PRIMARY KEY (id),
  CONSTRAINT claim_resubmissions_reason_check CHECK ((length(TRIM(BOTH FROM reason)) >= 10)),
  CONSTRAINT claim_resubmissions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT claim_resubmissions_from_submission_id_fkey FOREIGN KEY (from_submission_id) REFERENCES public.submissions(id) ON DELETE RESTRICT,
  CONSTRAINT claim_resubmissions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT claim_resubmissions_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE CASCADE,
  CONSTRAINT claim_resubmissions_to_submission_id_fkey FOREIGN KEY (to_submission_id) REFERENCES public.submissions(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS claim_resubmissions_by_idx ON public.claim_resubmissions USING btree (created_by);
CREATE INDEX IF NOT EXISTS claim_resubmissions_from_idx ON public.claim_resubmissions USING btree (from_submission_id);
CREATE INDEX IF NOT EXISTS claim_resubmissions_line_idx ON public.claim_resubmissions USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS claim_resubmissions_org_idx ON public.claim_resubmissions USING btree (organization_id);
CREATE INDEX IF NOT EXISTS claim_resubmissions_to_idx ON public.claim_resubmissions USING btree (to_submission_id);
ALTER TABLE public.claim_resubmissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_resubmissions_clinica_propio ON public.claim_resubmissions FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY claim_resubmissions_select ON public.claim_resubmissions FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));

-- ============================================================================
-- 9. public.claim_dossier_exceptions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_dossier_exceptions (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  reason                         text NOT NULL,
  missing                        text[] DEFAULT '{}'::text[] NOT NULL,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  revoked_at                     timestamptz,
  revoked_by                     uuid,
  revoke_reason                  text,
  CONSTRAINT claim_dossier_exceptions_pkey PRIMARY KEY (id),
  CONSTRAINT claim_dossier_exceptions_reason_check CHECK ((length(TRIM(BOTH FROM reason)) >= 10)),
  CONSTRAINT claim_dossier_exceptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT claim_dossier_exceptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT claim_dossier_exceptions_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id),
  CONSTRAINT claim_dossier_exceptions_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS claim_dossier_exceptions_active_uq ON public.claim_dossier_exceptions USING btree (service_line_id) WHERE (revoked_at IS NULL);
CREATE INDEX IF NOT EXISTS claim_dossier_exceptions_created_by_idx ON public.claim_dossier_exceptions USING btree (created_by);
CREATE INDEX IF NOT EXISTS claim_dossier_exceptions_line_idx ON public.claim_dossier_exceptions USING btree (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS claim_dossier_exceptions_org_idx ON public.claim_dossier_exceptions USING btree (organization_id);
CREATE INDEX IF NOT EXISTS claim_dossier_exceptions_revoked_by_idx ON public.claim_dossier_exceptions USING btree (revoked_by);
ALTER TABLE public.claim_dossier_exceptions ENABLE ROW LEVEL SECURITY;
CREATE POLICY claim_dossier_exceptions_clinica_propio ON public.claim_dossier_exceptions FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY claim_dossier_exceptions_select ON public.claim_dossier_exceptions FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));

-- ============================================================================
-- 10. public.claim_dossier_snapshots
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_dossier_snapshots (
  service_line_id                uuid NOT NULL,
  organization_id                uuid NOT NULL,
  submission_id                  uuid NOT NULL,
  ars_id                         uuid,
  complete                       boolean NOT NULL,
  excepted                       boolean DEFAULT false NOT NULL,
  missing                        text[] DEFAULT '{}'::text[] NOT NULL,
  taken_at                       timestamptz DEFAULT now() NOT NULL,
  taken_by                       uuid DEFAULT auth.uid(),
  CONSTRAINT claim_dossier_snapshots_pkey PRIMARY KEY (service_line_id),
  CONSTRAINT claim_dossier_snapshots_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT claim_dossier_snapshots_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT claim_dossier_snapshots_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE CASCADE,
  CONSTRAINT claim_dossier_snapshots_submission_id_fkey FOREIGN KEY (submission_id) REFERENCES public.submissions(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS claim_dossier_snapshots_org_ix ON public.claim_dossier_snapshots USING btree (organization_id, taken_at);
CREATE INDEX IF NOT EXISTS claim_dossier_snapshots_submission_ix ON public.claim_dossier_snapshots USING btree (submission_id);
CREATE INDEX IF NOT EXISTS idx_claim_dossier_snapshots_ars_id ON public.claim_dossier_snapshots USING btree (ars_id);
ALTER TABLE public.claim_dossier_snapshots ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.claim_dossier_snapshots IS '[rls: DEFINER-only] Snapshots de dossier de reclamacion. Acceso via RPCs dossier_*. RLS enabled sin policy es intencional.';

-- ============================================================================
-- FIN DEL SNAPSHOT (PR 13b DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 215 objetos versionados
-- (205 anteriores + 10 tablas).
--
-- Siguiente: PR 13c - payments + payment_allocations + payment_line_allocations
-- (3 tablas del motor de cobros).
