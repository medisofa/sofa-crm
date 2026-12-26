-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 5 tablas del motor de tarifas
--                   ya estan aplicadas alli; este archivo las versiona
--                   por primera vez.
--                   Parte de ETAPA 02 (#360), PR 14b - motor de tarifas.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 14b DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270113000000_core_domain_tariffs_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 14b - motor de tarifas)
--
-- QUE ES ESTO
-- -----------
-- 5 tablas del motor de TARIFAS (nucleo del contrato ARS<->clinica):
-- define el precio acordado por procedimiento, periodo, plan y
-- proveedor. Es consumido por service_lines en guard_service_line
-- (PR 11) para validar amount_ok.
--
-- 5 TABLAS:
--   tariff_versions (13 cols)          - lotes de tarifas por periodo
--   tariffs (19 efectivas, 33 orig)    - tarifa por procedimiento+ARS+plan+provider
--   tariff_discrepancies (15 cols)     - excepciones autorizadas al monto
--   tariff_import_log (16 cols)        - trazabilidad de importaciones CSV
--   tariff_renewal_reminders (8 cols)  - recordatorios automaticos renovacion
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. tariffs ha evolucionado MUCHO (col 1-11 + col 26-33, gap 12-25)
--
--    La tabla original tenia mas cols que fueron DROPPED durante la vida
--    del sistema. Patron de evolucion heavy sin migracion destructiva.
--    pg_attribute muestra 19 cols activas pero numeracion hasta 33.
--
-- B. tariff_versions GiST con COALESCE sentinel UUID
--
--      CREATE INDEX tariff_versions_no_overlap ON tariff_versions
--        USING gist (ars_id,
--                    COALESCE(plan_id, '00000000-0000-0000-0000-000000000000'),
--                    COALESCE(provider_id, '00000000-0000-0000-0000-000000000000'),
--                    valid_during)
--
--    **Trick pattern**: UUID zero como sentinel para tratar NULL en el
--    GiST index (gist sobre uuid NULL no funciona directamente). Permite
--    EXCLUDE constraint futuro sobre scope mixto (ARS con/sin plan,
--    con/sin provider).
--
-- C. tariffs GiST con mismo COALESCE pattern
--
--    tariffs_no_overlap sobre (ars_id, procedure_id, COALESCE(plan_id),
--    COALESCE(provider_id), valid_during). Coherente con tariff_versions.
--
-- D. tariffs policies MUY complejas con doble scope
--
--      CHECK: (organization_id IS NULL AND is_staff(SOFA)) OR
--             (organization_id IS NOT NULL AND can(org, [admin, billing]))
--
--    Pattern "catalog vs clinic-specific". Tariff con organization_id
--    NULL es un catalogo SOFA. Con NOT NULL es tarifa especifica de
--    una clinica. Policies de insert/update usan la condicion para
--    rutear a is_staff vs app.can.
--
-- E. tariffs status 3-enum
--
--    vigente     - tarifa activa
--    suspendida  - temporalmente inactiva (sin borrar)
--    por_revisar - detectada discrepancia, requiere revision
--
-- F. tariffs currency 2-enum DOP|USD
--
--    Default DOP. USD para ARS internacionales (regime "Internacional"
--    del PR 14a).
--
-- G. tariff_discrepancies con columnas CALCULADAS (DEFAULT expr)
--
--      diff_amount DEFAULT (registered_amount - tariff_amount)
--      diff_pct    DEFAULT CASE WHEN tariff_amount > 0
--                              THEN round(100 * (registered - tariff) / tariff, 2)
--                              ELSE NULL END
--
--    En produccion podrian ser GENERATED STORED (pg_get_expr muestra
--    la expr pero no el flag attgenerated). Al ser snapshot informativo
--    con guard no ejecutable, la semantica se preserva - en Pfinal se
--    revisa y migra a GENERATED si corresponde.
--
-- H. tariff_discrepancies status 4-enum workflow
--
--    pendiente | autorizada | rechazada | superada
--
--    'superada' = la discrepancia dejo de ser relevante (la tarifa
--    base cambio o el servicio fue facturado con otro valor).
--
-- I. tariff_import_log tiene policy TO PUBLIC con defensa interna
--
--      CREATE POLICY tariff_import_log_clinica_propio ... TO PUBLIC
--      USING (NOT is_limited_client OR (client_provider_ok(provider_id)
--             AND (provider_id NOT NULL OR NOT client_limited(org))))
--
--    PRIMERA policy TO PUBLIC vista con guard interno. Pattern validado
--    pero debe revisarse en Pfinal (riesgo de fuga si guard falla).
--
-- J. tariff_renewal_reminders DEFINER-only con UNIQUE compuesta + sentinel
--
--      UNIQUE (organization_id, provider_id, ars_id, plan_key, since)
--      plan_key DEFAULT '00000000-0000-0000-0000-000000000000'::uuid
--
--    sentinel UUID para "sin plan especifico" (porque NULL no cuenta
--    para UNIQUE normal). Garantiza un recordatorio por tupla.
--
-- K. tariff_discrepancies FK compuesta (service_line_id, organization_id)
--
--    Cross-tenant guard consolidado. CASCADE del service_line.
--
-- L. tariff_versions scope_chk condicional
--
--      CHECK (provider_id IS NULL OR organization_id IS NOT NULL)
--
--    Si una version es para un PROVIDER especifico, tambien debe tener
--    ORGANIZATION. No tiene sentido tarifa por provider sin org (porque
--    los providers son por clinica).
--
-- M. tariffs mismo scope_chk reutilizado (hallazgo L extendido)
--
-- N. 7 FKs a procedures, providers, ars_plans - tablas no versionadas
--    aun (consolidadas en PR 14d siguiente).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 14b de #360) - no ejecutable '
    'en limpio todavia. Versiona 5 tablas del motor de tarifas. Ver '
    'hallazgos B (COALESCE sentinel para GiST), D (catalog vs clinic '
    'scope), G (DEFAULT expr vs GENERATED), I (TO PUBLIC con guard '
    'interno).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.tariff_versions - lotes de tarifas por periodo (DEFINER-only)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_versions (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id          uuid NOT NULL,
  plan_id         uuid,
  organization_id uuid,
  provider_id     uuid,
  name            text NOT NULL,
  valid_during    daterange NOT NULL,
  source          text,
  file_name       text,
  items           integer NOT NULL DEFAULT 0,
  note            text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT tariff_versions_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_versions_items_check CHECK ((items >= 0)),
  CONSTRAINT tariff_versions_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 3) AND (length(TRIM(BOTH FROM name)) <= 120))),
  CONSTRAINT tariff_versions_scope_chk CHECK (((provider_id IS NULL) OR (organization_id IS NOT NULL))),
  CONSTRAINT tariff_versions_valid_during_check CHECK (((NOT isempty(valid_during)) AND (lower(valid_during) IS NOT NULL))),
  CONSTRAINT tariff_versions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_tariff_versions_organization_id ON public.tariff_versions USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_tariff_versions_plan_id ON public.tariff_versions USING btree (plan_id);
CREATE INDEX IF NOT EXISTS idx_tariff_versions_provider_id ON public.tariff_versions USING btree (provider_id);
CREATE INDEX IF NOT EXISTS tariff_versions_no_overlap ON public.tariff_versions USING gist (ars_id, COALESCE(plan_id, '00000000-0000-0000-0000-000000000000'::uuid), COALESCE(provider_id, '00000000-0000-0000-0000-000000000000'::uuid), valid_during);
ALTER TABLE public.tariff_versions ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.tariff_versions IS '[rls: DEFINER-only] Tarifas (versiones, recordatorios de renovacion). Acceso via RPCs tariff_* + triggers. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 2. public.tariffs - tarifa por procedimiento+ARS+plan+provider
--    GiST COALESCE (C). doble scope policies (D). currency DOP|USD (F).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariffs (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id           uuid NOT NULL,
  plan_id          uuid,
  organization_id  uuid,
  provider_id      uuid,
  procedure_id     uuid NOT NULL,
  amount           numeric(14,2) NOT NULL,
  valid_during     daterange NOT NULL,
  source           text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  created_by       uuid DEFAULT auth.uid(),
  currency         text NOT NULL DEFAULT 'DOP'::text,
  status           text NOT NULL DEFAULT 'vigente'::text,
  contract_ref     text,
  ars_service_code text,
  notes            text,
  updated_at       timestamptz,
  updated_by       uuid,
  version_id       uuid,
  CONSTRAINT tariffs_pkey PRIMARY KEY (id),
  CONSTRAINT tariffs_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT tariffs_check CHECK (((provider_id IS NULL) OR (organization_id IS NOT NULL))),
  CONSTRAINT tariffs_currency_chk CHECK ((currency = ANY (ARRAY['DOP'::text, 'USD'::text]))),
  CONSTRAINT tariffs_status_chk CHECK ((status = ANY (ARRAY['vigente'::text, 'suspendida'::text, 'por_revisar'::text]))),
  CONSTRAINT tariffs_valid_during_check CHECK (((NOT isempty(valid_during)) AND (lower(valid_during) IS NOT NULL))),
  CONSTRAINT tariffs_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.tariff_versions(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS tariffs_contract_idx ON public.tariffs USING btree (provider_id, ars_id, procedure_id) WHERE (provider_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS tariffs_lookup_idx ON public.tariffs USING btree (procedure_id, ars_id);
CREATE INDEX IF NOT EXISTS tariffs_no_overlap ON public.tariffs USING gist (ars_id, procedure_id, COALESCE(plan_id, '00000000-0000-0000-0000-000000000000'::uuid), COALESCE(provider_id, '00000000-0000-0000-0000-000000000000'::uuid), valid_during);
CREATE INDEX IF NOT EXISTS tariffs_org_idx ON public.tariffs USING btree (organization_id) WHERE (organization_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS tariffs_plan_id_fk_idx ON public.tariffs USING btree (plan_id);
CREATE INDEX IF NOT EXISTS tariffs_provider_id_fk_idx ON public.tariffs USING btree (provider_id);
CREATE INDEX IF NOT EXISTS tariffs_version_idx ON public.tariffs USING btree (version_id) WHERE (version_id IS NOT NULL);
ALTER TABLE public.tariffs ENABLE ROW LEVEL SECURITY;

CREATE POLICY tariffs_clinica_propio ON public.tariffs FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id));
CREATE POLICY tariffs_insert ON public.tariffs FOR INSERT TO authenticated
  WITH CHECK ((((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text])) OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))));
CREATE POLICY tariffs_select ON public.tariffs FOR SELECT TO authenticated
  USING ((((organization_id IS NULL) AND ( SELECT app.is_active_user() AS is_active_user)) OR (organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (provider_id IN ( SELECT app.capturer_providers() AS capturer_providers))));
CREATE POLICY tariffs_update ON public.tariffs FOR UPDATE TO authenticated
  USING ((((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text])) OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))))
  WITH CHECK ((((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text])) OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))));


-- ============================================================================
-- 3. public.tariff_discrepancies - excepciones autorizadas al monto
--    diff_amount y diff_pct como DEFAULT expr (hallazgo G - revisar en Pfinal).
--    status 4-enum workflow (H). FK compuesta cross-tenant (K).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_discrepancies (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  service_line_id   uuid NOT NULL,
  organization_id   uuid NOT NULL,
  tariff_id         uuid,
  tariff_amount     numeric(14,2) NOT NULL,
  registered_amount numeric(14,2) NOT NULL,
  diff_amount       numeric(14,2) DEFAULT (registered_amount - tariff_amount),
  diff_pct          numeric(7,2) DEFAULT (
    CASE
      WHEN (tariff_amount > (0)::numeric) THEN round((((100)::numeric * (registered_amount - tariff_amount)) / tariff_amount), 2)
      ELSE NULL::numeric
    END),
  reason            text,
  status            text NOT NULL DEFAULT 'pendiente'::text,
  created_by        uuid DEFAULT auth.uid(),
  created_at        timestamptz NOT NULL DEFAULT now(),
  decided_by        uuid,
  decided_at        timestamptz,
  decision_note     text,
  CONSTRAINT tariff_discrepancies_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_discrepancies_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'autorizada'::text, 'rechazada'::text, 'superada'::text]))),
  CONSTRAINT tariff_discrepancies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT tariff_discrepancies_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id),
  CONSTRAINT tariff_discrepancies_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT tariff_discrepancies_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_tariff_discrepancies_service_line_id_organization_id ON public.tariff_discrepancies USING btree (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS perf64_tdisc_line_ix ON public.tariff_discrepancies USING btree (service_line_id, created_at DESC);
CREATE INDEX IF NOT EXISTS tariff_disc_created_by_idx ON public.tariff_discrepancies USING btree (created_by);
CREATE INDEX IF NOT EXISTS tariff_disc_decided_by_idx ON public.tariff_discrepancies USING btree (decided_by);
CREATE INDEX IF NOT EXISTS tariff_disc_line_idx ON public.tariff_discrepancies USING btree (service_line_id, status);
CREATE INDEX IF NOT EXISTS tariff_disc_org_idx ON public.tariff_discrepancies USING btree (organization_id, status);
CREATE INDEX IF NOT EXISTS tariff_disc_tariff_idx ON public.tariff_discrepancies USING btree (tariff_id);
ALTER TABLE public.tariff_discrepancies ENABLE ROW LEVEL SECURITY;

CREATE POLICY tariff_discrepancies_clinica_propio ON public.tariff_discrepancies FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_line_ok(service_line_id));
CREATE POLICY tariff_discrepancies_select ON public.tariff_discrepancies FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (( SELECT app.capturer_any() AS capturer_any) AND app.capturer_line_ok(service_line_id))));


-- ============================================================================
-- 4. public.tariff_import_log - trazabilidad de importaciones CSV
--    policy TO PUBLIC con guard interno (hallazgo I).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_import_log (
  id              bigint NOT NULL GENERATED BY DEFAULT AS IDENTITY,
  organization_id uuid NOT NULL,
  provider_id     uuid,
  ars_id          uuid,
  file_name       text,
  contract_ref    text,
  valid_from      date,
  valid_to        date,
  total_rows      integer NOT NULL DEFAULT 0,
  new_rows        integer NOT NULL DEFAULT 0,
  changed_rows    integer NOT NULL DEFAULT 0,
  same_rows       integer NOT NULL DEFAULT 0,
  imported        integer NOT NULL DEFAULT 0,
  by_user         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  plan_id         uuid,
  CONSTRAINT tariff_import_log_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_import_log_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT tariff_import_log_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT tariff_import_log_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT tariff_import_log_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE SET NULL,
  CONSTRAINT tariff_import_log_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_tariff_import_log_ars_id ON public.tariff_import_log USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_tariff_import_log_plan_id ON public.tariff_import_log USING btree (plan_id);
CREATE INDEX IF NOT EXISTS idx_tariff_import_log_provider_id ON public.tariff_import_log USING btree (provider_id);
CREATE INDEX IF NOT EXISTS tariff_import_log_org_ix ON public.tariff_import_log USING btree (organization_id, at DESC);
ALTER TABLE public.tariff_import_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY tariff_import_log_clinica_propio ON public.tariff_import_log FOR ALL TO PUBLIC
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id)))))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id)))));
CREATE POLICY tariff_import_log_select ON public.tariff_import_log FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 5. public.tariff_renewal_reminders - recordatorios automaticos renovacion
--    DEFINER-only con UNIQUE compuesta + sentinel UUID (hallazgo J).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_renewal_reminders (
  id              bigint NOT NULL GENERATED BY DEFAULT AS IDENTITY,
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  ars_id          uuid NOT NULL,
  plan_key        uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000'::uuid,
  since           date NOT NULL,
  task_id         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tariff_renewal_reminders_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_renewal_reminders_organization_id_provider_id_ars_id_key UNIQUE (organization_id, provider_id, ars_id, plan_key, since),
  CONSTRAINT tariff_renewal_reminders_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT tariff_renewal_reminders_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT tariff_renewal_reminders_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_tariff_renewal_reminders_ars_id ON public.tariff_renewal_reminders USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_tariff_renewal_reminders_provider_id ON public.tariff_renewal_reminders USING btree (provider_id);
ALTER TABLE public.tariff_renewal_reminders ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.tariff_renewal_reminders IS '[rls: DEFINER-only] Tarifas (versiones, recordatorios de renovacion). Acceso via RPCs tariff_* + triggers. RLS enabled sin policy es intencional.';


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 14b DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 244 objetos versionados
-- (239 anteriores + 5 tablas).
--
-- Siguiente: PR 14c - hospitalizacion (4 tablas: hospital_stays,
-- hospital_reports, hospital_report_lines, hospital_report_log).
