-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 3 tablas del motor de pagos
--                   (payments + payment_allocations + payment_line_allocations)
--                   ya estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 13c - motor de pagos.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 13c DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270109000000_core_domain_payments_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 13c - motor de pagos)
--
-- QUE ES ESTO
-- -----------
-- 3 tablas del motor de cobros ARS a dos niveles de granularidad: pago
-- (lote), asignacion a lote radicado, y asignacion linea por linea.
--
-- 3 TABLAS:
--   payments                 - cobros ARS (lotes)
--   payment_allocations      - asignacion de pago a submission
--   payment_line_allocations - asignacion fina linea por linea (con soft replace)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. Pattern SOFT REPLACE en payment_line_allocations
--
--    Al corregir una asignacion de pago a linea, no se borra: se marca
--    con superseded_at (timestamp) + superseded_by (quien la reemplazo).
--    Garantiza trazabilidad financiera completa sin perder historia.
--    Multiples asignaciones pueden estar activas simultaneamente, solo
--    las que tienen superseded_at IS NULL cuentan.
--
-- B. INCLUDE/covering indexes y partial indexes para performance
--
--    - perf64_pla_line_ix: INCLUDE (payment_id, amount) WHERE superseded
--      covering index para consultas "cuanto se ha pagado por linea"
--    - pla_line_idx, pla_allocation_idx: partial WHERE superseded_at IS NULL
--    - 10 indexes en total en PLA, optimizacion heavy.
--
--    Patron performance-first para la consulta mas caliente del sistema.
--
-- C. payment_line_allocations.method 3-enum incluye 'migrado'
--
--    automatico | manual | migrado. El tercer valor distingue datos
--    importados de un sistema anterior vs generados en el sistema actual.
--    Permite consultas de auditoria "cuanto fue migrado vs nativo".
--
-- D. Triple UNIQUE anti-duplicado en payments
--
--    - UNIQUE (id, org) = habilita FK compuesta cross-tenant
--    - UNIQUE (org, folio) = folio unico por org
--    - UNIQUE (org, ars_id, reference) = una referencia bancaria no
--      puede duplicarse para el mismo ARS/org (anti-fraude)
--
-- E. payments.reference NOT NULL + CHECK length >= 3
--
--    Toda transferencia debe tener referencia (numero de cheque, codigo
--    bancario). El CHECK length(trim(reference)) >= 3 bloquea espacios
--    o referencias falsas tipo "ok".
--
-- F. payment_allocations ON DELETE RESTRICT para submissions
--
--    No se puede borrar una submission que tiene pagos asignados.
--    Patron integrity-over-convenience. Las submissions con pagos solo
--    pueden anularse via flujo controlado.
--
-- G. UNIQUE (payment_id, submission_id) = un pago a una submission, una vez
--
--    Un pago puede asignarse a multiples submissions (parcial), pero no
--    dos veces a la misma. La asignacion fina (linea por linea) va en
--    payment_line_allocations SIN este constraint (porque admite soft
--    replace).
--
-- H. 6 FKs en payment_line_allocations
--
--    Referencias a allocation_id + payment_id + submission_id +
--    service_line_id (compuesta) + created_by + superseded_by.
--    Densidad alta de relaciones, patron denormalizacion defensiva para
--    consultas rapidas sin JOINs multiples.
--
-- I. policies: clinica_propio con app.client_payment_ok() y client_submission_ok()
--
--    Verificacion fina de visibilidad por cliente limitado: un cliente
--    solo ve sus propios pagos / asignaciones, no los de otras clinicas
--    de la misma org. Patron multi-tenant-within-tenant.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 13c de #360) - no ejecutable '
    'en limpio todavia. Versiona 3 tablas del motor de pagos con dos '
    'niveles de granularidad y soft replace. Ver hallazgos A (soft '
    'replace), B (performance-first indexes) y E (reference defensiva).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.payments - cobros ARS (lotes)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  paid_on         date NOT NULL,
  amount          numeric(14,2) NOT NULL,
  method          text NOT NULL DEFAULT 'transferencia'::text,
  reference       text NOT NULL,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  folio           text,
  CONSTRAINT payments_pkey PRIMARY KEY (id),
  CONSTRAINT payments_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT payments_organization_id_ars_id_reference_key UNIQUE (organization_id, ars_id, reference),
  CONSTRAINT payments_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT payments_method_check CHECK ((method = ANY (ARRAY['transferencia'::text, 'cheque'::text, 'deposito'::text, 'otro'::text]))),
  CONSTRAINT payments_reference_check CHECK ((length(TRIM(BOTH FROM reference)) >= 3)),
  CONSTRAINT payments_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT payments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS payments_ars_idx ON public.payments USING btree (ars_id, paid_on DESC);
CREATE UNIQUE INDEX IF NOT EXISTS payments_org_folio_uq ON public.payments USING btree (organization_id, folio);
CREATE INDEX IF NOT EXISTS payments_org_idx ON public.payments USING btree (organization_id, paid_on DESC);
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY payments_clinica_propio ON public.payments FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_payment_ok(id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_payment_ok(id));
CREATE POLICY payments_delete ON public.payments FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text]));
CREATE POLICY payments_insert ON public.payments FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY payments_select ON public.payments FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 2. public.payment_allocations - asignacion de pago a submission (lote)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_allocations (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  payment_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  submission_id   uuid NOT NULL,
  amount          numeric(14,2) NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_allocations_pkey PRIMARY KEY (id),
  CONSTRAINT payment_allocations_payment_id_submission_id_key UNIQUE (payment_id, submission_id),
  CONSTRAINT payment_allocations_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT payment_allocations_payment_id_organization_id_fkey FOREIGN KEY (payment_id, organization_id) REFERENCES public.payments(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT payment_allocations_submission_id_organization_id_fkey FOREIGN KEY (submission_id, organization_id) REFERENCES public.submissions(id, organization_id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_payment_allocations_payment_id_organization_id ON public.payment_allocations USING btree (payment_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_payment_allocations_submission_id_organization_id ON public.payment_allocations USING btree (submission_id, organization_id);
CREATE INDEX IF NOT EXISTS payment_allocations_payment_idx ON public.payment_allocations USING btree (payment_id);
CREATE INDEX IF NOT EXISTS payment_allocations_sub_idx ON public.payment_allocations USING btree (submission_id);
ALTER TABLE public.payment_allocations ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_allocations_clinica_propio ON public.payment_allocations FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id));
CREATE POLICY payment_allocations_delete ON public.payment_allocations FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text]));
CREATE POLICY payment_allocations_insert ON public.payment_allocations FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY payment_allocations_select ON public.payment_allocations FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 3. public.payment_line_allocations - asignacion fina linea por linea
--    con SOFT REPLACE (superseded_at/superseded_by) y covering indexes.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_line_allocations (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  allocation_id   uuid NOT NULL,
  payment_id      uuid NOT NULL,
  submission_id   uuid NOT NULL,
  service_line_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  amount          numeric(14,2) NOT NULL,
  method          text NOT NULL DEFAULT 'automatico'::text,
  reason          text,
  superseded_at   timestamptz,
  superseded_by   uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT payment_line_allocations_pkey PRIMARY KEY (id),
  CONSTRAINT payment_line_allocations_amount_check CHECK ((amount >= (0)::numeric)),
  CONSTRAINT payment_line_allocations_method_check CHECK ((method = ANY (ARRAY['automatico'::text, 'manual'::text, 'migrado'::text]))),
  CONSTRAINT payment_line_allocations_allocation_id_fkey FOREIGN KEY (allocation_id) REFERENCES public.payment_allocations(id) ON DELETE CASCADE,
  CONSTRAINT payment_line_allocations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT payment_line_allocations_service_line_id_organization_id_fkey FOREIGN KEY (service_line_id, organization_id) REFERENCES public.service_lines(id, organization_id) ON DELETE RESTRICT,
  CONSTRAINT payment_line_allocations_superseded_by_fkey FOREIGN KEY (superseded_by) REFERENCES public.profiles(id),
  CONSTRAINT pla_payment_fk FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE CASCADE,
  CONSTRAINT pla_submission_fk FOREIGN KEY (submission_id) REFERENCES public.submissions(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_payment_line_allocations_service_line_id_organization_id ON public.payment_line_allocations USING btree (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS perf64_pla_allocation_ix ON public.payment_line_allocations USING btree (allocation_id);
CREATE INDEX IF NOT EXISTS perf64_pla_line_ix ON public.payment_line_allocations USING btree (service_line_id) INCLUDE (payment_id, amount) WHERE (superseded_at IS NULL);
CREATE INDEX IF NOT EXISTS pla_allocation_idx ON public.payment_line_allocations USING btree (allocation_id) WHERE (superseded_at IS NULL);
CREATE INDEX IF NOT EXISTS pla_created_by_idx ON public.payment_line_allocations USING btree (created_by);
CREATE INDEX IF NOT EXISTS pla_line_idx ON public.payment_line_allocations USING btree (service_line_id) WHERE (superseded_at IS NULL);
CREATE INDEX IF NOT EXISTS pla_org_idx ON public.payment_line_allocations USING btree (organization_id);
CREATE INDEX IF NOT EXISTS pla_payment_idx ON public.payment_line_allocations USING btree (payment_id);
CREATE INDEX IF NOT EXISTS pla_submission_idx ON public.payment_line_allocations USING btree (submission_id);
CREATE INDEX IF NOT EXISTS pla_superseded_by_idx ON public.payment_line_allocations USING btree (superseded_by);
ALTER TABLE public.payment_line_allocations ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_line_allocations_clinica_propio ON public.payment_line_allocations FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id));
CREATE POLICY payment_line_allocations_select ON public.payment_line_allocations FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'auditor'::text, 'client'::text]) AS can_orgs)));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 13c DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 218 objetos versionados
-- (215 anteriores + 3 tablas).
--
-- Siguiente: PR 13d - fee_rules + sofa_services + service_installments +
-- service_contracts (4 tablas de catalogo de honorarios y contratos SOFA).
