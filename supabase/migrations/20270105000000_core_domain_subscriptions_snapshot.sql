-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 8 tablas subscription_* + 1 secuencia
--                   + 22 funciones del motor ya estan aplicadas alli; este
--                   archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 12b - suscripciones.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 12b DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270105000000_core_domain_subscriptions_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 12b - suscripciones)
--
-- QUE ES ESTO
-- -----------
-- 8 tablas + 1 secuencia + 22 funciones del motor de suscripciones. Segundo
-- tercio del PR 12. Modelo completo de lifecycle de suscripcion SaaS
-- (trial -> activa -> pendiente_pago -> solo_lectura -> suspendida -> cancelada)
-- con facturacion mensual/anual, descuento por volumen de medicos, ITBIS
-- parametrizable, y RPC publica (sub_json) que la UI consume.
--
-- 8 TABLAS:
--   subscription_params            - catalogo de parametros (itbis_rate, umbrales)
--   subscription_volume_discounts  - catalogo de descuentos por volumen
--   subscriptions                  - una por organization, 23 cols, workflow completo
--   subscription_events            - event log del workflow
--   subscription_invoices          - pre-facturas internas (fiscal=false forzado)
--   subscription_invoice_lines     - lineas de la pre-factura
--   subscription_payments          - pagos aplicados
--   subscription_export_requests   - solicitudes de exportacion por cliente
--
-- 1 SECUENCIA:
--   subscription_invoice_seq       - numero del folio PF-YYYY-NNNNNN
--
-- 22 FUNCIONES (21 DEFINER + 1 INVOKER):
--   Core: sub_log, sub_state, sub_state_message (INVOKER), sub_param,
--         sub_next_number, sub_require_admin
--   Pricing: sub_period_end (IMMUTABLE), sub_price, sub_volume_pct,
--            sub_totals, sub_quote
--   Operations: sub_apply_plan, sub_make_invoice, sub_generate,
--               sub_generate_due
--   Workflow: sub_advance_core, sub_advance_one, sub_overdue,
--             sub_export_gate, sub_json, sub_blocks_write
--   Trigger: check_subscription_org (verifica organization.kind='client')
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. PATRON RLS DEFINER-ONLY CONFIRMADO EN TODAS (8/8)
--
--    8 de 8 tablas tienen RLS enabled sin NINGUNA policy. Patron igual a
--    PR 12a: datos financieros entre organizaciones nunca se filtran via
--    RLS. Acceso solo via funciones SECURITY DEFINER (sub_*, plan_*).
--
-- B. subscriptions UNIQUE (organization_id) = 1:1 con organizations
--
--    UNIQUE constraint en organization_id. Semantica: una organizacion
--    puede tener EXACTAMENTE una suscripcion. Patron 1:1 via UNIQUE no FK.
--
-- C. subscriptions.cycle enum mensual|anual + state 6-enum
--
--    state in (prueba, activa, pendiente_pago, solo_lectura, suspendida,
--    cancelada). 6 estados forman un workflow claro:
--      prueba -> activa (al converted_on)
--      cualquiera -> pendiente_pago (factura vencida)
--      pendiente_pago -> solo_lectura (>=20 dias atraso)
--      solo_lectura -> suspendida (>=60 dias atraso)
--      cualquiera -> cancelada (al cancel_effective_on)
--
-- D. subscriptions tiene 23 cols porque modela el lifecycle completo:
--
--      trial_started_on, trial_ends_on, converted_on,
--      billing_start_on, period_start, period_end, next_billing_on,
--      pending_plan_code, pending_plan_from, pending_founder,
--      cancel_requested_on, cancel_requested_by, cancel_effective_on,
--      retention_until, state_changed_on.
--
--    Cada campo es un hito observable. Patron "fat state machine" con
--    todos los timestamps explicitos en vez de derivados.
--
-- E. subscriptions CHECK (pending_plan_code IS NULL) = (pending_plan_from IS NULL)
--
--    Par booleano: o ambos estan seteados (cambio pendiente) o ambos NULL
--    (sin cambio). Garantiza coherencia sin usar un sub-objeto.
--
-- F. subscription_invoices CHECK (fiscal = false) FORZADO
--
--    Las pre-facturas NUNCA son fiscales. El e-NCF/e-CF se emite fuera de
--    SOFA. Este CHECK impide que alguien marque una pre-factura como
--    fiscal, lo que confundiria al cliente. El mensaje en sub_json
--    confirma: "Las pre-facturas son documentos internos de SOFA".
--
-- G. subscription_invoices workflow 4 CHECKs:
--
--      status in (borrador, emitida_externa, pagada, vencida)
--      kind   in (alta, mensual, anual, cambio_plan)
--      status = 'borrador' OR issued_on AND due_on NOT NULL
--      status <> 'pagada'  OR paid_on NOT NULL
--      period_end >= period_start
--
--    Garantias en DB independientes del codigo. Patron defensa en
--    profundidad.
--
-- H. PARTIAL UNIQUE en subscription_invoices
--
--      UNIQUE (subscription_id, kind, period_start) WHERE kind IN
--        (alta, mensual, anual)
--
--    Permite UN cambio_plan por periodo pero no duplicar alta/mensual/anual.
--    Patron "partial unique" para dualidad exclusiva/libre segun kind.
--
-- I. folio PF-YYYY-NNNNNN con TZ dominicana (como ROF del PR 10.3b)
--
--    app.sub_next_number() usa:
--      'PF-' || to_char(now() AT TIME ZONE 'America/Santo_Domingo', 'YYYY')
--         || '-' || lpad(nextval('subscription_invoice_seq'), 6, '0')
--
--    Mismo patron que office_receptions.folio pero con secuencia distinta
--    y prefijo 'PF-'. Ano de creacion + numero global (no reinicia).
--
-- J. subscription_export_requests PARTIAL UNIQUE para "una abierta"
--
--      UNIQUE (subscription_id) WHERE status IN (solicitada,
--        en_preparacion, lista)
--
--    Impide dos solicitudes "activas" simultaneas. Al cambiar a 'entregada'
--    o 'cancelada' se libera el slot.
--
-- K. sub_advance_one es el corazon del workflow
--
--    Procesa una suscripcion por dia:
--    1. Cancelacion diferida (cancel_effective_on pasado -> cancelada)
--    2. Bajada de plan programada (pending_plan_* -> aplica)
--    3. Marca pre-facturas como 'vencida' (due_on < today)
--    4. Calcula dias de atraso desde la factura vencida mas vieja
--    5. Determina nuevo estado: pendiente_pago / solo_lectura / suspendida
--       segun umbrales en subscription_params
--    6. Loggea al sub_log si hubo cambio
--
--    Umbrales parametrizados:
--      overdue_notice_day      (dia 1, aviso)
--      overdue_app_notice_day  (dia 10, aviso en app)
--      overdue_readonly_day    (dia 20, solo lectura)
--      overdue_suspend_day     (dia 60, suspendida)
--
-- L. sub_quote prorratea por cambios de plan en el periodo
--
--    Itera organization_plans que solapan con el periodo y genera UNA
--    linea por tramo con prorrateo (dias en el plan / dias totales).
--    Al cambiar de plan a mitad de mes, el cliente paga proporcional.
--
-- M. sub_json es el punto unico que lee la UI "Mi suscripcion"
--
--    Retorna JSON con: estado, plan actual, pre-facturas, exports, gate
--    de exportacion, alerts (mensajes humanos), proyeccion de proxima
--    cuota. Toda la logica de visualizacion se centraliza aqui.
--
-- N. sub_apply_plan usa pg_advisory_xact_lock
--
--    Igual que guard_plan_* (PR 11): serializa el cambio de plan por org
--    para evitar race conditions en organization_plans.
--
-- O. TABLAS NO VERSIONADAS AUN REFERENCIADAS:
--
--    - public.organization_plans         (usada por sub_apply_plan, sub_quote)
--    - public.sofa_real_client_organizations (vista, en sub_advance_core,
--                                             sub_generate_due)
--
--    Agregar a Pfinal. organization_plans probablemente va en PR 12c o
--    posterior (es el "historial de planes" de cada cliente).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 12b de #360) - no ejecutable '
    'en limpio todavia. Versiona 8 tablas de suscripciones + 1 secuencia '
    '+ 22 funciones del motor. Ver hallazgos A (DEFINER-only 8/8), F '
    '(fiscal=false forzado) y K (sub_advance_one = corazon del workflow).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- Secuencia para folios PF-YYYY-NNNNNN de pre-facturas.
-- ============================================================================
CREATE SEQUENCE IF NOT EXISTS public.subscription_invoice_seq
  AS bigint
  START WITH 1
  INCREMENT BY 1
  MINVALUE 1
  NO CYCLE
  CACHE 1;


-- ============================================================================
-- 1. public.subscription_params - catalogo de parametros del motor
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_params (
  code       text NOT NULL,
  label      text NOT NULL,
  value      numeric,
  unit       text NOT NULL,
  note       text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscription_params_pkey PRIMARY KEY (code),
  CONSTRAINT subscription_params_code_check CHECK (code ~ '^[a-z0-9_]+$'),
  CONSTRAINT subscription_params_value_check CHECK (value IS NULL OR value >= (0)::numeric)
);
ALTER TABLE public.subscription_params ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_params IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 2. public.subscription_volume_discounts - descuentos por volumen de medicos
--    PK = min_doctors (hallazgo integrated). min_doctors >= 2 (sin descuento
--    para 1 medico). pct > 0 AND pct <= 100.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_volume_discounts (
  min_doctors integer NOT NULL,
  pct         numeric(5,2) NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscription_volume_discounts_pkey PRIMARY KEY (min_doctors),
  CONSTRAINT subscription_volume_discounts_min_doctors_check CHECK (min_doctors >= 2),
  CONSTRAINT subscription_volume_discounts_pct_check CHECK (pct > (0)::numeric AND pct <= (100)::numeric)
);
ALTER TABLE public.subscription_volume_discounts ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_volume_discounts IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 3. public.subscriptions - una por organization, workflow completo (23 cols)
--    UNIQUE (organization_id) = 1:1 (hallazgo B). 6 states (hallazgo C).
--    Fat state machine con 15 fields de lifecycle (hallazgo D).
--    CHECK par pending_plan_* (hallazgo E).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscriptions (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id      uuid NOT NULL,
  state                text NOT NULL DEFAULT 'pendiente_pago'::text,
  cycle                text NOT NULL DEFAULT 'mensual'::text,
  fictitious_only      boolean NOT NULL DEFAULT false,
  trial_started_on     date,
  trial_ends_on        date,
  converted_on         date,
  billing_start_on     date,
  period_start         date,
  period_end           date,
  next_billing_on      date,
  pending_plan_code    text,
  pending_plan_from    date,
  pending_founder      boolean NOT NULL DEFAULT false,
  cancel_requested_on  date,
  cancel_requested_by  uuid,
  cancel_effective_on  date,
  retention_until      date,
  state_changed_on     date NOT NULL DEFAULT CURRENT_DATE,
  notes                text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscriptions_pkey PRIMARY KEY (id),
  CONSTRAINT subscriptions_organization_id_key UNIQUE (organization_id),
  CONSTRAINT subscriptions_cycle_check CHECK (cycle = ANY (ARRAY['mensual'::text, 'anual'::text])),
  CONSTRAINT subscriptions_state_check CHECK (state = ANY (ARRAY['prueba'::text, 'activa'::text, 'pendiente_pago'::text, 'solo_lectura'::text, 'suspendida'::text, 'cancelada'::text])),
  CONSTRAINT subscriptions_check CHECK (cancel_effective_on IS NULL OR cancel_requested_on IS NULL OR cancel_effective_on >= cancel_requested_on),
  CONSTRAINT subscriptions_check1 CHECK ((pending_plan_code IS NULL) = (pending_plan_from IS NULL)),
  CONSTRAINT subscriptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT subscriptions_pending_plan_code_fkey FOREIGN KEY (pending_plan_code) REFERENCES public.plans(code) ON UPDATE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_subscriptions_pending_plan_code ON public.subscriptions (pending_plan_code);
ALTER TABLE public.subscriptions ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscriptions IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 4. public.subscription_events - event log del workflow
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_events (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  subscription_id uuid,
  event           text NOT NULL,
  from_state      text,
  to_state        text,
  detail          jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT subscription_events_pkey PRIMARY KEY (id),
  CONSTRAINT subscription_events_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT subscription_events_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_subscription_events_subscription_id ON public.subscription_events (subscription_id);
CREATE INDEX IF NOT EXISTS subscription_events_org_idx ON public.subscription_events (organization_id, created_at DESC);
ALTER TABLE public.subscription_events ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_events IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 5. public.subscription_invoices - pre-facturas internas (25 cols)
--    fiscal=false FORZADO (hallazgo F). 4 kinds + 4 statuses. 5 CHECKs
--    workflow (G). PARTIAL UNIQUE para dualidad kind (H).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_invoices (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  subscription_id uuid NOT NULL,
  number          text NOT NULL,
  fiscal          boolean NOT NULL DEFAULT false,
  kind            text NOT NULL,
  period_start    date NOT NULL,
  period_end      date NOT NULL,
  status          text NOT NULL DEFAULT 'borrador'::text,
  providers       integer NOT NULL DEFAULT 0,
  subtotal        numeric(12,2) NOT NULL DEFAULT 0,
  discount_pct    numeric(5,2) NOT NULL DEFAULT 0,
  discount_amount numeric(12,2) NOT NULL DEFAULT 0,
  itbis_rate      numeric(5,2),
  itbis_amount    numeric(12,2),
  total           numeric(12,2) NOT NULL DEFAULT 0,
  amount_paid     numeric(12,2) NOT NULL DEFAULT 0,
  issued_on       date,
  due_on          date,
  external_ref    text,
  paid_on         date,
  note            text,
  created_by      uuid DEFAULT auth.uid(),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscription_invoices_pkey PRIMARY KEY (id),
  CONSTRAINT subscription_invoices_number_key UNIQUE (number),
  CONSTRAINT subscription_invoices_amount_paid_check CHECK (amount_paid >= (0)::numeric),
  CONSTRAINT subscription_invoices_check CHECK (period_end >= period_start),
  CONSTRAINT subscription_invoices_check1 CHECK (status = 'borrador'::text OR (issued_on IS NOT NULL AND due_on IS NOT NULL)),
  CONSTRAINT subscription_invoices_check2 CHECK (status <> 'pagada'::text OR paid_on IS NOT NULL),
  CONSTRAINT subscription_invoices_discount_pct_check CHECK (discount_pct >= (0)::numeric AND discount_pct <= (100)::numeric),
  CONSTRAINT subscription_invoices_fiscal_check CHECK (fiscal = false),
  CONSTRAINT subscription_invoices_kind_check CHECK (kind = ANY (ARRAY['alta'::text, 'mensual'::text, 'anual'::text, 'cambio_plan'::text])),
  CONSTRAINT subscription_invoices_providers_check CHECK (providers >= 0),
  CONSTRAINT subscription_invoices_status_check CHECK (status = ANY (ARRAY['borrador'::text, 'emitida_externa'::text, 'pagada'::text, 'vencida'::text])),
  CONSTRAINT subscription_invoices_total_check CHECK (total >= (0)::numeric),
  CONSTRAINT subscription_invoices_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT subscription_invoices_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS subscription_invoices_org_idx ON public.subscription_invoices (organization_id, period_start DESC);
-- PARTIAL UNIQUE: permite 1 cambio_plan por periodo, prohibe duplicar alta/mensual/anual.
CREATE UNIQUE INDEX IF NOT EXISTS subscription_invoices_period_uidx ON public.subscription_invoices (subscription_id, kind, period_start) WHERE kind = ANY (ARRAY['alta'::text, 'mensual'::text, 'anual'::text]);
CREATE INDEX IF NOT EXISTS subscription_invoices_status_idx ON public.subscription_invoices (status, due_on);
ALTER TABLE public.subscription_invoices ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_invoices IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 6. public.subscription_invoice_lines - lineas de pre-factura
--    Sin organization_id directo (via invoice_id), patron ya visto en 10.3b.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_invoice_lines (
  id             uuid NOT NULL DEFAULT gen_random_uuid(),
  invoice_id     uuid NOT NULL,
  sort_order     integer NOT NULL DEFAULT 1,
  concept        text NOT NULL,
  plan_code      text,
  providers      integer,
  unit_price     numeric(12,2),
  days           integer,
  days_in_period integer,
  amount         numeric(12,2) NOT NULL,
  detail         jsonb NOT NULL DEFAULT '{}'::jsonb,
  CONSTRAINT subscription_invoice_lines_pkey PRIMARY KEY (id),
  CONSTRAINT subscription_invoice_lines_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.subscription_invoices(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS subscription_invoice_lines_inv_idx ON public.subscription_invoice_lines (invoice_id, sort_order);
ALTER TABLE public.subscription_invoice_lines ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_invoice_lines IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 7. public.subscription_payments - pagos aplicados a pre-facturas
--    amount > 0 (estricto, no >=). method 6-enum. reference >= 3 chars.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_payments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  invoice_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  amount          numeric(12,2) NOT NULL,
  paid_on         date NOT NULL,
  reference       text NOT NULL,
  method          text NOT NULL DEFAULT 'transferencia'::text,
  registered_by   uuid DEFAULT auth.uid(),
  registered_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscription_payments_pkey PRIMARY KEY (id),
  CONSTRAINT subscription_payments_amount_check CHECK (amount > (0)::numeric),
  CONSTRAINT subscription_payments_method_check CHECK (method = ANY (ARRAY['transferencia'::text, 'deposito'::text, 'efectivo'::text, 'cheque'::text, 'tarjeta'::text, 'otro'::text])),
  CONSTRAINT subscription_payments_reference_check CHECK (length(TRIM(BOTH FROM reference)) >= 3),
  CONSTRAINT subscription_payments_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.subscription_invoices(id) ON DELETE CASCADE,
  CONSTRAINT subscription_payments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_subscription_payments_organization_id ON public.subscription_payments (organization_id);
CREATE INDEX IF NOT EXISTS subscription_payments_inv_idx ON public.subscription_payments (invoice_id);
ALTER TABLE public.subscription_payments ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_payments IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- 8. public.subscription_export_requests - solicitudes de export por cliente
--    PARTIAL UNIQUE para "una abierta a la vez" (hallazgo J). 5 statuses.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.subscription_export_requests (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  subscription_id uuid NOT NULL,
  requested_at    timestamptz NOT NULL DEFAULT now(),
  requested_by    uuid DEFAULT auth.uid(),
  effective_on    date NOT NULL,
  retention_until date NOT NULL,
  status          text NOT NULL DEFAULT 'solicitada'::text,
  file_ref        text,
  note            text,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT subscription_export_requests_pkey PRIMARY KEY (id),
  CONSTRAINT subscription_export_requests_status_check CHECK (status = ANY (ARRAY['solicitada'::text, 'en_preparacion'::text, 'lista'::text, 'entregada'::text, 'cancelada'::text])),
  CONSTRAINT subscription_export_requests_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT subscription_export_requests_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id) ON DELETE CASCADE
);
-- PARTIAL UNIQUE: solo una solicitud "abierta" por suscripcion.
CREATE UNIQUE INDEX IF NOT EXISTS subscription_export_requests_open_uidx ON public.subscription_export_requests (subscription_id) WHERE status = ANY (ARRAY['solicitada'::text, 'en_preparacion'::text, 'lista'::text]);
CREATE INDEX IF NOT EXISTS subscription_export_requests_org_idx ON public.subscription_export_requests (organization_id, requested_at DESC);
ALTER TABLE public.subscription_export_requests ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.subscription_export_requests IS '[rls: DEFINER-only] Facturacion SOFA (suscripciones ARS en pesos). Acceso via RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';


-- ============================================================================
-- FUNCIONES DEL MOTOR (app.sub_*, app.check_subscription_org)
-- ============================================================================

-- ----------------------------------------------------------------------------
-- check_subscription_org() [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.check_subscription_org()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists (select 1 from public.organizations o where o.id = new.organization_id and o.kind = 'client') then
    raise exception 'La suscripción es de un cliente (médico o centro), no de la organización de SOFA. Elija un cliente de la lista.' using errcode = '23514';
  end if;
  return new;
end $function$

-- ----------------------------------------------------------------------------
-- sub_advance_core(p_on date) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_advance_core(p_on date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; v_chg text; v_changes jsonb := '[]'::jsonb; v_drafts int;
begin
  for s in select x.id, x.organization_id from public.subscriptions x where x.state <> 'cancelada' and x.organization_id in (select id from public.sofa_real_client_organizations) order by x.created_at loop
    v_chg := app.sub_advance_one(s.id, p_on);
    if v_chg is not null then v_changes := v_changes || jsonb_build_array(jsonb_build_object('organization_id', s.organization_id, 'estado', v_chg)); end if;
  end loop;
  v_drafts := app.sub_generate_due(p_on);
  return jsonb_build_object('al', p_on, 'cambios', v_changes, 'borradores_generados', v_drafts);
end $function$

-- ----------------------------------------------------------------------------
-- sub_advance_one(p_id uuid, p_on date) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_advance_one(p_id uuid, p_on date)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s public.subscriptions; v_old text; v_new text; v_since date; v_days int; v_n int;
  v_ro int := coalesce(app.sub_param('overdue_readonly_day'), 20)::int; v_su int := coalesce(app.sub_param('overdue_suspend_day'), 60)::int;
begin
  select * into s from public.subscriptions x where x.id = p_id for update;
  if not found or s.state = 'cancelada' then return null; end if;
  v_old := s.state;
  -- 1 · Cancelación a fin de mes: al día siguiente queda cancelada (los datos se conservan según la retención)
  if s.cancel_effective_on is not null and p_on > s.cancel_effective_on then
    update public.subscriptions set state = 'cancelada', state_changed_on = p_on where id = s.id;
    perform app.sub_log(s.organization_id, s.id, 'cancelada', v_old, 'cancelada', jsonb_build_object('retencion_hasta', s.retention_until, 'el', p_on));
    return 'cancelada';
  end if;
  -- 2 · Bajada de plan programada: entra el mes siguiente
  if s.pending_plan_code is not null and p_on >= s.pending_plan_from then
    perform app.sub_apply_plan(s.organization_id, s.pending_plan_code, s.pending_plan_from, 'Bajada de plan programada (suscripción)', s.pending_founder);
    perform app.sub_log(s.organization_id, s.id, 'bajada_de_plan_aplicada', v_old, v_old, jsonb_build_object('plan', s.pending_plan_code, 'desde', s.pending_plan_from));
    update public.subscriptions set pending_plan_code = null, pending_plan_from = null, pending_founder = false where id = s.id;
    select * into s from public.subscriptions x where x.id = p_id;
  end if;
  -- 3 · Pre-facturas emitidas con la fecha de pago ya vencida
  update public.subscription_invoices set status = 'vencida' where subscription_id = s.id and status = 'emitida_externa' and due_on < p_on;
  get diagnostics v_n = row_count;
  if v_n > 0 then perform app.sub_log(s.organization_id, s.id, 'prefacturas_vencidas', null, null, jsonb_build_object('cantidad', v_n, 'al', p_on)); end if;
  -- 4 · Días de atraso (desde el vencimiento de la pre-factura vencida más antigua)
  select min(i.due_on) into v_since from public.subscription_invoices i where i.subscription_id = s.id and i.status = 'vencida';
  v_days := case when v_since is null then 0 else p_on - v_since end;
  -- 5 · Estado que corresponde
  if v_since is not null then
    v_new := case when v_days >= v_su then 'suspendida' when v_days >= v_ro then 'solo_lectura' else 'pendiente_pago' end;
  elsif s.converted_on is not null then
    v_new := 'activa';
  elsif s.state = 'prueba' then
    v_new := case when s.trial_ends_on is not null and s.trial_ends_on < p_on then 'pendiente_pago' else 'prueba' end;
  elsif s.state in ('pendiente_pago','solo_lectura','suspendida') then
    v_new := case when s.retention_until is not null and p_on > s.retention_until then 'suspendida' else 'pendiente_pago' end;
  else
    v_new := s.state;
  end if;
  if v_new is distinct from s.state then
    update public.subscriptions set state = v_new, state_changed_on = p_on, fictitious_only = case when v_new = 'prueba' then fictitious_only else false end where id = s.id;
    perform app.sub_log(s.organization_id, s.id, 'cambio_de_estado', s.state, v_new, jsonb_build_object('dias_de_atraso', v_days, 'al', p_on));
    return v_new;
  end if;
  return null;
end $function$

-- ----------------------------------------------------------------------------
-- sub_apply_plan(p_org uuid, p_plan text, p_starts_on date, p_note text, p_founder boolean) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_apply_plan(p_org uuid, p_plan text, p_starts_on date, p_note text, p_founder boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cur public.organization_plans;
begin
  perform pg_advisory_xact_lock(hashtextextended('plan:' || p_org::text, 0));
  select * into v_cur from public.organization_plans x
   where x.organization_id = p_org and x.status = 'activo' and x.starts_on <= p_starts_on and (x.ends_on is null or x.ends_on >= p_starts_on) order by x.starts_on desc limit 1;
  if found and v_cur.plan_code = p_plan and v_cur.founder_price = coalesce(p_founder, false) then return; end if;
  update public.organization_plans set status = 'cancelado', note = left(coalesce(note, '') || ' [reemplazado el ' || current_date || ']', 500)
   where organization_id = p_org and status = 'activo' and starts_on >= p_starts_on;
  update public.organization_plans set ends_on = p_starts_on - 1, status = case when p_starts_on - 1 < current_date then 'finalizado' else 'activo' end
   where organization_id = p_org and status = 'activo' and starts_on < p_starts_on and (ends_on is null or ends_on >= p_starts_on);
  insert into public.organization_plans (organization_id, plan_code, starts_on, status, founder_price, note)
  values (p_org, p_plan, p_starts_on, 'activo', coalesce(p_founder, false), left(p_note, 500));
end $function$

-- ----------------------------------------------------------------------------
-- sub_blocks_write(p_org uuid) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_blocks_write(p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.plans_enforced(p_org) and coalesce(app.sub_state(p_org) in ('solo_lectura','suspendida','cancelada'), false);
$function$

-- ----------------------------------------------------------------------------
-- sub_export_gate(p_org uuid, p_provider uuid) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_export_gate(p_org uuid, p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_lim integer := app.plan_limit(p_org, 'reclamaciones_mes_por_medico'); v_used integer; v_pct numeric; v_warn numeric := coalesce(app.sub_param('usage_warn_pct'), 80);
  v_blk numeric := coalesce(app.sub_param('export_block_pct'), 100); v_enf boolean := app.plans_enforced(p_org); v_state text := app.sub_state(p_org);
  v_blocked boolean := false; v_reason text; v_plan text;
begin
  if p_provider is not null then v_used := app.plan_claims_used(p_provider);
  else v_used := coalesce((select max(app.plan_claims_used(p.id)) from public.providers p where p.organization_id = p_org and p.is_active and p.provider_type = 'medico'), 0); end if;
  v_pct := case when v_lim is null then null when v_lim = 0 then 100 else round(100.0 * v_used / v_lim, 1) end;
  select p.name into v_plan from public.plans p where p.code = app.org_plan(p_org);
  if v_enf and v_state in ('solo_lectura','suspendida','cancelada') then
    v_blocked := true; v_reason := app.sub_state_message(v_state);
  elsif v_enf and v_lim is not null and v_used * 100 > v_lim * v_blk then
    v_blocked := true;
    v_reason := format('Con el plan «%s» ya pasó el %s %% de sus reclamaciones del mes (%s de %s): no puede exportar más lotes hasta mejorar su plan o hasta el próximo mes. Escriba a SOFA (%s) para subir de plan.',
                       coalesce(v_plan, '—'), v_blk::int, v_used, v_lim, app.plan_contact());
  end if;
  return jsonb_build_object('blocked', v_blocked, 'reason', v_reason, 'used', v_used, 'limit', v_lim, 'pct', v_pct, 'enforced', v_enf,
    'warn', v_pct is not null and v_pct >= v_warn and not v_blocked,
    'warning', case when v_pct is not null and v_pct >= v_warn and not v_blocked then format('Lleva %s de %s reclamaciones este mes (%s %%). Al pasar el %s %% no podrá exportar lotes hasta mejorar su plan o hasta el próximo mes.', v_used, v_lim, v_pct, v_blk::int) end);
end $function$

-- ----------------------------------------------------------------------------
-- sub_generate(p_org uuid, p_start date, p_kind text, p_note text) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_generate(p_org uuid, p_start date, p_kind text, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.subscriptions; v_end date; v_from date; v_q jsonb; v_ex public.subscription_invoices; v_id uuid;
begin
  select * into s from public.subscriptions x where x.organization_id = p_org for update;
  if not found then raise exception 'Este cliente no tiene suscripción. Inicie la prueba o contrate un plan primero.' using errcode = 'P0002'; end if;
  if s.state = 'cancelada' then
    raise exception 'La suscripción de este cliente está cancelada: no se generan más pre-facturas.' using errcode = '23514';
  end if;
  if s.cycle = 'mensual' and p_start <> date_trunc('month', p_start)::date then
    raise exception 'En el ciclo mensual el período empieza el día 1 del mes. Indique el primer día del mes (ej.: 2026-11-01).' using errcode = '22023';
  end if;
  v_end := app.sub_period_end(s.cycle, p_start);
  v_from := greatest(p_start, coalesce(s.billing_start_on, p_start));
  if v_from > v_end then
    raise exception 'El cobro de este cliente empieza el %, después de ese período. Indique un período posterior.', to_char(s.billing_start_on, 'DD/MM/YYYY') using errcode = '22023';
  end if;
  -- La primera cuota del cliente se llama «alta»: pedir otra vez ese mismo período recalcula (o respeta) esa misma pre-factura, no crea otra
  if p_kind <> 'alta' and exists (select 1 from public.subscription_invoices i where i.subscription_id = s.id and i.kind = 'alta' and i.period_start = p_start) then
    p_kind := 'alta';
  end if;
  select * into v_ex from public.subscription_invoices i where i.subscription_id = s.id and i.kind = p_kind and i.period_start = p_start;
  if v_ex.id is not null and v_ex.status <> 'borrador' then
    raise exception 'Ya existe la pre-factura % de ese período (%). No se duplica; si hay un error, genere una de ajuste.', v_ex.number, replace(v_ex.status, '_', ' ') using errcode = '23505';
  end if;
  v_q := app.sub_quote(p_org, v_from, v_end, p_start, v_end);
  v_id := app.sub_make_invoice(p_org, p_kind, p_start, v_end, v_q, p_note, v_ex.id);
  update public.subscriptions set period_start = case when period_end is null or v_end > period_end then p_start else period_start end,
         period_end = case when period_end is null or v_end > period_end then v_end else period_end end,
         next_billing_on = case when next_billing_on is null or v_end + 1 > next_billing_on then v_end + 1 else next_billing_on end
   where id = s.id;
  perform app.sub_log(p_org, s.id, 'prefactura_generada', null, null, jsonb_build_object('invoice', v_id, 'kind', p_kind, 'period_start', p_start, 'total', v_q->'total'));
  return v_id;
end $function$

-- ----------------------------------------------------------------------------
-- sub_generate_due(p_on date) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_generate_due(p_on date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s record; v_n int := 0;
begin
  for s in select x.organization_id, x.next_billing_on, x.cycle from public.subscriptions x
            where x.state = 'activa' and x.next_billing_on is not null and x.next_billing_on <= p_on and x.cancel_effective_on is null
              and x.organization_id in (select id from public.sofa_real_client_organizations) loop
    begin
      perform app.sub_generate(s.organization_id, s.next_billing_on, case when s.cycle = 'anual' then 'anual' else 'mensual' end, 'Generada por el calendario de suscripciones');
      v_n := v_n + 1;
    exception when others then
      perform app.sub_log(s.organization_id, null, 'prefactura_no_generada', null, null, jsonb_build_object('motivo', left(sqlerrm, 250), 'periodo', s.next_billing_on));
    end;
  end loop;
  return v_n;
end $function$

-- ----------------------------------------------------------------------------
-- sub_json(p_org uuid, p_staff boolean) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_json(p_org uuid, p_staff boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s public.subscriptions; v_plan jsonb; v_inv jsonb; v_exp jsonb; v_over jsonb; v_alerts jsonb := '[]'::jsonb; v_pend jsonb; v_gate jsonb; v_proj jsonb; v_cod text := app.org_plan(p_org);
  v_ps date; v_pe date; v_trial_left int;
begin
  select * into s from public.subscriptions x where x.organization_id = p_org;
  v_over := app.sub_overdue(p_org);
  v_gate := app.sub_export_gate(p_org);
  if v_cod is not null then
    select jsonb_build_object('code', p.code, 'name', p.name, 'line', p.line, 'price_monthly', p.price_monthly, 'price_founder', p.price_founder, 'price_annual', p.price_annual,
             'founder_price', coalesce((select x.founder_price from public.organization_plans x where x.organization_id = p_org and x.status = 'activo' and x.starts_on <= current_date and (x.ends_on is null or x.ends_on >= current_date) order by x.starts_on desc limit 1), false))
      into v_plan from public.plans p where p.code = v_cod;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'kind', i.kind, 'period_start', i.period_start, 'period_end', i.period_end, 'status', i.status,
           'total', i.total, 'amount_paid', i.amount_paid, 'balance', i.total - i.amount_paid, 'due_on', i.due_on, 'issued_on', i.issued_on, 'paid_on', i.paid_on,
           'external_ref', i.external_ref, 'discount_pct', i.discount_pct, 'providers', i.providers) order by i.period_start desc, i.created_at desc), '[]'::jsonb) into v_inv
    from public.subscription_invoices i where i.organization_id = p_org and (p_staff or i.status <> 'borrador');
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'requested_at', e.requested_at, 'effective_on', e.effective_on, 'retention_until', e.retention_until, 'status', e.status, 'note', e.note,
           'file_ready', e.file_ref is not null) order by e.requested_at desc), '[]'::jsonb) into v_exp
    from public.subscription_export_requests e where e.organization_id = p_org;
  if s.id is not null then
    if s.pending_plan_code is not null then
      select jsonb_build_object('code', s.pending_plan_code, 'name', (select p.name from public.plans p where p.code = s.pending_plan_code), 'from', s.pending_plan_from) into v_pend;
    end if;
    if s.state = 'prueba' and s.trial_ends_on is not null then v_trial_left := greatest(s.trial_ends_on - current_date, 0); end if;
    -- Proyección de la próxima cuota con los médicos y el plan de hoy (informativa; la pre-factura la genera SOFA)
    begin
      v_ps := coalesce(s.next_billing_on, case when s.cycle = 'anual' then current_date else (date_trunc('month', current_date) + interval '1 month')::date end);
      v_pe := app.sub_period_end(s.cycle, v_ps);
      v_proj := app.sub_quote(p_org, greatest(v_ps, coalesce(s.billing_start_on, v_ps)), v_pe, v_ps, v_pe);
      v_proj := jsonb_build_object('period_start', v_ps, 'period_end', v_pe, 'providers', v_proj->'providers', 'subtotal', v_proj->'subtotal', 'discount_pct', v_proj->'discount_pct',
                                   'discount_amount', v_proj->'discount_amount', 'itbis_amount', v_proj->'itbis_amount', 'total', v_proj->'total');
    exception when others then v_proj := null; end;
    if s.state = 'prueba' then
      v_alerts := v_alerts || to_jsonb(format('Está en el período de prueba (le quedan %s día(s)). Durante la prueba use solo datos ficticios: nada de pacientes reales. Para contratar, escriba a SOFA (%s).', v_trial_left, app.plan_contact()));
    elsif s.state = 'pendiente_pago' and s.converted_on is null and not exists (select 1 from public.subscription_invoices i where i.organization_id = p_org and i.status in ('emitida_externa','vencida')) then
      v_alerts := v_alerts || to_jsonb(format('Su prueba terminó o su suscripción espera el primer pago. Sus datos se conservan%s. Escriba a SOFA (%s) para activarla.',
                                              case when s.retention_until is not null then ' hasta el ' || to_char(s.retention_until, 'DD/MM/YYYY') else '' end, app.plan_contact()));
    end if;
    if v_over->>'message' is not null then v_alerts := v_alerts || to_jsonb(v_over->>'message'); end if;
    if s.state in ('solo_lectura','suspendida','cancelada') and (v_over->>'message') is null then v_alerts := v_alerts || to_jsonb(app.sub_state_message(s.state)); end if;
    if s.cancel_effective_on is not null and s.state <> 'cancelada' then
      v_alerts := v_alerts || to_jsonb(format('Pidió cancelar: su suscripción termina el %s. Podrá pedir la exportación completa de sus datos y los conservamos hasta el %s. Si cambió de idea, puede anular la cancelación antes de esa fecha.',
                                              to_char(s.cancel_effective_on, 'DD/MM/YYYY'), to_char(s.retention_until, 'DD/MM/YYYY')));
    end if;
    if v_pend is not null then
      v_alerts := v_alerts || to_jsonb(format('Su cambio al plan «%s» entra el %s. Las pantallas que ese plan no incluye pasarán a solo lectura (podrá consultarlas).', v_pend->>'name', to_char(s.pending_plan_from, 'DD/MM/YYYY')));
    end if;
  end if;
  if (v_gate->>'warn')::boolean then v_alerts := v_alerts || to_jsonb(v_gate->>'warning'); end if;
  if (v_gate->>'blocked')::boolean and (s.id is null or s.state not in ('solo_lectura','suspendida','cancelada')) then v_alerts := v_alerts || to_jsonb(v_gate->>'reason'); end if;
  return jsonb_build_object('organization_id', p_org, 'org_name', (select coalesce(o.trade_name, o.legal_name) from public.organizations o where o.id = p_org),
    'enforced', app.plans_enforced(p_org), 'has_subscription', s.id is not null,
    'subscription', case when s.id is null then null else jsonb_build_object('id', s.id, 'state', s.state, 'cycle', s.cycle, 'trial_started_on', s.trial_started_on, 'trial_ends_on', s.trial_ends_on,
        'trial_days_left', v_trial_left, 'fictitious_only', s.fictitious_only, 'converted_on', s.converted_on, 'billing_start_on', s.billing_start_on, 'period_start', s.period_start, 'period_end', s.period_end,
        'next_billing_on', s.next_billing_on, 'pending_plan', v_pend, 'cancel_requested_on', s.cancel_requested_on, 'cancel_effective_on', s.cancel_effective_on, 'retention_until', s.retention_until,
        'state_changed_on', s.state_changed_on) end,
    'overdue', v_over, 'plan', v_plan, 'next_quote', v_proj, 'invoices', v_inv, 'exports', v_exp, 'export_gate', v_gate, 'alerts', v_alerts,
    'fiscal_notice', 'Las pre-facturas son documentos internos de SOFA y no son comprobantes fiscales. El comprobante fiscal (e-CF) se emite fuera de SOFA.');
end $function$

-- ----------------------------------------------------------------------------
-- sub_log(p_org uuid, p_sub uuid, p_event text, p_from text, p_to text, p_detail jsonb) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_log(p_org uuid, p_sub uuid, p_event text, p_from text DEFAULT NULL::text, p_to text DEFAULT NULL::text, p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into public.subscription_events (organization_id, subscription_id, event, from_state, to_state, detail) values (p_org, p_sub, p_event, p_from, p_to, coalesce(p_detail, '{}'::jsonb));
$function$

-- ----------------------------------------------------------------------------
-- sub_make_invoice(p_org uuid, p_kind text, p_ps date, p_pe date, p_q jsonb, p_note text, p_existing uuid) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_make_invoice(p_org uuid, p_kind text, p_ps date, p_pe date, p_q jsonb, p_note text, p_existing uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid := coalesce(p_existing, gen_random_uuid()); v_sub uuid; l jsonb;
begin
  select s.id into v_sub from public.subscriptions s where s.organization_id = p_org;
  if p_existing is null then
    insert into public.subscription_invoices (id, organization_id, subscription_id, number, kind, period_start, period_end, status, providers, subtotal, discount_pct, discount_amount,
                                              itbis_rate, itbis_amount, total, note)
    values (v_id, p_org, v_sub, app.sub_next_number(), p_kind, p_ps, p_pe, 'borrador', (p_q->>'providers')::int, (p_q->>'subtotal')::numeric, (p_q->>'discount_pct')::numeric,
            (p_q->>'discount_amount')::numeric, (p_q->>'itbis_rate')::numeric, (p_q->>'itbis_amount')::numeric, (p_q->>'total')::numeric, p_note);
  else
    delete from public.subscription_invoice_lines where invoice_id = v_id;
    update public.subscription_invoices set providers = (p_q->>'providers')::int, subtotal = (p_q->>'subtotal')::numeric, discount_pct = (p_q->>'discount_pct')::numeric,
           discount_amount = (p_q->>'discount_amount')::numeric, itbis_rate = (p_q->>'itbis_rate')::numeric, itbis_amount = (p_q->>'itbis_amount')::numeric,
           total = (p_q->>'total')::numeric, note = coalesce(p_note, note)
     where id = v_id;
  end if;
  for l in select * from jsonb_array_elements(p_q->'lines') loop
    insert into public.subscription_invoice_lines (invoice_id, sort_order, concept, plan_code, providers, unit_price, days, days_in_period, amount, detail)
    values (v_id, (l->>'sort')::int, l->>'concept', l->>'plan_code', (l->>'providers')::int, (l->>'unit_price')::numeric, (l->>'days')::int, (l->>'days_in_period')::int,
            (l->>'amount')::numeric, coalesce(l->'detail', '{}'::jsonb));
  end loop;
  return v_id;
end $function$

-- ----------------------------------------------------------------------------
-- sub_next_number() [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_next_number()
 RETURNS text
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select 'PF-' || to_char(now() at time zone 'America/Santo_Domingo', 'YYYY') || '-' || lpad(nextval('public.subscription_invoice_seq')::text, 6, '0');
$function$

-- ----------------------------------------------------------------------------
-- sub_overdue(p_org uuid, p_on date) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_overdue(p_org uuid, p_on date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_since date; v_days int; v_n1 int := coalesce(app.sub_param('overdue_notice_day'), 1)::int; v_n2 int := coalesce(app.sub_param('overdue_app_notice_day'), 10)::int;
  v_ro int := coalesce(app.sub_param('overdue_readonly_day'), 20)::int; v_su int := coalesce(app.sub_param('overdue_suspend_day'), 60)::int;
  v_level text; v_msg text; v_contact text := app.plan_contact();
begin
  select min(i.due_on) into v_since from public.subscription_invoices i
   where i.organization_id = p_org and (i.status = 'vencida' or (i.status = 'emitida_externa' and i.due_on < p_on));
  if v_since is null then return jsonb_build_object('days', 0, 'since', null, 'level', 'ninguno', 'message', null); end if;
  v_days := p_on - v_since;
  v_level := case when v_days >= v_su then 'suspension' when v_days >= v_ro then 'solo_lectura' when v_days >= v_n2 then 'aviso_app' when v_days >= v_n1 then 'aviso' else 'ninguno' end;
  v_msg := case v_level
    when 'aviso'        then format('Tiene una pre-factura vencida desde el %s (%s día(s) de atraso). Pague y envíe la referencia del pago a SOFA (%s) para evitar restricciones.', to_char(v_since, 'DD/MM/YYYY'), v_days, v_contact)
    when 'aviso_app'    then format('Su pre-factura lleva %s días vencida. A los %s días su cuenta pasa a solo lectura (le quedan %s). Pague y envíe la referencia del pago a SOFA (%s).', v_days, v_ro, greatest(v_ro - v_days, 0), v_contact)
    when 'solo_lectura' then format('Su cuenta está en solo lectura: la pre-factura lleva %s días vencida. Puede consultar todo, pero no agregar. Pague y envíe la referencia del pago a SOFA (%s) para reactivarla.', v_days, v_contact)
    when 'suspension'   then format('Su cuenta está suspendida: la pre-factura lleva %s días vencida. Sus datos están guardados y no se borran. Pague y envíe la referencia del pago a SOFA (%s) para reactivarla.', v_days, v_contact)
    else null end;
  return jsonb_build_object('days', v_days, 'since', v_since, 'level', v_level, 'message', v_msg);
end $function$

-- ----------------------------------------------------------------------------
-- sub_param(p_code text) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_param(p_code text)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.value from public.subscription_params p where p.code = p_code;
$function$

-- ----------------------------------------------------------------------------
-- sub_period_end(p_cycle text, p_start date) [INVOKER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_period_end(p_cycle text, p_start date)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case when p_cycle = 'anual' then (p_start + interval '1 year')::date - 1
              else (date_trunc('month', p_start) + interval '1 month')::date - 1 end;
$function$

-- ----------------------------------------------------------------------------
-- sub_price(p_plan text, p_cycle text, p_founder boolean) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_price(p_plan text, p_cycle text, p_founder boolean)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_cycle = 'anual' then p.price_annual
              when p_founder and p.price_founder is not null then p.price_founder
              else p.price_monthly end
    from public.plans p where p.code = p_plan;
$function$

-- ----------------------------------------------------------------------------
-- sub_quote(p_org uuid, p_from date, p_to date, p_fs date, p_fe date) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_quote(p_org uuid, p_from date, p_to date, p_fs date, p_fe date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s public.subscriptions; r record; v_docs integer; v_lines jsonb := '[]'::jsonb; v_days integer; v_full integer := p_fe - p_fs + 1; v_price numeric; v_n integer := 0;
begin
  select * into s from public.subscriptions x where x.organization_id = p_org;
  if not found then
    raise exception 'Este cliente no tiene suscripción. Inicie la prueba o contrate un plan primero (Administración › Suscripciones).' using errcode = 'P0002';
  end if;
  if p_to < p_from or p_fe < p_fs then
    raise exception 'El período de la pre-factura no es válido: la fecha final es anterior a la inicial.' using errcode = '22023';
  end if;
  v_docs := app.plan_providers_active(p_org);
  for r in
    select op.plan_code, op.founder_price, greatest(op.starts_on, p_from) as a, least(coalesce(op.ends_on, p_to), p_to) as b, p.name
      from public.organization_plans op join public.plans p on p.code = op.plan_code
     where op.organization_id = p_org and op.status in ('activo','finalizado') and op.starts_on <= p_to and coalesce(op.ends_on, 'infinity'::date) >= p_from
     order by op.starts_on
  loop
    v_days := r.b - r.a + 1;
    continue when v_days <= 0;
    v_n := v_n + 1;
    v_price := app.sub_price(r.plan_code, s.cycle, r.founder_price);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'sort', v_n, 'concept', format('%s · %s médico(s) activo(s) · %s día(s) de %s (%s a %s)', r.name, v_docs, v_days, v_full, to_char(r.a, 'DD/MM/YYYY'), to_char(r.b, 'DD/MM/YYYY')),
      'plan_code', r.plan_code, 'providers', v_docs, 'unit_price', v_price, 'days', v_days, 'days_in_period', v_full,
      'amount', case when v_price is null then 0 else round(v_price * v_docs * v_days / v_full, 2) end,
      'detail', jsonb_build_object('founder', r.founder_price, 'cycle', s.cycle, 'sin_precio', v_price is null,
                                   'aviso', case when v_price is null then 'El plan no tiene precio para el ciclo ' || s.cycle || ': cárguelo en Planes o cambie el ciclo.' end)));
  end loop;
  if v_n = 0 then
    raise exception 'El cliente no tiene un plan vigente en ese período. Asígnele un plan en Administración › Planes antes de generar la pre-factura.' using errcode = '23514';
  end if;
  return app.sub_totals(v_lines, v_docs) || jsonb_build_object('from', p_from, 'to', p_to, 'full_start', p_fs, 'full_end', p_fe, 'cycle', s.cycle);
end $function$

-- ----------------------------------------------------------------------------
-- sub_require_admin(p_org uuid) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_require_admin(p_org uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not app.is_staff(array['super_admin','admin']) then
    raise exception 'Las suscripciones y pre-facturas las administra el Super Admin o el Administrador de SOFA. Si es cliente, vea la suya en «Mi suscripción».' using errcode = '42501';
  end if;
  if p_org is not null and (not exists (select 1 from public.organizations o where o.id = p_org and o.kind = 'client') or coalesce(app.role_for_org(p_org), '') not in ('super_admin','admin')) then
    raise exception 'Cliente no encontrado o sin acceso. Elija un cliente de la lista.' using errcode = 'P0002';
  end if;
end $function$

-- ----------------------------------------------------------------------------
-- sub_state(p_org uuid) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_state(p_org uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select s.state from public.subscriptions s where s.organization_id = p_org;
$function$

-- ----------------------------------------------------------------------------
-- sub_state_message(p_state text) [INVOKER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_state_message(p_state text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case p_state
    when 'solo_lectura' then 'Su cuenta está en solo lectura por una pre-factura vencida: puede consultar todo, pero no agregar. Pague y envíe la referencia del pago a SOFA (' || app.plan_contact() || ') para reactivarla.'
    when 'suspendida'   then 'Su cuenta está suspendida por falta de pago. Sus datos están guardados y no se borran. Pague y envíe la referencia del pago a SOFA (' || app.plan_contact() || ') para reactivarla.'
    when 'cancelada'    then 'Su suscripción está cancelada. Sus datos se conservan según el período de retención. Si quiere volver, escriba a SOFA (' || app.plan_contact() || ').'
    else 'Su suscripción no permite esta operación. Escriba a SOFA (' || app.plan_contact() || ').' end;
$function$

-- ----------------------------------------------------------------------------
-- sub_totals(p_lines jsonb, p_doctors integer) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_totals(p_lines jsonb, p_doctors integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_sub numeric(12,2); v_pct numeric := app.sub_volume_pct(p_doctors); v_disc numeric(12,2); v_rate numeric := app.sub_param('itbis_rate'); v_base numeric(12,2); v_itbis numeric(12,2);
begin
  select coalesce(sum((l->>'amount')::numeric), 0) into v_sub from jsonb_array_elements(p_lines) l;
  v_disc := round(greatest(v_sub, 0) * v_pct / 100, 2);
  v_base := v_sub - v_disc;
  v_itbis := case when v_rate is null then null else round(greatest(v_base, 0) * v_rate / 100, 2) end;
  return jsonb_build_object('lines', p_lines, 'providers', p_doctors, 'subtotal', v_sub, 'discount_pct', v_pct, 'discount_amount', v_disc,
                            'itbis_rate', v_rate, 'itbis_amount', v_itbis, 'total', greatest(v_base + coalesce(v_itbis, 0), 0));
end $function$

-- ----------------------------------------------------------------------------
-- sub_volume_pct(p_doctors integer) [DEFINER]
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sub_volume_pct(p_doctors integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select d.pct from public.subscription_volume_discounts d where d.min_doctors <= p_doctors order by d.min_doctors desc limit 1), 0);
$function$


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 12b DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 189 objetos versionados
-- (158 anteriores + 8 tablas + 1 secuencia + 22 funciones).
--
-- Tablas/vistas NO versionadas aun referenciadas aqui (Pfinal):
--   public.organization_plans         (tabla, historial de planes por org)
--   public.sofa_real_client_organizations (vista)
--   + consolidadas anteriormente:
--     growth_targets, clinic_departments, specialties, service_types,
--     sofa_services
--
-- Siguiente: PR 12c - facturacion SOFA (sofa_invoices, sofa_invoice_payments,
-- sofa_fees + funciones snapshot_sofa_invoice, fee_on_*, billing_only).
