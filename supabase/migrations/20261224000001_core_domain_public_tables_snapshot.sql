-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog + pg_get_constraintdef
--                   desde producción. Las 7 tablas ya están aplicadas allí; este archivo las
--                   versiona por primera vez. Comparte el guard de aborto con los pasos previos.
--                   Parte del PR 3.3.b del roadmap de #346.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PASO 3.3.b DEL PR 3) — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261224000001_core_domain_public_tables_snapshot.sql
-- Fecha de captura: 2026-12-24 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3.3.b del roadmap de #346)
-- Precede:
--   20261223_core_app_functions_snapshot.sql           (3.1, main — PR #353)
--   20261223000001_core_app_dependencies_snapshot.sql  (3.2, main — PR #354)
--   20261223000002_core_public_tables_snapshot.sql     (3.3, main — PR #356)
--   20261224000000_core_app_extra_helpers_snapshot.sql (3.2.b, main — PR #357)
--
-- QUÉ ES ESTO
-- -----------
-- Captura las 7 tablas RESTANTES de `public` sobre las que actúan las 23
-- funciones del CORE ya versionadas:
--
--   1. public.clinical_settings         (6 cols, 1 check, 2 FKs, 0 policies)
--   2. public.service_lines             (44 cols, 6 checks, 11 FKs, 5 policies, 26 indexes)
--   3. public.staff_client_access       (3 cols, 0 checks, 2 FKs, 4 policies)
--   4. public.clinical_emergency_access (6 cols, 1 check, 2 FKs, 0 policies)
--   5. public.assistant_scopes          (7 cols, 0 checks, 4 FKs, 1 policy)
--   6. public.capturer_scopes           (9 cols, 0 checks, 5 FKs, 1 policy)
--   7. public.submissions               (47 cols, 9 checks, 13 FKs, 5 policies, 21 indexes)
--
-- Total: 122 columnas, 39 FKs, 17 CHECK, 60 indexes, 16 policies.
--
-- Con este merge, las 14 tablas del inventario CORE quedan versionadas por
-- primera vez.
--
-- POR QUÉ NO SE EJECUTA TODAVÍA
-- -----------------------------
-- 1. Depende de las 23 funciones `app.*` cuyos snapshots tienen guard.
-- 2. Depende de 12 tablas de `public` NO versionadas (ver hallazgo A).
-- 3. Depende de la extensión `pg_trgm` (ver hallazgo D).
-- 4. Las policies referencian 5 funciones `app.*` NO versionadas (hallazgo B).
--
-- El guard de aborto inicial sigue siendo necesario hasta que el PR 3.4
-- (o un sucesor dentro de ETAPA 02) resuelva todas estas dependencias.
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔴 12 TABLAS NUEVAS no versionadas detectadas en las FKs:
--
--      procedures             (service_lines, submissions)
--      tariffs                (service_lines)
--      health_centers         (service_lines, capturer_scopes)
--      claim_statuses         (service_lines)
--      claim_locations        (service_lines)
--      ars                    (submissions)
--      ars_plans              (service_lines, submissions)
--      providers              (assistant_scopes, capturer_scopes, submissions)
--      documents              (submissions × 3)
--      patients               (service_lines)
--      submission_statuses    (submissions)
--      receptions             (submissions)
--
--    El inventario ETAPA 00 reportaba 303 tablas totales; capturamos 14
--    (CORE + dominio). **Faltan 289 tablas.** Las 12 listadas arriba son
--    dependencias DIRECTAS del dominio reclamaciones + clínica y deben
--    priorizarse en ETAPA 02.
--
-- B. 🔴 5 funciones `app.*` NUEVAS detectadas en las policies (suma a las
--    595 ya conocidas de dominio):
--
--      app.i_am_limited_client()         → service_lines_clinica_propio,
--                                          submissions_clinica_propio
--      app.client_submission_ok(uuid)    → service_lines_clinica_propio
--      app.capturer_any()                → service_lines_select
--      app.capturer_submission_ok(uuid)  → service_lines_select, _update
--      app.client_provider_ok(uuid)      → submissions_clinica_propio
--
--    Las 2 primeras implementan la restricción "clínica propia": si el
--    usuario es un client limitado (ve solo un médico), solo accede a
--    reclamaciones de SUS providers/submissions.
--
-- C. 🔑 2 tablas con RLS ENABLED sin POLICIES (defensa en profundidad):
--
--      - clinical_settings
--      - clinical_emergency_access
--
--    Ambas tienen el mismo COMMENT: "[rls: DEFINER-only] Expediente
--    clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical()
--    y app.role_for_org(). RLS enabled sin policy es intencional (defensa
--    en profundidad: aún si una RPC se escribiera mal, la tabla no se
--    expone directamente)."
--
--    Esto significa que `app.can_clinical()` es OTRA función del CORE no
--    versionada (ni en nuestros snapshots ni mencionada en los inventarios
--    previos). Agregar al roadmap: PR correctivo P0 para capturarla.
--
-- D. 🔑 service_lines usa extensión `pg_trgm` (gin_trgm_ops index) para
--    búsqueda trigram en patient_name. Añade dependencia al db reset.
--
-- E. 🔑 service_lines.amount es un DEFAULT CALCULADO (no GENERATED):
--
--      amount numeric(14,2) DEFAULT round((quantity * unit_amount), 2)
--
--    Se setea al INSERT con el valor calculado pero puede ser overridden.
--    Semánticamente es "sugerencia inicial" no "invariante calculado".
--
-- F. 🔑 FKs COMPUESTAS con organization_id (patrón multitenant):
--
--      service_lines → submissions(id, organization_id)
--      submissions   → providers(id, organization_id)
--      submissions   → receptions(id, organization_id)
--
--    Bloquea cruce accidental entre organizations: aún con el id correcto,
--    si el organization_id no coincide la FK rechaza. Patrón a replicar.
--
-- G. 🔑 2 policies RESTRICTIVE (no PERMISSIVE):
--
--      service_lines_clinica_propio  (restrictive, FOR ALL)
--      submissions_clinica_propio     (restrictive, FOR ALL)
--
--    Se ANDean con las permissive (no las reemplazan). Si el usuario pasa
--    la permissive PERO falla la restrictive, no accede. Patrón "cerrojo
--    adicional sobre lo ya autorizado".
--
-- H. 🔑 service_lines tiene índice EXPRESSION con normalización:
--
--      regexp_replace(lower(trim(coalesce(member_number, ''))), '[^0-9a-z]', '', 'g')
--
--    Antiduplicación de reclamaciones: busca duplicados aunque el número
--    de afiliado venga con guiones/espacios/mayúsculas distintas.
--
-- I. 🔑 submissions tiene 3 constraints UNIQUE que juntos blindan la
--    identidad lógica de una radicación:
--
--      - (id, organization_id)          multitenant safety
--      - (organization_id, folio)       folio único por org
--      - (provider_id, ars_id, period, sequence)  identidad de negocio
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada mientras los pasos 3.4 no estén listos.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-24, paso 3.3.b del PR 3) — no ejecutable '
    'en limpio todavía. Dependencias no versionadas: 12 tablas public, 5 '
    'funciones app.* (más las 595 ya conocidas), extensión pg_trgm. '
    'Ver #346 para el roadmap completo.';
end $$;


-- ============================================================================
-- 1. public.clinical_settings  (6 cols, DEFINER-only)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_settings (
  organization_id uuid NOT NULL,
  mode            text NOT NULL DEFAULT 'desactivada'::text,
  require_mfa     boolean NOT NULL DEFAULT false,
  legal_ack       text,
  set_by          uuid,
  set_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinical_settings_pkey PRIMARY KEY (organization_id),
  CONSTRAINT clinical_settings_mode_check CHECK (mode = ANY (ARRAY['desactivada'::text, 'prueba'::text, 'activa'::text])),
  CONSTRAINT clinical_settings_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT clinical_settings_set_by_fkey FOREIGN KEY (set_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

COMMENT ON TABLE public.clinical_settings IS
  '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';

ALTER TABLE public.clinical_settings ENABLE ROW LEVEL SECURITY;
-- Sin POLICY (DEFINER-only).


-- ============================================================================
-- 2. public.service_lines  (44 cols, 6 checks, 11 FKs, 5 policies, 26 idx)
--    Nota: FKs a tablas NO versionadas se incluyen tal cual; el guard
--    previene ejecución hasta que esas tablas se agreguen.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_lines (
  id                       uuid NOT NULL DEFAULT gen_random_uuid(),
  submission_id            uuid NOT NULL,
  organization_id          uuid NOT NULL,
  service_date             date NOT NULL,
  patient_name             text NOT NULL,
  patient_doc              text,
  member_number            text,
  authorization_number     text,
  procedure_id             uuid NOT NULL,
  quantity                 numeric(10,2) NOT NULL DEFAULT 1,
  unit_amount              numeric(14,2) NOT NULL,
  amount                   numeric(14,2) DEFAULT round((quantity * unit_amount), 2),
  tariff_id                uuid,
  tariff_amount            numeric(14,2),
  notes                    text,
  created_at               timestamptz NOT NULL DEFAULT now(),
  updated_at               timestamptz NOT NULL DEFAULT now(),
  created_by               uuid DEFAULT auth.uid(),
  claim_folio              text,
  claim_status             text NOT NULL DEFAULT 'capturada'::text,
  status_changed_at        timestamptz NOT NULL DEFAULT now(),
  location_code            text NOT NULL DEFAULT 'consultorio'::text,
  custodian_id             uuid,
  custodian_label          text,
  care_mode                text,
  clinic_name              text,
  contracted               boolean NOT NULL DEFAULT false,
  amount_ok                boolean NOT NULL DEFAULT false,
  service_name_snapshot    text,
  simon_code_snapshot      text,
  cups_code_snapshot       text,
  contract_ref_snapshot    text,
  tariff_valid_from        date,
  tariff_valid_to          date,
  updated_by               uuid,
  contract_override_reason text,
  contract_override_by     uuid,
  captured_via             text NOT NULL DEFAULT 'manual'::text,
  authorization_date       date,
  center_id                uuid,
  patient_id               uuid,
  plan_id                  uuid,
  billing_channel          text NOT NULL DEFAULT 'directo'::text,
  requires_dx_review       boolean NOT NULL DEFAULT false,
  CONSTRAINT service_lines_pkey PRIMARY KEY (id),
  CONSTRAINT service_lines_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT service_lines_billing_channel_check CHECK (billing_channel = ANY (ARRAY['directo'::text, 'via_clinica'::text])),
  CONSTRAINT service_lines_care_mode_chk CHECK ((care_mode IS NULL) OR (care_mode = ANY (ARRAY['ambulatorio'::text, 'emergencia'::text, 'internamiento'::text, 'consultorio'::text, 'hospitalizacion'::text, 'cirugia'::text, 'uci'::text]))),
  CONSTRAINT service_lines_patient_doc_check CHECK ((patient_doc IS NULL) OR (patient_doc ~ '^\d{11}$'::text)),
  CONSTRAINT service_lines_patient_name_check CHECK (length(TRIM(BOTH FROM patient_name)) >= 3),
  CONSTRAINT service_lines_quantity_check CHECK (quantity > (0)::numeric),
  CONSTRAINT service_lines_unit_amount_check CHECK (unit_amount >= (0)::numeric)
);

COMMENT ON COLUMN public.service_lines.billing_channel IS
  'Canal de cobro: directo = SoFa radica ante la ARS; via_clinica = la clínica cobra y paga al médico';

-- FKs externas (tablas no versionadas en este snapshot):
ALTER TABLE public.service_lines
  ADD CONSTRAINT service_lines_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE SET NULL,
  ADD CONSTRAINT service_lines_claim_status_fkey FOREIGN KEY (claim_status) REFERENCES public.claim_statuses(code),
  ADD CONSTRAINT service_lines_contract_override_by_fkey FOREIGN KEY (contract_override_by) REFERENCES public.profiles(id),
  ADD CONSTRAINT service_lines_custodian_id_fkey FOREIGN KEY (custodian_id) REFERENCES public.profiles(id),
  ADD CONSTRAINT service_lines_location_code_fkey FOREIGN KEY (location_code) REFERENCES public.claim_locations(code),
  ADD CONSTRAINT service_lines_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL,
  ADD CONSTRAINT service_lines_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  ADD CONSTRAINT service_lines_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  ADD CONSTRAINT service_lines_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE CASCADE,
  ADD CONSTRAINT service_lines_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE RESTRICT,
  ADD CONSTRAINT service_lines_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

CREATE INDEX IF NOT EXISTS service_lines_submission_idx ON public.service_lines USING btree (submission_id);
CREATE INDEX IF NOT EXISTS service_lines_org_idx ON public.service_lines USING btree (organization_id);
CREATE INDEX IF NOT EXISTS service_lines_dup_idx ON public.service_lines USING btree (member_number, service_date, procedure_id);
CREATE INDEX IF NOT EXISTS service_lines_auth_idx ON public.service_lines USING btree (authorization_number) WHERE (authorization_number IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_patient_trgm_idx ON public.service_lines USING gin (patient_name public.gin_trgm_ops);  -- requiere pg_trgm
CREATE INDEX IF NOT EXISTS service_lines_procedure_id_fk_idx ON public.service_lines USING btree (procedure_id);
CREATE INDEX IF NOT EXISTS service_lines_tariff_id_fk_idx ON public.service_lines USING btree (tariff_id);
CREATE UNIQUE INDEX IF NOT EXISTS service_lines_claim_folio_uq ON public.service_lines USING btree (claim_folio) WHERE (claim_folio IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_claim_status_idx ON public.service_lines USING btree (organization_id, claim_status);
CREATE INDEX IF NOT EXISTS service_lines_claim_status_fk_idx ON public.service_lines USING btree (claim_status);
CREATE INDEX IF NOT EXISTS service_lines_custodian_idx ON public.service_lines USING btree (custodian_id);
CREATE INDEX IF NOT EXISTS service_lines_location_idx ON public.service_lines USING btree (location_code);
CREATE INDEX IF NOT EXISTS service_lines_updated_by_idx ON public.service_lines USING btree (updated_by);
CREATE INDEX IF NOT EXISTS service_lines_override_by_idx ON public.service_lines USING btree (contract_override_by);
CREATE INDEX IF NOT EXISTS service_lines_plan_ix ON public.service_lines USING btree (plan_id) WHERE (plan_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_center_ix ON public.service_lines USING btree (center_id) WHERE (center_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_patient_ix ON public.service_lines USING btree (patient_id) WHERE (patient_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_lines_dup_lookup_idx ON public.service_lines USING btree (organization_id, member_number, service_date);
CREATE INDEX IF NOT EXISTS service_lines_dup_auth_date_idx ON public.service_lines USING btree (organization_id, authorization_date);
CREATE INDEX IF NOT EXISTS service_lines_dup_auth_number_idx ON public.service_lines USING btree (organization_id, authorization_number);
CREATE INDEX IF NOT EXISTS service_lines_duplicate_probe_idx ON public.service_lines USING btree (organization_id, regexp_replace(lower(TRIM(BOTH FROM COALESCE(member_number, ''::text))), '[^0-9a-z]'::text, ''::text, 'g'::text), service_date, authorization_date) WHERE ((NULLIF(TRIM(BOTH FROM COALESCE(member_number, ''::text)), ''::text) IS NOT NULL) AND (authorization_date IS NOT NULL));
CREATE INDEX IF NOT EXISTS idx_service_lines_via_clinica ON public.service_lines USING btree (organization_id, billing_channel) WHERE (billing_channel = 'via_clinica'::text);
CREATE INDEX IF NOT EXISTS ix_service_lines_dx_review ON public.service_lines USING btree (organization_id) WHERE (requires_dx_review = true);
CREATE INDEX IF NOT EXISTS idx_service_lines_submission_id_organization_id ON public.service_lines USING btree (submission_id, organization_id);

ALTER TABLE public.service_lines ENABLE ROW LEVEL SECURITY;

CREATE POLICY service_lines_select ON public.service_lines FOR SELECT TO authenticated
  USING ((organization_id IN (SELECT app.visible_org_ids()))
      OR ((SELECT app.capturer_any()) AND app.capturer_submission_ok(submission_id)));  -- app.capturer_any, app.capturer_submission_ok: no versionadas
CREATE POLICY service_lines_insert ON public.service_lines FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
           OR app.can(organization_id, ARRAY['client'::text]));
CREATE POLICY service_lines_update ON public.service_lines FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
      OR app.can(organization_id, ARRAY['client'::text])
      OR app.capturer_submission_ok(submission_id))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
           OR app.can(organization_id, ARRAY['client'::text])
           OR app.capturer_submission_ok(submission_id));
CREATE POLICY service_lines_delete ON public.service_lines FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'client'::text]));

-- Policy RESTRICTIVE (se ANDea con las permissive)
CREATE POLICY service_lines_clinica_propio ON public.service_lines AS RESTRICTIVE FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_submission_ok(submission_id))  -- no versionadas
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_submission_ok(submission_id));


-- ============================================================================
-- 3. public.staff_client_access  (3 cols, 2 FKs, 4 policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.staff_client_access (
  user_id       uuid NOT NULL,
  client_org_id uuid NOT NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT staff_client_access_pkey PRIMARY KEY (user_id, client_org_id),
  CONSTRAINT staff_client_access_client_org_id_fkey FOREIGN KEY (client_org_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT staff_client_access_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);

COMMENT ON TABLE public.staff_client_access IS
  'Opcional. Si un miembro del staff tiene filas aqui, solo ve esos clientes. Sin filas = ve todos los clientes de su operador.';

CREATE INDEX IF NOT EXISTS staff_client_access_org_idx ON public.staff_client_access USING btree (client_org_id);

ALTER TABLE public.staff_client_access ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_client_access_select ON public.staff_client_access FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid())) OR (SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));
CREATE POLICY staff_client_access_insert ON public.staff_client_access FOR INSERT TO authenticated
  WITH CHECK ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));
CREATE POLICY staff_client_access_update ON public.staff_client_access FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));
CREATE POLICY staff_client_access_delete ON public.staff_client_access FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 4. public.clinical_emergency_access  (6 cols, 1 check, 2 FKs, DEFINER-only)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinical_emergency_access (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  reason          text NOT NULL,
  granted_at      timestamptz NOT NULL DEFAULT now(),
  expires_at      timestamptz NOT NULL,
  CONSTRAINT clinical_emergency_access_pkey PRIMARY KEY (id),
  CONSTRAINT clinical_emergency_access_reason_check CHECK (length(TRIM(BOTH FROM reason)) >= 20),
  CONSTRAINT clinical_emergency_access_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT clinical_emergency_access_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE RESTRICT
);

COMMENT ON TABLE public.clinical_emergency_access IS
  '[rls: DEFINER-only] Expediente clinico. Acceso via RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aun si una RPC se escribiera mal, la tabla no se expone directamente).';

CREATE INDEX IF NOT EXISTS clinical_emergency_user_ix ON public.clinical_emergency_access USING btree (user_id, organization_id, expires_at DESC);
CREATE INDEX IF NOT EXISTS idx_clinical_emergency_access_organization_id ON public.clinical_emergency_access USING btree (organization_id);

ALTER TABLE public.clinical_emergency_access ENABLE ROW LEVEL SECURITY;
-- Sin POLICY (DEFINER-only).


-- ============================================================================
-- 5. public.assistant_scopes  (7 cols, 4 FKs, 1 policy)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.assistant_scopes (
  user_id         uuid NOT NULL,
  provider_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  can_flow        boolean NOT NULL DEFAULT true,
  can_hc          boolean NOT NULL DEFAULT false,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT assistant_scopes_pkey PRIMARY KEY (user_id, provider_id),
  CONSTRAINT assistant_scopes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT assistant_scopes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT assistant_scopes_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,  -- providers: NO versionada
  CONSTRAINT assistant_scopes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_assistant_scopes_user ON public.assistant_scopes USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_assistant_scopes_organization_id ON public.assistant_scopes USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_assistant_scopes_provider_id ON public.assistant_scopes USING btree (provider_id);

ALTER TABLE public.assistant_scopes ENABLE ROW LEVEL SECURITY;

-- roles=NULL: aplica a todos los DB roles; auth.uid() cierra a anon
CREATE POLICY assistant_scopes_select ON public.assistant_scopes FOR SELECT
  USING ((user_id = (SELECT auth.uid()))
      OR (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'operations'::text]))));


-- ============================================================================
-- 6. public.capturer_scopes  (9 cols, 5 FKs, 1 policy)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.capturer_scopes (
  user_id         uuid NOT NULL,
  provider_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  can_book        boolean NOT NULL DEFAULT true,
  can_whatsapp    boolean NOT NULL DEFAULT false,
  can_payments    boolean NOT NULL DEFAULT false,
  center_id       uuid,
  CONSTRAINT capturer_scopes_pkey PRIMARY KEY (user_id, provider_id),
  CONSTRAINT capturer_scopes_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,  -- NO versionada
  CONSTRAINT capturer_scopes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT capturer_scopes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT capturer_scopes_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,  -- NO versionada
  CONSTRAINT capturer_scopes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS capturer_scopes_provider_idx ON public.capturer_scopes USING btree (provider_id);
CREATE INDEX IF NOT EXISTS capturer_scopes_org_idx ON public.capturer_scopes USING btree (organization_id);
CREATE INDEX IF NOT EXISTS capturer_scopes_created_by_idx ON public.capturer_scopes USING btree (created_by);
CREATE INDEX IF NOT EXISTS idx_capturer_scopes_user ON public.capturer_scopes USING btree (user_id);
CREATE INDEX IF NOT EXISTS idx_capturer_scopes_center_id ON public.capturer_scopes USING btree (center_id);

ALTER TABLE public.capturer_scopes ENABLE ROW LEVEL SECURITY;

CREATE POLICY capturer_scopes_select ON public.capturer_scopes FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid()))
      OR (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'operations'::text]))));


-- ============================================================================
-- 7. public.submissions  (47 cols, 9 checks, 13 FKs, 5 policies, 21 idx)
--    Radicación = desglose de servicios prestados en un período ante una ARS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submissions (
  id                        uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id           uuid NOT NULL,
  provider_id               uuid NOT NULL,
  ars_id                    uuid NOT NULL,
  plan_id                   uuid,
  period                    date NOT NULL,
  sequence                  smallint NOT NULL DEFAULT 1,
  folio                     text,
  status                    text NOT NULL DEFAULT 'borrador'::text,
  reception_id              uuid,
  ncf                       text,
  invoice_date              date,
  ars_receipt_number        text,
  submitted_on              date,
  submitted_by              uuid,
  notes                     text,
  created_at                timestamptz NOT NULL DEFAULT now(),
  updated_at                timestamptz NOT NULL DEFAULT now(),
  created_by                uuid DEFAULT auth.uid(),
  fiscal_invoice_number     text,
  fiscal_amount             numeric(14,2),
  accountant_name           text,
  fiscal_requested_on       date,
  fiscal_received_on        date,
  fiscal_document_id        uuid,
  fiscal_exception_expected numeric(14,2),
  fiscal_exception_amount   numeric(14,2),
  fiscal_exception_reason   text,
  fiscal_exception_by       uuid,
  fiscal_exception_at       timestamptz,
  delivery_method           text,
  delivery_batch            text,
  delivery_evidence_id      uuid,
  sent_on                   date,
  sent_by                   uuid,
  sent_via                  text,
  sent_tracking             text,
  sent_evidence_id          uuid,
  parent_submission_id      uuid,
  is_complementary          boolean NOT NULL DEFAULT false,
  ecf_security_code         text,
  ecf_signed_on             date,
  ecf_dgii_status           text,
  ecf_checked_on            date,
  period_from               date,
  legal_retention_amount    numeric(14,2) NOT NULL DEFAULT 0,
  legal_retention_notes     text,
  CONSTRAINT submissions_pkey PRIMARY KEY (id),
  CONSTRAINT submissions_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT submissions_organization_id_folio_key UNIQUE (organization_id, folio),
  CONSTRAINT submissions_provider_id_ars_id_period_sequence_key UNIQUE (provider_id, ars_id, period, sequence),
  CONSTRAINT submissions_delivery_method_chk CHECK ((delivery_method IS NULL) OR (delivery_method = ANY (ARRAY['plataforma'::text, 'fisico'::text, 'correo'::text, 'otro'::text]))),
  CONSTRAINT submissions_ecf_status_check CHECK ((ecf_dgii_status IS NULL) OR (ecf_dgii_status = ANY (ARRAY['en_proceso'::text, 'aceptado'::text, 'aceptado_condicional'::text, 'rechazado'::text]))),
  CONSTRAINT submissions_fiscal_amount_check CHECK ((fiscal_amount IS NULL) OR (fiscal_amount > (0)::numeric)),
  CONSTRAINT submissions_legal_retention_amount_check CHECK (legal_retention_amount >= (0)::numeric),
  CONSTRAINT submissions_ncf_check CHECK ((ncf IS NULL) OR (ncf ~ '^(B\d{10}|E\d{12})$'::text)),
  CONSTRAINT submissions_period_check CHECK (period = (date_trunc('month'::text, (period)::timestamp with time zone))::date),
  CONSTRAINT submissions_period_from_ck CHECK ((period_from IS NULL) OR ((period_from = (date_trunc('month'::text, (period_from)::timestamp with time zone))::date) AND (period_from < period))),
  CONSTRAINT submissions_sequence_check CHECK ((sequence >= 1) AND (sequence <= 9)),
  CONSTRAINT submissions_submitted_chk CHECK ((status <> ALL (ARRAY['radicada'::text, 'en_auditoria_ars'::text])) OR ((submitted_on IS NOT NULL) AND (ars_receipt_number IS NOT NULL) AND (ncf IS NOT NULL)))
);

COMMENT ON TABLE public.submissions IS
  'Radicación = desglose de los servicios prestados en el período por un prestador ante una ARS.';

-- FKs externas (todas las referencian tablas no versionadas excepto profiles, organizations):
ALTER TABLE public.submissions
  ADD CONSTRAINT submissions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  ADD CONSTRAINT submissions_delivery_evidence_id_fkey FOREIGN KEY (delivery_evidence_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  ADD CONSTRAINT submissions_fiscal_document_id_fkey FOREIGN KEY (fiscal_document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  ADD CONSTRAINT submissions_fiscal_exception_by_fkey FOREIGN KEY (fiscal_exception_by) REFERENCES public.profiles(id),
  ADD CONSTRAINT submissions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  ADD CONSTRAINT submissions_parent_submission_id_fkey FOREIGN KEY (parent_submission_id) REFERENCES public.submissions(id) ON DELETE RESTRICT,
  ADD CONSTRAINT submissions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id),
  ADD CONSTRAINT submissions_provider_id_organization_id_fkey FOREIGN KEY (provider_id, organization_id) REFERENCES public.providers(id, organization_id) ON DELETE RESTRICT,
  ADD CONSTRAINT submissions_reception_id_organization_id_fkey FOREIGN KEY (reception_id, organization_id) REFERENCES public.receptions(id, organization_id) ON DELETE SET NULL (reception_id),
  ADD CONSTRAINT submissions_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.profiles(id),
  ADD CONSTRAINT submissions_sent_evidence_id_fkey FOREIGN KEY (sent_evidence_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  ADD CONSTRAINT submissions_status_fkey FOREIGN KEY (status) REFERENCES public.submission_statuses(code),
  ADD CONSTRAINT submissions_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id);

CREATE INDEX IF NOT EXISTS submissions_org_period_idx ON public.submissions USING btree (organization_id, period DESC);
CREATE INDEX IF NOT EXISTS submissions_ars_idx ON public.submissions USING btree (ars_id, status);
CREATE INDEX IF NOT EXISTS submissions_status_idx ON public.submissions USING btree (status);
CREATE INDEX IF NOT EXISTS submissions_submitted_idx ON public.submissions USING btree (submitted_on) WHERE (submitted_on IS NOT NULL);
CREATE INDEX IF NOT EXISTS submissions_plan_id_fk_idx ON public.submissions USING btree (plan_id);
CREATE INDEX IF NOT EXISTS submissions_submitted_by_fk_idx ON public.submissions USING btree (submitted_by);
CREATE INDEX IF NOT EXISTS submissions_fiscal_doc_idx ON public.submissions USING btree (fiscal_document_id);
CREATE INDEX IF NOT EXISTS submissions_fiscal_exc_by_idx ON public.submissions USING btree (fiscal_exception_by);
CREATE INDEX IF NOT EXISTS submissions_delivery_ev_idx ON public.submissions USING btree (delivery_evidence_id);
CREATE INDEX IF NOT EXISTS submissions_parent_idx ON public.submissions USING btree (parent_submission_id);
CREATE INDEX IF NOT EXISTS submissions_sent_by_idx ON public.submissions USING btree (sent_by);
CREATE INDEX IF NOT EXISTS submissions_sent_evidence_idx ON public.submissions USING btree (sent_evidence_id);
CREATE UNIQUE INDEX IF NOT EXISTS submissions_org_ecf_ncf_uidx ON public.submissions USING btree (organization_id, ncf) WHERE (ncf ~~ 'E%'::text);
CREATE INDEX IF NOT EXISTS idx_submissions_org_status ON public.submissions USING btree (organization_id, status);
CREATE INDEX IF NOT EXISTS idx_submissions_ars_period ON public.submissions USING btree (ars_id, period);
CREATE INDEX IF NOT EXISTS idx_submissions_provider_id_organization_id ON public.submissions USING btree (provider_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_submissions_reception_id_organization_id ON public.submissions USING btree (reception_id, organization_id);

ALTER TABLE public.submissions ENABLE ROW LEVEL SECURITY;

CREATE POLICY submissions_select ON public.submissions FOR SELECT TO authenticated
  USING ((organization_id IN (SELECT app.visible_org_ids()))
      OR (provider_id IN (SELECT app.capturer_providers())));
CREATE POLICY submissions_insert ON public.submissions FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
           OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text)));
CREATE POLICY submissions_update ON public.submissions FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
      OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text)))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text])
           OR (app.can(organization_id, ARRAY['client'::text]) AND (status = 'borrador'::text)));
CREATE POLICY submissions_delete ON public.submissions FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]) AND (status = 'borrador'::text));

-- RESTRICTIVE:
CREATE POLICY submissions_clinica_propio ON public.submissions AS RESTRICTIVE FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id))  -- no versionadas
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id));


-- ============================================================================
-- FIN DEL SNAPSHOT (PASO 3.3.b DEL PR 3)
-- ============================================================================
-- Con este merge, las 14 tablas del inventario CORE quedan versionadas.
-- El PR 3.4 debe (o replanteo a ETAPA 02):
--   - Añadir CREATE EXTENSION IF NOT EXISTS pgcrypto, pg_trgm
--   - Mover 20261224000000 (3.2.b) a antes de 20261223000002 (3.3) para
--     que las policies que llaman is_active_user y can_operator encuentren
--     la función ya creada
--   - Capturar las 12 tablas de dominio nuevas detectadas aquí
--   - Capturar las 5 funciones app.* nuevas detectadas aquí + can_clinical
--   - Remover los 5 guards de aborto en orden topológico correcto
--
-- Alternativa recomendada: cerrar PR 3 aquí y arrancar ETAPA 02 por capas.
