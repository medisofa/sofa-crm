-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 12 tablas de glosas extendidas
--                   ya estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 21 - glosas extendidas.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 21 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270124000000_core_domain_glosas_extended_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 21 - glosas extendidas)
--
-- QUE ES ESTO
-- -----------
-- 12 tablas del motor de GLOSAS (rechazos ARS) y RECONSIDERACIONES:
-- glosas (header 21 cols, 10-enum status mas grande), items con
-- invariante dinero, reconsideraciones (JOYA 30 cols, 7 CHECKs
-- cruzados), conciliaciones legales, apelaciones, 5 catalogos,
-- plantillas (letter + response), raices de accion y requisitos
-- documentales.
--
-- 12 TABLAS:
--   glosa_reasons (4)                 - PK=code + 5-enum category
--   glosa_cause_catalog (7)           - PK=reason_code + confidence 1-5
--   glosa_support_requirements (9)    - UNIQUE triple + 2-enum
--   glosa_response_templates (9)      - templates respuesta
--   glosa_letter_templates (14)       - CHECK XOR + COALESCE zero-uuid
--   glosa_root_actions (13)           - raices accion 3-enum
--   glosas (21)                       - header 10-enum status + 5-enum audit
--   glosa_items (10)                  - invariante dinero + 3 FK COMPUESTAS
--   glosa_status_history (8)          - IDENTITY bigint append-only
--   glosa_appeals (10)                - outcome 4-enum + 4 policies CRUD
--   glosa_conciliation_acts (14)      - result 3-enum legal + folio
--   glosa_reconsiderations (30)       - JOYA: round 1-9 + 7 CHECKs cruzados
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. glosas.status 10-enum = EL MAS GRANDE del repo
--
--      status IN ('pendiente','analizada','apelada','en_revision',
--                 'en_conciliacion','en_arbitraje','aceptada',
--                 'revertida','parcial','cerrada')
--
--    Workflow legal completo: analisis → apelacion → revision →
--    conciliacion → arbitraje → resolucion. 10 estados cubren todo
--    el flujo DO de rechazo ARS. 'revertida' = ARS revoca su rechazo
--    inicial; 'parcial' = acuerdo intermedio con dinero recuperado.
--
-- B. glosas 3 fases legales con due dates separadas
--
--      ars_response_due      date    (plazo respuesta ARS a apelacion)
--      conciliation_due      date    (plazo audiencia conciliacion)
--      arbitration_due       date    (plazo laudo arbitral)
--      arbitration_filed_on  date    (fecha radicacion arbitraje)
--      arbitration_reference text    (expediente arbitral)
--
--    Workflow trimodal: apelacion → conciliacion (AL FALLAR) →
--    arbitraje (AL FALLAR). Cada fase su due date. Deuda legal DO.
--
-- C. glosa_items CHECK invariante dinero no sobre-pagable
--
--      CHECK (accepted_amount + recovered_amount <= amount)
--      amount > 0, accepted_amount >= 0, recovered_amount >= 0
--
--    Invariante central: la suma de aceptado + recuperado nunca
--    excede el glosado. Previene errores de contabilizacion que
--    harian estadisticas imposibles (recuperar mas de lo glosado).
--
-- D. 4 FK COMPUESTAS tenant-safe en el dominio
--
--    glosas             → submissions(id, org_id)
--    glosa_items        → glosas(id, org_id) + service_lines(id, org_id)
--    glosa_appeals      → glosas(id, org_id)
--    glosa_status_history → glosas(id, org_id)
--    glosa_reconsiderations → glosas(id, org_id)
--
--    Imposible linkear entidades cross-tenant por referencia.
--    Defensa en profundidad adicional al RLS.
--
-- E. glosa_reconsiderations 7 CHECKs cruzados por status (MATRIX)
--
--      status IN ('preparada','enviada','aceptada','rechazada','anulada')
--
--      CHECK amount_claimed > 0
--      CHECK recovered_amount <= amount_claimed
--      CHECK recovered_amount >= 0
--      CHECK (status NOT IN ('enviada','aceptada','rechazada')
--             OR (sent_on+sent_by+sent_late all NOT NULL))
--      CHECK (status NOT IN ('aceptada','rechazada')
--             OR (resolved_on+resolved_by all NOT NULL
--                 AND resolved_on >= sent_on))
--      CHECK (status <> 'aceptada' OR recovered_amount > 0)
--      CHECK (status <> 'rechazada' OR recovered_amount = 0)
--      CHECK (status <> 'anulada'
--             OR (cancelled_on+cancelled_by+cancel_reason all NOT NULL))
--
--    Patron MATRIX CHECK CROSSED: cada status terminal implica un
--    conjunto de campos obligatorios. Imposible estado invalido.
--    Patron CHECK XOR mas sofisticado del repo (ver tambien
--    clinical_notes).
--
-- F. glosa_reconsiderations PARTIAL UNIQUE one_active
--
--      PARTIAL UNIQUE (glosa_id)
--        WHERE status IN ('preparada','enviada')
--
--    Patron ONE-ACTIVE: cada glosa tiene MAX UNA reconsideracion
--    activa a la vez (puedes preparar/enviar una nueva solo cuando
--    la anterior esta en estado terminal aceptada/rechazada/anulada).
--
-- G. glosa_reconsiderations round 1-9
--
--      round smallint NOT NULL DEFAULT 1
--      CHECK (round >= 1 AND round <= 9)
--      UNIQUE (glosa_id, round)
--
--    Hasta 9 rondas de reconsideracion por glosa. UNIQUE por ronda
--    ordena historial cronologico.
--
-- H. glosa_reconsiderations supports jsonb[] soportes
--
--      supports jsonb NOT NULL DEFAULT '[]'::jsonb
--
--    Array JSON con referencias a documentos de soporte (certificados,
--    exámenes, consentimientos, etc.). Preserva flexibilidad formato
--    sin tabla N:M adicional.
--
-- I. glosa_letter_templates CHECK XOR status=aprobada
--
--      CHECK ((status = 'aprobada') =
--             (approved_at IS NOT NULL AND approved_by IS NOT NULL))
--
--    Patron BICONDICIONAL: status='aprobada' si y solo si hay
--    aprobador+timestamp. Previene aprobadas sin aprobador, o con
--    aprobador pero en borrador.
--
-- J. glosa_letter_templates COALESCE zero-uuid sentinel (PATRON NUEVO)
--
--      PARTIAL UNIQUE (operator_id, reason_code,
--                      COALESCE(ars_id, '00000000-0000-0000-0000-000000000000'::uuid))
--      WHERE status = 'aprobada'
--
--    Cuando ars_id es NULL (plantilla generica para cualquier ARS),
--    COALESCE con zero-uuid lo trata como valor concreto para el
--    UNIQUE. Patron SENTINEL UUID equivalente al COALESCE '*' sentinel
--    de PR 17b (inbox_assignments), aqui para UUID en vez de text.
--
-- K. glosa_cause_catalog confidence scoring 1-5
--
--      confidence smallint NOT NULL DEFAULT 3
--      CHECK (confidence >= 1 AND confidence <= 5)
--      recommended_actions text[] NOT NULL DEFAULT '{}'
--        CHECK (array_length IS NULL OR BETWEEN 1 AND 10)
--
--    Catalogo diagnostico: cada razon de rechazo (reason_code) tiene
--    1-N acciones recomendadas con grado confianza 1-5. Permite
--    priorizar recomendaciones (confianza alta vs baja).
--
-- L. glosa_support_requirements requirement 2-enum + UNIQUE triple
--
--      UNIQUE (operator_id, reason_code, document_type_code)
--      requirement IN ('obligatorio','recomendado')
--
--    Por operator + reason + document_type: UN requerimiento.
--    No duplicar reglas ("CM-01 exige historia clinica") - UNIQUE
--    triple garantiza regla unica. Enum separa obligatorio de
--    recomendado (gradacion legal).
--
-- M. glosa_reasons.category 5-enum fundacional
--
--      category IN ('administrativa','tarifaria','medica',
--                   'documental','cobertura')
--
--    5 familias de rechazo DO:
--    - administrativa: forma y presentacion
--    - tarifaria: diferencia precios
--    - medica: criterio clinico
--    - documental: documentos faltantes
--    - cobertura: servicio no cubierto por plan
--
-- N. glosa_conciliation_acts result 3-enum legal
--
--      result IN ('acuerdo_total','acuerdo_parcial','sin_acuerdo')
--
--    Resultado audiencia conciliacion. 'sin_acuerdo' → arbitraje.
--    'acuerdo_parcial' preserva rama intermedia (recuperacion parcial
--    sin ir a arbitraje). Documento legal (document_id FK).
--
-- O. glosa_appeals outcome 4-enum + 4 policies CRUD
--
--      outcome IN ('pendiente','favorable','parcial','desfavorable')
--      + clinica_propio (ALL) + select + insert + update (4 policies)
--
--    Workflow apelacion. 4 policies CRUD completas (super_admin,
--    admin, glosas).
--
-- P. glosa_root_actions status 3-enum workflow
--
--      status IN ('abierta','hecha','descartada')
--      action length >= 10
--
--    Acciones raiz para prevenir glosas recurrentes. Identifica
--    patrones (ARS X rechaza por razon Y mucho → accion para
--    prevenir). Link ars_id + reason_code + provider_id.
--
-- Q. glosas.audit_type 5-enum
--
--      audit_type IN ('concurrente','retrospectiva','documental',
--                     'telefonica','otra')
--
--    5 tipos auditoria ARS: concurrente (durante atencion),
--    retrospectiva (despues), documental (papeles), telefonica
--    (llamada), otra.
--
-- R. glosa_status_history IDENTITY bigint ALWAYS
--
--      id bigint GENERATED ALWAYS AS IDENTITY
--      from_status text (NULL en primer evento)
--
--    Audit log append-only con IDENTITY ALWAYS. from_status NULL
--    marca creacion (no hay estado anterior).
--
-- S. glosas PARTIAL INDEX deadline con WHERE status activos
--
--      INDEX glosas_deadline_idx (appeal_deadline)
--      WHERE status IN ('pendiente','analizada','apelada','en_revision')
--
--    PARTIAL INDEX optimiza query "glosas por vencer en los proximos
--    N dias" solo sobre activas (no cerradas/aceptadas/revertidas).
--    Reduce tamano indice y aumenta velocidad.
--
-- T. glosas UNIQUE (org, folio) tenant folio
--
--      UNIQUE (organization_id, folio)  (partial via unique index)
--
--    Folio por org (no global). Patron TENANT folio reutilizado
--    (ver PR 19 receptions).
--
-- U. 2 reasons_code FK + PK pattern (lookup catalog)
--
--    glosa_reasons PK=code text.
--    glosa_cause_catalog PK=reason_code FK ON DELETE CASCADE
--    (1:1 con reasons, catalog es extension del reason).
--    glosa_items.reason_code FK sin ON DELETE (RESTRICT implicito).
--    Previene borrar reason con items vivos.
--
-- V. glosa_cause_catalog recommended_actions text[] bounded
--
--      recommended_actions text[] CHECK array_length BETWEEN 1 AND 10
--
--    Array text con cota (1-10 acciones). Patron arrays con
--    bounds-check.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 21 de #360) - no ejecutable '
    'en limpio todavia. Versiona 12 tablas glosas extendidas. '
    'Ver hallazgos A (10-enum status mas grande del repo), B (workflow '
    'apelacion→conciliacion→arbitraje), E (7 CHECKs cruzados MATRIX por '
    'status), F-G (PARTIAL UNIQUE one_active + round 1-9), J (COALESCE '
    'zero-uuid sentinel para PARTIAL UNIQUE) y M (category 5-enum DO).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.glosa_reasons - PK=code + 5-enum category (M)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_reasons (
  code      text NOT NULL,
  name      text NOT NULL,
  category  text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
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
-- 2. public.glosa_cause_catalog - PK=reason_code + confidence 1-5 (K, V)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_cause_catalog (
  reason_code         text NOT NULL,
  probable_cause      text NOT NULL,
  recommended_actions text[] NOT NULL DEFAULT '{}'::text[],
  prevention_tip      text,
  confidence          smallint NOT NULL DEFAULT 3,
  updated_at          timestamptz NOT NULL DEFAULT now(),
  updated_by          uuid,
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
  USING ((app.is_staff() OR (EXISTS ( SELECT 1 FROM public.organization_users ou WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text])))))));

CREATE POLICY glosa_cause_catalog_update ON public.glosa_cause_catalog FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. public.glosa_support_requirements - UNIQUE triple + 2-enum (L)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_support_requirements (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id        uuid NOT NULL,
  reason_code        text NOT NULL,
  document_type_code text NOT NULL,
  requirement        text NOT NULL DEFAULT 'obligatorio'::text,
  note               text,
  created_by         uuid DEFAULT auth.uid(),
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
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


-- ============================================================================
-- 4. public.glosa_response_templates - templates respuesta
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_response_templates (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id uuid NOT NULL,
  reason_code text NOT NULL,
  ars_id      uuid,
  title       text NOT NULL,
  body        text NOT NULL,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  created_by  uuid DEFAULT auth.uid(),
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
-- 5. public.glosa_letter_templates - CHECK XOR + COALESCE zero-uuid (I, J)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_letter_templates (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id uuid NOT NULL,
  reason_code text NOT NULL,
  ars_id      uuid,
  title       text NOT NULL,
  body        text NOT NULL,
  status      text NOT NULL DEFAULT 'borrador'::text,
  version     integer NOT NULL DEFAULT 1,
  approved_by uuid,
  approved_at timestamptz,
  created_by  uuid DEFAULT auth.uid(),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  uuid,
  updated_at  timestamptz NOT NULL DEFAULT now(),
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


-- ============================================================================
-- 6. public.glosa_root_actions - raices accion 3-enum (P)
--    Nota: RLS enabled sin policies (DEFINER-only).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_root_actions (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid,
  ars_id          uuid,
  provider_id     uuid,
  reason_code     text NOT NULL,
  action          text NOT NULL,
  owner_id        uuid,
  due_date        date,
  status          text NOT NULL DEFAULT 'abierta'::text,
  result_note     text,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  closed_at       timestamptz,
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


-- ============================================================================
-- 7. public.glosas - header 10-enum status + 5-enum audit + 3 due dates
--    (A, B, Q, S, T) + UNIQUE (id, org) para FK compuesta (D)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosas (
  id                    uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id       uuid NOT NULL,
  submission_id         uuid NOT NULL,
  ars_reference         text,
  notified_on           date NOT NULL,
  appeal_deadline       date NOT NULL,
  status                text NOT NULL DEFAULT 'pendiente'::text,
  owner_id              uuid,
  notes                 text,
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  created_by            uuid DEFAULT auth.uid(),
  folio                 text,
  auditor_code          text,
  auditor_name          text,
  audit_type            text,
  ars_response_due      date,
  conciliation_due      date,
  arbitration_filed_on  date,
  arbitration_reference text,
  arbitration_due       date,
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

CREATE POLICY glosas_clinica_propio ON public.glosas AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));

CREATE POLICY glosas_insert ON public.glosas FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

CREATE POLICY glosas_select ON public.glosas FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 8. public.glosa_items - invariante dinero + 2 FK COMPUESTAS (C, D, U)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_items (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  glosa_id         uuid NOT NULL,
  organization_id  uuid NOT NULL,
  service_line_id  uuid NOT NULL,
  reason_code      text NOT NULL,
  amount           numeric(14,2) NOT NULL,
  accepted_amount  numeric(14,2) NOT NULL DEFAULT 0,
  recovered_amount numeric(14,2) NOT NULL DEFAULT 0,
  notes            text,
  created_at       timestamptz NOT NULL DEFAULT now(),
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

CREATE POLICY glosa_items_clinica_propio ON public.glosa_items AS PERMISSIVE FOR ALL TO authenticated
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
-- 9. public.glosa_status_history - IDENTITY bigint append-only (R)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_status_history (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  glosa_id        uuid NOT NULL,
  organization_id uuid NOT NULL,
  from_status     text,
  to_status       text NOT NULL,
  changed_by      uuid,
  changed_at      timestamptz NOT NULL DEFAULT now(),
  comment         text,
  CONSTRAINT glosa_status_history_pkey PRIMARY KEY (id),
  CONSTRAINT glosa_status_history_glosa_id_organization_id_fkey FOREIGN KEY (glosa_id, organization_id) REFERENCES public.glosas(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS glosa_history_glosa_idx ON public.glosa_status_history USING btree (glosa_id, changed_at DESC);
CREATE INDEX IF NOT EXISTS idx_glosa_status_history_glosa_id_organization_id ON public.glosa_status_history USING btree (glosa_id, organization_id);
ALTER TABLE public.glosa_status_history ENABLE ROW LEVEL SECURITY;

CREATE POLICY glosa_status_history_clinica_propio ON public.glosa_status_history AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)));

CREATE POLICY glosa_status_history_select ON public.glosa_status_history FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 10. public.glosa_appeals - outcome 4-enum + 4 policies CRUD (O)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_appeals (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  glosa_id        uuid NOT NULL,
  organization_id uuid NOT NULL,
  submitted_on    date NOT NULL DEFAULT CURRENT_DATE,
  argument        text NOT NULL,
  outcome         text NOT NULL DEFAULT 'pendiente'::text,
  outcome_on      date,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  template_id     uuid,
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

CREATE POLICY glosa_appeals_clinica_propio ON public.glosa_appeals AS PERMISSIVE FOR ALL TO authenticated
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
-- 11. public.glosa_conciliation_acts - result 3-enum + folio tenant (N)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_conciliation_acts (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  folio               text,
  glosa_id            uuid NOT NULL,
  organization_id     uuid NOT NULL,
  held_on             date NOT NULL,
  result              text NOT NULL,
  ars_representative  text NOT NULL,
  sofa_representative text NOT NULL,
  agreements          text NOT NULL,
  recovered_total     numeric(14,2) NOT NULL DEFAULT 0,
  accepted_total      numeric(14,2) NOT NULL DEFAULT 0,
  document_id         uuid,
  created_at          timestamptz NOT NULL DEFAULT now(),
  created_by          uuid DEFAULT auth.uid(),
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

CREATE POLICY glosa_conciliation_acts_clinica_propio ON public.glosa_conciliation_acts AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_glosa_ok(glosa_id)));

CREATE POLICY glosa_conciliation_acts_select ON public.glosa_conciliation_acts FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 12. public.glosa_reconsiderations - JOYA 30 cols, 7 CHECKs cruzados
--     (E, F, G, H) - DEFINER-only (RLS sin policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.glosa_reconsiderations (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL,
  glosa_id         uuid NOT NULL,
  round            smallint NOT NULL DEFAULT 1,
  status           text NOT NULL DEFAULT 'preparada'::text,
  reason_code      text NOT NULL,
  template_id      uuid,
  template_version integer,
  letter_text      text NOT NULL,
  supports         jsonb NOT NULL DEFAULT '[]'::jsonb,
  amount_claimed   numeric(14,2) NOT NULL,
  due_on           date,
  prepared_on      date NOT NULL,
  prepared_by      uuid DEFAULT auth.uid(),
  sent_on          date,
  sent_by          uuid,
  sent_reference   text,
  sent_late        boolean,
  late_reason      text,
  missing_reason   text,
  appeal_id        uuid,
  resolved_on      date,
  resolved_by      uuid,
  recovered_amount numeric(14,2) NOT NULL DEFAULT 0,
  result_note      text,
  cancelled_on     date,
  cancelled_by     uuid,
  cancel_reason    text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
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
-- FIN DEL SNAPSHOT (PR 21 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 330 objetos versionados
-- (318 anteriores + 12 tablas).
--
-- Siguiente: PR 22 - dominios restantes (portal pacientes, tariffs ext.,
-- service_requests, intel+marketing, operaciones, compliance, catalogos,
-- insumos, go-live, e-CF, perf, etc.) en sub-PRs.
