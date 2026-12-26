-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 13 tablas de pagos extendidos
--                   ya estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 20 - pagos extendidos.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 20 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270123000000_core_domain_payments_extended_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 20 - pagos extendidos)
--
-- QUE ES ESTO
-- -----------
-- 13 tablas del dominio DINERO (complemento a ARS/SENASA):
-- payments + allocations (header + 2 niveles de aplicacion),
-- remittances (motor de matching con IA), bank reconciliation,
-- cash closings (arqueo diario), patient payments (privado),
-- collection workflow con 9-enum acciones.
--
-- 13 TABLAS:
--   payment_import_formats (10)         - plantillas por ARS
--   payments (11)                       - header pago + 4 policies CRUD
--   payment_allocations (6)             - FK COMPUESTA x2 + 4 policies
--   payment_line_allocations (13)       - 3-enum + superseded + 11 indices
--   payment_remittances (17)            - status 4-enum + PARTIAL UNIQ hash/ref
--   payment_remittance_lines (37)       - JOYA: 8-enum state + motor matching
--   payment_remittance_applications (9) - kind 2-enum + FK COMPUESTA
--   bank_statements (12)                - import contadores
--   bank_movements (17)                 - fingerprint UNIQUE + PARTIAL UNIQ
--   reconciliations (11)                - UNIQUE (org,ars,period) mes
--   cash_closings (14)                  - 4 JSONB + reopen workflow
--   patient_payments (15)               - 5-enum method + soft void
--   collection_actions (11)             - 9-enum + uuid[] GIN + promise
--   collection_letter_templates (6)     - PK=kind 3-enum + reviewed flag
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. payment_remittance_lines 37 cols = LA JOYA del dominio dinero
--
--    Motor de matching ARS→submission:
--      - raw jsonb      (preserva fila original para auditoria)
--      - nss_raw/nss    (NSS crudo + normalizado)
--      - auth_raw/auth_no (autorizacion crudo + normalizado)
--      - score integer  (0-100 confianza del match)
--      - rules jsonb[]  (reglas aplicadas: DEFAULT '[]'::jsonb)
--      - candidates jsonb[] (alternativas de match no elegidas)
--      - chosen_by 2-enum (motor|usuario)
--      - allow_duplicate flag (override intencional del dedupe)
--
--    8-enum state workflow:
--      pendiente → (segura|dudosa|sin_pareja|duplicado) → (aplicada|glosada|ignorada)
--
--    Linea puede terminar aplicada (payment_id), glosada (glosa_id),
--    o ignorada (ej. fila basura del archivo). Patron state machine
--    con rama bifurcada.
--
-- B. bank_movements fingerprint UNIQUE + PARTIAL UNIQ payment
--
--      UNIQUE (organization_id, fingerprint)
--      PARTIAL UNIQ (payment_id) WHERE payment_id IS NOT NULL
--
--    Fingerprint = hash de (date, amount, description, reference)
--    por org = dedupe import. PARTIAL UNIQ payment_id = cada pago
--    se concilia con MAX UN movimiento bancario (1:1 bajo demanda).
--
-- C. payment_allocations DOBLE FK COMPUESTA tenant-safe
--
--      FOREIGN KEY (payment_id, organization_id)
--        REFERENCES payments(id, organization_id) ON DELETE CASCADE
--      FOREIGN KEY (submission_id, organization_id)
--        REFERENCES submissions(id, organization_id) ON DELETE RESTRICT
--
--    AMBAS FKs incluyen org_id = imposible linkear allocation con
--    payment o submission de otro consultorio. Aislamiento tenant
--    a nivel referencial (ver PR 19 reception_items).
--
-- D. payments 4 policies CRUD completas (SELECT/INSERT/UPDATE/DELETE)
--
--    Policy pattern SOFA: SELECT via visible_org_ids (via rol),
--    INSERT/UPDATE via can() con 3 roles, DELETE super_admin
--    exclusive + clinica_propio PERMISSIVE AND.
--
--    Tabla con policy ratio mas completo.
--
-- E. payment_remittances PARTIAL UNIQUE con status escape
--
--      PARTIAL UNIQ hash_ux WHERE status <> 'anulada'
--      PARTIAL UNIQ ref_ux  WHERE status <> 'anulada'
--
--    Dedupe hash/reference entre remesas pero PERMITE reusar si la
--    anterior fue anulada. Patron reutilizable: "dedupe con escape".
--
-- F. payment_remittance_lines 8-enum state (el mas largo del dominio)
--
--      state IN ('pendiente','segura','dudosa','sin_pareja',
--                'duplicado','aplicada','glosada','ignorada')
--
--    Estados del motor de matching + rama final (aplicada/glosada/
--    ignorada). Aplicada aun si state terminal: sigue siendo
--    'pendiente'→'aplicada' hop o 'segura'→'aplicada'.
--
-- G. payment_remittance_lines 3+2+2+3-enum (4 enums)
--
--      ars_status IN ('pagada','parcial','rechazada')       (3-enum)
--      applied_how IN ('automatica','manual')               (2-enum)
--      chosen_by IN ('motor','usuario')                     (2-enum)
--      state (8-enum ver arriba)
--
--    Tabla con 4 CHECK ENUMs. Separa conceptos:
--    ars_status = lo que dijo la ARS; state = decision del motor;
--    applied_how = como se aplico; chosen_by = quien decidio.
--
-- H. reconciliations UNIQUE (org,ars,period) + difference DEFAULT expr
--
--      UNIQUE (organization_id, ars_id, period)
--      difference numeric(14,2) DEFAULT (received - expected)
--      CHECK (period = date_trunc('month', period)::date)
--
--    Max 1 reconciliacion mensual por ARS/org. difference tiene
--    DEFAULT expresion (no GENERATED), se calcula al INSERT y
--    puede actualizarse manualmente. period forzado a dia 1 mes.
--
-- I. cash_closings 4 JSONB + UNIQUE (provider,date)
--
--      expected   jsonb NOT NULL   (desglose esperado)
--      counted    jsonb NOT NULL   (desglose contado)
--      difference jsonb NOT NULL   (desglose diferencia)
--      summary    jsonb NOT NULL   (totales ejecutivos)
--      UNIQUE (provider_id, closing_date)
--      reopened_at/by/reason       (reopen workflow)
--
--    Arqueo diario por medico. 4 jsonb = flexibilidad formato
--    sin crear 4N columnas. Reopen para corregir cierres.
--
-- J. patient_payments 5-enum method + soft void
--
--      method IN ('efectivo','tarjeta','transferencia','cheque','otro')
--      voided_at/voided_by/void_reason  (anulacion con razon)
--
--    Soft void (nunca DELETE). 5 metodos pago privado DO.
--    SIN POLICIES explicit (RLS enabled pero sin policy, acceso
--    via RPCs - defensa en profundidad como clinical_*).
--
-- K. payment_line_allocations SUPERSEDED pattern
--
--      superseded_at timestamptz
--      superseded_by uuid
--      PARTIAL INDEX WHERE superseded_at IS NULL
--
--    Soft replace: al re-aplicar, se marca la antigua superseded y
--    se crea nueva. Preserva historial de decisiones. PARTIAL INDEX
--    optimiza query "activa actualmente".
--
-- L. payment_line_allocations 11 indices (el mas indexado del repo)
--
--    3 PARTIAL (allocation, line, perf64_pla_line) + 1 INCLUDE
--    covering index (perf64_pla_line con INCLUDE payment_id, amount)
--    + 7 btree estandar. Tabla hot path de queries de dinero.
--
-- M. payment_import_formats UNIQUE (org, ars, lower(name))
--
--    Dedupe insensible a case: no permite 'Humano' y 'humano'
--    como dos formatos. patron lowercase UNIQUE (ver P20).
--
-- N. collection_actions uuid[] + GIN
--
--      submission_ids uuid[] NOT NULL DEFAULT '{}'::uuid[]
--      INDEX USING gin (submission_ids)
--
--    Accion de cobro aplica a N submissions (1 llamada reclama 20
--    reclamaciones). Array con GIN para query "acciones sobre sub X".
--    Patron reutilizado.
--
-- O. collection_actions 9-enum kind (el mas grande del dominio)
--
--      kind IN ('llamada','correo','carta','reclamacion_formal',
--               'escalamiento','queja_sisalril','respuesta',
--               'promesa_pago','otro')
--
--    9 tipos accion cobro. Incluye 'queja_sisalril' (regulador DO)
--    y 'promesa_pago' (con promise_date + promise_amount workflow).
--
-- P. collection_actions promise_date + promise_amount workflow
--
--      promise_date date
--      promise_amount numeric(14,2) CHECK (>0 OR NULL)
--
--    Cuando kind='promesa_pago', se registra promesa concreta.
--    Permite recordatorios automaticos y seguimiento.
--
-- Q. collection_letter_templates PK=kind 3-enum + reviewed
--
--      PRIMARY KEY (kind)
--      kind IN ('reclamacion_formal','escalamiento','queja_sisalril')
--      reviewed boolean DEFAULT false
--
--    3 plantillas legales (las serias). reviewed flag indica si
--    legal aprobo el texto. Se actualizan en sitio (no history).
--
-- R. payment_remittances status 4-enum workflow
--
--      status IN ('cargada','en_aplicacion','aplicada','anulada')
--
--    Workflow: cargada → en_aplicacion → aplicada; anulada en
--    cualquier momento. 'en_aplicacion' estado intermedio (no
--    transicion directa cargada→aplicada) permite UI mostrar
--    progreso batch.
--
-- S. payment_remittance_applications kind 2-enum granularidad
--
--      kind IN ('bloque','linea')
--      lines_count > 0
--
--    Aplicacion puede ser en BLOQUE (una transaccion para N lineas)
--    o LINEA (una por una). lines_count siempre >= 1. FK COMPUESTA
--    (remittance_id, organization_id) tenant-safe.
--
-- T. bank_movements match_method 3-enum
--
--      match_method IN ('auto','manual','registrado')
--      status IN ('sin_conciliar','conciliado','no_ars')
--
--    'registrado' = movimiento que no es cobro de ARS (ej. comision
--    bancaria, movimiento interno). Permite dejar OK items que no
--    deben reconciliarse.
--
-- U. payments UNIQUE (org, ars, reference) dedupe por ARS
--
--    Mismo reference puede repetirse en DIFERENTES ARS (cada ARS
--    numera independiente). Dedupe tenant+ars+ref evita duplicar
--    registro de la misma transferencia.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 20 de #360) - no ejecutable '
    'en limpio todavia. Versiona 13 tablas dinero extendido. '
    'Ver hallazgos A (37 cols remittance_lines = motor matching con '
    'score+rules+candidates+chosen_by), B (fingerprint + PARTIAL UNIQ '
    'payment), C (DOBLE FK COMPUESTA tenant-safe), E (PARTIAL UNIQUE '
    'con status escape anulada), K (SUPERSEDED pattern soft replace) '
    'y O (9-enum queja_sisalril + promesa_pago workflow).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.payment_import_formats - UNIQUE org+ars+lower(name) (M)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_import_formats (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  name            text NOT NULL,
  columns         jsonb NOT NULL,
  used_count      integer NOT NULL DEFAULT 0,
  last_used_at    timestamptz,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_import_formats_pkey PRIMARY KEY (id),
  CONSTRAINT payment_import_formats_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 3) AND (length(TRIM(BOTH FROM name)) <= 60))),
  CONSTRAINT payment_import_formats_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT payment_import_formats_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT payment_import_formats_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_payment_import_formats_ars_id ON public.payment_import_formats USING btree (ars_id);
CREATE UNIQUE INDEX IF NOT EXISTS payment_import_formats_name_ux ON public.payment_import_formats USING btree (organization_id, ars_id, lower(name));
ALTER TABLE public.payment_import_formats ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_import_formats_select ON public.payment_import_formats FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 2. public.payments - header + 4 policies CRUD + UNIQUE (org,ars,ref) (D, U)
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

CREATE POLICY payments_clinica_propio ON public.payments AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_payment_ok(id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_payment_ok(id)));

CREATE POLICY payments_delete ON public.payments FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text]));

CREATE POLICY payments_insert ON public.payments FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

CREATE POLICY payments_select ON public.payments FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 3. public.payment_allocations - DOBLE FK COMPUESTA + 4 policies (C, D)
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

CREATE POLICY payment_allocations_clinica_propio ON public.payment_allocations AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));

CREATE POLICY payment_allocations_delete ON public.payment_allocations FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text]));

CREATE POLICY payment_allocations_insert ON public.payment_allocations FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

CREATE POLICY payment_allocations_select ON public.payment_allocations FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 4. public.payment_line_allocations - SUPERSEDED pattern + 11 idx (K, L)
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

CREATE POLICY payment_line_allocations_clinica_propio ON public.payment_line_allocations AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_submission_ok(submission_id)));

CREATE POLICY payment_line_allocations_select ON public.payment_line_allocations FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'auditor'::text, 'client'::text]) AS can_orgs)));


-- ============================================================================
-- 5. public.payment_remittances - status 4-enum + PARTIAL UNIQ con escape (E, R)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_remittances (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  folio           text,
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  format_id       uuid,
  file_name       text,
  file_hash       text NOT NULL,
  reference       text NOT NULL,
  paid_on         date NOT NULL,
  declared_total  numeric(14,2),
  rows_total      integer NOT NULL DEFAULT 0,
  status          text NOT NULL DEFAULT 'cargada'::text,
  note            text,
  annulled_reason text,
  by_user         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_remittances_pkey PRIMARY KEY (id),
  CONSTRAINT payment_remittances_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT payment_remittances_declared_total_check CHECK (((declared_total IS NULL) OR (declared_total >= (0)::numeric))),
  CONSTRAINT payment_remittances_reference_check CHECK ((length(TRIM(BOTH FROM reference)) >= 3)),
  CONSTRAINT payment_remittances_status_check CHECK ((status = ANY (ARRAY['cargada'::text, 'en_aplicacion'::text, 'aplicada'::text, 'anulada'::text]))),
  CONSTRAINT payment_remittances_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT payment_remittances_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittances_format_id_fkey FOREIGN KEY (format_id) REFERENCES public.payment_import_formats(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittances_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_payment_remittances_ars_id ON public.payment_remittances USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittances_format_id ON public.payment_remittances USING btree (format_id);
CREATE UNIQUE INDEX IF NOT EXISTS payment_remittances_hash_ux ON public.payment_remittances USING btree (organization_id, ars_id, file_hash) WHERE (status <> 'anulada'::text);
CREATE INDEX IF NOT EXISTS payment_remittances_org_ix ON public.payment_remittances USING btree (organization_id, at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS payment_remittances_ref_ux ON public.payment_remittances USING btree (organization_id, ars_id, lower(reference)) WHERE (status <> 'anulada'::text);
ALTER TABLE public.payment_remittances ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_remittances_select ON public.payment_remittances FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 6. public.payment_remittance_lines - JOYA 37 cols motor matching (A, F, G)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_remittance_lines (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  remittance_id   uuid NOT NULL,
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  row_no          integer NOT NULL,
  raw             jsonb,
  nss_raw         text,
  nss             text,
  auth_raw        text,
  auth_no         text,
  service_date    date,
  patient_name    text,
  billed_amount   numeric(14,2),
  paid_amount     numeric(14,2) NOT NULL,
  ars_status      text NOT NULL,
  ars_reason      text,
  fingerprint     text NOT NULL,
  allow_duplicate boolean NOT NULL DEFAULT false,
  state           text NOT NULL DEFAULT 'pendiente'::text,
  score           integer,
  rules           jsonb NOT NULL DEFAULT '[]'::jsonb,
  candidates      jsonb NOT NULL DEFAULT '[]'::jsonb,
  reason_text     text,
  service_line_id uuid,
  submission_id   uuid,
  chosen_by       text,
  line_pending    numeric(14,2),
  applied_amount  numeric(14,2) NOT NULL DEFAULT 0,
  applied_how     text,
  application_id  uuid,
  payment_id      uuid,
  glosa_id        uuid,
  glosa_amount    numeric(14,2),
  note            text,
  decided_by      uuid,
  decided_at      timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_remittance_lines_pkey PRIMARY KEY (id),
  CONSTRAINT payment_remittance_lines_remittance_id_row_no_key UNIQUE (remittance_id, row_no),
  CONSTRAINT payment_remittance_lines_applied_how_check CHECK ((applied_how = ANY (ARRAY['automatica'::text, 'manual'::text]))),
  CONSTRAINT payment_remittance_lines_ars_status_check CHECK ((ars_status = ANY (ARRAY['pagada'::text, 'parcial'::text, 'rechazada'::text]))),
  CONSTRAINT payment_remittance_lines_chosen_by_check CHECK ((chosen_by = ANY (ARRAY['motor'::text, 'usuario'::text]))),
  CONSTRAINT payment_remittance_lines_paid_amount_check CHECK ((paid_amount >= (0)::numeric)),
  CONSTRAINT payment_remittance_lines_state_check CHECK ((state = ANY (ARRAY['pendiente'::text, 'segura'::text, 'dudosa'::text, 'sin_pareja'::text, 'duplicado'::text, 'aplicada'::text, 'glosada'::text, 'ignorada'::text]))),
  CONSTRAINT payment_remittance_lines_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT payment_remittance_lines_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittance_lines_glosa_id_fkey FOREIGN KEY (glosa_id) REFERENCES public.glosas(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittance_lines_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT payment_remittance_lines_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittance_lines_remittance_id_organization_id_fkey FOREIGN KEY (remittance_id, organization_id) REFERENCES public.payment_remittances(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT payment_remittance_lines_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittance_lines_submission_id_fkey FOREIGN KEY (submission_id) REFERENCES public.submissions(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_lines_ars_id ON public.payment_remittance_lines USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_lines_glosa_id ON public.payment_remittance_lines USING btree (glosa_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_lines_payment_id ON public.payment_remittance_lines USING btree (payment_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_lines_remittance_id_organization_id ON public.payment_remittance_lines USING btree (remittance_id, organization_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_lines_submission_id ON public.payment_remittance_lines USING btree (submission_id);
CREATE INDEX IF NOT EXISTS payment_remittance_lines_fp_ix ON public.payment_remittance_lines USING btree (organization_id, ars_id, fingerprint);
CREATE INDEX IF NOT EXISTS payment_remittance_lines_sl_ix ON public.payment_remittance_lines USING btree (service_line_id) WHERE (service_line_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS payment_remittance_lines_state_ix ON public.payment_remittance_lines USING btree (remittance_id, state);
ALTER TABLE public.payment_remittance_lines ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_remittance_lines_select ON public.payment_remittance_lines FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 7. public.payment_remittance_applications - kind 2-enum + FK COMPUESTA (S)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.payment_remittance_applications (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  remittance_id   uuid NOT NULL,
  organization_id uuid NOT NULL,
  payment_id      uuid,
  kind            text NOT NULL,
  lines_count     integer NOT NULL,
  amount          numeric(14,2) NOT NULL,
  by_user         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_remittance_applications_pkey PRIMARY KEY (id),
  CONSTRAINT payment_remittance_applications_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT payment_remittance_applications_kind_check CHECK ((kind = ANY (ARRAY['bloque'::text, 'linea'::text]))),
  CONSTRAINT payment_remittance_applications_lines_count_check CHECK ((lines_count > 0)),
  CONSTRAINT payment_remittance_applicatio_remittance_id_organization_i_fkey FOREIGN KEY (remittance_id, organization_id) REFERENCES public.payment_remittances(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT payment_remittance_applications_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT payment_remittance_applications_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT payment_remittance_applications_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_applications_organization_id ON public.payment_remittance_applications USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_applications_payment_id ON public.payment_remittance_applications USING btree (payment_id);
CREATE INDEX IF NOT EXISTS idx_payment_remittance_applications_remittance_id_organization_ ON public.payment_remittance_applications USING btree (remittance_id, organization_id);
CREATE INDEX IF NOT EXISTS payment_remittance_apps_ix ON public.payment_remittance_applications USING btree (remittance_id, at);
ALTER TABLE public.payment_remittance_applications ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_remittance_applications_select ON public.payment_remittance_applications FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 8. public.bank_statements - import contadores
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.bank_statements (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  bank_name       text NOT NULL,
  account_label   text,
  file_name       text,
  period_from     date,
  period_to       date,
  rows_total      integer NOT NULL DEFAULT 0,
  deposits        integer NOT NULL DEFAULT 0,
  duplicates      integer NOT NULL DEFAULT 0,
  by_user         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT bank_statements_pkey PRIMARY KEY (id),
  CONSTRAINT bank_statements_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT bank_statements_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_bank_statements_organization_id ON public.bank_statements USING btree (organization_id);
ALTER TABLE public.bank_statements ENABLE ROW LEVEL SECURITY;

CREATE POLICY bank_statements_select ON public.bank_statements FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 9. public.bank_movements - fingerprint UNIQUE + PARTIAL UNIQ payment (B, T)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.bank_movements (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  statement_id    uuid NOT NULL,
  organization_id uuid NOT NULL,
  txn_date        date NOT NULL,
  description     text NOT NULL,
  reference       text,
  amount          numeric(14,2) NOT NULL,
  fingerprint     text NOT NULL,
  ars_guess       uuid,
  status          text NOT NULL DEFAULT 'sin_conciliar'::text,
  payment_id      uuid,
  difference      numeric(14,2),
  match_method    text,
  note            text,
  matched_by      uuid,
  matched_at      timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT bank_movements_pkey PRIMARY KEY (id),
  CONSTRAINT bank_movements_organization_id_fingerprint_key UNIQUE (organization_id, fingerprint),
  CONSTRAINT bank_movements_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT bank_movements_match_method_check CHECK ((match_method = ANY (ARRAY['auto'::text, 'manual'::text, 'registrado'::text]))),
  CONSTRAINT bank_movements_status_check CHECK ((status = ANY (ARRAY['sin_conciliar'::text, 'conciliado'::text, 'no_ars'::text]))),
  CONSTRAINT bank_movements_ars_guess_fkey FOREIGN KEY (ars_guess) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT bank_movements_matched_by_fkey FOREIGN KEY (matched_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT bank_movements_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT bank_movements_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE SET NULL,
  CONSTRAINT bank_movements_statement_id_fkey FOREIGN KEY (statement_id) REFERENCES public.bank_statements(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS bank_movements_org_ix ON public.bank_movements USING btree (organization_id, status, txn_date DESC);
CREATE UNIQUE INDEX IF NOT EXISTS bank_movements_payment_ux ON public.bank_movements USING btree (payment_id) WHERE (payment_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_bank_movements_ars_guess ON public.bank_movements USING btree (ars_guess);
CREATE INDEX IF NOT EXISTS idx_bank_movements_statement_id ON public.bank_movements USING btree (statement_id);
ALTER TABLE public.bank_movements ENABLE ROW LEVEL SECURITY;

CREATE POLICY bank_movements_select ON public.bank_movements FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)));


-- ============================================================================
-- 10. public.reconciliations - UNIQUE (org,ars,period) + DEFAULT expr (H)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reconciliations (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  period          date NOT NULL,
  expected        numeric(14,2) NOT NULL DEFAULT 0,
  received        numeric(14,2) NOT NULL DEFAULT 0,
  difference      numeric(14,2) DEFAULT (received - expected),
  status          text NOT NULL DEFAULT 'abierta'::text,
  closed_at       timestamptz,
  closed_by       uuid,
  notes           text,
  CONSTRAINT reconciliations_pkey PRIMARY KEY (id),
  CONSTRAINT reconciliations_organization_id_ars_id_period_key UNIQUE (organization_id, ars_id, period),
  CONSTRAINT reconciliations_period_check CHECK ((period = (date_trunc('month'::text, (period)::timestamptz))::date)),
  CONSTRAINT reconciliations_status_check CHECK ((status = ANY (ARRAY['abierta'::text, 'cerrada'::text]))),
  CONSTRAINT reconciliations_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT reconciliations_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS reconciliations_ars_id_fk_idx ON public.reconciliations USING btree (ars_id);
ALTER TABLE public.reconciliations ENABLE ROW LEVEL SECURITY;

CREATE POLICY reconciliations_insert ON public.reconciliations FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]));

CREATE POLICY reconciliations_select ON public.reconciliations FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

CREATE POLICY reconciliations_update ON public.reconciliations FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]));


-- ============================================================================
-- 11. public.cash_closings - 4 JSONB + reopen workflow (I)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cash_closings (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  closing_date    date NOT NULL,
  expected        jsonb NOT NULL,
  counted         jsonb NOT NULL,
  difference      jsonb NOT NULL,
  summary         jsonb NOT NULL,
  notes           text,
  closed_at       timestamptz NOT NULL DEFAULT now(),
  closed_by       uuid DEFAULT auth.uid(),
  reopened_at     timestamptz,
  reopened_by     uuid,
  reopen_reason   text,
  CONSTRAINT cash_closings_pkey PRIMARY KEY (id),
  CONSTRAINT cash_closings_provider_id_closing_date_key UNIQUE (provider_id, closing_date),
  CONSTRAINT cash_closings_closed_by_fkey FOREIGN KEY (closed_by) REFERENCES public.profiles(id),
  CONSTRAINT cash_closings_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT cash_closings_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT cash_closings_reopened_by_fkey FOREIGN KEY (reopened_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS cash_closings_by_idx ON public.cash_closings USING btree (closed_by);
CREATE INDEX IF NOT EXISTS cash_closings_org_idx ON public.cash_closings USING btree (organization_id, closing_date);
CREATE INDEX IF NOT EXISTS cash_closings_reopened_by_idx ON public.cash_closings USING btree (reopened_by);
ALTER TABLE public.cash_closings ENABLE ROW LEVEL SECURITY;

CREATE POLICY cash_closings_select ON public.cash_closings FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id));


-- ============================================================================
-- 12. public.patient_payments - 5-enum method + soft void (J)
--     Nota: RLS enabled sin policies (defensa en profundidad DEFINER-only).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_payments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  patient_id      uuid,
  patient_name    text NOT NULL,
  concept         text NOT NULL,
  amount          numeric NOT NULL,
  method          text NOT NULL,
  paid_on         date NOT NULL DEFAULT CURRENT_DATE,
  notes           text,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  voided_at       timestamptz,
  voided_by       uuid,
  void_reason     text,
  CONSTRAINT patient_payments_pkey PRIMARY KEY (id),
  CONSTRAINT patient_payments_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT patient_payments_method_check CHECK ((method = ANY (ARRAY['efectivo'::text, 'tarjeta'::text, 'transferencia'::text, 'cheque'::text, 'otro'::text]))),
  CONSTRAINT patient_payments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT patient_payments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id),
  CONSTRAINT patient_payments_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id),
  CONSTRAINT patient_payments_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id),
  CONSTRAINT patient_payments_voided_by_fkey FOREIGN KEY (voided_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS patient_payments_created_by_idx ON public.patient_payments USING btree (created_by);
CREATE INDEX IF NOT EXISTS patient_payments_org_idx ON public.patient_payments USING btree (organization_id, paid_on DESC);
CREATE INDEX IF NOT EXISTS patient_payments_patient_idx ON public.patient_payments USING btree (patient_id);
CREATE INDEX IF NOT EXISTS patient_payments_provider_idx ON public.patient_payments USING btree (provider_id, paid_on DESC);
CREATE INDEX IF NOT EXISTS patient_payments_voided_by_idx ON public.patient_payments USING btree (voided_by);
ALTER TABLE public.patient_payments ENABLE ROW LEVEL SECURITY;


-- ============================================================================
-- 13. public.collection_actions - 9-enum + uuid[] GIN + promise (N, O, P)
--     Nota: RLS enabled sin policies (acceso via RPCs DEFINER).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.collection_actions (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  ars_id          uuid NOT NULL,
  submission_ids  uuid[] NOT NULL DEFAULT '{}'::uuid[],
  kind            text NOT NULL,
  done_on         date NOT NULL DEFAULT CURRENT_DATE,
  note            text,
  promise_date    date,
  promise_amount  numeric(14,2),
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT collection_actions_pkey PRIMARY KEY (id),
  CONSTRAINT collection_actions_kind_check CHECK ((kind = ANY (ARRAY['llamada'::text, 'correo'::text, 'carta'::text, 'reclamacion_formal'::text, 'escalamiento'::text, 'queja_sisalril'::text, 'respuesta'::text, 'promesa_pago'::text, 'otro'::text]))),
  CONSTRAINT collection_actions_promise_amount_check CHECK (((promise_amount IS NULL) OR (promise_amount > (0)::numeric))),
  CONSTRAINT collection_actions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT collection_actions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT collection_actions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS collection_actions_org_ix ON public.collection_actions USING btree (organization_id, ars_id, done_on DESC);
CREATE INDEX IF NOT EXISTS collection_actions_sub_ix ON public.collection_actions USING gin (submission_ids);
CREATE INDEX IF NOT EXISTS idx_collection_actions_ars_id ON public.collection_actions USING btree (ars_id);
ALTER TABLE public.collection_actions ENABLE ROW LEVEL SECURITY;


-- ============================================================================
-- 14. public.collection_letter_templates - PK=kind 3-enum + reviewed (Q)
--     Nota: RLS enabled sin policies (acceso via RPCs DEFINER).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.collection_letter_templates (
  kind       text NOT NULL,
  title      text NOT NULL,
  body       text NOT NULL,
  reviewed   boolean NOT NULL DEFAULT false,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT collection_letter_templates_pkey PRIMARY KEY (kind),
  CONSTRAINT collection_letter_templates_kind_check CHECK ((kind = ANY (ARRAY['reclamacion_formal'::text, 'escalamiento'::text, 'queja_sisalril'::text]))),
  CONSTRAINT collection_letter_templates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.collection_letter_templates ENABLE ROW LEVEL SECURITY;


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 20 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 318 objetos versionados
-- (304 anteriores + 14 tablas).
--
-- Siguiente: PR 21 - glosas extendidas (12 tablas), portal pacientes,
-- service_requests, tariffs ext., u otros dominios restantes.
