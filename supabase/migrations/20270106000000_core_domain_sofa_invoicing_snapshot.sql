-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 4 tablas (organization_plans,
--                   sofa_fees, sofa_invoices, sofa_invoice_payments) + 6
--                   funciones de facturacion SOFA ya estan aplicadas alli;
--                   este archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 12c - facturacion SOFA.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 12c DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270106000000_core_domain_sofa_invoicing_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 12c - facturacion SOFA)
--
-- QUE ES ESTO
-- -----------
-- 4 tablas + 6 funciones del subsistema de FACTURACION SOFA (los honorarios
-- que SOFA cobra a sus clientes por el servicio). Cierra PR 12 completo
-- (motor de suscripciones + planes + facturacion). Distinto de pre-facturas
-- de suscripciones (PR 12b): aqui son facturas CON NCF (B-NCF o e-CF).
--
-- 4 TABLAS:
--   organization_plans     - historial de planes por organizacion (RLS DEFINER)
--   sofa_fees              - honorarios devengados por operacion (con policies)
--   sofa_invoices          - facturas emitidas por SOFA (con policies)
--   sofa_invoice_payments  - pagos aplicados a facturas SOFA (con policies)
--
-- 6 FUNCIONES (todas SECURITY DEFINER):
--   billing_only()         - gate: solo rol billing, exclusivo de otros
--   fee_on_allocation()    - trigger: fee en pct_cobrado al aplicar pago
--   fee_on_submission()    - trigger: fees al radicar lote (3 basis)
--   snapshot_sofa_invoice()- trigger: snapshot al asociar fee a invoice
--   sofa_invoice_lines()   - SQL: JSON de lineas descriptivas de invoice
--   sofa_invoice_status()  - trigger: actualiza status pagada/parcial
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. organization_plans PARTIAL UNIQUE "one open"
--
--      UNIQUE (organization_id) WHERE status = 'activo' AND ends_on IS NULL
--
--    Garantiza que SOLO UN plan activo abierto a la vez por org. Un plan
--    nuevo se inserta con ends_on=NULL y el anterior se cierra (ends_on
--    seteado o status cambia). Patron "una abierta via partial unique"
--    ya visto en subscription_export_requests del PR 12b.
--
--    RLS DEFINER-only (patron familia planes del PR 12a).
--
-- B. sofa_fees con policies normales (no DEFINER-only)
--
--    A diferencia de las tablas de suscripcion, sofa_fees TIENE 3 policies:
--    clinica_propio (ALL), insert (admin check), select (array de roles
--    incluye client). Semantica: el cliente debe poder VER sus honorarios
--    pagados (transparencia), pero solo super_admin/admin puede modificarlos.
--
--    Mismo patron en sofa_invoices y sofa_invoice_payments.
--
-- C. sofa_fees UNIQUE NULLS NOT DISTINCT (PG15+)
--
--      UNIQUE NULLS NOT DISTINCT (source_type, source_id, fee_rule_id, period)
--
--    Impide duplicar un fee para la misma fuente+periodo. NULLS NOT
--    DISTINCT permite reutilizar la clave cuando algun componente es NULL
--    (ej. ajuste manual sin source_id). Patron PG15+ ya visto en PR 10.2c.
--
-- D. sofa_fees.period CHECK = primer dia del mes
--
--    Igual que receptions.period del PR 10.3b y sofa_fees. Patron
--    "canonical date form" consistente.
--
-- E. sofa_fees FK compuesta con SET NULL column-specific (PG15+)
--
--      FOREIGN KEY (sofa_invoice_id, organization_id)
--        REFERENCES sofa_invoices(id, organization_id)
--        ON DELETE SET NULL (sofa_invoice_id)
--
--    Al anular una invoice, el fee NO se borra: solo pierde su referencia
--    (sofa_invoice_id -> NULL). Asi los fees siguen devengados pero
--    disponibles para re-facturar. Column-specific PG15+ feature.
--    Mismo patron que documents.service_line_id del PR 10.3a.
--
-- F. sofa_invoices NCF regex: B10 O e-CF 12
--
--      CHECK ncf IS NULL OR ncf ~ '^(B\d{10}|E\d{12})\$'
--
--    Dos formatos:
--      - B + 10 digitos = NCF tradicional (B01xxx...)
--      - E + 12 digitos = e-CF nuevo (DGII 2024+)
--
--    Validacion DGII sin referencia a tabla externa.
--
-- G. sofa_invoices UNIQUE partial para NCF
--
--      CREATE UNIQUE INDEX sofa_invoices_ncf_uq ON sofa_invoices (ncf)
--        WHERE ncf IS NOT NULL
--
--    Un NCF no se repite GLOBALMENTE (no por org). Pero una invoice sin
--    NCF (recibo interno) no bloquea el slot. Patron partial unique para
--    semantica "a veces NULL".
--
-- H. sofa_invoices.lines_snapshot jsonb = inmutable al emitir
--
--    Protegido por guard_sofa_invoice_snapshot (PR 11) que exige
--    current_setting('app.invoice_snapshot', true) = 'on' para modificar.
--    Solo snapshot_sofa_invoice() lo setea al asociar un fee nuevo.
--    Pattern inmutabilidad via context-and-call confirmado.
--
-- I. sofa_invoices UNIQUE (id, organization_id) habilita FK compuesta
--
--    Permite que satelites referencien (id, org) para garantizar coherencia
--    cross-tenant. Mismo patron que documents del PR 10.3a y receptions
--    del PR 10.3b.
--
-- J. fee_on_submission() respeta is_complementary = NO cobrar reenvio
--
--      if new.is_complementary then return null; end if;
--      -- Iteracion 14: el reenvio no se cobra dos veces
--
--    Un reenvio controlado via app.claim_resubmit (guard_service_line PR 11)
--    crea una submission con is_complementary=true. Los fees no se re-aplican.
--
--    Decision de negocio explicita en el codigo del trigger.
--
-- K. 3 BASIS de fee_rules para radicacion
--
--      pct_reclamado         - porcentaje sobre monto total reclamado
--      fijo_por_radicacion   - cantidad fija por lote
--      fijo_por_linea        - cantidad fija multiplicada por numero de lineas
--
--    fee_on_submission itera todas las reglas y aplica cada una segun su
--    basis. Un cliente puede tener multiples reglas simultaneas.
--
-- L. fee_on_allocation usa basis 'pct_cobrado' (separado de radicacion)
--
--    Honorario diferente: al RECIBIR un pago de ARS, se aplica porcentaje
--    sobre lo cobrado. Diferente de pct_reclamado (que es sobre el radicado).
--
--    Patron: SOFA cobra tanto por el trabajo de radicar como por el
--    resultado (cobros efectivos).
--
-- M. sofa_invoice_lines genera DESCRIPCIONES humanas por tipo de fee
--
--    Cada source_type (cuota/pago/radicacion/servicio/manual) tiene un
--    formato de descripcion especifico en espanol dominicano:
--
--      cuota: "Cuota mensual de gestion · MM/YYYY · prorrateada 15 de 30 dias"
--      pago:  "5% de lo cobrado · pago FOL-123 del 15/11/2026 · base RD$..."
--      radicacion/fijo_por_linea: "Honorario fijo por servicio · 25 servicio(s)"
--      radicacion/pct_reclamado:  "3% de lo reclamado · lote BAT-456 · base..."
--      servicio: "{name} · {description} · {folio}"
--      manual:   "{name} · {description || 'Ajuste manual'}"
--
--    La factura es LEGIBLE por el cliente sin requerir conocimiento
--    tecnico. Patron UI-en-DB.
--
-- N. sofa_invoice_status tolerancia 1/2 centavo
--
--      if v_paid >= v_total - 0.005 then 'pagada' else 'pagada_parcial' end
--
--    Tolerancia de 0.005 DOP (medio centavo) para redondeos. Patron ya
--    visto en guards del PR 11 (allocation). Consistente.
--
-- O. snapshot_sofa_invoice NO afecta facturas anuladas
--
--      where id = new.sofa_invoice_id and status <> 'anulada'
--
--    Una invoice anulada no se re-snapshotea. Defensa contra zombi
--    actualizados.
--
-- P. TABLAS NO VERSIONADAS REFERENCIADAS (Pfinal):
--    public.fee_rules              - catalogo de reglas de honorario
--    public.sofa_services          - catalogo de servicios SOFA
--    public.service_installments   - cuotas de contratos de servicio
--    public.service_contracts      - contratos de servicio
--    public.payment_allocations    - asignaciones de pago
--    public.payments               - pagos ARS
--    public.submissions            - radicaciones ARS
--    public.service_lines          - lineas de servicio
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 12c de #360) - no ejecutable '
    'en limpio todavia. Versiona 4 tablas + 6 funciones de facturacion SOFA. '
    'Cierra PR 12 completo. Ver hallazgos F (NCF regex), H (snapshot inmutable), '
    'J (is_complementary no se cobra) y K/L (4 basis de fee_rules).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.organization_plans - historial de planes por org
--    PARTIAL UNIQUE "one open" (hallazgo A). RLS DEFINER-only.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.organization_plans (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  plan_code       text NOT NULL,
  starts_on       date NOT NULL DEFAULT CURRENT_DATE,
  ends_on         date,
  status          text NOT NULL DEFAULT 'activo'::text,
  founder_price   boolean NOT NULL DEFAULT false,
  note            text,
  assigned_by     uuid DEFAULT auth.uid(),
  assigned_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT organization_plans_pkey PRIMARY KEY (id),
  CONSTRAINT organization_plans_check CHECK (ends_on IS NULL OR ends_on >= starts_on),
  CONSTRAINT organization_plans_status_check CHECK (status = ANY (ARRAY['activo'::text, 'finalizado'::text, 'cancelado'::text])),
  CONSTRAINT organization_plans_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT organization_plans_plan_code_fkey FOREIGN KEY (plan_code) REFERENCES public.plans(code) ON UPDATE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_organization_plans_plan_code ON public.organization_plans (plan_code);
-- PARTIAL UNIQUE: solo un plan 'activo' con ends_on NULL por organizacion.
CREATE UNIQUE INDEX IF NOT EXISTS organization_plans_one_open_uidx ON public.organization_plans (organization_id) WHERE status = 'activo'::text AND ends_on IS NULL;
CREATE INDEX IF NOT EXISTS organization_plans_org_idx ON public.organization_plans (organization_id, starts_on DESC);
ALTER TABLE public.organization_plans ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.organization_plans IS '[rls: DEFINER-only] Planes comerciales y sus limites/features. Acceso via RPCs plan_* + organization_plans. Edicion solo super_admin. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 2. public.sofa_fees - honorarios devengados (con policies)
--    UNIQUE NULLS NOT DISTINCT (C). period canonico (D). SET NULL column
--    specific (E). FKs a fee_rules, sofa_services (no versionadas, hallazgo P).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_fees (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  fee_rule_id     uuid,
  source_type     text NOT NULL,
  source_id       uuid,
  period          date NOT NULL,
  base_amount     numeric(14,2) NOT NULL DEFAULT 0,
  rate            numeric(6,3),
  amount          numeric(14,2) NOT NULL,
  calculated_at   timestamptz NOT NULL DEFAULT now(),
  sofa_invoice_id uuid,
  service_code    text NOT NULL DEFAULT 'facturacion'::text,
  description     text,
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT sofa_fees_pkey PRIMARY KEY (id),
  CONSTRAINT sofa_fees_source_uq UNIQUE NULLS NOT DISTINCT (source_type, source_id, fee_rule_id, period),
  CONSTRAINT sofa_fees_amount_check CHECK (amount >= (0)::numeric),
  CONSTRAINT sofa_fees_period_check CHECK (period = (date_trunc('month'::text, (period)::timestamptz))::date),
  CONSTRAINT sofa_fees_rule_required CHECK (source_type = ANY (ARRAY['manual'::text, 'servicio'::text]) OR fee_rule_id IS NOT NULL),
  CONSTRAINT sofa_fees_source_type_check CHECK (source_type = ANY (ARRAY['pago'::text, 'cuota'::text, 'radicacion'::text, 'manual'::text, 'servicio'::text])),
  CONSTRAINT sofa_fees_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT sofa_fees_fee_rule_id_fkey FOREIGN KEY (fee_rule_id) REFERENCES public.fee_rules(id) ON DELETE RESTRICT,
  CONSTRAINT sofa_fees_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT sofa_fees_service_code_fkey FOREIGN KEY (service_code) REFERENCES public.sofa_services(code),
  CONSTRAINT sofa_fees_sofa_invoice_id_organization_id_fkey FOREIGN KEY (sofa_invoice_id, organization_id) REFERENCES public.sofa_invoices(id, organization_id) ON DELETE SET NULL (sofa_invoice_id)
);
CREATE INDEX IF NOT EXISTS idx_sofa_fees_sofa_invoice_id_organization_id ON public.sofa_fees (sofa_invoice_id, organization_id);
CREATE INDEX IF NOT EXISTS sofa_fees_by_idx ON public.sofa_fees (created_by);
CREATE INDEX IF NOT EXISTS sofa_fees_fee_rule_id_fk_idx ON public.sofa_fees (fee_rule_id);
CREATE INDEX IF NOT EXISTS sofa_fees_org_idx ON public.sofa_fees (organization_id, period);
CREATE INDEX IF NOT EXISTS sofa_fees_service_idx ON public.sofa_fees (service_code);
CREATE INDEX IF NOT EXISTS sofa_fees_uninvoiced_idx ON public.sofa_fees (organization_id, period) WHERE sofa_invoice_id IS NULL;
ALTER TABLE public.sofa_fees ENABLE ROW LEVEL SECURITY;

CREATE POLICY sofa_fees_clinica_propio ON public.sofa_fees FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id));
CREATE POLICY sofa_fees_insert ON public.sofa_fees FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY sofa_fees_select ON public.sofa_fees FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'client'::text])));


-- ============================================================================
-- 3. public.sofa_invoices - facturas SOFA (con policies)
--    NCF regex B-NCF o e-CF (F). UNIQUE partial NCF global (G).
--    lines_snapshot inmutable (H). UNIQUE compuesta (id, org) (I).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_invoices (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  folio           text,
  ncf             text,
  period          date NOT NULL,
  issued_on       date NOT NULL DEFAULT CURRENT_DATE,
  due_on          date NOT NULL,
  total           numeric(14,2) NOT NULL DEFAULT 0,
  status          text NOT NULL DEFAULT 'emitida'::text,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  lines_snapshot  jsonb,
  ncf_valid_until date,
  voided_at       timestamptz,
  CONSTRAINT sofa_invoices_pkey PRIMARY KEY (id),
  CONSTRAINT sofa_invoices_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT sofa_invoices_organization_id_folio_key UNIQUE (organization_id, folio),
  CONSTRAINT sofa_invoices_check CHECK (due_on >= issued_on),
  CONSTRAINT sofa_invoices_ncf_check CHECK (ncf IS NULL OR ncf ~ '^(B\d{10}|E\d{12})$'::text),
  CONSTRAINT sofa_invoices_period_check CHECK (period = (date_trunc('month'::text, (period)::timestamptz))::date),
  CONSTRAINT sofa_invoices_status_check CHECK (status = ANY (ARRAY['emitida'::text, 'pagada_parcial'::text, 'pagada'::text, 'anulada'::text])),
  CONSTRAINT sofa_invoices_total_check CHECK (total >= (0)::numeric),
  CONSTRAINT sofa_invoices_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);
-- NCF unico globalmente (partial: solo cuando no es NULL).
CREATE UNIQUE INDEX IF NOT EXISTS sofa_invoices_ncf_uq ON public.sofa_invoices (ncf) WHERE ncf IS NOT NULL;
CREATE INDEX IF NOT EXISTS sofa_invoices_org_idx ON public.sofa_invoices (organization_id, period DESC);
ALTER TABLE public.sofa_invoices ENABLE ROW LEVEL SECURITY;

CREATE POLICY sofa_invoices_clinica_propio ON public.sofa_invoices FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id));
CREATE POLICY sofa_invoices_insert ON public.sofa_invoices FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY sofa_invoices_select ON public.sofa_invoices FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'client'::text])));


-- ============================================================================
-- 4. public.sofa_invoice_payments - pagos de facturas SOFA (con policies)
--    FK compuesta (id, org) CASCADE (I). amount > 0 estricto. method 5-enum.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_invoice_payments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  sofa_invoice_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  paid_on         date NOT NULL,
  amount          numeric(14,2) NOT NULL,
  method          text NOT NULL DEFAULT 'transferencia'::text,
  reference       text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sofa_invoice_payments_pkey PRIMARY KEY (id),
  CONSTRAINT sofa_invoice_payments_amount_check CHECK (amount > (0)::numeric),
  CONSTRAINT sofa_invoice_payments_method_check CHECK (method = ANY (ARRAY['transferencia'::text, 'cheque'::text, 'deposito'::text, 'efectivo'::text, 'otro'::text])),
  CONSTRAINT sofa_invoice_payments_sofa_invoice_id_organization_id_fkey FOREIGN KEY (sofa_invoice_id, organization_id) REFERENCES public.sofa_invoices(id, organization_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_sofa_invoice_payments_sofa_invoice_id_organization_id ON public.sofa_invoice_payments (sofa_invoice_id, organization_id);
CREATE INDEX IF NOT EXISTS sofa_invoice_payments_inv_idx ON public.sofa_invoice_payments (sofa_invoice_id);
ALTER TABLE public.sofa_invoice_payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY sofa_invoice_payments_clinica_propio ON public.sofa_invoice_payments FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR NOT app.client_limited(organization_id));
CREATE POLICY sofa_invoice_payments_insert ON public.sofa_invoice_payments FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY sofa_invoice_payments_select ON public.sofa_invoice_payments FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'client'::text])));


-- ============================================================================
-- FUNCIONES DE FACTURACION SOFA
-- ============================================================================

-- ----------------------------------------------------------------------------
-- billing_only() [DEFINER, STABLE]
-- Gate: verifica que el usuario tenga EXCLUSIVAMENTE rol billing.
-- Usada por guard_billing_money del PR 11.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.billing_only()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select auth.uid() is not null and app.is_staff(array['billing']) and not app.is_staff(array['super_admin','admin','operations','glosas','assistant','auditor']);
$function$;


-- ----------------------------------------------------------------------------
-- fee_on_allocation() [DEFINER, trigger]
-- Al insertar payment_allocations (aplicar pago a radicacion), devenga un
-- fee con basis='pct_cobrado' si existe regla activa. ON CONFLICT NO.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fee_on_allocation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.payments; r public.fee_rules;
begin
  select * into p from public.payments where id = new.payment_id;
  select * into r from public.fee_rules where organization_id = new.organization_id and basis = 'pct_cobrado' and valid_during @> p.paid_on;
  if found then
    insert into public.sofa_fees (organization_id, fee_rule_id, source_type, source_id, period, base_amount, rate, amount)
    values (new.organization_id, r.id, 'pago', new.id, date_trunc('month', p.paid_on)::date, new.amount, r.rate, round(new.amount * r.rate / 100, 2))
    on conflict on constraint sofa_fees_source_uq do nothing;
  end if;
  return null;
end $function$;


-- ----------------------------------------------------------------------------
-- fee_on_submission() [DEFINER, trigger]
-- Al pasar submission a 'radicada' (no complementaria), devenga fees con
-- basis pct_reclamado, fijo_por_radicacion o fijo_por_linea. Patron J.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.fee_on_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.fee_rules; v_claimed numeric; v_lines int; v_amount numeric;
begin
  if new.status <> 'radicada' or old.status = 'radicada' then return null; end if;
  if new.is_complementary then return null; end if;   -- Iteración 14: el reenvío no se cobra dos veces
  select coalesce(sum(amount),0), count(*) into v_claimed, v_lines from public.service_lines where submission_id = new.id;
  for r in select * from public.fee_rules where organization_id = new.organization_id
             and basis in ('pct_reclamado','fijo_por_radicacion','fijo_por_linea') and valid_during @> new.submitted_on loop
    v_amount := case r.basis when 'pct_reclamado' then round(v_claimed * r.rate / 100, 2)
                             when 'fijo_por_radicacion' then r.fixed_amount
                             else r.fixed_amount * v_lines end;
    insert into public.sofa_fees (organization_id, fee_rule_id, source_type, source_id, period, base_amount, rate, amount)
    values (new.organization_id, r.id, 'radicacion', new.id, date_trunc('month', new.submitted_on)::date,
            case when r.basis = 'fijo_por_linea' then v_lines else v_claimed end, r.rate, v_amount)
    on conflict on constraint sofa_fees_source_uq do nothing;
  end loop;
  return null;
end $function$;


-- ----------------------------------------------------------------------------
-- snapshot_sofa_invoice() [DEFINER, trigger]
-- Al asociar un fee a una invoice (sofa_invoice_id set/change), actualiza
-- el lines_snapshot via set_config('app.invoice_snapshot','on') que pasa
-- el guard_sofa_invoice_snapshot del PR 11. Hallazgo H.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.snapshot_sofa_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.sofa_invoice_id is not null and new.sofa_invoice_id is distinct from old.sofa_invoice_id then
    perform set_config('app.invoice_snapshot', 'on', true);
    update public.sofa_invoices set lines_snapshot = app.sofa_invoice_lines(new.sofa_invoice_id) where id = new.sofa_invoice_id and status <> 'anulada';
    perform set_config('app.invoice_snapshot', '', true);
  end if;
  return null;
end $function$;


-- ----------------------------------------------------------------------------
-- sofa_invoice_lines(p_invoice uuid) [DEFINER, STABLE]
-- Genera el JSON de lineas descriptivas para lines_snapshot. Maneja 5
-- source_types con formatos de descripcion en espanol dominicano. Patron M.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sofa_invoice_lines(p_invoice uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(x.line order by x.sord, x.ord, x.calculated_at), '[]'::jsonb) from (
    select f.calculated_at, case when f.service_code = 'facturacion' then 0 else 1 end as sord,
           case f.source_type when 'cuota' then 1 when 'radicacion' then 2 when 'pago' then 3 when 'servicio' then 4 else 5 end as ord,
           jsonb_build_object(
             'source_type', f.source_type, 'period', f.period, 'base_amount', f.base_amount, 'rate', f.rate, 'amount', f.amount,
             'service_code', f.service_code, 'service', sv.name,
             'late', f.period < (select period from public.sofa_invoices where id = p_invoice),
             'description', case
               when f.source_type = 'cuota' then
                 'Cuota mensual de gestión · ' || to_char(f.period, 'MM/YYYY')
                 || case when f.base_amount > 0 and f.base_amount < ((f.period + interval '1 month')::date - f.period)
                         then ' · prorrateada ' || f.base_amount::int || ' de ' || ((f.period + interval '1 month')::date - f.period) || ' días' else '' end
               when f.source_type = 'pago' then
                 coalesce(f.rate::text || '% de lo cobrado', 'Honorario sobre lo cobrado')
                 || coalesce(' · pago ' || p.folio, '') || coalesce(' del ' || to_char(p.paid_on, 'DD/MM/YYYY'), '')
                 || coalesce(' · lote ' || ps.folio, '') || ' · base RD$' || to_char(f.base_amount, 'FM999,999,990.00')
               when f.source_type = 'radicacion' and fr.basis = 'fijo_por_linea' then
                 'Honorario fijo por servicio · ' || f.base_amount::int || ' servicio(s)' || coalesce(' · lote ' || rs.folio, '')
               when f.source_type = 'radicacion' and fr.basis = 'pct_reclamado' then
                 coalesce(f.rate::text, '') || '% de lo reclamado' || coalesce(' · lote ' || rs.folio, '') || ' · base RD$' || to_char(f.base_amount, 'FM999,999,990.00')
               when f.source_type = 'radicacion' then 'Honorario fijo por radicación' || coalesce(' · lote ' || rs.folio, '')
               when f.source_type = 'servicio' then sv.name || ' · ' || coalesce(f.description, 'Servicio') || coalesce(' · ' || sc.folio, '')
               else sv.name || ' · ' || coalesce(f.description, 'Ajuste manual') end) as line
      from public.sofa_fees f
      join public.sofa_services sv on sv.code = f.service_code
      left join public.payment_allocations pa on f.source_type = 'pago' and pa.id = f.source_id
      left join public.payments p on p.id = pa.payment_id
      left join public.submissions ps on ps.id = pa.submission_id
      left join public.submissions rs on f.source_type = 'radicacion' and rs.id = f.source_id
      left join public.fee_rules fr on fr.id = f.fee_rule_id
      left join public.service_installments si on f.source_type = 'servicio' and si.id = f.source_id
      left join public.service_contracts sc on sc.id = si.contract_id
     where f.sofa_invoice_id = p_invoice) x;
$function$;


-- ----------------------------------------------------------------------------
-- sofa_invoice_status() [DEFINER, trigger]
-- Al insertar sofa_invoice_payments, actualiza status de la invoice y
-- valida que no se supere el total (tolerancia 1/2 centavo, hallazgo N).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.sofa_invoice_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_paid numeric; v_total numeric;
begin
  select coalesce(sum(amount),0) into v_paid from public.sofa_invoice_payments where sofa_invoice_id = new.sofa_invoice_id;
  select total into v_total from public.sofa_invoices where id = new.sofa_invoice_id;
  if v_paid > v_total + 0.005 then raise exception 'El cobro supera el total de la factura SOFA' using errcode = '23514'; end if;
  update public.sofa_invoices set status = case when v_paid >= v_total - 0.005 then 'pagada' else 'pagada_parcial' end where id = new.sofa_invoice_id;
  return null;
end $function$;


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 12c DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 199 objetos versionados
-- (189 anteriores + 4 tablas + 6 funciones).
--
-- CIERRA PR 12 COMPLETO (motor de suscripciones + planes + facturacion).
--
-- FKs a tablas NO versionadas aun referenciadas aqui (Pfinal):
--   public.fee_rules              - catalogo de reglas de honorario
--   public.sofa_services          - catalogo de servicios SOFA
--   public.service_installments   - cuotas de contratos de servicio
--   public.service_contracts      - contratos de servicio
--   public.payment_allocations    - asignaciones de pago
--   public.payments               - pagos ARS
--   public.submissions            - radicaciones ARS
--   public.service_lines          - lineas de servicio
--   + consolidadas anteriormente:
--     growth_targets, clinic_departments, specialties, service_types,
--     sofa_real_client_organizations (vista)
--
-- Siguiente: PR 13 - glosas + pagos matched (submissions, service_lines,
-- payments, payment_allocations, glosas, glosa_items + funciones).
