-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 6 tablas + 1 secuencia ya están
--                   aplicadas allí; este archivo las versiona por primera
--                   vez. Comparte el guard de aborto con los snapshots
--                   previos. Parte de ETAPA 02 (#360), PR 10.3b — recepciones.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.3b DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270102000000_core_domain_receptions_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.3b — recepciones)
--
-- QUÉ ES ESTO
-- -----------
-- 6 tablas + 1 secuencia que modelan los DOS submodelos de recepciones:
--
-- SUBMODELO A — receptions (recepción canónica desde cualquier canal):
--   1. receptions           (19 cols, 3 checks, 5 FKs, 2 policies)
--   2. reception_items      (5 cols,  0 checks, 2 FKs, 2 policies)
--   3. reception_scopes     (7 cols,  0 checks, 4 FKs, 1 policy)
--
-- SUBMODELO B — office_receptions (ROF, recepción física en oficina):
--   4. office_receptions          (14 cols, 4 checks, 3 FKs, 2 policies)
--   5. office_reception_lines     (6 cols,  3 checks, 2 FKs, 1 policy)
--   6. office_reception_claims    (4 cols,  0 checks, 3 FKs, 1 policy)
--
-- MÁS: secuencia public.office_reception_number (folio ROF-YYYY-NNNNNN).
--
-- Total: 55 cols, 10 CHECK, 19 FKs, 9 policies, 25 indexes, 1 secuencia.
--
-- Con este merge, cierra el bloque "documentos + recepciones" (PR 10.3) y
-- queda terminada toda la etapa 10 del roadmap (referenciales +
-- prestadores/tarifas + documentos/recepciones).
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔑 DOS SUBMODELOS COEXISTIENDO
--
--    receptions es la recepción abstracta por cualquier canal (físico,
--    WhatsApp, correo, portal) con workflow borrador→confirmado→anulado
--    y confirmación de conteo expected_count vs received_count.
--
--    office_receptions (ROF) es la recepción FÍSICA en oficina con folio
--    auto-generado por secuencia, status recibida→anulada, y un modelo
--    de líneas declaradas (por ARS, no por service_line) que luego se
--    vinculan a service_lines concretas vía office_reception_claims.
--
--    ¿Por qué dos modelos? receptions precede a office_receptions. ROF
--    es un modelo más granular agregado después (secuencia separada,
--    modelo líneas-declaradas-primero, vinculación posterior con claims).
--
--    En el frontend ambos coexisten como pantallas separadas. Pattern
--    "nuevo submodelo sin eliminar el anterior". Documentar.
--
-- B. 🔴 FK NOVEDAD: office_receptions.created_by → auth.users directo
--
--      FOREIGN KEY (created_by) REFERENCES auth.users(id)
--
--    Hasta ahora todos los FKs de audit (created_by, updated_by, by_user)
--    iban a public.profiles(id). office_receptions y office_reception_
--    claims rompen el patrón y referencian auth.users directamente.
--
--    Trade-off:
--    - FK a auth.users permite saber "quién lo creó" aunque no tenga
--      perfil (poco probable gracias al trigger handle_new_user).
--    - FK a profiles obliga a tener perfil (y permite JOIN con full_name).
--
--    Posible inconsistencia a documentar. Pfinal: decidir si estandarizar.
--
-- C. 🔑 office_receptions.folio auto-generado con secuencia + TZ
--
--      DEFAULT (
--        'ROF-' ||
--        to_char(now() AT TIME ZONE 'America/Santo_Domingo', 'YYYY') ||
--        '-' ||
--        lpad(nextval('office_reception_number'::regclass)::text, 6, '0')
--      )
--
--    Genera "ROF-2026-000001", "ROF-2026-000002", ... con zona horaria
--    dominicana explícita.
--
--    NOTA: el año se calcula al crear, pero la secuencia es global (no
--    reinicia cada año). Es decir, en 2027 el folio sería "ROF-2027-000500"
--    si antes de ese momento se habían generado 499 folios. Semántica
--    "año de creación + número de serie global", no "año + número del año".
--
--    PATRÓN SEG replicable. Documentar como convención.
--
-- D. 🔑 secuencia office_reception_number necesaria
--
--    Objeto no-tabla versionado por primera vez. CREATE SEQUENCE con
--    defaults (start 1, increment 1, max bigint, no cycle). Debe ir
--    ANTES de office_receptions por la referencia en DEFAULT.
--
-- E. 🔑 office_receptions.request_hash para idempotencia
--
--    Columna NOT NULL text para hash de request externo. No es UNIQUE
--    pero sugiere que la app valida idempotencia antes de insert (o hay
--    función RPC `rpc_office_reception_create` con check contra última
--    request_hash).
--
--    Revisar en captura futura si existe INDEX o función.
--
-- F. 🔴 reception_scopes policy con polroles=[0] (PUBLIC)
--
--    reception_scopes_select tiene polroles=[0]. Otra policy PUBLIC
--    acumulada. Defensa: `user_id = auth.uid() OR org IN can_orgs('super_
--    admin','admin')`. Como anon no tiene auth.uid() ni can_orgs, no
--    expone data. Pero frágil, igual que las anteriores. Remediar en
--    Pfinal.
--
-- G. 🔴 office_receptions_clinica_propio con polroles=[0] (PUBLIC)
--
--    Misma clase: policy PUBLIC con defensa en app.client_provider_ok +
--    client_limited. Existe office_receptions_read (authenticated) que
--    complementa. En SELECT se AND, así que anon falla. OK en práctica,
--    frágil en teoría.
--
--    Recuento consolidado de policies PUBLIC:
--      PR 10.2b: provider_blocks_select, provider_schedules_select
--      PR 10.2c: tariff_import_log_clinica_propio
--      PR 10.3b: reception_scopes_select, office_receptions_clinica_propio
--    Total: 5 policies PUBLIC. Todas con defensa en función DEFINER.
--    Remediar a `TO authenticated` en Pfinal.
--
-- H. 🔑 receptions.period: primer día del mes (truncation forzada)
--
--      CHECK period IS NULL OR period = date_trunc('month', period)::date
--
--    Garantiza que period siempre es el día 1 del mes. Semántica:
--    "la recepción cubre un mes de servicios". App no puede insertar
--    "2026-12-15" como period.
--
--    Patrón "canonical date form" via CHECK.
--
-- I. 🔑 receptions con cols 11-28 borradas
--
--    Igual que procedures (PR 10.2) y tariffs (PR 10.2): columnas
--    dropeadas en migraciones previas dejan gap en attnum. El CREATE
--    TABLE lista solo las vivas. Orden físico ≠ orden lógico. Operación
--    correcta del CORE.
--
-- J. 🔑 office_reception_claims PK = service_line_id (unicidad por hijo)
--
--      PRIMARY KEY (service_line_id)
--
--    Una service_line solo puede estar vinculada a UNA ROF. Es la
--    reversa del patrón junction normal (PK compuesta). Semántica:
--    "cada reclamación proviene de exactamente una recepción física".
--    Si llegara en dos ROFs distintos (error humano), la segunda falla.
--
--    FKs:
--    - service_line_id → service_lines(id)       (sin CASCADE)
--    - reception_line_id → office_reception_lines(id)
--    - linked_by → auth.users(id)                (hallazgo B: auth.users)
--
-- K. 🔑 office_reception_lines: límites realistas
--
--      CHECK declared_count >= 1 AND declared_count <= 100000
--      CHECK declared_amount >= 0 AND declared_amount < 1000000000000
--                                      (= 1 billón DOP)
--      CHECK service_label trimmed 2-160 chars
--
--    Defensive constraints en el DB. 1 billón DOP evita overflow
--    numérico y detecta errores de dedo (exceso de ceros).
--
-- L. 🔑 office_receptions.notes default ''::text
--
--    Default string vacío NOT NULL. CHECK permite hasta 2000 chars.
--    Nunca es NULL — simplifica el manejo en app (sin coalesce). Patrón.
--
-- M. 🔑 reception_items patrón doble policy replicado
--
--    reception_items_clinica_propio (ALL) + reception_items_select,
--    como tariffs, documents, provider_ars_codes, tariff_discrepancies.
--    Patrón consolidado "client limitado + CRUD staff/org".
--
-- N. 🔑 reception_scopes: granularidad fine-grained de permisos
--
--    PK (user_id, center_id). Un usuario puede tener acceso a N centros
--    con `can_book` flag. Patrón ACL granular por recurso. Diferente del
--    patrón RLS basado en función + role (`app.can_orgs(...)`).
--
-- O. 🔑 office_reception_lines sin organization_id directo
--
--    Se obtiene via reception_id → office_receptions.organization_id.
--    Patrón "denormalización opcional": aquí NO se denormaliza. Las
--    policies de office_reception_lines verifican acceso via EXISTS
--    contra office_receptions.
--
--    office_reception_claims también usa EXISTS para no replicar
--    organization_id. Ver sus policies.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 10.3b de #360) — no ejecutable '
    'en limpio todavía. Cierra PR 10.3 (documentos + recepciones) y la '
    'etapa 10 del roadmap. Ver hallazgos B y C sobre FK a auth.users y '
    'generación de folio con TZ dominicana.';
end $$;


-- ============================================================================
-- Secuencia requerida por office_receptions.folio (hallazgo D).
-- ============================================================================
CREATE SEQUENCE IF NOT EXISTS public.office_reception_number
  AS bigint
  START WITH 1
  INCREMENT BY 1
  MINVALUE 1
  NO CYCLE
  CACHE 1;


-- ============================================================================
-- 1. public.receptions — recepción abstracta por cualquier canal
--    Workflow borrador→confirmado→anulado. CHECK period = primer día mes.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.receptions (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id     uuid NOT NULL,
  folio               text,
  received_on         date NOT NULL DEFAULT CURRENT_DATE,
  received_by         uuid DEFAULT auth.uid(),
  delivered_by        text,
  channel             text NOT NULL DEFAULT 'fisico'::text,
  period              date,
  notes               text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  -- cols 11-28 borradas en migraciones previas (hallazgo I)
  provider_id         uuid,
  status              text NOT NULL DEFAULT 'confirmado'::text,
  expected_count      integer,
  received_count      integer,
  received_by_label   text,
  confirmed_at        timestamptz,
  confirmed_by        uuid,
  differences         text,
  created_by          uuid DEFAULT auth.uid(),
  CONSTRAINT receptions_pkey PRIMARY KEY (id),
  CONSTRAINT receptions_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT receptions_organization_id_folio_key UNIQUE (organization_id, folio),
  CONSTRAINT receptions_channel_check CHECK (channel = ANY (ARRAY['fisico'::text, 'whatsapp'::text, 'correo'::text, 'portal'::text])),
  CONSTRAINT receptions_period_check CHECK (period IS NULL OR period = (date_trunc('month'::text, (period)::timestamptz))::date),
  CONSTRAINT receptions_status_chk CHECK (status = ANY (ARRAY['borrador'::text, 'confirmado'::text, 'anulado'::text])),
  CONSTRAINT receptions_confirmed_by_fkey FOREIGN KEY (confirmed_by) REFERENCES public.profiles(id),
  CONSTRAINT receptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT receptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT receptions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT,
  CONSTRAINT receptions_received_by_fkey FOREIGN KEY (received_by) REFERENCES public.profiles(id)
);

CREATE INDEX IF NOT EXISTS idx_receptions_provider_status ON public.receptions (provider_id, status);
CREATE INDEX IF NOT EXISTS receptions_confirmed_by_idx ON public.receptions (confirmed_by);
CREATE INDEX IF NOT EXISTS receptions_created_by_idx ON public.receptions (created_by);
CREATE INDEX IF NOT EXISTS receptions_org_idx ON public.receptions (organization_id, received_on DESC);
CREATE INDEX IF NOT EXISTS receptions_provider_idx ON public.receptions (provider_id);
CREATE INDEX IF NOT EXISTS receptions_received_by_fk_idx ON public.receptions (received_by);

ALTER TABLE public.receptions ENABLE ROW LEVEL SECURITY;

CREATE POLICY receptions_clinica_propio ON public.receptions FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id));
CREATE POLICY receptions_select ON public.receptions FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));


-- ============================================================================
-- 2. public.reception_items — líneas vinculadas a una recepción
--    PK compuesto. Doble policy clinica_propio + CRUD.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reception_items (
  reception_id    uuid NOT NULL,
  service_line_id uuid NOT NULL,
  organization_id uuid NOT NULL,
  received        boolean,
  observation     text,
  CONSTRAINT reception_items_pkey PRIMARY KEY (reception_id, service_line_id),
  CONSTRAINT reception_items_reception_id_fkey FOREIGN KEY (reception_id) REFERENCES public.receptions(id) ON DELETE CASCADE,
  CONSTRAINT reception_items_service_line_id_organization_id_fkey
    FOREIGN KEY (service_line_id, organization_id)
    REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_reception_items_service_line_id_organization_id
  ON public.reception_items (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS reception_items_line_idx ON public.reception_items (service_line_id);
CREATE INDEX IF NOT EXISTS reception_items_org_idx ON public.reception_items (organization_id);

ALTER TABLE public.reception_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY reception_items_clinica_propio ON public.reception_items FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_line_ok(service_line_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_line_ok(service_line_id));
CREATE POLICY reception_items_select ON public.reception_items FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));


-- ============================================================================
-- 3. public.reception_scopes — ACL granular por (user, center)
--    Policy PUBLIC (hallazgo F) con defensa en auth.uid() OR can_orgs.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.reception_scopes (
  user_id         uuid NOT NULL,
  center_id       uuid NOT NULL,
  organization_id uuid NOT NULL,
  can_book        boolean NOT NULL DEFAULT true,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT reception_scopes_pkey PRIMARY KEY (user_id, center_id),
  CONSTRAINT reception_scopes_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT reception_scopes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT reception_scopes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT reception_scopes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_reception_scopes_center_id ON public.reception_scopes (center_id);
CREATE INDEX IF NOT EXISTS idx_reception_scopes_organization_id ON public.reception_scopes (organization_id);

ALTER TABLE public.reception_scopes ENABLE ROW LEVEL SECURITY;

-- Policy PUBLIC (polroles=[0]) con defensa interna.
CREATE POLICY reception_scopes_select ON public.reception_scopes FOR SELECT TO PUBLIC
  USING (
    user_id = (SELECT auth.uid())
    OR organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text]))
  );


-- ============================================================================
-- 4. public.office_receptions — ROF (recepción física en oficina)
--    folio auto ROF-YYYY-NNNNNN con TZ America/Santo_Domingo (hallazgo C).
--    FK a auth.users directo (hallazgo B).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_receptions (
  id                 uuid NOT NULL,
  organization_id    uuid NOT NULL,
  provider_id        uuid,
  folio              text NOT NULL DEFAULT (
    'ROF-'::text
    || to_char((now() AT TIME ZONE 'America/Santo_Domingo'::text), 'YYYY'::text)
    || '-'::text
    || lpad((nextval('public.office_reception_number'::regclass))::text, 6, '0'::text)
  ),
  received_on        date NOT NULL,
  service_period     date,
  delivered_by       text NOT NULL,
  received_by_label  text NOT NULL,
  notes              text NOT NULL DEFAULT ''::text,
  status             text NOT NULL DEFAULT 'recibida'::text,
  cancelled_reason   text,
  created_by         uuid NOT NULL,
  created_at         timestamptz NOT NULL DEFAULT now(),
  request_hash       text NOT NULL,
  CONSTRAINT office_receptions_pkey PRIMARY KEY (id),
  CONSTRAINT office_receptions_folio_key UNIQUE (folio),
  CONSTRAINT office_receptions_delivered_by_check CHECK (length(TRIM(BOTH FROM delivered_by)) >= 1 AND length(TRIM(BOTH FROM delivered_by)) <= 160),
  CONSTRAINT office_receptions_notes_check CHECK (length(notes) <= 2000),
  CONSTRAINT office_receptions_received_by_label_check CHECK (length(TRIM(BOTH FROM received_by_label)) >= 1 AND length(TRIM(BOTH FROM received_by_label)) <= 160),
  CONSTRAINT office_receptions_status_check CHECK (status = ANY (ARRAY['recibida'::text, 'anulada'::text])),
  CONSTRAINT office_receptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id),
  CONSTRAINT office_receptions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id),
  CONSTRAINT office_receptions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id)
);

CREATE INDEX IF NOT EXISTS office_receptions_creator ON public.office_receptions (created_by);
CREATE INDEX IF NOT EXISTS office_receptions_org_date ON public.office_receptions (organization_id, received_on DESC, id);
CREATE INDEX IF NOT EXISTS office_receptions_provider ON public.office_receptions (provider_id);

ALTER TABLE public.office_receptions ENABLE ROW LEVEL SECURITY;

-- Policy PUBLIC (polroles=[0]) con defensa interna + segunda policy authenticated.
CREATE POLICY office_receptions_clinica_propio ON public.office_receptions FOR ALL TO PUBLIC
  USING (
    ((SELECT app.i_am_limited_client()) IS NOT TRUE)
    OR (app.client_provider_ok(provider_id) AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id)))
  )
  WITH CHECK (
    ((SELECT app.i_am_limited_client()) IS NOT TRUE)
    OR (app.client_provider_ok(provider_id) AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id)))
  );
CREATE POLICY office_receptions_read ON public.office_receptions FOR SELECT TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text, 'assistant'::text, 'auditor'::text, 'client'::text]));


-- ============================================================================
-- 5. public.office_reception_lines — líneas declaradas de una ROF
--    Sin organization_id directo (se obtiene via reception_id, hallazgo O).
--    Límites realistas (hallazgo K).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_reception_lines (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  reception_id    uuid NOT NULL,
  ars_id          uuid NOT NULL,
  service_label   text NOT NULL,
  declared_count  integer NOT NULL,
  declared_amount numeric(14,2) NOT NULL,
  CONSTRAINT office_reception_lines_pkey PRIMARY KEY (id),
  CONSTRAINT office_reception_lines_declared_amount_check CHECK (declared_amount >= (0)::numeric AND declared_amount < ('1000000000000'::bigint)::numeric),
  CONSTRAINT office_reception_lines_declared_count_check CHECK (declared_count >= 1 AND declared_count <= 100000),
  CONSTRAINT office_reception_lines_service_label_check CHECK (length(TRIM(BOTH FROM service_label)) >= 2 AND length(TRIM(BOTH FROM service_label)) <= 160),
  CONSTRAINT office_reception_lines_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT office_reception_lines_reception_id_fkey FOREIGN KEY (reception_id) REFERENCES public.office_receptions(id)
);

CREATE INDEX IF NOT EXISTS office_reception_lines_ars ON public.office_reception_lines (ars_id);
CREATE INDEX IF NOT EXISTS office_reception_lines_header ON public.office_reception_lines (reception_id);

ALTER TABLE public.office_reception_lines ENABLE ROW LEVEL SECURITY;

CREATE POLICY office_reception_lines_read ON public.office_reception_lines FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.office_receptions r WHERE r.id = office_reception_lines.reception_id));


-- ============================================================================
-- 6. public.office_reception_claims — vínculo service_line ↔ reception_line
--    PK = service_line_id (unicidad por hijo, hallazgo J).
--    FK a auth.users directo (hallazgo B).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.office_reception_claims (
  service_line_id    uuid NOT NULL,
  reception_line_id  uuid NOT NULL,
  linked_by          uuid NOT NULL,
  linked_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT office_reception_claims_pkey PRIMARY KEY (service_line_id),
  CONSTRAINT office_reception_claims_linked_by_fkey FOREIGN KEY (linked_by) REFERENCES auth.users(id),
  CONSTRAINT office_reception_claims_reception_line_id_fkey FOREIGN KEY (reception_line_id) REFERENCES public.office_reception_lines(id),
  CONSTRAINT office_reception_claims_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id)
);

CREATE INDEX IF NOT EXISTS office_reception_claims_actor ON public.office_reception_claims (linked_by);
CREATE INDEX IF NOT EXISTS office_reception_claims_item ON public.office_reception_claims (reception_line_id);

ALTER TABLE public.office_reception_claims ENABLE ROW LEVEL SECURITY;

CREATE POLICY office_reception_claims_read ON public.office_reception_claims FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.office_reception_lines l WHERE l.id = office_reception_claims.reception_line_id));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.3b DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 100 objetos versionados
-- (93 anteriores + 6 tablas + 1 secuencia de este PR).
--
-- ¡Hito! 100 objetos del CORE versionados tras este merge. PR 10.3 completo.
-- Toda la etapa 10 (referenciales + prestadores/tarifas + documentos +
-- recepciones) queda versionada.
--
-- FKs hacia tablas aún no versionadas (lista consolidada para Pfinal):
--   clinic_departments, specialties, service_types, sofa_services.
--
-- Policies PUBLIC acumuladas a remediar en Pfinal (5):
--   PR 10.2b: provider_blocks_select, provider_schedules_select
--   PR 10.2c: tariff_import_log_clinica_propio
--   PR 10.3b: reception_scopes_select, office_receptions_clinica_propio
--
-- Siguiente: PR 11 — guards de trigger app.guard_* (~25 funciones).
