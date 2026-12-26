-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog.
--                   22 tablas compliance + audit + roles + accesos.
--                   Parte de ETAPA 02 (#360), PR 25.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 25 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 22 TABLAS:
--   access review (2): access_reviews, access_review_items
--   audit general (2): audit_log, app_diagnostics_log
--   legal audit (2): legal_audit_reviews, legal_audit_settings
--   QA/disaster (2): backup_drills, data_resets
--   storage/documents (3): client_storage_limits, client_document_ars, client_document_reviews
--   user admin (5): user_access_repair_audit, user_admin_log, user_requests,
--                   user_connection_days, user_training_progress
--   roles/capacidades (4): role_capabilities, role_menu, role_menu_versions, role_modules
--   core (2): validation_runs, rpc_idempotency
--
-- HALLAZGOS DESTACADOS:
-- A. audit_log.operation CHECK TOLERANTE (PATRON NUEVO):
--    operation IN ('INSERT','UPDATE','DELETE') OR match '^[A-Z][A-Z0-9_]{2,63}$'
--    (permite operations custom tipo APPROVE, PUBLISH, EMERGENCY_ACCESS)
-- B. rpc_idempotency 4 DENY policies + 1 READ selectiva (PATRON DENY-ALL):
--    insert/update/delete DENY (false) desde cliente, solo INSERT desde
--    DEFINER. READ = propio + admins. Previene race conditions.
-- C. user_requests PARTIAL UNIQUE lower(email) WHERE status='pendiente'
--    (max 1 solicitud pendiente por email, sin bloquear re-solicitudes
--    luego de aprobada/rechazada)
-- D. role_capabilities 4 flags boolean (can_view/create/edit/approve) +
--    requires_mfa + risk_level 4-enum (low/medium/high/critical) +
--    training_required + training_version
-- E. user_access_repair_audit CHECK reason length >= 12 (justificacion
--    obligatoria para repair administrativo)
-- F. user_connection_days active_minutes CHECK 0-1440 (24h bounds, imposible
--    minutos imposibles)
-- G. user_training_progress 3-PK (user_id, role_code, training_key) +
--    status 4-enum pending/in_progress/completed/expired + version
-- H. client_storage_limits CHECK 1-10GB (limit_mb 1-10000000, 10TB top)
-- I. legal_audit_reviews UNIQUE (service_line_id) = max 1 review por linea
--    + reason 3-enum (alto_valor/aleatoria/manual) + status 3-enum
-- J. validation_runs FK COMPUESTA submissions(id,org_id) tenant-safe
-- K. role_menu PK (operator_id, role_code, route) - menu RBAC por operador
-- L. 13 tablas DEFINER-only (dominio PII + acceso + storage sensibles)

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 25 de #360) - no ejecutable. '
    '22 tablas compliance/audit/roles. Ver hallazgos A (CHECK TOLERANTE '
    'regex PATRON NUEVO), B (DENY-ALL policies PATRON NUEVO), C (PARTIAL '
    'UNIQ pending por email), D (role_capabilities 4 flags), L (13 DEFINER).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. access_reviews - UNIQUE quarter + 2. access_review_items
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.access_reviews (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  quarter      text NOT NULL,
  started_by   uuid,
  started_at   timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  completed_by uuid,
  CONSTRAINT access_reviews_pkey PRIMARY KEY (id),
  CONSTRAINT access_reviews_quarter_key UNIQUE (quarter),
  CONSTRAINT access_reviews_completed_by_fkey FOREIGN KEY (completed_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT access_reviews_started_by_fkey FOREIGN KEY (started_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.access_reviews ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.access_reviews IS '[rls: DEFINER-only] Auditoria de accesos y revisiones trimestrales. Acceso via RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorizacion).';


CREATE TABLE IF NOT EXISTS public.access_review_items (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  review_id       uuid NOT NULL,
  user_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  role_code       text NOT NULL,
  full_name       text,
  email           text,
  last_sign_in    timestamptz,
  decision        text,
  note            text,
  decided_by      uuid,
  decided_at      timestamptz,
  CONSTRAINT access_review_items_pkey PRIMARY KEY (id),
  CONSTRAINT access_review_items_review_id_user_id_organization_id_key UNIQUE (review_id, user_id, organization_id),
  CONSTRAINT access_review_items_decision_check CHECK ((decision = ANY (ARRAY['mantener'::text, 'quitar'::text]))),
  CONSTRAINT access_review_items_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT access_review_items_review_id_fkey FOREIGN KEY (review_id) REFERENCES public.access_reviews(id) ON DELETE CASCADE
);
ALTER TABLE public.access_review_items ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.access_review_items IS '[rls: DEFINER-only] Auditoria de accesos y revisiones trimestrales. Acceso via RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorizacion).';


-- ============================================================================
-- 3. audit_log - CHECK TOLERANTE enum|regex + 4. app_diagnostics_log
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.audit_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  occurred_at     timestamptz NOT NULL DEFAULT now(),
  user_id         uuid,
  organization_id uuid,
  table_name      text NOT NULL,
  record_id       text,
  operation       text NOT NULL,
  old_values      jsonb,
  new_values      jsonb,
  CONSTRAINT audit_log_pkey PRIMARY KEY (id),
  CONSTRAINT audit_log_operation_check CHECK (((operation = ANY (ARRAY['INSERT'::text, 'UPDATE'::text, 'DELETE'::text])) OR (operation ~ '^[A-Z][A-Z0-9_]{2,63}$'::text)))
);
CREATE INDEX IF NOT EXISTS audit_log_org_idx ON public.audit_log USING btree (organization_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS audit_log_record_idx ON public.audit_log USING btree (table_name, record_id);
ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY audit_log_select ON public.audit_log FOR SELECT TO authenticated
  USING ((( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text]) AS is_staff) AND ((organization_id IS NULL) OR (organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (organization_id IN ( SELECT app.my_operator_ids() AS my_operator_ids)))));


CREATE TABLE IF NOT EXISTS public.app_diagnostics_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  created_at      timestamptz NOT NULL DEFAULT now(),
  user_id         uuid NOT NULL,
  email           text,
  role_code       text,
  organization_id uuid,
  aal             text,
  route           text,
  event_type      text NOT NULL,
  table_name      text,
  message         text NOT NULL,
  details         jsonb,
  CONSTRAINT app_diagnostics_log_pkey PRIMARY KEY (id),
  CONSTRAINT app_diagnostics_log_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS app_diagnostics_log_created_idx ON public.app_diagnostics_log USING btree (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_app_diagnostics_log_user_id ON public.app_diagnostics_log USING btree (user_id);
ALTER TABLE public.app_diagnostics_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY app_diagnostics_log_insert ON public.app_diagnostics_log FOR INSERT TO authenticated WITH CHECK ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY app_diagnostics_log_select ON public.app_diagnostics_log FOR SELECT TO authenticated USING (app.is_staff(ARRAY['super_admin'::text]));


-- ============================================================================
-- 5-6. legal_audit_reviews + legal_audit_settings - DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.legal_audit_reviews (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  service_line_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  provider_id     uuid,
  reason          text NOT NULL,
  status          text NOT NULL DEFAULT 'pendiente'::text,
  checks          jsonb,
  omissions       text[] NOT NULL DEFAULT '{}'::text[],
  note            text,
  selected_at     timestamptz NOT NULL DEFAULT now(),
  reviewed_at     timestamptz,
  reviewed_by     uuid,
  CONSTRAINT legal_audit_reviews_pkey PRIMARY KEY (id),
  CONSTRAINT legal_audit_reviews_service_line_id_key UNIQUE (service_line_id),
  CONSTRAINT legal_audit_reviews_reason_check CHECK ((reason = ANY (ARRAY['alto_valor'::text, 'aleatoria'::text, 'manual'::text]))),
  CONSTRAINT legal_audit_reviews_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'conforme'::text, 'con_omisiones'::text]))),
  CONSTRAINT legal_audit_reviews_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT legal_audit_reviews_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT legal_audit_reviews_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT legal_audit_reviews_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_legal_audit_reviews_provider_id ON public.legal_audit_reviews USING btree (provider_id);
CREATE INDEX IF NOT EXISTS legal_audit_reviews_ix ON public.legal_audit_reviews USING btree (organization_id, status, provider_id);
ALTER TABLE public.legal_audit_reviews ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.legal_audit_reviews IS '[rls: DEFINER-only] Auditoria legal (reviews, settings). Acceso via RPCs legal_audit_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.legal_audit_settings (
  organization_id uuid NOT NULL,
  active          boolean NOT NULL DEFAULT false,
  high_value_from numeric(14,2) NOT NULL DEFAULT 10000,
  random_pct      smallint NOT NULL DEFAULT 10,
  updated_by      uuid,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT legal_audit_settings_pkey PRIMARY KEY (organization_id),
  CONSTRAINT legal_audit_settings_high_value_from_check CHECK ((high_value_from >= (0)::numeric)),
  CONSTRAINT legal_audit_settings_random_pct_check CHECK (((random_pct >= 1) AND (random_pct <= 100))),
  CONSTRAINT legal_audit_settings_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT legal_audit_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.legal_audit_settings ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.legal_audit_settings IS '[rls: DEFINER-only] Auditoria legal (reviews, settings). Acceso via RPCs legal_audit_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 7. backup_drills + 8. data_resets
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.backup_drills (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  done_on    date NOT NULL,
  kind       text NOT NULL,
  result     text NOT NULL,
  note       text,
  done_by    uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT backup_drills_pkey PRIMARY KEY (id),
  CONSTRAINT backup_drills_kind_check CHECK ((kind = ANY (ARRAY['respaldo_descargado'::text, 'restauracion_prueba'::text, 'pitr_verificado'::text]))),
  CONSTRAINT backup_drills_result_check CHECK ((result = ANY (ARRAY['ok'::text, 'con_problemas'::text]))),
  CONSTRAINT backup_drills_done_by_fkey FOREIGN KEY (done_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.backup_drills ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.backup_drills IS '[rls: DEFINER-only] Simulacros de backup (QA). Acceso via RPCs backup_drill_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.data_resets (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  executed_at  timestamptz NOT NULL DEFAULT now(),
  executed_by  uuid DEFAULT auth.uid(),
  scopes       text[] NOT NULL,
  reason       text NOT NULL,
  reset_folios boolean NOT NULL DEFAULT false,
  counts       jsonb NOT NULL,
  files        integer NOT NULL DEFAULT 0,
  CONSTRAINT data_resets_pkey PRIMARY KEY (id),
  CONSTRAINT data_resets_executed_by_fkey FOREIGN KEY (executed_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS data_resets_by_idx ON public.data_resets USING btree (executed_by);
ALTER TABLE public.data_resets ENABLE ROW LEVEL SECURITY;

CREATE POLICY data_resets_select ON public.data_resets FOR SELECT TO authenticated USING (( SELECT app.is_staff(ARRAY['super_admin'::text]) AS is_staff));


-- ============================================================================
-- 9-11. client_storage_limits + client_document_ars + client_document_reviews
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.client_storage_limits (
  organization_id uuid NOT NULL,
  limit_mb        integer NOT NULL,
  note            text,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  updated_by      uuid DEFAULT auth.uid(),
  CONSTRAINT client_storage_limits_pkey PRIMARY KEY (organization_id),
  CONSTRAINT client_storage_limits_limit_mb_check CHECK (((limit_mb >= 1) AND (limit_mb <= 10000000))),
  CONSTRAINT client_storage_limits_note_check CHECK (((note IS NULL) OR (length(note) <= 300))),
  CONSTRAINT client_storage_limits_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.client_storage_limits ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.client_storage_limits IS '[rls: DEFINER-only] Limites de storage por cliente. Acceso via RPCs + triggers de documents. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.client_document_ars (
  document_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT client_document_ars_pkey PRIMARY KEY (document_id),
  CONSTRAINT client_document_ars_organization_id_document_id_ars_id_key UNIQUE (organization_id, document_id, ars_id),
  CONSTRAINT client_document_ars_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT client_document_ars_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.documents(id) ON DELETE CASCADE,
  CONSTRAINT client_document_ars_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS client_document_ars_org_idx ON public.client_document_ars USING btree (organization_id, ars_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_client_document_ars_ars_id ON public.client_document_ars USING btree (ars_id);
ALTER TABLE public.client_document_ars ENABLE ROW LEVEL SECURITY;

CREATE POLICY client_document_ars_select ON public.client_document_ars FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR app.can(organization_id, ARRAY['capturer'::text])));


CREATE TABLE IF NOT EXISTS public.client_document_reviews (
  document_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  status          text NOT NULL DEFAULT 'en_revision'::text,
  notes           text,
  reviewed_by     uuid,
  reviewed_at     timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT client_document_reviews_pkey PRIMARY KEY (document_id),
  CONSTRAINT client_document_reviews_status_check CHECK ((status = ANY (ARRAY['en_revision'::text, 'aprobado'::text, 'requiere_correccion'::text]))),
  CONSTRAINT client_document_reviews_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.documents(id) ON DELETE CASCADE,
  CONSTRAINT client_document_reviews_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT client_document_reviews_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id)
);
CREATE INDEX IF NOT EXISTS client_document_reviews_org_idx ON public.client_document_reviews USING btree (organization_id, updated_at DESC);
ALTER TABLE public.client_document_reviews ENABLE ROW LEVEL SECURITY;

CREATE POLICY client_document_reviews_insert ON public.client_document_reviews FOR INSERT TO authenticated
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text, 'operations'::text]) AND (reviewed_by = ( SELECT auth.uid() AS uid))));
CREATE POLICY client_document_reviews_select ON public.client_document_reviews FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR app.can(organization_id, ARRAY['capturer'::text])));
CREATE POLICY client_document_reviews_update ON public.client_document_reviews FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text, 'operations'::text]))
  WITH CHECK ((app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text, 'operations'::text]) AND (reviewed_by = ( SELECT auth.uid() AS uid))));


-- ============================================================================
-- 12-16. USER admin (5 tablas)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.user_access_repair_audit (
  id             uuid NOT NULL DEFAULT gen_random_uuid(),
  actor_id       uuid NOT NULL,
  user_id        uuid NOT NULL,
  client_org_id  uuid NOT NULL,
  operator_id    uuid NOT NULL,
  reason         text NOT NULL,
  before_access  jsonb NOT NULL,
  before_staff   jsonb,
  after_access   jsonb NOT NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT user_access_repair_audit_pkey PRIMARY KEY (id),
  CONSTRAINT user_access_repair_audit_reason_check CHECK ((length(btrim(reason)) >= 12))
);
ALTER TABLE public.user_access_repair_audit ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.user_access_repair_audit IS '[rls: DEFINER-only] Auditoria de accesos y revisiones trimestrales. Acceso via RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorizacion).';


CREATE TABLE IF NOT EXISTS public.user_admin_log (
  id        bigint GENERATED ALWAYS AS IDENTITY,
  at        timestamptz NOT NULL DEFAULT now(),
  actor_id  uuid,
  target_id uuid,
  action    text NOT NULL,
  detail    text,
  CONSTRAINT user_admin_log_pkey PRIMARY KEY (id),
  CONSTRAINT user_admin_log_action_check CHECK ((action = ANY (ARRAY['restablecer_clave'::text, 'crear_prospecto'::text, 'prospecto_a_cliente'::text])))
);
CREATE INDEX IF NOT EXISTS user_admin_log_target_ix ON public.user_admin_log USING btree (target_id, at DESC);
ALTER TABLE public.user_admin_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY user_admin_log_select ON public.user_admin_log FOR SELECT TO authenticated USING (( SELECT app.is_staff(ARRAY['super_admin'::text]) AS is_staff));


CREATE TABLE IF NOT EXISTS public.user_requests (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  requested_by    uuid NOT NULL,
  email           text NOT NULL,
  full_name       text NOT NULL,
  role_code       text NOT NULL,
  provider_ids    uuid[] NOT NULL DEFAULT '{}'::uuid[],
  can_book        boolean NOT NULL DEFAULT true,
  can_whatsapp    boolean NOT NULL DEFAULT false,
  notes           text,
  status          text NOT NULL DEFAULT 'pendiente'::text,
  decided_by      uuid,
  decided_at      timestamptz,
  decision_note   text,
  created_user_id uuid,
  task_id         uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT user_requests_pkey PRIMARY KEY (id),
  CONSTRAINT user_requests_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'aprobada'::text, 'rechazada'::text, 'cancelada'::text]))),
  CONSTRAINT user_requests_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT user_requests_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT user_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT user_requests_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code)
);
CREATE INDEX IF NOT EXISTS idx_user_requests_role_code ON public.user_requests USING btree (role_code);
CREATE INDEX IF NOT EXISTS user_requests_org_ix ON public.user_requests USING btree (organization_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS user_requests_pending_email_ux ON public.user_requests USING btree (lower(email)) WHERE (status = 'pendiente'::text);
ALTER TABLE public.user_requests ENABLE ROW LEVEL SECURITY;

CREATE POLICY user_requests_select ON public.user_requests FOR SELECT TO authenticated USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


CREATE TABLE IF NOT EXISTS public.user_connection_days (
  user_id           uuid NOT NULL,
  day               date NOT NULL,
  connected_minutes integer NOT NULL DEFAULT 0,
  active_minutes    integer NOT NULL DEFAULT 0,
  first_at          timestamptz NOT NULL DEFAULT now(),
  last_at           timestamptz NOT NULL DEFAULT now(),
  last_active_at    timestamptz,
  CONSTRAINT user_connection_days_pkey PRIMARY KEY (user_id, day),
  CONSTRAINT user_connection_days_active_minutes_check CHECK (((active_minutes >= 0) AND (active_minutes <= 1440))),
  CONSTRAINT user_connection_days_connected_minutes_check CHECK (((connected_minutes >= 0) AND (connected_minutes <= 1440))),
  CONSTRAINT user_connection_days_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS user_connection_days_day ON public.user_connection_days USING btree (day);
ALTER TABLE public.user_connection_days ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.user_connection_days IS '[rls: DEFINER-only] Metrica de dias de conexion por user. Acceso via RPCs + triggers. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.user_training_progress (
  user_id          uuid NOT NULL,
  role_code        text NOT NULL,
  training_key     text NOT NULL,
  training_version integer NOT NULL DEFAULT 1,
  status           text NOT NULL DEFAULT 'pending'::text,
  first_seen_at    timestamptz NOT NULL DEFAULT now(),
  last_seen_at     timestamptz NOT NULL DEFAULT now(),
  completed_at     timestamptz,
  metadata         jsonb NOT NULL DEFAULT '{}'::jsonb,
  CONSTRAINT user_training_progress_pkey PRIMARY KEY (user_id, role_code, training_key),
  CONSTRAINT user_training_progress_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'in_progress'::text, 'completed'::text, 'expired'::text]))),
  CONSTRAINT user_training_progress_training_version_check CHECK ((training_version > 0)),
  CONSTRAINT user_training_progress_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code) ON UPDATE CASCADE,
  CONSTRAINT user_training_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_user_training_progress_role_code ON public.user_training_progress USING btree (role_code);
ALTER TABLE public.user_training_progress ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_self_insert ON public.user_training_progress FOR INSERT TO authenticated WITH CHECK ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY training_self_update ON public.user_training_progress FOR UPDATE TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid))) WITH CHECK ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY user_training_progress_select ON public.user_training_progress FOR SELECT TO authenticated USING (((user_id = ( SELECT auth.uid() AS uid)) OR app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text])));


-- ============================================================================
-- 17-20. ROLES/capacidades (4 tablas)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.role_capabilities (
  role_code         text NOT NULL,
  capability_code   text NOT NULL,
  can_view          boolean NOT NULL DEFAULT true,
  can_create        boolean NOT NULL DEFAULT false,
  can_edit          boolean NOT NULL DEFAULT false,
  can_approve       boolean NOT NULL DEFAULT false,
  requires_mfa      boolean NOT NULL DEFAULT false,
  risk_level        text NOT NULL DEFAULT 'low'::text,
  training_required boolean NOT NULL DEFAULT false,
  training_version  integer NOT NULL DEFAULT 1,
  updated_at        timestamptz NOT NULL DEFAULT now(),
  updated_by        uuid,
  CONSTRAINT role_capabilities_pkey PRIMARY KEY (role_code, capability_code),
  CONSTRAINT role_capabilities_risk_level_check CHECK ((risk_level = ANY (ARRAY['low'::text, 'medium'::text, 'high'::text, 'critical'::text]))),
  CONSTRAINT role_capabilities_training_version_check CHECK ((training_version > 0)),
  CONSTRAINT role_capabilities_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code) ON UPDATE CASCADE ON DELETE CASCADE
);
ALTER TABLE public.role_capabilities ENABLE ROW LEVEL SECURITY;

CREATE POLICY role_capabilities_delete ON public.role_capabilities FOR DELETE TO authenticated USING (app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY role_capabilities_insert ON public.role_capabilities FOR INSERT TO authenticated WITH CHECK (app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY role_capabilities_read ON public.role_capabilities FOR SELECT TO authenticated USING (app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY role_capabilities_update ON public.role_capabilities FOR UPDATE TO authenticated USING (app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text])) WITH CHECK (app.rbac_admin_ok(ARRAY['super_admin'::text, 'admin'::text]));


CREATE TABLE IF NOT EXISTS public.role_menu (
  operator_id uuid NOT NULL,
  role_code   text NOT NULL,
  route       text NOT NULL,
  in_menu     boolean NOT NULL DEFAULT true,
  family_key  text,
  sort_order  integer NOT NULL DEFAULT 100,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  uuid,
  CONSTRAINT role_menu_pkey PRIMARY KEY (operator_id, role_code, route),
  CONSTRAINT role_menu_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT role_menu_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code),
  CONSTRAINT role_menu_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS idx_role_menu_role_code ON public.role_menu USING btree (role_code);
CREATE INDEX IF NOT EXISTS role_menu_rol_ix ON public.role_menu USING btree (operator_id, role_code);
ALTER TABLE public.role_menu ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.role_menu IS 'Menú por rol: solo decide qué se LISTA en la barra izquierda. No otorga ni quita acceso a ninguna pantalla — eso vive en el código y en las políticas RLS. Sin filas para un rol, manda el código.';

CREATE POLICY role_menu_read ON public.role_menu FOR SELECT TO authenticated USING (app.can_operator(operator_id));


CREATE TABLE IF NOT EXISTS public.role_menu_versions (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id uuid NOT NULL,
  role_code   text NOT NULL,
  snapshot    jsonb NOT NULL,
  note        text,
  changed_by  uuid,
  changed_at  timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT role_menu_versions_pkey PRIMARY KEY (id),
  CONSTRAINT role_menu_versions_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id),
  CONSTRAINT role_menu_versions_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT role_menu_versions_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code)
);
CREATE INDEX IF NOT EXISTS idx_role_menu_versions_role_code ON public.role_menu_versions USING btree (role_code);
CREATE INDEX IF NOT EXISTS role_menu_versions_ix ON public.role_menu_versions USING btree (operator_id, role_code, changed_at DESC);
ALTER TABLE public.role_menu_versions ENABLE ROW LEVEL SECURITY;

CREATE POLICY role_menu_versions_read ON public.role_menu_versions FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


CREATE TABLE IF NOT EXISTS public.role_modules (
  role_code   text NOT NULL,
  module_code text NOT NULL,
  CONSTRAINT role_modules_pkey PRIMARY KEY (role_code, module_code),
  CONSTRAINT role_modules_module_code_fkey FOREIGN KEY (module_code) REFERENCES public.app_modules(code) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_role_modules_module_code ON public.role_modules USING btree (module_code);
ALTER TABLE public.role_modules ENABLE ROW LEVEL SECURITY;

CREATE POLICY role_modules_select ON public.role_modules FOR SELECT TO authenticated USING (true);


-- ============================================================================
-- 21. validation_runs (FK COMPUESTA) + 22. rpc_idempotency (DENY-ALL)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.validation_runs (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  submission_id   uuid NOT NULL,
  organization_id uuid NOT NULL,
  run_at          timestamptz NOT NULL DEFAULT now(),
  run_by          uuid DEFAULT auth.uid(),
  passed          smallint NOT NULL,
  total           smallint NOT NULL,
  critical_ok     boolean NOT NULL,
  results         jsonb NOT NULL,
  CONSTRAINT validation_runs_pkey PRIMARY KEY (id),
  CONSTRAINT validation_runs_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_validation_runs_submission_id_organization_id ON public.validation_runs USING btree (submission_id, organization_id);
CREATE INDEX IF NOT EXISTS validation_runs_sub_idx ON public.validation_runs USING btree (submission_id, run_at DESC);
ALTER TABLE public.validation_runs ENABLE ROW LEVEL SECURITY;

CREATE POLICY validation_runs_clinica_propio ON public.validation_runs AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));
CREATE POLICY validation_runs_insert ON public.validation_runs FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'client'::text]));
CREATE POLICY validation_runs_select ON public.validation_runs FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


CREATE TABLE IF NOT EXISTS public.rpc_idempotency (
  operation       text NOT NULL,
  idempotency_key text NOT NULL,
  staff_user      uuid DEFAULT auth.uid(),
  organization_id uuid,
  response        jsonb,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT rpc_idempotency_pkey PRIMARY KEY (operation, idempotency_key)
);
ALTER TABLE public.rpc_idempotency ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.rpc_idempotency IS 'Registro de claves de idempotencia por RPC. Se adopta por RPC gradualmente desde app.ensure_idempotent.';

-- DENY-ALL policies (PATRON NUEVO): escritura solo desde DEFINER
CREATE POLICY rpc_idempotency_no_delete ON public.rpc_idempotency AS PERMISSIVE FOR DELETE TO PUBLIC USING (false);
CREATE POLICY rpc_idempotency_no_insert ON public.rpc_idempotency AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (false);
CREATE POLICY rpc_idempotency_no_update ON public.rpc_idempotency AS PERMISSIVE FOR UPDATE TO PUBLIC USING (false) WITH CHECK (false);
CREATE POLICY rpc_idempotency_read ON public.rpc_idempotency AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((staff_user = ( SELECT auth.uid() AS uid)) OR ((organization_id IS NOT NULL) AND (app.role_for_org(organization_id) IS NOT NULL)) OR app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- Totales acumulados: 398 objetos versionados (376 + 22).
