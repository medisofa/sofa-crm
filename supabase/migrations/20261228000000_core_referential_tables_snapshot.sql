-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 5 tablas ya están aplicadas allí; este
--                   archivo las versiona por primera vez. Comparte el guard de
--                   aborto con los snapshots previos del CORE + clínico + QA +
--                   bootstrap. Parte de ETAPA 02 (#360), PR 10.1 — referenciales.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.1 DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261228000000_core_referential_tables_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.1 — referenciales)
--
-- QUÉ ES ESTO
-- -----------
-- 5 tablas referenciales (catálogos maestros compartidos entre todos los
-- operators y clients) que son FK targets de tablas del CORE ya versionado:
--
--   1. public.claim_statuses       (5 cols, 4 policies)   ← PR #358 FK
--   2. public.claim_locations      (4 cols, 4 policies)   ← PR #358 FK
--   3. public.submission_statuses  (6 cols, 4 policies)   ← PR #358 FK
--   4. public.ars                  (18 cols, 6 checks,
--                                   1 FK, 4 policies)     ← PR #362/#358 FK
--   5. public.ars_plans            (10 cols, 2 FKs,
--                                   1 check, 4 policies)  ← PR #362/#358 FK
--
-- Total: 43 columnas, 3 FKs, 7 CHECK, 7 indexes, 20 policies.
--
-- Con este merge, las FKs de PRs #358 y #362 que apuntan a estas tablas
-- quedan resueltas:
--
--   service_lines → claim_statuses, claim_locations (#358)
--   submissions   → submission_statuses, ars        (#358)
--   patients      → ars, ars_plans                   (#362)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔑 PATRÓN RLS CONSISTENTE para catálogos maestros
--
--    Las 5 tablas tienen el mismo molde de 4 policies:
--
--      SELECT: app.is_active_user()                        (todo staff activo)
--      INSERT: app.is_staff(ARRAY['super_admin', 'admin'])
--      UPDATE: app.is_staff(ARRAY['super_admin', 'admin'])
--      DELETE: app.is_staff(ARRAY['super_admin', 'admin'])
--
--    Semántica: "catálogo global que todo staff activo consulta pero solo
--    super_admin/admin modifica". NO hay filtro por organization: son
--    maestros compartidos. Replicable para futuros catálogos.
--
-- B. 🔑 claim_statuses.stage + is_financial
--
--    Clasifica los estatus en un workflow (stage) y marca cuáles tienen
--    impacto financiero (is_financial). Permite calcular métricas de
--    cartera sin hardcodear códigos de estatus.
--
-- C. 🔑 submission_statuses tiene 3 flags semánticos
--
--      is_pre_submission  — estados antes de radicar (ej: borrador)
--      is_terminal        — estados finales (ej: pagada, cancelada)
--      is_derived         — estados derivados por workflows (no manuales)
--
--    Sirven para que lógica de negocio pregunte "¿este estatus permite X?"
--    sin acoplarse al código específico del estatus.
--
-- D. 🔴 ars tiene campos OPERATIVOS, no solo de catálogo
--
--    18 columnas: código (regex a-z0-9_), nombre, régimen default, canal
--    de radicación, phone, whatsapp, contact_email, portal_url (HTTPS-only),
--    kind (ars/arl), flags (is_active, uses_society_tariff, requires_simon),
--    notas de sociedad, audit (updated_at, updated_by).
--
--    Los campos de contacto (phone/whatsapp/email/portal) son datos de
--    operación diaria que staff necesita leer. El patrón "catálogo global
--    + policy simple" sigue aplicando porque toda la operación lee la
--    misma fila — no hay multitenancy aquí.
--
-- E. 🔑 CHECK ars_portal_url_https_only
--
--      CHECK (portal_url IS NULL OR portal_url ~ '^https://[^[:space:]]+$')
--
--    Fuerza URLs con HTTPS (bloquea http://). Patrón de seguridad a
--    replicar en otros catálogos con URLs.
--
-- F. 🔑 ars.kind — discriminador ARS/ARL
--
--      CHECK (kind IN ('ars', 'arl'))
--
--    ARL = Aseguradora de Riesgos Laborales (régimen laboral), distinta
--    de las ARS tradicionales. Misma tabla, kind discrimina.
--
-- G. 🔑 ars_plans.regime — enum textual de regímenes de salud RD
--
--    CHECK regime IN ('Contributivo', 'Subsidiado', 'Pensionados',
--                      'Plan voluntario', 'Riesgos laborales',
--                      'Internacional', 'Complementario')
--
--    Son los regímenes del sistema dominicano de salud (SDSS). Documentar
--    cambios aquí requiere sincronizar con la normativa.
--
-- H. 🔑 ars_plans.ars_id → ars ON DELETE CASCADE
--
--    Si se borra una ARS, se borran sus planes. Consistente con la
--    semántica: un plan no existe sin su ARS padre.
--
-- I. 🔑 UNIQUE (ars_id, name) en ars_plans
--
--    Dos ARS pueden tener un plan con el mismo nombre (ej: "Básico") sin
--    colisionar. La unicidad es por combinación.
--
-- J. 🔑 ars.code regex = '^[a-z0-9_]+$'
--
--    Códigos normalizados: minúsculas, dígitos, guión bajo. Usable como
--    identificador en URLs/APIs sin encoding.
--
-- K. ⚠ Las 5 tablas NO tienen datos seed en este snapshot
--
--    Un entorno nuevo tras el merge tendrá las 5 tablas vacías. Las FKs
--    de service_lines, submissions y patients requieren filas en ellas:
--
--      - service_lines.claim_status  → claim_statuses(code)
--      - service_lines.location_code → claim_locations(code)
--      - submissions.status          → submission_statuses(code)
--      - submissions.ars_id          → ars(id)
--      - patients.ars_id             → ars(id) ON DELETE SET NULL
--      - patients.plan_id            → ars_plans(id) ON DELETE SET NULL
--
--    Sin seeds, la app no puede crear service_lines ni submissions en un
--    db reset limpio. Las FKs ON DELETE SET NULL de patients las hacen
--    más permisivas, pero las estrictas bloquean.
--
--    Alineado con hallazgo A de PR 9 (#364): el seed completo del repo
--    (operator + roles + claim_statuses + claim_locations + submission_
--    statuses + ars/plans de catálogo nacional) debe resolverse en Pfinal
--    de ETAPA 02 o como PR aparte antes de poder validar db reset.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 10.1 de #360) — no ejecutable '
    'en limpio todavía. Además requiere seeds de los 5 catálogos (hallazgo '
    'K) para que las FKs de service_lines/submissions/patients funcionen.';
end $$;


-- ============================================================================
-- 1. public.claim_statuses — catálogo de estatus de reclamaciones
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_statuses (
  code         text NOT NULL,
  name         text NOT NULL,
  stage        text NOT NULL,
  sort_order   smallint NOT NULL,
  is_financial boolean NOT NULL DEFAULT false,
  CONSTRAINT claim_statuses_pkey PRIMARY KEY (code)
);

ALTER TABLE public.claim_statuses ENABLE ROW LEVEL SECURITY;

CREATE POLICY claim_statuses_select ON public.claim_statuses FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY claim_statuses_insert ON public.claim_statuses FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_statuses_update ON public.claim_statuses FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_statuses_delete ON public.claim_statuses FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 2. public.claim_locations — catálogo de ubicaciones donde se presta servicio
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.claim_locations (
  code       text NOT NULL,
  name       text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 0,
  is_active  boolean NOT NULL DEFAULT true,
  CONSTRAINT claim_locations_pkey PRIMARY KEY (code)
);

ALTER TABLE public.claim_locations ENABLE ROW LEVEL SECURITY;

CREATE POLICY claim_locations_select ON public.claim_locations FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY claim_locations_insert ON public.claim_locations FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_locations_update ON public.claim_locations FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY claim_locations_delete ON public.claim_locations FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 3. public.submission_statuses — catálogo de estatus de radicación
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.submission_statuses (
  code              text NOT NULL,
  name              text NOT NULL,
  sort_order        smallint NOT NULL,
  is_pre_submission boolean NOT NULL DEFAULT false,
  is_terminal       boolean NOT NULL DEFAULT false,
  is_derived        boolean NOT NULL DEFAULT false,
  CONSTRAINT submission_statuses_pkey PRIMARY KEY (code)
);

ALTER TABLE public.submission_statuses ENABLE ROW LEVEL SECURITY;

CREATE POLICY submission_statuses_select ON public.submission_statuses FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY submission_statuses_insert ON public.submission_statuses FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY submission_statuses_update ON public.submission_statuses FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY submission_statuses_delete ON public.submission_statuses FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 4. public.ars — Aseguradoras de Riesgos (ARS + ARL)
--    18 cols, 6 checks, 1 FK, 4 policies
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  code                 text NOT NULL,
  name                 text NOT NULL,
  regime_default       text,
  submission_channel   text,
  notes                text,
  is_active            boolean NOT NULL DEFAULT true,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz,
  updated_by           uuid,
  kind                 text NOT NULL DEFAULT 'ars'::text,
  portal_url           text,
  uses_society_tariff  boolean NOT NULL DEFAULT false,
  society_tariff_notes text,
  phone                text,
  whatsapp             text,
  contact_email        text,
  requires_simon       boolean NOT NULL DEFAULT false,
  CONSTRAINT ars_pkey PRIMARY KEY (id),
  CONSTRAINT ars_code_key UNIQUE (code),
  CONSTRAINT ars_name_key UNIQUE (name),
  CONSTRAINT ars_code_check CHECK (code ~ '^[a-z0-9_]+$'::text),
  CONSTRAINT ars_contact_email_check CHECK ((contact_email IS NULL) OR (contact_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text)),
  CONSTRAINT ars_kind_ck CHECK (kind = ANY (ARRAY['ars'::text, 'arl'::text])),
  CONSTRAINT ars_phone_check CHECK ((phone IS NULL) OR (length(btrim(phone)) <= 40)),
  CONSTRAINT ars_portal_url_https_only CHECK ((portal_url IS NULL) OR (portal_url ~ '^https://[^[:space:]]+$'::text)),
  CONSTRAINT ars_whatsapp_check CHECK ((whatsapp IS NULL) OR (length(btrim(whatsapp)) <= 40)),
  CONSTRAINT ars_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

ALTER TABLE public.ars ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_select ON public.ars FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY ars_insert ON public.ars FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_update ON public.ars FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_delete ON public.ars FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 5. public.ars_plans — planes por ARS
--    Regímenes del sistema dominicano de salud (SDSS)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ars_plans (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id     uuid NOT NULL,
  name       text NOT NULL,
  regime     text,
  is_active  boolean NOT NULL DEFAULT true,
  notes      text,
  sort_order integer NOT NULL DEFAULT 100,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz,
  updated_by uuid,
  CONSTRAINT ars_plans_pkey PRIMARY KEY (id),
  CONSTRAINT ars_plans_ars_id_name_key UNIQUE (ars_id, name),
  CONSTRAINT ars_plans_regime_check CHECK (regime = ANY (ARRAY[
    'Contributivo'::text, 'Subsidiado'::text, 'Pensionados'::text,
    'Plan voluntario'::text, 'Riesgos laborales'::text,
    'Internacional'::text, 'Complementario'::text])),
  CONSTRAINT ars_plans_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT ars_plans_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

ALTER TABLE public.ars_plans ENABLE ROW LEVEL SECURITY;

CREATE POLICY ars_plans_select ON public.ars_plans FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY ars_plans_insert ON public.ars_plans FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_plans_update ON public.ars_plans FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY ars_plans_delete ON public.ars_plans FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.1 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 71 objetos del CORE + clínico + QA
-- plumbing + bootstrap + referenciales versionados (66 anteriores + 5 de
-- este PR).
--
-- Con este merge quedan resueltas las FKs de #358 y #362 a las 5 tablas
-- referenciales. Las FKs restantes NO versionadas:
--
--   service_lines → procedures, tariffs, health_centers, patients (patients ✓)
--   submissions   → providers, receptions, documents
--   patients      → (ars ✓, ars_plans ✓ con este PR)
--
-- Siguiente en #360: PR 10.2 — prestadores + centros + procedimientos +
-- tarifas (providers, health_centers, procedures, tariffs).
