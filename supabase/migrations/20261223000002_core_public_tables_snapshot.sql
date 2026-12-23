-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog + pg_get_constraintdef
--                   desde producción. Las 7 tablas ya están aplicadas allí; este archivo las
--                   versiona por primera vez. Comparte el guard de aborto con los pasos 3.1 y 3.2.
--                   Parte del PR 3.3 del roadmap de #346.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PASO 3 DEL PR 3, parte A) — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261223000002_core_public_tables_snapshot.sql
-- Fecha de captura: 2026-12-23 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3.3 del roadmap de #346)
-- Precede: 20261223_core_app_functions_snapshot.sql (paso 3.1, en main — PR #353)
--          20261223000001_core_app_dependencies_snapshot.sql (paso 3.2, en main — PR #354)
--
-- QUÉ ES ESTO
-- -----------
-- Captura literal (CREATE TABLE con columnas, PK, UNIQUE, CHECK, FK, INDEX,
-- RLS policies, COMMENT ON COLUMN) de las 7 tablas CORE puras del schema
-- `public` sobre las que las 21 funciones de los pasos 3.1 y 3.2 construyen
-- el modelo de autorización:
--
--   1. public.roles                    (5 cols, 0 FKs, 4 policies)
--   2. public.organizations            (26 cols, 1 self-FK, 9 checks, 3 policies)
--   3. public.profiles                 (9 cols, 1 FK → auth.users, 2 policies)
--   4. public.organization_users       (7 cols, 3 FKs, 4 policies)
--   5. public.trusted_devices          (11 cols, 1 FK → auth.users, 1 policy)
--   6. public.app_settings             (36 cols, 1 FK, 18 checks, 4 policies)
--   7. public.support_view_sessions    (12 cols, 3 FKs, 4 policies)
--
-- Total: 106 columnas, 10 FKs, 29 CHECK constraints, 16 indexes, 22 policies.
-- Todas con RLS activada.
--
-- Las 7 tablas restantes de dominio (assistant_scopes, capturer_scopes,
-- service_lines, staff_client_access, submissions, clinical_emergency_access,
-- clinical_settings) quedarán en el paso 3.3.b / PR siguiente.
--
-- POR QUÉ NO SE EJECUTA TODAVÍA
-- -----------------------------
-- Las policies capturadas aquí referencian funciones del schema `app` que
-- en producción existen pero cuyos snapshots (3.1 y 3.2) todavía están bajo
-- guard de aborto. Hasta que el paso 3.4 remueva TODOS los guards en orden,
-- este archivo no puede correr en limpio.
--
-- HALLAZGOS NUEVOS DURANTE LA EXTRACCIÓN
-- --------------------------------------
-- 1. 🔑 Tres funciones `app.*` NUEVAS que NO estaban en los snapshots previos:
--    - `app.is_active_user()`              → referenciada por roles_select
--    - `app.can_operator(uuid)`            → referenciada por app_settings_select
--    - `app.can_operator(uuid, text[])`    → referenciada por organizations_*,
--                                             app_settings_insert/update/delete
--    Esto SIGNIFICA que el inventario inicial de 21 funciones del schema
--    `app` era incompleto. Hay AL MENOS 3 más. El PR 3.2 debe extenderse,
--    o el paso 3.4 debe capturar estas 3 antes de remover los guards.
--
-- 2. 🔴 `profiles_select` tiene una subquery inline que NO pasa por una
--    función `app.*`:
--      «EXISTS (SELECT 1 FROM organization_users a
--               JOIN organization_users b ON b.organization_id = a.organization_id
--               WHERE a.user_id = auth.uid() AND b.user_id = profiles.id)»
--    Anti-patrón: la lógica de "veo a otros usuarios de mi misma org"
--    debería estar centralizada en una función `app.co_members()` o
--    similar. Mejora pendiente (no urgente).
--
-- 3. 🔑 `support_view_sessions.approved_at` tiene auto-aprobación para
--    sesiones org-level: cuando `target_user_id IS NULL`, approved_at se
--    setea igual a started_at al insertar. Las sesiones user-level (ver
--    como USUARIO específico) requieren approved_at explícito. Documentar
--    en `AGENDA_CONTRACT.md` o equivalente.
--
-- 4. 🔑 `organizations` tiene modelo multitenant limpio:
--    - `kind='operator'` → operator_id es NULL (es el operator mismo, SOFA).
--    - `kind='client'`   → operator_id REFERENCES organizations(id).
--    FK recursiva protegida por CHECK constraint. Un operator solo.
--
-- 5. 🔑 `profiles.dashboard_view` tiene 13 valores permitidos (enum textual):
--    operativo, ejecutivo, visual, clinico, informe, operaciones, cercano,
--    recibo, editorial, minimal, carpeta, vidrio, bloques.
--
-- 6. ⚠ Patrón frágil pero funcional en `trusted_devices.td_select_own` y
--    `support_view_sessions_*`: policies con `roles: null` (aplican a TODOS
--    los DB roles incluido anon). Su `using` requiere `auth.uid()` que es
--    null para anon, así que efectivamente están cerradas. Pattern a
--    documentar pero no un bug (depende de auth.uid()).
--
-- 7. 🔑 `app_settings.operator_id` es PK → una fila por operator. Dado que
--    solo hay 1 operator (SOFA), es efectivamente un singleton de
--    configuración global. Incluye 36 parámetros: términos de pago, SLAs
--    de glosa, TLS tariff, MFA del personal, DQ enforcement, banca.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada mientras los pasos 3.4 no estén listos.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-23, paso 3.3 del PR 3) — no ejecutable en '
    'limpio todavía. Policies dependen de funciones app.* bajo guard. Ver #346 '
    'para el roadmap completo.';
end $$;


-- ============================================================================
-- 1. public.roles  (5 cols, 0 FKs, 4 policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.roles (
  code        text NOT NULL,
  name        text NOT NULL,
  description text,
  is_staff    boolean NOT NULL,
  sort_order  smallint NOT NULL DEFAULT 0,
  CONSTRAINT roles_pkey PRIMARY KEY (code)
);

ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;

CREATE POLICY roles_select ON public.roles FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY roles_insert ON public.roles FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY roles_update ON public.roles FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY roles_delete ON public.roles FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 2. public.organizations  (26 cols, self-FK, 9 checks, 3 policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.organizations (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  kind                 text NOT NULL,
  operator_id          uuid,
  legal_name           text NOT NULL,
  trade_name           text,
  tax_id               text,
  org_type             text,
  specialty            text,
  phone                text,
  whatsapp             text,
  email                text,
  address              text,
  city                 text,
  status               text NOT NULL DEFAULT 'incorporacion',
  started_on           date,
  notes                text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  created_by           uuid DEFAULT auth.uid(),
  activated_at         timestamptz,
  activation_override  text,
  ecf_status           text NOT NULL DEFAULT 'no_iniciado',
  ecf_provider         text,
  ecf_required_from    date NOT NULL DEFAULT '2026-11-15'::date,
  ecf_ready_on         date,
  is_demo              boolean NOT NULL DEFAULT false,
  CONSTRAINT organizations_pkey PRIMARY KEY (id),
  CONSTRAINT organizations_tax_uq UNIQUE (operator_id, tax_id),
  CONSTRAINT organizations_ecf_status_check CHECK (ecf_status = ANY (ARRAY['no_iniciado'::text, 'en_proceso'::text, 'listo'::text])),
  CONSTRAINT organizations_email_check CHECK ((email IS NULL) OR (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text)),
  CONSTRAINT organizations_kind_check CHECK (kind = ANY (ARRAY['operator'::text, 'client'::text])),
  CONSTRAINT organizations_kind_operator_chk CHECK (((kind = 'operator'::text) AND (operator_id IS NULL)) OR ((kind = 'client'::text) AND (operator_id IS NOT NULL))),
  CONSTRAINT organizations_legal_name_check CHECK ((length(TRIM(BOTH FROM legal_name)) >= 2) AND (length(TRIM(BOTH FROM legal_name)) <= 200)),
  CONSTRAINT organizations_org_type_check CHECK (org_type = ANY (ARRAY['Operador'::text, 'Médico independiente'::text, 'Consultorio'::text, 'Centro médico'::text, 'Clínica'::text, 'Laboratorio'::text, 'Centro diagnóstico'::text, 'Otro'::text])),
  CONSTRAINT organizations_status_check CHECK (status = ANY (ARRAY['incorporacion'::text, 'activo'::text, 'suspendido'::text, 'inactivo'::text])),
  CONSTRAINT organizations_tax_id_check CHECK (tax_id ~ '^(\d{9}|\d{11})$'::text),
  CONSTRAINT organizations_whatsapp_check CHECK ((whatsapp IS NULL) OR (whatsapp ~ '^\+?\d{10,15}$'::text)),
  CONSTRAINT organizations_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);

COMMENT ON TABLE public.organizations IS
  'operator = SOFA; client = cada cliente PSS (médico, consultorio, centro). Dueño de los datos operativos.';

CREATE INDEX IF NOT EXISTS organizations_operator_idx
  ON public.organizations USING btree (operator_id);
CREATE INDEX IF NOT EXISTS organizations_demo_operator_idx
  ON public.organizations USING btree (operator_id, is_demo) WHERE (kind = 'client'::text);

ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;

CREATE POLICY organizations_select ON public.organizations FOR SELECT TO authenticated
  USING ((id IN (SELECT app.visible_org_ids()))
     OR (id IN (SELECT app.my_operator_ids()))
     OR (id IN (SELECT app.capturer_org_ids()))
     OR (id IN (SELECT app.assistant_org_ids())));
CREATE POLICY organizations_insert ON public.organizations FOR INSERT TO authenticated
  WITH CHECK ((kind = 'client'::text)
          AND app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY organizations_update ON public.organizations FOR UPDATE TO authenticated
  USING (((kind = 'client'::text) AND app.can(id, ARRAY['super_admin'::text, 'admin'::text]))
      OR ((kind = 'operator'::text) AND app.can_operator(id, ARRAY['super_admin'::text])))
  WITH CHECK (((kind = 'client'::text) AND app.can(id, ARRAY['super_admin'::text, 'admin'::text]))
           OR ((kind = 'operator'::text) AND app.can_operator(id, ARRAY['super_admin'::text])));


-- ============================================================================
-- 3. public.profiles  (9 cols, 1 FK → auth.users, 2 policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.profiles (
  id                          uuid NOT NULL,
  full_name                   text NOT NULL DEFAULT ''::text,
  phone                       text,
  is_active                   boolean NOT NULL DEFAULT true,
  created_at                  timestamptz NOT NULL DEFAULT now(),
  updated_at                  timestamptz NOT NULL DEFAULT now(),
  must_change_password        boolean NOT NULL DEFAULT false,
  dashboard_view              text,
  last_profile_change_seen_at timestamptz,
  CONSTRAINT profiles_pkey PRIMARY KEY (id),
  CONSTRAINT profiles_dashboard_view_chk CHECK ((dashboard_view IS NULL) OR (dashboard_view = ANY (ARRAY[
    'operativo'::text, 'ejecutivo'::text, 'visual'::text, 'clinico'::text,
    'informe'::text, 'operaciones'::text, 'cercano'::text, 'recibo'::text,
    'editorial'::text, 'minimal'::text, 'carpeta'::text, 'vidrio'::text,
    'bloques'::text]))),
  CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE
);

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

CREATE POLICY profiles_select ON public.profiles FOR SELECT TO authenticated
  USING ((id = (SELECT auth.uid()))
      OR (SELECT app.is_staff())
      OR (EXISTS (SELECT 1
                    FROM public.organization_users a
                    JOIN public.organization_users b ON b.organization_id = a.organization_id
                   WHERE a.user_id = (SELECT auth.uid()) AND b.user_id = profiles.id)));
CREATE POLICY profiles_update_own ON public.profiles FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()))
  WITH CHECK (id = (SELECT auth.uid()));


-- ============================================================================
-- 4. public.organization_users  (7 cols, 3 FKs, 4 policies)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.organization_users (
  organization_id      uuid NOT NULL,
  user_id              uuid NOT NULL,
  role_code            text NOT NULL,
  is_active            boolean NOT NULL DEFAULT true,
  created_at           timestamptz NOT NULL DEFAULT now(),
  created_by           uuid DEFAULT auth.uid(),
  sees_all_providers   boolean NOT NULL DEFAULT false,
  CONSTRAINT organization_users_pkey PRIMARY KEY (organization_id, user_id),
  CONSTRAINT organization_users_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT organization_users_role_code_fkey FOREIGN KEY (role_code) REFERENCES public.roles(code),
  CONSTRAINT organization_users_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);

COMMENT ON TABLE public.organization_users IS
  'Personal SOFA: membresía en la organización operator con rol de staff. Usuario PSS: membresía en su organización client con rol client.';
COMMENT ON COLUMN public.organization_users.sees_all_providers IS
  'Solo aplica al rol client en organizaciones con varios médicos: true = director, ve a todos los médicos.';

CREATE INDEX IF NOT EXISTS organization_users_user_idx
  ON public.organization_users USING btree (user_id) WHERE is_active;
CREATE INDEX IF NOT EXISTS organization_users_org_role_idx
  ON public.organization_users USING btree (organization_id, role_code) WHERE is_active;
CREATE INDEX IF NOT EXISTS organization_users_role_code_fk_idx
  ON public.organization_users USING btree (role_code);

ALTER TABLE public.organization_users ENABLE ROW LEVEL SECURITY;

CREATE POLICY organization_users_select ON public.organization_users FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid()))
      OR (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text]))));
CREATE POLICY organization_users_insert ON public.organization_users FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY organization_users_update ON public.organization_users FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY organization_users_delete ON public.organization_users FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 5. public.trusted_devices  (11 cols, 1 FK → auth.users, 1 policy)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.trusted_devices (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id            uuid NOT NULL,
  device_token_hash  text NOT NULL,
  label              text,
  user_agent         text,
  ip_last            inet,
  created_at         timestamptz NOT NULL DEFAULT now(),
  last_seen_at       timestamptz NOT NULL DEFAULT now(),
  expires_at         timestamptz NOT NULL,
  revoked_at         timestamptz,
  revoked_reason     text,
  CONSTRAINT trusted_devices_pkey PRIMARY KEY (id),
  CONSTRAINT trusted_devices_user_hash_key UNIQUE (user_id, device_token_hash),
  CONSTRAINT trusted_devices_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS trusted_devices_user_active_ix
  ON public.trusted_devices USING btree (user_id) WHERE (revoked_at IS NULL);
CREATE INDEX IF NOT EXISTS trusted_devices_expires_ix
  ON public.trusted_devices USING btree (expires_at) WHERE (revoked_at IS NULL);

ALTER TABLE public.trusted_devices ENABLE ROW LEVEL SECURITY;

-- Nota: policy con roles=NULL aplica a todos los DB roles incluido anon.
-- Su `using` requiere auth.uid() (null para anon) → efectivamente cerrada.
CREATE POLICY td_select_own ON public.trusted_devices FOR SELECT
  USING ((user_id = (SELECT auth.uid()))
      OR (EXISTS (SELECT 1 FROM public.organization_users ou
                   WHERE ou.user_id = (SELECT auth.uid())
                     AND ou.is_active
                     AND ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text]))));


-- ============================================================================
-- 6. public.app_settings  (36 cols, 1 FK, 18 checks, 4 policies)
--    Singleton de configuración global por operator. En SOFA solo hay 1.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.app_settings (
  operator_id                   uuid NOT NULL,
  payment_term_days             smallint NOT NULL DEFAULT 90,
  alert_days                    smallint NOT NULL DEFAULT 15,
  appeal_days                   smallint NOT NULL DEFAULT 15,
  submission_window_days        smallint NOT NULL DEFAULT 30,
  circular_deadline             date,
  target_mrr                    numeric(14,2) NOT NULL DEFAULT 250000,
  target_billing_mix_pct        numeric(5,2) NOT NULL DEFAULT 65,
  founder_slots                 smallint NOT NULL DEFAULT 20,
  updated_at                    timestamptz NOT NULL DEFAULT now(),
  fiscal_mismatch_mode          text NOT NULL DEFAULT 'bloquear'::text,
  require_claim_audit           boolean NOT NULL DEFAULT false,
  require_delivery_evidence     boolean NOT NULL DEFAULT false,
  pickup_alert_days             smallint NOT NULL DEFAULT 5,
  validation_alert_days         smallint NOT NULL DEFAULT 3,
  payment_gap_days              integer NOT NULL DEFAULT 30,
  sofa_bank_name                text,
  sofa_bank_account_type        text,
  sofa_bank_account             text,
  sofa_bank_holder              text,
  sofa_invoice_terms            text DEFAULT 'Pago a 15 días mediante transferencia o depósito. Favor indicar el número de factura en la referencia.'::text,
  sofa_fiscal_system            text,
  glosa_ars_response_days       integer NOT NULL DEFAULT 30,
  glosa_conciliation_days       integer NOT NULL DEFAULT 15,
  glosa_arbitration_days        integer NOT NULL DEFAULT 30,
  glosa_norm_reference          text NOT NULL DEFAULT 'Circular SISALRIL SSRL-INT-2026-002960 (normativa de auditoría médica)'::text,
  ecf_default_required_from     date NOT NULL DEFAULT '2026-11-15'::date,
  tariff_renewal_years          smallint NOT NULL DEFAULT 2,
  tariff_renewal_notice_days    smallint NOT NULL DEFAULT 90,
  glosa_response_business_days  smallint NOT NULL DEFAULT 7,
  staff_hour_cost               numeric(10,2) NOT NULL DEFAULT 0,
  proposal_default_fee          numeric(12,2) NOT NULL DEFAULT 5000,
  require_staff_mfa             boolean NOT NULL DEFAULT false,
  enforce_plans                 boolean NOT NULL DEFAULT false,
  dq_enforce                    boolean NOT NULL DEFAULT false,
  dq_target_pct                 numeric(5,2) NOT NULL DEFAULT 2,
  CONSTRAINT app_settings_pkey PRIMARY KEY (operator_id),
  CONSTRAINT app_settings_alert_days_check CHECK ((alert_days >= 1) AND (alert_days <= 90)),
  CONSTRAINT app_settings_appeal_days_check CHECK ((appeal_days >= 1) AND (appeal_days <= 90)),
  CONSTRAINT app_settings_dq_target_pct_check CHECK ((dq_target_pct > (0)::numeric) AND (dq_target_pct <= (100)::numeric)),
  CONSTRAINT app_settings_fiscal_mode_chk CHECK (fiscal_mismatch_mode = ANY (ARRAY['bloquear'::text, 'advertir'::text])),
  CONSTRAINT app_settings_founder_slots_check CHECK (founder_slots >= 0),
  CONSTRAINT app_settings_glosa_arbitration_days_check CHECK ((glosa_arbitration_days >= 1) AND (glosa_arbitration_days <= 365)),
  CONSTRAINT app_settings_glosa_ars_response_days_check CHECK ((glosa_ars_response_days >= 1) AND (glosa_ars_response_days <= 180)),
  CONSTRAINT app_settings_glosa_conciliation_days_check CHECK ((glosa_conciliation_days >= 1) AND (glosa_conciliation_days <= 180)),
  CONSTRAINT app_settings_glosa_resp_days_chk CHECK ((glosa_response_business_days >= 1) AND (glosa_response_business_days <= 30)),
  CONSTRAINT app_settings_payment_gap_days_check CHECK ((payment_gap_days >= 5) AND (payment_gap_days <= 180)),
  CONSTRAINT app_settings_payment_term_days_check CHECK ((payment_term_days >= 1) AND (payment_term_days <= 365)),
  CONSTRAINT app_settings_proposal_chk CHECK (proposal_default_fee >= (0)::numeric),
  CONSTRAINT app_settings_staff_hour_cost_chk CHECK (staff_hour_cost >= (0)::numeric),
  CONSTRAINT app_settings_submission_window_days_check CHECK ((submission_window_days >= 1) AND (submission_window_days <= 120)),
  CONSTRAINT app_settings_target_billing_mix_pct_check CHECK ((target_billing_mix_pct >= (0)::numeric) AND (target_billing_mix_pct <= (100)::numeric)),
  CONSTRAINT app_settings_target_mrr_check CHECK (target_mrr >= (0)::numeric),
  CONSTRAINT app_settings_tariff_renewal_chk CHECK (((tariff_renewal_years >= 1) AND (tariff_renewal_years <= 5)) AND ((tariff_renewal_notice_days >= 15) AND (tariff_renewal_notice_days <= 365))),
  CONSTRAINT app_settings_validation_alert_days_chk CHECK ((validation_alert_days >= 1) AND (validation_alert_days <= 60)),
  CONSTRAINT app_settings_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);

COMMENT ON COLUMN public.app_settings.require_staff_mfa IS
  'SEG-05: si es true, el personal de SOFA necesita verificación en dos pasos (aal2) para tener acceso.';

ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;

CREATE POLICY app_settings_select ON public.app_settings FOR SELECT TO authenticated
  USING (app.can_operator(operator_id)
      OR (operator_id IN (SELECT o.operator_id
                            FROM public.organizations o
                           WHERE o.id IN (SELECT app.visible_org_ids()))));
CREATE POLICY app_settings_insert ON public.app_settings FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text]));
CREATE POLICY app_settings_update ON public.app_settings FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text]));
CREATE POLICY app_settings_delete ON public.app_settings FOR DELETE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text]));


-- ============================================================================
-- 7. public.support_view_sessions  (12 cols, 3 FKs, 4 policies)
--    Break-glass "Ver como" con TTL + cadena de aprobación/denegación.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.support_view_sessions (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  actor_id           uuid NOT NULL,
  target_org_id      uuid NOT NULL,
  started_at         timestamptz NOT NULL DEFAULT now(),
  ended_at           timestamptz,
  target_user_id     uuid,
  expires_at         timestamptz NOT NULL DEFAULT (now() + '00:30:00'::interval),
  approved_at        timestamptz,
  denied_at          timestamptz,
  denied_reason      text,
  request_reason     text,
  requested_minutes  integer,
  CONSTRAINT support_view_sessions_pkey PRIMARY KEY (id),
  CONSTRAINT support_view_sessions_approve_deny_mutex CHECK ((approved_at IS NULL) OR (denied_at IS NULL)),
  CONSTRAINT support_view_sessions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id),
  CONSTRAINT support_view_sessions_target_org_id_fkey FOREIGN KEY (target_org_id) REFERENCES public.organizations(id),
  CONSTRAINT support_view_sessions_target_user_id_fkey FOREIGN KEY (target_user_id) REFERENCES public.profiles(id)
);

COMMENT ON TABLE public.support_view_sessions IS
  'Auditoría interna de SOFA: cuándo un Super Admin vio la pantalla de un cliente en modo soporte. No se expone al cliente.';
COMMENT ON COLUMN public.support_view_sessions.expires_at IS
  'TTL del "Ver como" (P3.A). app.view_as_user() ignora sesiones con expires_at<=now(); cron support_view_auto_close las cierra cada 5 min.';
COMMENT ON COLUMN public.support_view_sessions.approved_at IS
  'P3.B · Marca de consentimiento del target. Null = pendiente; not null = aprobado. Para sesiones org-level (target_user_id null) se setea igual a started_at al insertar. En sesiones históricas se grandfathereó al started_at por la migración.';
COMMENT ON COLUMN public.support_view_sessions.denied_at IS
  'P3.B · Null hasta que el target rechaza. Setear tanto denied_at como ended_at cierra la sesión definitivamente.';
COMMENT ON COLUMN public.support_view_sessions.denied_reason IS
  'P3.B · Motivo libre que el target puede dar al rechazar.';
COMMENT ON COLUMN public.support_view_sessions.request_reason IS
  'P3.B · Motivo que el Super Admin dio al pedir ver como. Mínimo 30 caracteres cuando target_user_id no es null. Null para sesiones org-level o históricas.';
COMMENT ON COLUMN public.support_view_sessions.requested_minutes IS
  'P3.B · Minutos pedidos originalmente por el Super Admin (5..60). Informativo; al aprobar siempre se recrea un TTL fresco de 30 min.';

CREATE INDEX IF NOT EXISTS idx_support_view_sessions_actor_id
  ON public.support_view_sessions USING btree (actor_id);
CREATE INDEX IF NOT EXISTS idx_support_view_sessions_target_org_id
  ON public.support_view_sessions USING btree (target_org_id);
CREATE INDEX IF NOT EXISTS idx_support_view_sessions_target_user_id
  ON public.support_view_sessions USING btree (target_user_id);

ALTER TABLE public.support_view_sessions ENABLE ROW LEVEL SECURITY;

-- Nota: estas 4 policies tienen roles=NULL (aplican a todos los DB roles).
-- Su using/check requiere app.is_staff() o auth.uid() → efectivamente cerradas para anon.
CREATE POLICY support_view_sessions_select ON public.support_view_sessions FOR SELECT
  USING (app.is_staff(ARRAY['super_admin'::text])
      OR (target_user_id = (SELECT auth.uid())));
CREATE POLICY support_view_sessions_insert ON public.support_view_sessions FOR INSERT
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = (SELECT auth.uid())));
CREATE POLICY support_view_sessions_update ON public.support_view_sessions FOR UPDATE
  USING (app.is_staff(ARRAY['super_admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = (SELECT auth.uid())));
CREATE POLICY support_view_sessions_delete ON public.support_view_sessions FOR DELETE
  USING (app.is_staff(ARRAY['super_admin'::text]));


-- ============================================================================
-- FIN DEL SNAPSHOT (PASO 3.3 DEL PR 3, parte A)
-- ============================================================================
-- Siguiente paso: 3.3.b capturará las 7 tablas restantes (assistant_scopes,
-- capturer_scopes, service_lines, staff_client_access, submissions,
-- clinical_emergency_access, clinical_settings) y el paso 3.4 removerá
-- todos los guards de aborto en orden topológico correcto.
--
-- Hallazgo pendiente de capturar en el paso 3.2 extendido:
--   - app.is_active_user()
--   - app.can_operator(uuid)
--   - app.can_operator(uuid, text[])
