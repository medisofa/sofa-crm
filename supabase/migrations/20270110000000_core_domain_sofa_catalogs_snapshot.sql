-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 4 tablas catalogo de honorarios
--                   y contratos SOFA ya estan aplicadas alli; este archivo
--                   las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 13d - catalogos SOFA.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 13d DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270110000000_core_domain_sofa_catalogs_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 13d - catalogos SOFA)
--
-- QUE ES ESTO
-- -----------
-- 4 tablas catalogo consumidas por el motor de facturacion SOFA (PR 12c)
-- y por el motor de pagos (PR 13c).
--
-- 4 TABLAS:
--   sofa_services         - catalogo de servicios SOFA (3 cols)
--   fee_rules             - reglas de honorario por organizacion (9 cols)
--   service_contracts     - contratos de servicio por organizacion (12 cols)
--   service_installments  - cuotas calendarizadas de contrato (9 cols)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. fee_rules CHECK XOR entre basis y rate/fixed_amount
--
--      CHECK (
--        (basis LIKE 'pct_%' AND rate IS NOT NULL AND fixed_amount IS NULL)
--        OR
--        (basis NOT LIKE 'pct_%' AND fixed_amount IS NOT NULL AND rate IS NULL)
--      )
--
--    Precondicion fuerte: si la regla es porcentual (pct_cobrado,
--    pct_reclamado), DEBE tener rate (0-100) y NO fixed_amount. Si es
--    fija (cuota_mensual, fijo_por_linea, fijo_por_radicacion), DEBE
--    tener fixed_amount y NO rate. Patron XOR enforced-by-check.
--
-- B. fee_rules GiST index PREPARADO para exclusion constraint
--
--      CREATE INDEX fee_rules_no_overlap ON fee_rules
--        USING gist (organization_id, basis, valid_during)
--
--    El nombre del indice y el metodo gist sobre daterange sugieren
--    intencion futura de EXCLUDE (organization_id WITH =, basis WITH =,
--    valid_during WITH &&) para prohibir solapamientos. HOY es solo
--    performance index, no constraint. Pendiente para ETAPA 03.
--
-- C. fee_rules basis 5-enum
--
--    cuota_mensual         - cuota fija mensual (iguala subscription)
--    pct_cobrado           - % sobre lo cobrado
--    pct_reclamado         - % sobre lo reclamado
--    fijo_por_linea        - fijo por cada service_line
--    fijo_por_radicacion   - fijo por lote radicado
--
--    Consumido por fee_on_allocation (pct_cobrado) y fee_on_submission
--    (pct_reclamado, fijo_por_linea, fijo_por_radicacion) del PR 12c.
--    cuota_mensual lo consume sub_generate del motor de suscripciones
--    del PR 12b.
--
-- D. service_contracts.service_code <> 'facturacion' CHECK
--
--      CHECK (service_code <> 'facturacion'::text)
--
--    El contrato NO puede ser para el servicio 'facturacion'. Ese
--    servicio es automatico (via subscriptions + plan). Un contrato
--    solo se firma para servicios adicionales (consultoria, migracion,
--    capacitacion, etc.). Invariante de negocio reforzada en DB.
--
-- E. service_contracts.plan 3-enum
--
--    unico       - pago unico al firmar
--    cuotas      - en cuotas fijas (service_installments)
--    porcentajes - en porcentajes de hitos (service_installments con pct)
--
--    Permite 3 modelos de cobro distintos por servicio adicional.
--
-- F. service_* con policies ESCASAS (solo SELECT)
--
--    service_contracts tiene SOLO policy select (con dos SELECT separados
--    en OR, para ARRAY diferentes de roles). service_installments igual.
--
--    Pattern: todas las escrituras son via RPC DEFINER (contract_create,
--    contract_cancel, installment_pay). RLS habilitado, policies minimas.
--    Es una variante del pattern DEFINER-only (que apaga RLS al dejar
--    sin policies), mantiene SELECT para que el cliente vea sus datos.
--
-- G. service_contracts.description CHECK length>=3 defensivo
--
--    Mismo patron que payments.reference. Bloquea descripciones vacias
--    o one-char.
--
-- H. service_installments UNIQUE (contract_id, seq)
--
--    Garantiza secuencia unica por contrato. No puede haber dos cuotas
--    #1 en el mismo contrato.
--
-- I. CHECK valid_during de fee_rules: NOT EMPTY + lower IS NOT NULL
--
--      CHECK (NOT isempty(valid_during) AND lower(valid_during) IS NOT NULL)
--
--    Un rango de validez obligatorio no-vacio con fecha de inicio
--    conocida. Upper puede ser NULL (regla sin fecha de fin).
--
-- J. 4 FKs nuevas consumidas por PR 12c y 13c (confirmacion de P)
--
--    sofa_fees.fee_rule_id       -> fee_rules.id (RESTRICT)
--    sofa_fees.service_code      -> sofa_services.code
--    sofa_fees.source_id (manual)-> (polimorfico, no FK)
--    sofa_invoice_lines() JOIN   -> sofa_services, fee_rules
--    fee_on_allocation/_submission -> fee_rules (basis match)
--    snapshot_sofa_invoice -> sofa_services (via sofa_invoice_lines)
--    service_contracts -> sofa_services (service_code)
--    service_installments -> service_contracts
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 13d de #360) - no ejecutable '
    'en limpio todavia. Versiona 4 tablas catalogo de honorarios y '
    'contratos SOFA. Ver hallazgos A (XOR basis vs rate/fixed), B (GiST '
    'preparado para exclusion), D (service_code<>facturacion) y F '
    '(pattern SELECT-only + DEFINER para writes).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.sofa_services - catalogo de servicios SOFA
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.sofa_services (
  code       text NOT NULL,
  name       text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 0,
  CONSTRAINT sofa_services_pkey PRIMARY KEY (code)
);
ALTER TABLE public.sofa_services ENABLE ROW LEVEL SECURITY;

CREATE POLICY sofa_services_delete ON public.sofa_services FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY sofa_services_insert ON public.sofa_services FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY sofa_services_select ON public.sofa_services FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY sofa_services_update ON public.sofa_services FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. public.fee_rules - reglas de honorario por org
--    XOR basis vs rate/fixed_amount (A). GiST exclusion-ready (B).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.fee_rules (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  basis           text NOT NULL,
  rate            numeric(6,3),
  fixed_amount    numeric(14,2),
  valid_during    daterange NOT NULL,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT fee_rules_pkey PRIMARY KEY (id),
  CONSTRAINT fee_rules_basis_check CHECK ((basis = ANY (ARRAY['cuota_mensual'::text, 'pct_cobrado'::text, 'pct_reclamado'::text, 'fijo_por_linea'::text, 'fijo_por_radicacion'::text]))),
  CONSTRAINT fee_rules_check CHECK ((((basis ~~ 'pct_%'::text) AND (rate IS NOT NULL) AND (fixed_amount IS NULL)) OR ((basis !~~ 'pct_%'::text) AND (fixed_amount IS NOT NULL) AND (rate IS NULL)))),
  CONSTRAINT fee_rules_fixed_amount_check CHECK (((fixed_amount IS NULL) OR (fixed_amount >= (0)::numeric))),
  CONSTRAINT fee_rules_rate_check CHECK (((rate IS NULL) OR ((rate >= (0)::numeric) AND (rate <= (100)::numeric)))),
  CONSTRAINT fee_rules_valid_during_check CHECK (((NOT isempty(valid_during)) AND (lower(valid_during) IS NOT NULL))),
  CONSTRAINT fee_rules_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS fee_rules_no_overlap ON public.fee_rules USING gist (organization_id, basis, valid_during);
CREATE INDEX IF NOT EXISTS fee_rules_org_idx ON public.fee_rules USING btree (organization_id, basis);
ALTER TABLE public.fee_rules ENABLE ROW LEVEL SECURITY;

CREATE POLICY fee_rules_clinica_propio ON public.fee_rules FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (NOT app.client_limited(organization_id)))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (NOT app.client_limited(organization_id)));
CREATE POLICY fee_rules_insert ON public.fee_rules FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY fee_rules_select ON public.fee_rules FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'client'::text]) AS can_orgs)));
CREATE POLICY fee_rules_update ON public.fee_rules FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. public.service_contracts - contratos de servicios SOFA adicionales
--    service_code<>facturacion (D). plan 3-enum (E). SELECT-only policies (F).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_contracts (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  folio           text,
  organization_id uuid NOT NULL,
  service_code    text NOT NULL,
  description     text NOT NULL,
  total_amount    numeric(12,2) NOT NULL,
  plan            text NOT NULL,
  start_on        date NOT NULL,
  status          text NOT NULL DEFAULT 'activo'::text,
  cancel_reason   text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT service_contracts_pkey PRIMARY KEY (id),
  CONSTRAINT service_contracts_description_check CHECK ((length(TRIM(BOTH FROM description)) >= 3)),
  CONSTRAINT service_contracts_plan_check CHECK ((plan = ANY (ARRAY['unico'::text, 'cuotas'::text, 'porcentajes'::text]))),
  CONSTRAINT service_contracts_service_code_check CHECK ((service_code <> 'facturacion'::text)),
  CONSTRAINT service_contracts_status_check CHECK ((status = ANY (ARRAY['activo'::text, 'cancelado'::text]))),
  CONSTRAINT service_contracts_total_amount_check CHECK ((total_amount > (0)::numeric)),
  CONSTRAINT service_contracts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT service_contracts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT service_contracts_service_code_fkey FOREIGN KEY (service_code) REFERENCES public.sofa_services(code)
);
CREATE INDEX IF NOT EXISTS service_contracts_by_idx ON public.service_contracts USING btree (created_by);
CREATE UNIQUE INDEX IF NOT EXISTS service_contracts_org_folio_uq ON public.service_contracts USING btree (organization_id, folio);
CREATE INDEX IF NOT EXISTS service_contracts_service_idx ON public.service_contracts USING btree (service_code);
ALTER TABLE public.service_contracts ENABLE ROW LEVEL SECURITY;

CREATE POLICY service_contracts_select ON public.service_contracts FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text]) AS can_orgs)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['client'::text]) AS can_orgs))));


-- ============================================================================
-- 4. public.service_installments - cuotas calendarizadas de contrato
--    UNIQUE (contract_id, seq) (H). SELECT-only policy (F).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_installments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  contract_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  seq             smallint NOT NULL,
  installments    smallint NOT NULL,
  due_on          date NOT NULL,
  pct             numeric(6,3) NOT NULL,
  amount          numeric(12,2) NOT NULL,
  status          text NOT NULL DEFAULT 'programado'::text,
  CONSTRAINT service_installments_pkey PRIMARY KEY (id),
  CONSTRAINT service_installments_contract_id_seq_key UNIQUE (contract_id, seq),
  CONSTRAINT service_installments_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT service_installments_pct_check CHECK (((pct > (0)::numeric) AND (pct <= (100)::numeric))),
  CONSTRAINT service_installments_status_check CHECK ((status = ANY (ARRAY['programado'::text, 'cancelado'::text]))),
  CONSTRAINT service_installments_contract_id_fkey FOREIGN KEY (contract_id) REFERENCES public.service_contracts(id) ON DELETE CASCADE,
  CONSTRAINT service_installments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS service_installments_org_idx ON public.service_installments USING btree (organization_id, due_on);
ALTER TABLE public.service_installments ENABLE ROW LEVEL SECURITY;

CREATE POLICY service_installments_select ON public.service_installments FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text]) AS can_orgs)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['client'::text]) AS can_orgs))));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 13d DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 222 objetos versionados
-- (218 anteriores + 4 tablas).
--
-- Cierra el cuarto bloque de PR 13 (faltaba uno: glosas 13e).
--
-- Siguiente: PR 13e - glosas + 12 satelites (13 tablas finales de PR 13).
