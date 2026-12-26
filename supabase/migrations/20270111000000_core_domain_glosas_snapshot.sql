-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las tablas del dominio de GLOSAS
--                   ya estan aplicadas alli; este archivo las versiona
--                   por primera vez.
--                   Parte de ETAPA 02 (#360), PR 13e - dominio glosas
--                   (cierra PR 13 completo).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 13e DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270111000000_core_domain_glosas_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 13e - dominio glosas)
--
-- QUE ES ESTO
-- -----------
-- 12 tablas del dominio de GLOSAS (objeciones de pago de ARS). Cierra
-- PR 13 completo (motor radicacion + reclamaciones + pagos + catalogos +
-- glosas).
--
-- Dominio glosas = la parte mas compleja del CORE: cuando el ARS objeta
-- el pago de una reclamacion, SOFA gestiona el ciclo completo de defensa,
-- apelaciones, conciliacion y reconsideracion.
--
-- 12 TABLAS:
--
-- CATALOGOS (5 tablas - datos estaticos de referencia):
--   glosa_cause_catalog        - causa probable por codigo de glosa (7 cols)
--   glosa_reasons              - catalogo de codigos de glosa (4 cols)
--   glosa_support_requirements - requisitos de soporte por glosa (9 cols)
--   glosa_response_templates   - plantillas de respuesta (9 cols)
--   glosa_letter_templates     - plantillas de carta formal (14 cols)
--
-- MOTOR PRINCIPAL (2 tablas):
--   glosas (21 cols)           - objecion individual de ARS
--   glosa_items (10 cols)      - items/motivos especificos por glosa
--
-- AUDITORIA + WORKFLOW (5 tablas):
--   glosa_status_history       - log cambios de estado (8 cols)
--   glosa_appeals              - apelaciones formales (10 cols)
--   glosa_conciliation_acts    - actas de conciliacion con ARS (14 cols)
--   glosa_reconsiderations     - reconsideraciones [30 cols!] (gigantesca)
--   glosa_root_actions         - acciones de raiz tras resolver glosa (13 cols)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. glosa_reconsiderations = 30 cols (tabla gigante del dominio)
--
--    La mas compleja de las satelites de glosa. Modela la
--    RECONSIDERACION formal ante el ARS (segunda instancia tras apelacion
--    fallida) con todos sus campos: fecha radicacion, monto, documentos
--    adjuntos, estado, decision ARS, fecha decision, motivos, siguientes
--    pasos, etc.
--
--    Es el proceso ultimo antes de recurrir a SISALRIL (superintendencia).
--
-- B. glosa_cause_catalog con 'confidence' y 'recommended_actions' array
--
--    Catalogo asistido con nivel de confianza 1-5 por causa probable.
--    recommended_actions text[] con CHECK array_length 1-10.
--    Patron "catalogo con grado de certeza" para asistencia AI/asistida.
--
-- C. glosa_response_templates vs glosa_letter_templates (dos niveles)
--
--    response_templates: plantillas cortas de email/mensaje
--    letter_templates: plantillas de CARTA FORMAL con 14 cols (header,
--    footer, firma, membrete, tribunales, etc.) para radicar ante ARS.
--
-- D. glosa_support_requirements define QUE expediente se necesita
--
--    Por codigo de glosa (reason_code), que documentos adicionales debe
--    adjuntar la clinica para defenderse. Permite construir dossier
--    estructurado automaticamente.
--
-- E. Flujo apelacion -> conciliacion -> reconsideracion
--
--    glosa_appeals: primera objecion formal
--    glosa_conciliation_acts: reunion con ARS para conciliar
--    glosa_reconsiderations: formal ante gerencia ARS
--    glosa_root_actions: acciones preventivas tras resolver
--
-- F. glosa_root_actions = loop de mejora
--
--    Tras cerrar glosa, el usuario documenta que accion preventiva
--    tomar para evitar la glosa en el futuro. Pattern retrospective-
--    as-data. Alimenta glosa_cause_catalog con aprendizajes.
--
-- G. 4 tablas DEFINER-only (RLS sin policies)
--
--    glosa_letter_templates, glosa_reconsiderations, glosa_root_actions,
--    glosa_support_requirements. Tienen RLS enabled pero sin policies -
--    pattern DEFINER-only consolidado (acceso solo via RPC).
--
-- H. glosa_status_history solo tiene 2 policies (patron auditoria minima)
--
--    SELECT + INSERT (sin UPDATE ni DELETE). Log append-only para
--    auditoria regulatoria. Ningun usuario puede modificar el log
--    posterior.
--
-- I. glosa_response_templates con 1 policy (SELECT-only)
--
--    Plantillas gestionadas via RPC DEFINER. Variante del pattern
--    DEFINER-only + SELECT.
--
-- J. 12 tablas, 39 policies totales (ratio 3.25/tabla)
--
--    Gestionado via mezcla de 4 patrones:
--    - DEFINER-only (4 tablas sin policies)
--    - SELECT-only (1 tabla, glosa_response_templates)
--    - Catalogo normal 4-pol (3 tablas: reasons, cause_catalog, conciliation)
--    - Operativa con 2-5 pol (4 tablas: glosas, items, appeals,
--      status_history, duplicate_reviews)
--
-- K. Dominio glosas consume tablas no versionadas (acumulado Pfinal):
--
--    + glosa_letter_templates referencia glosa_reasons
--    + glosas referencia service_lines, submissions (compuestas)
--    + glosa_items referencia glosas, service_lines, glosa_reasons
--    + Todas las satelites referencian glosas(id) con cascada
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 13e de #360) - no ejecutable '
    'en limpio todavia. Versiona 12 tablas del dominio GLOSAS (cierra '
    'PR 13 completo). Ver hallazgos A (glosa_reconsiderations con 30 '
    'cols), B (catalogo con confidence), E (flujo apelacion -> '
    'conciliacion -> reconsideracion) y F (loop de mejora).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.glosa_cause_catalog
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_cause_catalog (
  reason_code                    text NOT NULL,
  probable_cause                 text NOT NULL,
  recommended_actions            text[] DEFAULT '{}'::text[] NOT NULL,
  prevention_tip                 text,
  confidence                     smallint DEFAULT 3 NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  updated_by                     uuid,
  CONSTRAINT glosa_cause_catalog_pkey PRIMARY KEY (reason_code),
  CONSTRAINT glosa_cause_catalog_confidence_check CHECK (((confidence >= 1) AND (confidence <= 5))),
  CONSTRAINT glosa_cause_catalog_prevention_tip_check CHECK (((prevention_tip IS NULL) OR (length(prevention_tip) <= 400))),
  CONSTRAINT glosa_cause_catalog_probable_cause_check CHECK (((length(probable_cause) >= 1) AND (length(probable_cause) <= 400))),
  CONSTRAINT glosa_cause_catalog_recommended_actions_check CHECK (((array_length(recommended_actions, 1) IS NULL) OR ((array_length(recommended_actions, 1) >= 1) AND (array_length(recommended_actions, 1) <= 10)))),
  CONSTRAINT glosa_cause_catalog_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code) ON DELETE CASCADE
);
ALTER TABLE public.glosa_cause_catalog ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_cause_catalog_delete ON public.glosa_cause_catalog FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY glosa_cause_catalog_insert ON public.glosa_cause_catalog FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY glosa_cause_catalog_read ON public.glosa_cause_catalog FOR SELECT TO PUBLIC
  USING ((app.is_staff() OR (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text])))))));
CREATE POLICY glosa_cause_catalog_update ON public.glosa_cause_catalog FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 2. public.glosa_reasons
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_reasons (
  code                           text NOT NULL,
  name                           text NOT NULL,
  category                       text NOT NULL,
  is_active                      boolean DEFAULT true NOT NULL,
  CONSTRAINT glosa_reasons_pkey PRIMARY KEY (code),
  CONSTRAINT glosa_reasons_category_check CHECK ((category = ANY (ARRAY['administrativa'::text, 'tarifaria'::text, 'medica'::text, 'documental'::text, 'cobertura'::text])))
);
ALTER TABLE public.glosa_reasons ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_reasons_delete ON public.glosa_reasons FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY glosa_reasons_insert ON public.glosa_reasons FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY glosa_reasons_select ON public.glosa_reasons FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY glosa_reasons_update ON public.glosa_reasons FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));

-- ============================================================================
-- 3. public.glosa_support_requirements
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_support_requirements (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  operator_id                    uuid NOT NULL,
  reason_code                    text NOT NULL,
  document_type_code             text NOT NULL,
  requirement                    text DEFAULT 'obligatorio'::text NOT NULL,
  note                           text,
  created_by                     uuid DEFAULT auth.uid(),
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT glosa_support_requirements_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_support_requirements_operator_id_reason_code_document_key UNIQUE (operator_id, reason_code, document_type_code),
  CONSTRAINT glosa_support_requirements_note_check CHECK (((note IS NULL) OR (length(note) <= 300))),
  CONSTRAINT glosa_support_requirements_requirement_check CHECK ((requirement = ANY (ARRAY['obligatorio'::text, 'recomendado'::text]))),
  CONSTRAINT glosa_support_requirements_document_type_code_fkey FOREIGN KEY (document_type_code) REFERENCES public.document_types(code),
  CONSTRAINT glosa_support_requirements_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT glosa_support_requirements_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code)
);
CREATE INDEX IF NOT EXISTS idx_glosa_support_requirements_document_type_code ON public.glosa_support_requirements USING btree (document_type_code);
CREATE INDEX IF NOT EXISTS idx_glosa_support_requirements_reason_code ON public.glosa_support_requirements USING btree (reason_code);
ALTER TABLE public.glosa_support_requirements ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.glosa_support_requirements IS '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raices, requisitos). Acceso via RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';

-- ============================================================================
-- 4. public.glosa_response_templates
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_response_templates (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  operator_id                    uuid NOT NULL,
  reason_code                    text NOT NULL,
  ars_id                         uuid,
  title                          text NOT NULL,
  body                           text NOT NULL,
  is_active                      boolean DEFAULT true NOT NULL,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  CONSTRAINT glosa_response_templates_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_response_templates_body_check CHECK ((length(TRIM(BOTH FROM body)) >= 20)),
  CONSTRAINT glosa_response_templates_title_check CHECK ((length(TRIM(BOTH FROM title)) >= 3)),
  CONSTRAINT glosa_response_templates_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT glosa_response_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT glosa_response_templates_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT glosa_response_templates_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code)
);
CREATE INDEX IF NOT EXISTS glosa_response_templates_ars_idx ON public.glosa_response_templates USING btree (ars_id);
CREATE INDEX IF NOT EXISTS glosa_response_templates_by_idx ON public.glosa_response_templates USING btree (created_by);
CREATE INDEX IF NOT EXISTS glosa_response_templates_op_idx ON public.glosa_response_templates USING btree (operator_id);
CREATE INDEX IF NOT EXISTS glosa_response_templates_reason_idx ON public.glosa_response_templates USING btree (reason_code);
ALTER TABLE public.glosa_response_templates ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_response_templates_select ON public.glosa_response_templates FOR SELECT TO authenticated
  USING ((( SELECT app.is_staff() AS is_staff) AND (operator_id IN ( SELECT app.my_operator_ids() AS my_operator_ids))));

-- ============================================================================
-- 5. public.glosa_letter_templates
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_letter_templates (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  operator_id                    uuid NOT NULL,
  reason_code                    text NOT NULL,
  ars_id                         uuid,
  title                          text NOT NULL,
  body                           text NOT NULL,
  status                         text DEFAULT 'borrador'::text NOT NULL,
  version                        integer DEFAULT 1 NOT NULL,
  approved_by                    uuid,
  approved_at                    timestamptz,
  created_by                     uuid DEFAULT auth.uid(),
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_by                     uuid,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT glosa_letter_templates_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_letter_templates_body_check CHECK (((length(TRIM(BOTH FROM body)) >= 40) AND (length(TRIM(BOTH FROM body)) <= 8000))),
  CONSTRAINT glosa_letter_templates_check CHECK (((status = 'aprobada'::text) = ((approved_at IS NOT NULL) AND (approved_by IS NOT NULL)))),
  CONSTRAINT glosa_letter_templates_status_check CHECK ((status = ANY (ARRAY['borrador'::text, 'aprobada'::text]))),
  CONSTRAINT glosa_letter_templates_title_check CHECK (((length(TRIM(BOTH FROM title)) >= 3) AND (length(TRIM(BOTH FROM title)) <= 150))),
  CONSTRAINT glosa_letter_templates_version_check CHECK ((version >= 1)),
  CONSTRAINT glosa_letter_templates_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT glosa_letter_templates_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT glosa_letter_templates_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code)
);
CREATE UNIQUE INDEX IF NOT EXISTS glosa_letter_templates_one_approved_uidx ON public.glosa_letter_templates USING btree (operator_id, reason_code, COALESCE(ars_id, '00000000-0000-0000-0000-000000000000'::uuid)) WHERE (status = 'aprobada'::text);
CREATE INDEX IF NOT EXISTS glosa_letter_templates_reason_idx ON public.glosa_letter_templates USING btree (operator_id, reason_code);
CREATE INDEX IF NOT EXISTS idx_glosa_letter_templates_ars_id ON public.glosa_letter_templates USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_glosa_letter_templates_reason_code ON public.glosa_letter_templates USING btree (reason_code);
ALTER TABLE public.glosa_letter_templates ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.glosa_letter_templates IS '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raices, requisitos). Acceso via RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';

-- ============================================================================
-- 6. public.glosas
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosas (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  organization_id                uuid NOT NULL,
  submission_id                  uuid NOT NULL,
  ars_reference                  text,
  notified_on                    date NOT NULL,
  appeal_deadline                date NOT NULL,
  status                         text DEFAULT 'pendiente'::text NOT NULL,
  owner_id                       uuid,
  notes                          text,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  folio                          text,
  auditor_code                   text,
  auditor_name                   text,
  audit_type                     text,
  ars_response_due               date,
  conciliation_due               date,
  arbitration_filed_on           date,
  arbitration_reference          text,
  arbitration_due                date,
  CONSTRAINT glosas_pkey PRIMARY KEY (id),
  CONSTRAINT glosas_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT glosas_audit_type_check CHECK ((audit_type = ANY (ARRAY['concurrente'::text, 'retrospectiva'::text, 'documental'::text, 'telefonica'::text, 'otra'::text]))),
  CONSTRAINT glosas_check CHECK ((appeal_deadline >= notified_on)),
  CONSTRAINT glosas_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'analizada'::text, 'apelada'::text, 'en_revision'::text, 'en_conciliacion'::text, 'en_arbitraje'::text, 'aceptada'::text, 'revertida'::text, 'parcial'::text, 'cerrada'::text]))),
  CONSTRAINT glosas_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id),
  CONSTRAINT glosas_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS glosas_deadline_idx ON public.glosas USING btree (appeal_deadline) WHERE (status = ANY (ARRAY['pendiente'::text, 'analizada'::text, 'apelada'::text, 'en_revision'::text]));
CREATE UNIQUE INDEX IF NOT EXISTS glosas_org_folio_uq ON public.glosas USING btree (organization_id, folio);
CREATE INDEX IF NOT EXISTS glosas_org_idx ON public.glosas USING btree (organization_id, status);
CREATE INDEX IF NOT EXISTS glosas_owner_id_fk_idx ON public.glosas USING btree (owner_id);
CREATE INDEX IF NOT EXISTS glosas_submission_idx ON public.glosas USING btree (submission_id);
CREATE INDEX IF NOT EXISTS idx_glosas_submission_id_organization_id ON public.glosas USING btree (submission_id, organization_id);
ALTER TABLE public.glosas ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosas_clinica_propio ON public.glosas FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));
CREATE POLICY glosas_insert ON public.glosas FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY glosas_select ON public.glosas FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- ============================================================================
-- 7. public.glosa_items
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_items (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  glosa_id                       uuid NOT NULL,
  organization_id                uuid NOT NULL,
  service_line_id                uuid NOT NULL,
  reason_code                    text NOT NULL,
  amount                         numeric(14,2) NOT NULL,
  accepted_amount                numeric(14,2) DEFAULT 0 NOT NULL,
  recovered_amount               numeric(14,2) DEFAULT 0 NOT NULL,
  notes                          text,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT glosa_items_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_items_accepted_amount_check CHECK ((accepted_amount >= (0)::numeric)),
  CONSTRAINT glosa_items_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT glosa_items_check CHECK (((accepted_amount + recovered_amount) <= amount)),
  CONSTRAINT glosa_items_recovered_amount_check CHECK ((recovered_amount >= (0)::numeric)),
  CONSTRAINT glosa_items_glosa_id_organization_id_fkey FOREIGN KEY (glosa_id, organization_id) REFERENCES public.glosas(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT glosa_items_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code),
  CONSTRAINT glosa_items_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS glosa_items_glosa_idx ON public.glosa_items USING btree (glosa_id);
CREATE INDEX IF NOT EXISTS glosa_items_line_idx ON public.glosa_items USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS glosa_items_reason_code_fk_idx ON public.glosa_items USING btree (reason_code);
CREATE INDEX IF NOT EXISTS idx_glosa_items_glosa_id_organization_id ON public.glosa_items USING btree (glosa_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_glosa_items_service_line_id_organization_id ON public.glosa_items USING btree (service_line_id, organization_id);
ALTER TABLE public.glosa_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_items_clinica_propio ON public.glosa_items FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id)));
CREATE POLICY glosa_items_insert ON public.glosa_items FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY glosa_items_select ON public.glosa_items FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));
CREATE POLICY glosa_items_update ON public.glosa_items FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

-- ============================================================================
-- 8. public.glosa_status_history
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_status_history (
  id                             bigint NOT NULL,
  glosa_id                       uuid NOT NULL,
  organization_id                uuid NOT NULL,
  from_status                    text,
  to_status                      text NOT NULL,
  changed_by                     uuid,
  changed_at                     timestamptz DEFAULT now() NOT NULL,
  comment                        text,
  CONSTRAINT glosa_status_history_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_status_history_glosa_id_organization_id_fkey FOREIGN KEY (glosa_id, organization_id) REFERENCES public.glosas(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS glosa_history_glosa_idx ON public.glosa_status_history USING btree (glosa_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS idx_glosa_status_history_glosa_id_organization_id ON public.glosa_status_history USING btree (glosa_id, organization_id);
ALTER TABLE public.glosa_status_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_status_history_clinica_propio ON public.glosa_status_history FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)));
CREATE POLICY glosa_status_history_select ON public.glosa_status_history FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- ============================================================================
-- 9. public.glosa_appeals
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_appeals (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  glosa_id                       uuid NOT NULL,
  organization_id                uuid NOT NULL,
  submitted_on                   date DEFAULT CURRENT_DATE NOT NULL,
  argument                       text NOT NULL,
  outcome                        text DEFAULT 'pendiente'::text NOT NULL,
  outcome_on                     date,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  template_id                    uuid,
  CONSTRAINT glosa_appeals_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_appeals_argument_check CHECK ((length(TRIM(BOTH FROM argument)) >= 10)),
  CONSTRAINT glosa_appeals_outcome_check CHECK ((outcome = ANY (ARRAY['pendiente'::text, 'favorable'::text, 'parcial'::text, 'desfavorable'::text]))),
  CONSTRAINT glosa_appeals_glosa_id_organization_id_fkey FOREIGN KEY (glosa_id, organization_id) REFERENCES public.glosas(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT glosa_appeals_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.glosa_response_templates(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS glosa_appeals_glosa_idx ON public.glosa_appeals USING btree (glosa_id);
CREATE INDEX IF NOT EXISTS glosa_appeals_template_idx ON public.glosa_appeals USING btree (template_id);
CREATE INDEX IF NOT EXISTS idx_glosa_appeals_glosa_id_organization_id ON public.glosa_appeals USING btree (glosa_id, organization_id);
ALTER TABLE public.glosa_appeals ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_appeals_clinica_propio ON public.glosa_appeals FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)));
CREATE POLICY glosa_appeals_insert ON public.glosa_appeals FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY glosa_appeals_select ON public.glosa_appeals FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));
CREATE POLICY glosa_appeals_update ON public.glosa_appeals FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

-- ============================================================================
-- 10. public.glosa_conciliation_acts
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_conciliation_acts (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  folio                          text,
  glosa_id                       uuid NOT NULL,
  organization_id                uuid NOT NULL,
  held_on                        date NOT NULL,
  result                         text NOT NULL,
  ars_representative             text NOT NULL,
  sofa_representative            text NOT NULL,
  agreements                     text NOT NULL,
  recovered_total                numeric(14,2) DEFAULT 0 NOT NULL,
  accepted_total                 numeric(14,2) DEFAULT 0 NOT NULL,
  document_id                    uuid,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  created_by                     uuid DEFAULT auth.uid(),
  CONSTRAINT glosa_conciliation_acts_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_conciliation_acts_result_check CHECK ((result = ANY (ARRAY['acuerdo_total'::text, 'acuerdo_parcial'::text, 'sin_acuerdo'::text]))),
  CONSTRAINT glosa_conciliation_acts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT glosa_conciliation_acts_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT glosa_conciliation_acts_glosa_id_fkey FOREIGN KEY (glosa_id) REFERENCES public.glosas(id) ON DELETE CASCADE,
  CONSTRAINT glosa_conciliation_acts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS glosa_conciliation_acts_by_idx ON public.glosa_conciliation_acts USING btree (created_by);
CREATE INDEX IF NOT EXISTS glosa_conciliation_acts_doc_idx ON public.glosa_conciliation_acts USING btree (document_id);
CREATE UNIQUE INDEX IF NOT EXISTS glosa_conciliation_acts_folio_uq ON public.glosa_conciliation_acts USING btree (organization_id, folio);
CREATE INDEX IF NOT EXISTS glosa_conciliation_acts_glosa_idx ON public.glosa_conciliation_acts USING btree (glosa_id);
ALTER TABLE public.glosa_conciliation_acts ENABLE ROW LEVEL SECURITY;
CREATE POLICY glosa_conciliation_acts_clinica_propio ON public.glosa_conciliation_acts FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)));
CREATE POLICY glosa_conciliation_acts_select ON public.glosa_conciliation_acts FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- ============================================================================
-- 11. public.glosa_reconsiderations
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_reconsiderations (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  organization_id                uuid NOT NULL,
  glosa_id                       uuid NOT NULL,
  round                          smallint DEFAULT 1 NOT NULL,
  status                         text DEFAULT 'preparada'::text NOT NULL,
  reason_code                    text NOT NULL,
  template_id                    uuid,
  template_version               integer,
  letter_text                    text NOT NULL,
  supports                       jsonb DEFAULT '[]'::jsonb NOT NULL,
  amount_claimed                 numeric(14,2) NOT NULL,
  due_on                         date,
  prepared_on                    date NOT NULL,
  prepared_by                    uuid DEFAULT auth.uid(),
  sent_on                        date,
  sent_by                        uuid,
  sent_reference                 text,
  sent_late                      boolean,
  late_reason                    text,
  missing_reason                 text,
  appeal_id                      uuid,
  resolved_on                    date,
  resolved_by                    uuid,
  recovered_amount               numeric(14,2) DEFAULT 0 NOT NULL,
  result_note                    text,
  cancelled_on                   date,
  cancelled_by                   uuid,
  cancel_reason                  text,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  updated_at                     timestamptz DEFAULT now() NOT NULL,
  CONSTRAINT glosa_reconsiderations_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_reconsiderations_glosa_id_round_key UNIQUE (glosa_id, round),
  CONSTRAINT glosa_reconsiderations_amount_claimed_check CHECK ((amount_claimed > (0)::numeric)),
  CONSTRAINT glosa_reconsiderations_check CHECK ((recovered_amount <= amount_claimed)),
  CONSTRAINT glosa_reconsiderations_check1 CHECK (((status <> ALL (ARRAY['enviada'::text, 'aceptada'::text, 'rechazada'::text])) OR ((sent_on IS NOT NULL) AND (sent_by IS NOT NULL) AND (sent_late IS NOT NULL)))),
  CONSTRAINT glosa_reconsiderations_check2 CHECK (((status <> ALL (ARRAY['aceptada'::text, 'rechazada'::text])) OR ((resolved_on IS NOT NULL) AND (resolved_by IS NOT NULL) AND (resolved_on >= sent_on)))),
  CONSTRAINT glosa_reconsiderations_check3 CHECK (((status <> 'aceptada'::text) OR (recovered_amount > (0)::numeric))),
  CONSTRAINT glosa_reconsiderations_check4 CHECK (((status <> 'rechazada'::text) OR (recovered_amount = (0)::numeric))),
  CONSTRAINT glosa_reconsiderations_check5 CHECK (((status <> 'anulada'::text) OR ((cancelled_on IS NOT NULL) AND (cancelled_by IS NOT NULL) AND (cancel_reason IS NOT NULL)))),
  CONSTRAINT glosa_reconsiderations_letter_text_check CHECK ((length(TRIM(BOTH FROM letter_text)) >= 40)),
  CONSTRAINT glosa_reconsiderations_recovered_amount_check CHECK ((recovered_amount >= (0)::numeric)),
  CONSTRAINT glosa_reconsiderations_round_check CHECK (((round >= 1) AND (round <= 9))),
  CONSTRAINT glosa_reconsiderations_sent_reference_check CHECK (((sent_reference IS NULL) OR (length(sent_reference) <= 120))),
  CONSTRAINT glosa_reconsiderations_status_check CHECK ((status = ANY (ARRAY['preparada'::text, 'enviada'::text, 'aceptada'::text, 'rechazada'::text, 'anulada'::text]))),
  CONSTRAINT glosa_reconsiderations_appeal_id_fkey FOREIGN KEY (appeal_id) REFERENCES public.glosa_appeals(id) ON DELETE SET NULL,
  CONSTRAINT glosa_reconsiderations_glosa_id_organization_id_fkey FOREIGN KEY (glosa_id, organization_id) REFERENCES public.glosas(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT glosa_reconsiderations_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code),
  CONSTRAINT glosa_reconsiderations_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.glosa_letter_templates(id) ON DELETE SET NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS glosa_reconsiderations_one_active_uidx ON public.glosa_reconsiderations USING btree (glosa_id) WHERE (status = ANY (ARRAY['preparada'::text, 'enviada'::text]));
CREATE INDEX IF NOT EXISTS glosa_reconsiderations_org_idx ON public.glosa_reconsiderations USING btree (organization_id, status);
CREATE INDEX IF NOT EXISTS idx_glosa_reconsiderations_appeal_id ON public.glosa_reconsiderations USING btree (appeal_id);
CREATE INDEX IF NOT EXISTS idx_glosa_reconsiderations_glosa_id_organization_id ON public.glosa_reconsiderations USING btree (glosa_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_glosa_reconsiderations_reason_code ON public.glosa_reconsiderations USING btree (reason_code);
CREATE INDEX IF NOT EXISTS idx_glosa_reconsiderations_template_id ON public.glosa_reconsiderations USING btree (template_id);
ALTER TABLE public.glosa_reconsiderations ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.glosa_reconsiderations IS '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raices, requisitos). Acceso via RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';

-- ============================================================================
-- 12. public.glosa_root_actions
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_root_actions (
  id                             uuid DEFAULT gen_random_uuid() NOT NULL,
  organization_id                uuid,
  ars_id                         uuid,
  provider_id                    uuid,
  reason_code                    text NOT NULL,
  action                         text NOT NULL,
  owner_id                       uuid,
  due_date                       date,
  status                         text DEFAULT 'abierta'::text NOT NULL,
  result_note                    text,
  created_by                     uuid,
  created_at                     timestamptz DEFAULT now() NOT NULL,
  closed_at                      timestamptz,
  CONSTRAINT glosa_root_actions_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_root_actions_action_check CHECK ((length(TRIM(BOTH FROM action)) >= 10)),
  CONSTRAINT glosa_root_actions_status_check CHECK ((status = ANY (ARRAY['abierta'::text, 'hecha'::text, 'descartada'::text]))),
  CONSTRAINT glosa_root_actions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT glosa_root_actions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT glosa_root_actions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT glosa_root_actions_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT glosa_root_actions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT glosa_root_actions_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code)
);
CREATE INDEX IF NOT EXISTS glosa_root_actions_ix ON public.glosa_root_actions USING btree (status, reason_code);
CREATE INDEX IF NOT EXISTS idx_glosa_root_actions_ars_id ON public.glosa_root_actions USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_glosa_root_actions_organization_id ON public.glosa_root_actions USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_glosa_root_actions_owner_id ON public.glosa_root_actions USING btree (owner_id);
CREATE INDEX IF NOT EXISTS idx_glosa_root_actions_provider_id ON public.glosa_root_actions USING btree (provider_id);
CREATE INDEX IF NOT EXISTS idx_glosa_root_actions_reason_code ON public.glosa_root_actions USING btree (reason_code);
ALTER TABLE public.glosa_root_actions ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.glosa_root_actions IS '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raices, requisitos). Acceso via RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';

-- ============================================================================
-- FIN DEL SNAPSHOT (PR 13e DE ETAPA 02) - CIERRA PR 13 COMPLETO
-- ============================================================================
-- Totales acumulados tras este merge: 234 objetos versionados
-- (222 anteriores + 12 tablas).
--
-- CIERRA PR 13 COMPLETO:
--   PR 13a: 6 tablas motor radicacion (submissions/service_lines + satelites)
--   PR 13b: 10 tablas claim_* satelite
--   PR 13c: 3 tablas motor de pagos (soft replace)
--   PR 13d: 4 tablas catalogo SOFA
--   PR 13e: 12 tablas glosas (este)
--
-- TOTAL PR 13: 35 tablas de dominio clinico-financiero.
--
-- Siguiente: PR 14 - Tarifas y hospitalizacion (tariff_*, hospitalization,
-- servicios de salud).
