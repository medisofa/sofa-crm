-- aplicada-primero: no aplica, snapshot informativo. 11 tablas SOFA
--                   interno + perf. ETAPA 02 (#360), PR 28 (final).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 28 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 11 TABLAS:
--   SOFA service (2): sofa_service_cases, sofa_service_case_events
--   leak CRM (2): leak_diagnostics, leak_proposals
--   SIMON (1): simon_requests
--   performance (6): perf_metrics, perf_params, perf_throttle,
--                    perf_size_log, perf_func_backup, perf_policy_backup
--
-- HALLAZGOS DESTACADOS:
-- A. leak_diagnostics 3 columnas CALCULADAS via DEFAULT (NO GENERATED):
--    glosa_monthly = round((monthly_billing*glosa_pct)/100, 2)
--    recoverable_monthly = round((glosa_monthly*recoverable_pct)/100, 2)
--    trapped_by_dso = round(GREATEST(0, (monthly*(dso_days-60))/30), 2)
--    PATRON "snapshot al INSERT": se evalua una sola vez al crear,
--    no se re-calcula al UPDATE (distinto de GENERATED STORED)
-- B. leak_diagnostics CHECK (lead_id OR organization_id) = XOR tolerante
--    (al menos una referencia; ambas permitidas)
-- C. sofa_service_cases status 8-enum workflow extenso (solicitado/en_proceso/
--    en_espera_cliente/presentado/aprobado/rechazado/cerrado/cancelado)
--    + origin 3-enum (cliente/sofa/renegociacion) + UNIQUE (folio)
-- D. sofa_service_case_events IDENTITY bigint from/to status tracking
--    + visible bool (soft hide) append-only
-- E. simon_requests policies TO PUBLIC (no authenticated) con guard interno
--    4 policies + clinica_propio permissive ALL CRUD con doble check
-- F. simon_requests status 5-enum (pendiente_envio/enviado/aprobado/
--    rechazado/anulado) + PARTIAL IDX appointment WHERE NOT NULL
-- G. perf_metrics CHECK ms 0-600000 (10 min max) + route regex
--    ^[a-z0-9][a-z0-9_-]{0,39}$ (slug con digit-start permitido)
-- H. perf_params 5 CHECK bounds: db_limit_bytes >= 100MB,
--    p95_target 200-60000ms, retention 7-730d, archive 0-3650d (10a),
--    rate 1-600/min
-- I. leak_proposals services text[] DEFAULT ARRAY['facturacion'] +
--    status 4-enum (borrador/enviada/aceptada/rechazada)
-- J. 2 PERF backups snapshot DDL (perf_func_backup PK clave simple,
--    perf_policy_backup PK triple esquema+tabla+politica)
-- K. 10 DEFINER-only (todo salvo leak_diagnostics y simon_requests)

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 28 de #360) - no ejecutable. '
    'PR FINAL de ETAPA 02: 11 tablas SOFA + perf. Ver hallazgos A (DEFAULT '
    'CALCULADO al INSERT distinto de GENERATED), C (workflow 8-enum), '
    'E (policies TO PUBLIC con guard interno, revisar fase final), H (perf '
    'params 5 CHECK bounds).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. sofa_service_cases - workflow 8-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_service_cases (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  folio           text NOT NULL,
  organization_id uuid NOT NULL,
  service_code    text NOT NULL,
  title           text NOT NULL,
  detail          text,
  provider_id     uuid,
  ars_id          uuid,
  plan_id         uuid,
  status          text NOT NULL DEFAULT 'solicitado'::text,
  origin          text NOT NULL DEFAULT 'cliente'::text,
  requested_by    uuid,
  owner_id        uuid,
  due_date        date,
  fee_amount      numeric(12,2),
  fee_note        text,
  task_id         uuid,
  opened_at       timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  closed_at       timestamptz,
  CONSTRAINT sofa_service_cases_pkey PRIMARY KEY (id),
  CONSTRAINT sofa_service_cases_folio_key UNIQUE (folio),
  CONSTRAINT sofa_service_cases_fee_amount_check CHECK (((fee_amount IS NULL) OR (fee_amount >= (0)::numeric))),
  CONSTRAINT sofa_service_cases_origin_check CHECK ((origin = ANY (ARRAY['cliente'::text, 'sofa'::text, 'renegociacion'::text]))),
  CONSTRAINT sofa_service_cases_status_check CHECK ((status = ANY (ARRAY['solicitado'::text, 'en_proceso'::text, 'en_espera_cliente'::text, 'presentado'::text, 'aprobado'::text, 'rechazado'::text, 'cerrado'::text, 'cancelado'::text]))),
  CONSTRAINT sofa_service_cases_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_cases_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT sofa_service_cases_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_cases_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_cases_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_cases_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_cases_service_code_fkey FOREIGN KEY (service_code) REFERENCES public.sofa_services(code)
);
CREATE INDEX IF NOT EXISTS idx_sofa_service_cases_ars_id ON public.sofa_service_cases USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_sofa_service_cases_owner_id ON public.sofa_service_cases USING btree (owner_id);
CREATE INDEX IF NOT EXISTS idx_sofa_service_cases_plan_id ON public.sofa_service_cases USING btree (plan_id);
CREATE INDEX IF NOT EXISTS idx_sofa_service_cases_provider_id ON public.sofa_service_cases USING btree (provider_id);
CREATE INDEX IF NOT EXISTS idx_sofa_service_cases_service_code ON public.sofa_service_cases USING btree (service_code);
CREATE INDEX IF NOT EXISTS sofa_service_cases_org_ix ON public.sofa_service_cases USING btree (organization_id, status, opened_at DESC);
ALTER TABLE public.sofa_service_cases ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.sofa_service_cases IS '[rls: DEFINER-only] Casos del servicio de soporte SOFA. Acceso via RPCs sofa_service_case_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 2. sofa_service_case_events - append-only audit
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_service_case_events (
  id          bigint GENERATED ALWAYS AS IDENTITY,
  case_id     uuid NOT NULL,
  from_status text,
  to_status   text,
  note        text,
  visible     boolean NOT NULL DEFAULT true,
  by_user     uuid,
  at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sofa_service_case_events_pkey PRIMARY KEY (id),
  CONSTRAINT sofa_service_case_events_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT sofa_service_case_events_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.sofa_service_cases(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS sofa_service_case_events_case_ix ON public.sofa_service_case_events USING btree (case_id, at);
ALTER TABLE public.sofa_service_case_events ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.sofa_service_case_events IS '[rls: DEFINER-only] Eventos de casos del servicio SOFA. Acceso via RPCs sofa_service_case_event_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 3. leak_diagnostics - DEFAULT CALCULADO al INSERT (NO GENERATED)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.leak_diagnostics (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id         uuid NOT NULL,
  lead_id             uuid,
  organization_id     uuid,
  monthly_billing     numeric(14,2) NOT NULL,
  glosa_pct           numeric(5,2) NOT NULL,
  recoverable_pct     numeric(5,2) NOT NULL,
  dso_days            smallint NOT NULL,
  -- PATRON "DEFAULT CALCULADO": evaluado una sola vez al INSERT,
  -- distinto de GENERATED STORED que se re-evalua en cada UPDATE.
  glosa_monthly       numeric(14,2) DEFAULT round(((monthly_billing * glosa_pct) / (100)::numeric), 2),
  recoverable_monthly numeric(14,2) DEFAULT round(((((monthly_billing * glosa_pct) / (100)::numeric) * recoverable_pct) / (100)::numeric), 2),
  trapped_by_dso      numeric(14,2) DEFAULT round(GREATEST((0)::numeric, ((monthly_billing * ((dso_days - 60))::numeric) / 30.0)), 2),
  created_at          timestamptz NOT NULL DEFAULT now(),
  created_by          uuid DEFAULT auth.uid(),
  CONSTRAINT leak_diagnostics_pkey PRIMARY KEY (id),
  -- XOR tolerante: al menos una referencia (lead o org); ambas OK
  CONSTRAINT leak_diagnostics_check CHECK (((lead_id IS NOT NULL) OR (organization_id IS NOT NULL))),
  CONSTRAINT leak_diagnostics_dso_days_check CHECK ((dso_days >= 0)),
  CONSTRAINT leak_diagnostics_glosa_pct_check CHECK (((glosa_pct >= (0)::numeric) AND (glosa_pct <= (100)::numeric))),
  CONSTRAINT leak_diagnostics_monthly_billing_check CHECK ((monthly_billing >= (0)::numeric)),
  CONSTRAINT leak_diagnostics_recoverable_pct_check CHECK (((recoverable_pct >= (0)::numeric) AND (recoverable_pct <= (100)::numeric))),
  CONSTRAINT leak_diagnostics_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE,
  CONSTRAINT leak_diagnostics_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT leak_diagnostics_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS leak_diagnostics_lead_id_fk_idx ON public.leak_diagnostics USING btree (lead_id);
CREATE INDEX IF NOT EXISTS leak_diagnostics_operator_id_fk_idx ON public.leak_diagnostics USING btree (operator_id);
CREATE INDEX IF NOT EXISTS leak_diagnostics_organization_id_fk_idx ON public.leak_diagnostics USING btree (organization_id);
ALTER TABLE public.leak_diagnostics ENABLE ROW LEVEL SECURITY;

CREATE POLICY leak_diagnostics_insert ON public.leak_diagnostics FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY leak_diagnostics_select ON public.leak_diagnostics FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY leak_diagnostics_update ON public.leak_diagnostics FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 4. leak_proposals
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.leak_proposals (
  id            uuid NOT NULL DEFAULT gen_random_uuid(),
  folio         text NOT NULL,
  diagnostic_id uuid NOT NULL,
  lead_id       uuid,
  monthly_fee   numeric(12,2) NOT NULL,
  setup_fee     numeric(12,2) NOT NULL DEFAULT 0,
  services      text[] NOT NULL DEFAULT ARRAY['facturacion'::text],
  valid_until   date NOT NULL,
  status        text NOT NULL DEFAULT 'borrador'::text,
  status_note   text,
  sent_on       date,
  decided_on    date,
  created_by    uuid,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT leak_proposals_pkey PRIMARY KEY (id),
  CONSTRAINT leak_proposals_folio_key UNIQUE (folio),
  CONSTRAINT leak_proposals_monthly_fee_check CHECK ((monthly_fee > (0)::numeric)),
  CONSTRAINT leak_proposals_setup_fee_check CHECK ((setup_fee >= (0)::numeric)),
  CONSTRAINT leak_proposals_status_check CHECK ((status = ANY (ARRAY['borrador'::text, 'enviada'::text, 'aceptada'::text, 'rechazada'::text]))),
  CONSTRAINT leak_proposals_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT leak_proposals_diagnostic_id_fkey FOREIGN KEY (diagnostic_id) REFERENCES public.leak_diagnostics(id) ON DELETE CASCADE,
  CONSTRAINT leak_proposals_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_leak_proposals_diagnostic_id ON public.leak_proposals USING btree (diagnostic_id);
CREATE INDEX IF NOT EXISTS idx_leak_proposals_lead_id ON public.leak_proposals USING btree (lead_id);
ALTER TABLE public.leak_proposals ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.leak_proposals IS '[rls: DEFINER-only] Propuestas de hardening de RLS (herramienta interna). Acceso via RPCs leak_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 5. simon_requests - 4 policies TO PUBLIC con guard interno
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.simon_requests (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id    uuid NOT NULL,
  appointment_id     uuid,
  service_line_id    uuid,
  provider_id        uuid,
  patient_id         uuid,
  ars_id             uuid,
  procedure_id       uuid,
  simon_code         text NOT NULL,
  cie10_codes        text[] NOT NULL DEFAULT '{}'::text[],
  status             text NOT NULL DEFAULT 'pendiente_envio'::text,
  payload_jsonb      jsonb,
  response_jsonb     jsonb,
  external_reference text,
  sent_at            timestamptz,
  resolved_at        timestamptz,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  created_by         uuid DEFAULT auth.uid(),
  note               text,
  CONSTRAINT simon_requests_pkey PRIMARY KEY (id),
  CONSTRAINT simon_requests_status_check CHECK ((status = ANY (ARRAY['pendiente_envio'::text, 'enviado'::text, 'aprobado'::text, 'rechazado'::text, 'anulado'::text]))),
  CONSTRAINT simon_requests_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE SET NULL,
  CONSTRAINT simon_requests_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT simon_requests_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT simon_requests_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL,
  CONSTRAINT simon_requests_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id),
  CONSTRAINT simon_requests_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES auth.users(id),
  CONSTRAINT simon_requests_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_simon_requests_ars_id ON public.simon_requests USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_simon_requests_patient_id ON public.simon_requests USING btree (patient_id);
CREATE INDEX IF NOT EXISTS idx_simon_requests_procedure_id ON public.simon_requests USING btree (procedure_id);
CREATE INDEX IF NOT EXISTS idx_simon_requests_provider_id ON public.simon_requests USING btree (provider_id);
CREATE INDEX IF NOT EXISTS idx_simon_requests_service_line_id ON public.simon_requests USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS ix_simon_requests_appointment ON public.simon_requests USING btree (appointment_id) WHERE (appointment_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS ix_simon_requests_org_status ON public.simon_requests USING btree (organization_id, status, created_at DESC);
ALTER TABLE public.simon_requests ENABLE ROW LEVEL SECURITY;

-- Policies TO PUBLIC con guard interno (revisar en Pfinal)
CREATE POLICY simon_requests_clinica_propio ON public.simon_requests AS PERMISSIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));
CREATE POLICY simon_requests_insert ON public.simon_requests AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'medico'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));
CREATE POLICY simon_requests_select ON public.simon_requests AS PERMISSIVE FOR SELECT TO PUBLIC USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));
CREATE POLICY simon_requests_update ON public.simon_requests AS PERMISSIVE FOR UPDATE TO PUBLIC
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])))
  WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));


-- ============================================================================
-- 6-11. PERFORMANCE (6 tablas)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.perf_metrics (
  id          bigint GENERATED ALWAYS AS IDENTITY,
  operator_id uuid,
  route       text NOT NULL,
  ms          integer NOT NULL,
  at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT perf_metrics_pkey PRIMARY KEY (id),
  CONSTRAINT perf_metrics_ms_check CHECK (((ms >= 0) AND (ms <= 600000))),
  CONSTRAINT perf_metrics_route_check CHECK ((route ~ '^[a-z0-9][a-z0-9_-]{0,39}$'::text)),
  CONSTRAINT perf_metrics_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_perf_metrics_operator_id ON public.perf_metrics USING btree (operator_id);
ALTER TABLE public.perf_metrics ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_metrics IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.perf_params (
  operator_id      uuid NOT NULL,
  db_limit_bytes   bigint NOT NULL DEFAULT '8589934592'::bigint,  -- 8 GB
  p95_target_ms    integer NOT NULL DEFAULT 2000,
  retention_days   integer NOT NULL DEFAULT 90,
  archive_min_days integer NOT NULL DEFAULT 60,
  rate_per_minute  integer NOT NULL DEFAULT 30,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  updated_by       uuid DEFAULT auth.uid(),
  CONSTRAINT perf_params_pkey PRIMARY KEY (operator_id),
  CONSTRAINT perf_params_archive_min_days_check CHECK (((archive_min_days >= 0) AND (archive_min_days <= 3650))),
  CONSTRAINT perf_params_db_limit_bytes_check CHECK ((db_limit_bytes >= 104857600)),  -- 100 MB min
  CONSTRAINT perf_params_p95_target_ms_check CHECK (((p95_target_ms >= 200) AND (p95_target_ms <= 60000))),
  CONSTRAINT perf_params_rate_per_minute_check CHECK (((rate_per_minute >= 1) AND (rate_per_minute <= 600))),
  CONSTRAINT perf_params_retention_days_check CHECK (((retention_days >= 7) AND (retention_days <= 730))),
  CONSTRAINT perf_params_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.perf_params ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_params IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.perf_throttle (
  user_id      uuid NOT NULL,
  window_start timestamptz NOT NULL DEFAULT now(),
  n            integer NOT NULL DEFAULT 0,
  CONSTRAINT perf_throttle_pkey PRIMARY KEY (user_id),
  CONSTRAINT perf_throttle_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);
ALTER TABLE public.perf_throttle ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_throttle IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.perf_size_log (
  day   date NOT NULL,
  bytes bigint NOT NULL,
  at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT perf_size_log_pkey PRIMARY KEY (day),
  CONSTRAINT perf_size_log_bytes_check CHECK ((bytes >= 0))
);
ALTER TABLE public.perf_size_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_size_log IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.perf_func_backup (
  clave      text NOT NULL,
  tipo       text NOT NULL,
  definicion text NOT NULL,
  creada_en  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT perf_func_backup_pkey PRIMARY KEY (clave)
);
ALTER TABLE public.perf_func_backup ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_func_backup IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.perf_policy_backup (
  esquema            text NOT NULL,
  tabla              text NOT NULL,
  politica           text NOT NULL,
  expresion_original text NOT NULL,
  creada_en          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT perf_policy_backup_pkey PRIMARY KEY (esquema, tabla, politica)
);
ALTER TABLE public.perf_policy_backup ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.perf_policy_backup IS '[rls: DEFINER-only] Herramientas internas de performance (metricas, params, throttle, size log, backups de funciones/policies). Acceso via RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';


-- =============================================================================
-- ETAPA 02 (#360) CIERRE: 432 objetos versionados acumulados (421 + 11).
-- 94 tablas versionadas en PRs 23-28, todos encadenados bajo "Termina los
-- pendientes". Pendiente de Pfinal: remover guards inertes, seeds minimos,
-- validar supabase db reset ejecuta limpio, hardening _test_*, revisar
-- GENERATED STORED diff_amount/diff_pct, revisar policies TO PUBLIC con
-- guard interno (simon_requests y rpc_idempotency).
-- =============================================================================
