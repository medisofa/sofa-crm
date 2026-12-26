-- aplicada-primero: no aplica, snapshot informativo. 13 tablas ops diarias.
--                   ETAPA 02 (#360), PR 26.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 26 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 13 TABLAS:
--   activities (14), alerts (14), tasks (15)  - CRM day-to-day
--   app_modules (3), module_usage (4)         - modularidad RBAC
--   holidays (4)                              - calendario DO
--   staff_time_entries (8)                    - horas trabajadas
--   supplies (12), supply_dispatches (9),
--   supply_movements (10), supply_usage (11)  - inventario insumos
--   clinic_departments (7)                    - organigrama
--   folio_counters (4)                        - contadores atomicos
--
-- HALLAZGOS DESTACADOS:
-- A. alerts PARTIAL UNIQ one-open (rule_code, entity_id)
--    WHERE status <> 'completada' = max 1 alerta activa por regla+entidad
-- B. tasks CHECK XOR (entity_type IS NULL) = (entity_id IS NULL) = PATRON XOR
--    simetrico con IS NULL
-- C. activities activity_type 8-enum + entity_type 7-enum granular
-- D. clinic_departments PARTIAL UNIQ (org, lower(trim(name))) WHERE is_active
--    = unicidad case/whitespace insensitive solo mientras activo
-- E. app_modules code CHECK regex ^[a-z0-9_]{3,40}$ slug enforcer
-- F. folio_counters PK TRIPLE (scope_id, kind, year) + DEFINER-only con
--    SELECT FOR UPDATE = contador atomico por scope/tipo/ano
-- G. staff_time_entries hours CHECK (0 < hours <= 16) + activity 9-enum
-- H. supply_dispatches PARTIAL UNIQ idempotency (org, supply, date,
--    reference) WHERE reference IS NOT NULL (si hay ref, unique)
-- I. supply_movements.kind 2-enum (entrada/ajuste) - sin borrados
--    (immutable audit)
-- J. 2 PARTIAL INDEX tasks (operator_id, due_date) + (assignee_id)
--    WHERE status='abierta' (optimizacion bandeja activa)
-- K. tasks priority 3-enum + status 3-enum + entity_type 6-enum
-- L. supplies UNIQUE (org, code) + stock_on_hand + reorder_point (ERP)
-- M. 9 DEFINER-only (4 supplies + folio_counters + holidays + clinic_dpt
--    + staff_time + module_usage)

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 26 de #360) - no ejecutable. '
    '13 tablas ops diarias. Ver hallazgos A (one-open alerts), B (XOR '
    'simetrico IS NULL), F (PK TRIPLE contador atomico), H (PARTIAL UNIQ '
    'idempotency con reference).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. activities - CRM touch log
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.activities (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  organization_id uuid,
  entity_type     text NOT NULL,
  entity_id       uuid NOT NULL,
  activity_type   text NOT NULL,
  body            text NOT NULL,
  occurred_at     timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  outcome         text,
  next_step       text,
  next_step_date  date,
  contact_person  text,
  documents_sent  text[] NOT NULL DEFAULT '{}'::text[],
  CONSTRAINT activities_pkey PRIMARY KEY (id),
  CONSTRAINT activities_activity_type_check CHECK ((activity_type = ANY (ARRAY['llamada'::text, 'whatsapp'::text, 'correo'::text, 'reunion'::text, 'presencial'::text, 'videollamada'::text, 'nota'::text, 'sistema'::text]))),
  CONSTRAINT activities_entity_type_check CHECK ((entity_type = ANY (ARRAY['organization'::text, 'lead'::text, 'opportunity'::text, 'submission'::text, 'glosa'::text, 'task'::text, 'habilitation'::text]))),
  CONSTRAINT activities_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT activities_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS activities_entity_idx ON public.activities USING btree (entity_type, entity_id, occurred_at DESC);
CREATE INDEX IF NOT EXISTS activities_operator_id_fk_idx ON public.activities USING btree (operator_id);
CREATE INDEX IF NOT EXISTS activities_org_idx ON public.activities USING btree (organization_id);
ALTER TABLE public.activities ENABLE ROW LEVEL SECURITY;

CREATE POLICY activities_delete ON public.activities FOR DELETE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text]));
CREATE POLICY activities_insert ON public.activities FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));
CREATE POLICY activities_select ON public.activities FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY activities_update ON public.activities FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));


-- ============================================================================
-- 2. alerts - PARTIAL UNIQ one-open
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.alerts (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  organization_id uuid,
  rule_code       text NOT NULL,
  severity        text NOT NULL,
  entity_type     text NOT NULL,
  entity_id       uuid NOT NULL,
  title           text NOT NULL,
  due_on          date,
  assignee_id     uuid,
  status          text NOT NULL DEFAULT 'abierta'::text,
  snoozed_until   date,
  created_at      timestamptz NOT NULL DEFAULT now(),
  resolved_at     timestamptz,
  CONSTRAINT alerts_pkey PRIMARY KEY (id),
  CONSTRAINT alerts_severity_check CHECK ((severity = ANY (ARRAY['critica'::text, 'alta'::text, 'media'::text, 'info'::text]))),
  CONSTRAINT alerts_status_check CHECK ((status = ANY (ARRAY['abierta'::text, 'pospuesta'::text, 'completada'::text]))),
  CONSTRAINT alerts_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.profiles(id),
  CONSTRAINT alerts_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT alerts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS alerts_assignee_id_fk_idx ON public.alerts USING btree (assignee_id);
CREATE UNIQUE INDEX IF NOT EXISTS alerts_open_uq ON public.alerts USING btree (rule_code, entity_id) WHERE (status <> 'completada'::text);
CREATE INDEX IF NOT EXISTS alerts_operator_idx ON public.alerts USING btree (operator_id, status, severity);
CREATE INDEX IF NOT EXISTS alerts_organization_id_fk_idx ON public.alerts USING btree (organization_id);
ALTER TABLE public.alerts ENABLE ROW LEVEL SECURITY;

CREATE POLICY alerts_insert ON public.alerts FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));
CREATE POLICY alerts_select ON public.alerts FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY alerts_update ON public.alerts FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));


-- ============================================================================
-- 3. tasks - CHECK XOR simetrico + PARTIAL IDX bandeja
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tasks (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  organization_id uuid,
  title           text NOT NULL,
  priority        text NOT NULL DEFAULT 'media'::text,
  assignee_id     uuid,
  due_date        date NOT NULL DEFAULT CURRENT_DATE,
  status          text NOT NULL DEFAULT 'abierta'::text,
  completed_at    timestamptz,
  entity_type     text,
  entity_id       uuid,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT tasks_pkey PRIMARY KEY (id),
  CONSTRAINT tasks_check CHECK (((entity_type IS NULL) = (entity_id IS NULL))),
  CONSTRAINT tasks_entity_type_check CHECK ((entity_type = ANY (ARRAY['organization'::text, 'lead'::text, 'opportunity'::text, 'submission'::text, 'glosa'::text, 'habilitation'::text]))),
  CONSTRAINT tasks_priority_check CHECK ((priority = ANY (ARRAY['alta'::text, 'media'::text, 'baja'::text]))),
  CONSTRAINT tasks_status_check CHECK ((status = ANY (ARRAY['abierta'::text, 'completada'::text, 'cancelada'::text]))),
  CONSTRAINT tasks_title_check CHECK ((length(TRIM(BOTH FROM title)) >= 3)),
  CONSTRAINT tasks_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.profiles(id),
  CONSTRAINT tasks_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT tasks_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_tasks_assignee ON public.tasks USING btree (assignee_id);
CREATE INDEX IF NOT EXISTS idx_tasks_entity ON public.tasks USING btree (entity_type, entity_id);
CREATE INDEX IF NOT EXISTS tasks_assignee_idx ON public.tasks USING btree (assignee_id) WHERE (status = 'abierta'::text);
CREATE INDEX IF NOT EXISTS tasks_entity_id_sofa_ix ON public.tasks USING btree (entity_id);
CREATE INDEX IF NOT EXISTS tasks_open_idx ON public.tasks USING btree (operator_id, due_date) WHERE (status = 'abierta'::text);
CREATE INDEX IF NOT EXISTS tasks_organization_id_fk_idx ON public.tasks USING btree (organization_id);
ALTER TABLE public.tasks ENABLE ROW LEVEL SECURITY;

CREATE POLICY tasks_delete ON public.tasks FOR DELETE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY tasks_insert ON public.tasks FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));
CREATE POLICY tasks_select ON public.tasks FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY tasks_update ON public.tasks FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text]));


-- ============================================================================
-- 4. app_modules + 5. module_usage
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.app_modules (
  code       text NOT NULL,
  label      text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 100,
  CONSTRAINT app_modules_pkey PRIMARY KEY (code),
  CONSTRAINT app_modules_code_check CHECK ((code ~ '^[a-z0-9_]{3,40}$'::text))
);
ALTER TABLE public.app_modules ENABLE ROW LEVEL SECURITY;

CREATE POLICY app_modules_select ON public.app_modules FOR SELECT TO authenticated USING (true);


CREATE TABLE IF NOT EXISTS public.module_usage (
  user_id      uuid NOT NULL,
  module_code  text NOT NULL,
  clicks       integer NOT NULL DEFAULT 0,
  last_used_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT module_usage_pkey PRIMARY KEY (user_id, module_code),
  CONSTRAINT module_usage_module_code_fkey FOREIGN KEY (module_code) REFERENCES public.app_modules(code) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_module_usage_module_code ON public.module_usage USING btree (module_code);
ALTER TABLE public.module_usage ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.module_usage IS '[rls: DEFINER-only] Metricas de uso de modulos. Acceso via RPCs. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 6. holidays (DEFINER-only)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.holidays (
  day      date NOT NULL,
  name     text NOT NULL,
  note     text,
  added_by uuid,
  CONSTRAINT holidays_pkey PRIMARY KEY (day),
  CONSTRAINT holidays_name_check CHECK ((length(TRIM(BOTH FROM name)) >= 3)),
  CONSTRAINT holidays_added_by_fkey FOREIGN KEY (added_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.holidays ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.holidays IS '[rls: DEFINER-only] Dias feriados RD. Acceso via RPCs holidays_* y app.is_business_day(). RLS enabled sin policy es intencional (edicion super_admin).';


-- ============================================================================
-- 7. staff_time_entries - hours CHECK 0-16 + activity 9-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.staff_time_entries (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  work_date       date NOT NULL,
  hours           numeric(4,2) NOT NULL,
  activity        text NOT NULL,
  note            text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT staff_time_entries_pkey PRIMARY KEY (id),
  CONSTRAINT staff_time_entries_activity_check CHECK ((activity = ANY (ARRAY['facturacion'::text, 'glosas'::text, 'codificacion'::text, 'habilitacion'::text, 'renegociacion'::text, 'auditoria'::text, 'comercial'::text, 'administrativa'::text, 'otro'::text]))),
  CONSTRAINT staff_time_entries_hours_check CHECK (((hours > (0)::numeric) AND (hours <= (16)::numeric))),
  CONSTRAINT staff_time_entries_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT staff_time_entries_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_staff_time_entries_user_id ON public.staff_time_entries USING btree (user_id);
CREATE INDEX IF NOT EXISTS staff_time_entries_ix ON public.staff_time_entries USING btree (organization_id, work_date);
ALTER TABLE public.staff_time_entries ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.staff_time_entries IS '[rls: DEFINER-only] Horas trabajadas por staff. Acceso via RPCs staff_time_entry_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 8-11. SUPPLIES inventory (4 tablas)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.supplies (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  code            text NOT NULL,
  name            text NOT NULL,
  unit            text NOT NULL DEFAULT 'unidad'::text,
  unit_cost       numeric(14,2),
  billable        boolean NOT NULL DEFAULT true,
  procedure_id    uuid,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  stock_on_hand   numeric NOT NULL DEFAULT 0,
  reorder_point   numeric NOT NULL DEFAULT 0,
  CONSTRAINT supplies_pkey PRIMARY KEY (id),
  CONSTRAINT supplies_organization_id_code_key UNIQUE (organization_id, code),
  CONSTRAINT supplies_code_check CHECK (((length(TRIM(BOTH FROM code)) >= 1) AND (length(TRIM(BOTH FROM code)) <= 40))),
  CONSTRAINT supplies_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 2) AND (length(TRIM(BOTH FROM name)) <= 160))),
  CONSTRAINT supplies_unit_cost_check CHECK (((unit_cost IS NULL) OR (unit_cost >= (0)::numeric))),
  CONSTRAINT supplies_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT supplies_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_supplies_procedure_id ON public.supplies USING btree (procedure_id);
ALTER TABLE public.supplies ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.supplies IS '[rls: DEFINER-only] Insumos (catalogo, despachos, movimientos, uso). Acceso via RPCs supply_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.supply_dispatches (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  supply_id       uuid NOT NULL,
  dispatched_on   date NOT NULL,
  quantity        numeric(12,2) NOT NULL,
  reference       text,
  source          text NOT NULL DEFAULT 'manual'::text,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT supply_dispatches_pkey PRIMARY KEY (id),
  CONSTRAINT supply_dispatches_quantity_check CHECK ((quantity > (0)::numeric)),
  CONSTRAINT supply_dispatches_source_check CHECK ((source = ANY (ARRAY['manual'::text, 'excel'::text]))),
  CONSTRAINT supply_dispatches_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT supply_dispatches_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT supply_dispatches_supply_id_fkey FOREIGN KEY (supply_id) REFERENCES public.supplies(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_supply_dispatches_supply_id ON public.supply_dispatches USING btree (supply_id);
CREATE INDEX IF NOT EXISTS supply_dispatches_ix ON public.supply_dispatches USING btree (organization_id, dispatched_on);
CREATE UNIQUE INDEX IF NOT EXISTS supply_dispatches_ref_ux ON public.supply_dispatches USING btree (organization_id, supply_id, dispatched_on, reference) WHERE (reference IS NOT NULL);
ALTER TABLE public.supply_dispatches ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.supply_dispatches IS '[rls: DEFINER-only] Insumos (catalogo, despachos, movimientos, uso). Acceso via RPCs supply_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.supply_movements (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  supply_id       uuid NOT NULL,
  kind            text NOT NULL,
  quantity        numeric NOT NULL,
  moved_on        date NOT NULL DEFAULT CURRENT_DATE,
  reference       text,
  notes           text,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT supply_movements_pkey PRIMARY KEY (id),
  CONSTRAINT supply_movements_kind_check CHECK ((kind = ANY (ARRAY['entrada'::text, 'ajuste'::text]))),
  CONSTRAINT supply_movements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT supply_movements_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id),
  CONSTRAINT supply_movements_supply_id_fkey FOREIGN KEY (supply_id) REFERENCES public.supplies(id)
);
CREATE INDEX IF NOT EXISTS supply_movements_created_by_idx ON public.supply_movements USING btree (created_by);
CREATE INDEX IF NOT EXISTS supply_movements_org_idx ON public.supply_movements USING btree (organization_id, moved_on DESC);
CREATE INDEX IF NOT EXISTS supply_movements_supply_idx ON public.supply_movements USING btree (supply_id);
ALTER TABLE public.supply_movements ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.supply_movements IS '[rls: DEFINER-only] Insumos (catalogo, despachos, movimientos, uso). Acceso via RPCs supply_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.supply_usage (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid,
  supply_id       uuid NOT NULL,
  used_on         date NOT NULL,
  quantity        numeric(12,2) NOT NULL,
  patient_name    text,
  procedure_note  text,
  service_line_id uuid,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT supply_usage_pkey PRIMARY KEY (id),
  CONSTRAINT supply_usage_quantity_check CHECK ((quantity > (0)::numeric)),
  CONSTRAINT supply_usage_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT supply_usage_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT supply_usage_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT supply_usage_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL,
  CONSTRAINT supply_usage_supply_id_fkey FOREIGN KEY (supply_id) REFERENCES public.supplies(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_supply_usage_provider_id ON public.supply_usage USING btree (provider_id);
CREATE INDEX IF NOT EXISTS idx_supply_usage_service_line_id ON public.supply_usage USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS idx_supply_usage_supply_id ON public.supply_usage USING btree (supply_id);
CREATE INDEX IF NOT EXISTS supply_usage_ix ON public.supply_usage USING btree (organization_id, used_on);
ALTER TABLE public.supply_usage ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.supply_usage IS '[rls: DEFINER-only] Insumos (catalogo, despachos, movimientos, uso). Acceso via RPCs supply_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 12. clinic_departments + 13. folio_counters
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.clinic_departments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  name            text NOT NULL,
  is_active       boolean NOT NULL DEFAULT true,
  created_by      uuid DEFAULT auth.uid(),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT clinic_departments_pkey PRIMARY KEY (id),
  CONSTRAINT clinic_departments_name_check CHECK (((length(btrim(name)) >= 1) AND (length(btrim(name)) <= 120))),
  CONSTRAINT clinic_departments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS clinic_departments_org_idx ON public.clinic_departments USING btree (organization_id) WHERE is_active;
CREATE UNIQUE INDEX IF NOT EXISTS clinic_departments_org_name_uidx ON public.clinic_departments USING btree (organization_id, lower(btrim(name))) WHERE is_active;
ALTER TABLE public.clinic_departments ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.clinic_departments IS '[rls: DEFINER-only] Departamentos de clinica. Acceso via RPCs clinic_departments_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.folio_counters (
  scope_id   uuid NOT NULL,
  kind       text NOT NULL,
  year       smallint NOT NULL,
  last_value integer NOT NULL DEFAULT 0,
  CONSTRAINT folio_counters_pkey PRIMARY KEY (scope_id, kind, year)
);
ALTER TABLE public.folio_counters ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.folio_counters IS '[rls: DEFINER-only] Contadores atomicos de folio por organizacion. Acceso via RPCs folio_* con SELECT ... FOR UPDATE. RLS enabled sin policy es intencional (concurrencia controlada).';


-- Totales acumulados: 411 objetos versionados (398 + 13).
