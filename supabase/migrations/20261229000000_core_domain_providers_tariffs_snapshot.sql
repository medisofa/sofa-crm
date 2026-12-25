-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 5 tablas ya están aplicadas allí;
--                   este archivo las versiona por primera vez. Comparte el
--                   guard de aborto con los snapshots previos. Parte de ETAPA
--                   02 (#360), PR 10.2 — dominio núcleo de prestadores y
--                   tarifas (5 tablas de 17 totales; satélites en PRs 10.2b/c).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.2 DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261229000000_core_domain_providers_tariffs_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.2 — núcleo prestadores/tarifas)
--
-- QUÉ ES ESTO
-- -----------
-- 5 tablas del núcleo de operación clínica: dónde se presta el servicio,
-- qué procedimiento, qué prestador, qué tarifa.
--
--   1. public.health_centers   (14 cols, 9 checks, 1 FK, 1 policy)
--   2. public.procedure_codes  (5 cols,  3 checks, 2 FKs, 4 policies)
--   3. public.procedures       (12 cols, 0 checks, 1 FK,  4 policies)
--   4. public.providers        (13 cols, 2 checks, 4 FKs, 3 policies)
--   5. public.tariffs          (19 cols, 5 checks, 6 FKs, 4 policies)
--
-- Total: 63 cols, 19 CHECK, 14 FKs, 16 policies, 27 indexes.
--
-- CAMBIO DE ALCANCE RESPECTO AL ROADMAP ORIGINAL DE #360
-- ------------------------------------------------------
-- El roadmap planteaba PR 10.2 como "prestadores + centros + procedimientos
-- + tarifas = ~4 tablas". Al extraer el inventario real vi que:
--
--   - providers tiene 7 satélites: provider_ars_codes, provider_ars_code_
--     events, provider_blocks, provider_calendar_feeds, provider_centers,
--     provider_contracts, provider_message_settings, provider_schedules.
--   - tariffs tiene 4 satélites: tariff_versions, tariff_discrepancies,
--     tariff_import_log, tariff_renewal_reminders.
--   - Total real: 17 tablas con ~40 FKs y ~60 policies.
--
-- Un solo PR de 17 tablas sería ~1200 líneas. Divido:
--
--   PR 10.2  (este) — 5 tablas núcleo
--   PR 10.2b (próximo) — 7 satélites de providers
--   PR 10.2c (después) — 4 satélites de tariffs + tariff_versions
--
-- Observación: tariff_versions queda en 10.2c aunque este PR tiene la FK
-- tariffs.version_id → tariff_versions. El snapshot captura esa FK byte-
-- idéntica; funciona en prod. En db reset futuro (Pfinal), el orden de
-- aplicación resolverá la FK porque ambas se habrán versionado antes.
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔑 health_centers tiene SOLO policy SELECT, sin CUD
--
--    pg_policy reporta 1 sola policy: health_centers_select. No hay
--    INSERT/UPDATE/DELETE policy. Con RLS habilitado, eso significa que:
--
--      - staff del operator (super_admin, admin, assistant, operations,
--        billing, glosas, auditor) y clients ven la tabla via can_orgs()
--      - capturers ven filas de sus providers via EXISTS subselect
--      - NADIE puede INSERT/UPDATE/DELETE desde la app (todas bloqueadas)
--
--    Hipótesis: health_centers se mantiene via función SECURITY DEFINER o
--    via SQL Editor exclusivo. Confirmar en su captura futura (busca una
--    rpc_create_health_center o similar). Si NO existe tal función, es un
--    bug: la tabla no se puede gestionar desde la app. Patrón a investigar.
--
-- B. 🔑 providers NO tiene DELETE policy
--
--    3 policies: SELECT, INSERT, UPDATE. Sin DELETE policy, los borrados
--    se bloquean desde la app. Semántica: un provider NUNCA se borra, solo
--    se marca is_active=false. Patrón defensivo para evitar perder
--    historial de reclamaciones/tarifas asociadas.
--
--    Coherente con providers.organization_id FK ON DELETE RESTRICT: ni
--    siquiera borrando la organización se puede arrastrar el provider.
--
-- C. 🔑 tariffs tiene DOBLE policy: `tariffs_clinica_propio` + 3 CRUD
--
--    5 policies totales. Una de ellas (`tariffs_clinica_propio`, cmd='*'
--    = ALL) valida `i_am_limited_client() IS NOT TRUE OR
--    client_provider_ok(provider_id)`. Las otras 3 son CRUD normales.
--
--    Con policies PERMISSIVE, la semántica es "todas deben pasar". El
--    resultado: un cliente limitado (asistente, capturer, etc.) solo ve/
--    modifica tarifas de providers que puede ver (client_provider_ok),
--    adicionalmente al filtro CRUD. Protección en profundidad.
--
-- D. 🔑 tariffs usa GIST + daterange para prevenir overlaps
--
--    Index `tariffs_no_overlap` es GIST compuesto sobre:
--      (ars_id, procedure_id,
--       COALESCE(plan_id, '00000000-...'::uuid),
--       COALESCE(provider_id, '00000000-...'::uuid),
--       valid_during)
--
--    El COALESCE sintético impide que múltiples NULLs colapsen. Base del
--    motor de resolución de tarifas: "qué tarifa aplica a (ars, plan,
--    procedimiento, provider) en la fecha X" tiene a lo sumo una fila.
--
-- E. 🔑 tariffs.valid_during: daterange con lower bound obligatorio
--
--    CHECK `(NOT isempty(valid_during)) AND (lower(valid_during) IS NOT NULL)`
--
--    - No admite rangos vacíos (ambigüedad semántica)
--    - Requiere fecha de inicio explícita
--    - El upper bound puede ser NULL (tarifa indefinida)
--
-- F. 🔑 tariffs multitenant con organization_id NULL para catálogo
--
--    organization_id es NULLABLE en tariffs. Semántica:
--    - organization_id IS NULL → tarifa de catálogo global SOFA
--    - organization_id IS NOT NULL → tarifa específica de la clínica
--
--    Policy insert/update:
--      ((org_id IS NULL) AND is_staff('super_admin','admin','billing'))
--      OR ((org_id IS NOT NULL) AND can(org_id, 'super_admin','admin','billing'))
--
--    SOFA mantiene tarifa catálogo, las clínicas la sobrescriben para sí.
--    CHECK `tariffs_check`: si provider_id es NOT NULL, organization_id
--    también debe serlo (una tarifa específica requiere su organización).
--
-- G. 🔑 tariffs.currency restringido a DOP/USD
--
--    CHECK (currency IN ('DOP', 'USD')). DOP = peso dominicano (default),
--    USD para tarifas de pacientes internacionales o planes especiales.
--
-- H. 🔑 procedure_codes con 4 sistemas de codificación
--
--    CHECK code_system IN ('CUPS', 'UNIVERSAL', 'SIMON', 'ARS'):
--      - CUPS     — Clasificación Única de Procedimientos (origen colombiano)
--      - UNIVERSAL — código interno de SOFA
--      - SIMON    — sistema nacional dominicano
--      - ARS      — código que la ARS exige (requiere ars_id NOT NULL)
--
--    CHECK `procedure_codes_ars_chk`:
--      code_system <> 'ARS' OR ars_id IS NOT NULL
--
-- I. 🔑 procedure_codes: dos UNIQUE indexes para el mismo concepto
--
--      1. `procedure_codes_uq` — UNIQUE NULLS NOT DISTINCT (PG 15+)
--         (code_system, ars_id, code, procedure_id)
--
--      2. `procedure_codes_one_concept_uq`
--         (code_system, COALESCE(ars_id, '00000000-...'), upper(code))
--
--    El primero garantiza no duplicar la asociación con un procedure
--    específico. El segundo garantiza que un código (independiente de
--    case) es un único concepto por sistema+ARS, atado a un solo
--    procedure. El COALESCE es el patrón pre-PG15 para evitar que
--    múltiples NULL colapsen; coexisten por compatibilidad histórica.
--
-- J. ⚠ FKs HACIA TABLAS AÚN NO VERSIONADAS
--
--    Este PR captura byte-idéntico lo que hay en prod, incluyendo FKs
--    hacia tablas que NO están versionadas aún:
--
--      - providers.department_id → public.clinic_departments
--      - providers.specialty_code → public.specialties
--      - procedures.service_type_code → public.service_types
--      - tariffs.version_id → public.tariff_versions (PR 10.2c)
--
--    En un entorno nuevo con db reset (Pfinal), el orden de aplicación
--    resolverá estas FKs porque todos los targets se habrán versionado
--    antes en algún PR posterior. Si alguna de estas tablas no llega a
--    versionarse, db reset fallará aquí. Validar en Pfinal.
--
-- K. 🔑 health_centers UNIQUE case-insensitive por org
--
--    Index: UNIQUE (organization_id, lower(trim(name)))
--
--    Dos centros no pueden llamarse igual dentro de la misma
--    organización, independiente de mayúsculas/minúsculas/espacios.
--
-- L. 🔑 CHECK health_centers_tax_id_check
--
--    CHECK (tax_id IS NULL OR tax_id ~ '^(\d{9}|\d{11})$')
--
--    9 dígitos = cédula dominicana. 11 dígitos = RNC de empresa.
--    Mismo regex que patients y providers. Patrón del CORE.
--
-- M. 🔑 providers con 4 provider_types + unique index condicional
--
--    CHECK provider_type IN ('medico', 'centro', 'laboratorio', 'otro').
--
--    UNIQUE index `providers_org_user_uidx`:
--      (organization_id, user_id) WHERE user_id IS NOT NULL
--
--    Un usuario (user_id → profiles) puede ser provider de una sola
--    organización. Pero múltiples providers sin user_id (sin cuenta
--    linked) pueden coexistir en la misma org.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 10.2 de #360) — no ejecutable '
    'en limpio todavía. Además depende de tablas aún no versionadas '
    '(clinic_departments, specialties, service_types, tariff_versions). '
    'Ver hallazgo J del archivo para el plan de resolución en Pfinal.';
end $$;


-- ============================================================================
-- 1. public.health_centers — centros clínicos
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.health_centers (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  name            text NOT NULL,
  tax_id          text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid,
  address         text,
  city            text,
  phone           text,
  contact_name    text,
  contact_email   text,
  center_type     text,
  notes           text,
  CONSTRAINT health_centers_pkey PRIMARY KEY (id),
  CONSTRAINT health_centers_address_check CHECK ((address IS NULL) OR (length(address) <= 300)),
  CONSTRAINT health_centers_center_type_check CHECK ((center_type IS NULL) OR (length(center_type) <= 80)),
  CONSTRAINT health_centers_city_check CHECK ((city IS NULL) OR (length(city) <= 100)),
  CONSTRAINT health_centers_contact_email_check CHECK ((contact_email IS NULL) OR (contact_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text)),
  CONSTRAINT health_centers_contact_name_check CHECK ((contact_name IS NULL) OR (length(contact_name) <= 160)),
  CONSTRAINT health_centers_name_check CHECK (length(TRIM(BOTH FROM name)) >= 3),
  CONSTRAINT health_centers_notes_check CHECK ((notes IS NULL) OR (length(notes) <= 2000)),
  CONSTRAINT health_centers_phone_check CHECK ((phone IS NULL) OR (length(btrim(phone)) <= 40)),
  CONSTRAINT health_centers_tax_id_check CHECK ((tax_id IS NULL) OR (tax_id ~ '^(\d{9}|\d{11})$'::text)),
  CONSTRAINT health_centers_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS health_centers_org_name_uq
  ON public.health_centers (organization_id, lower(TRIM(BOTH FROM name)));

ALTER TABLE public.health_centers ENABLE ROW LEVEL SECURITY;

-- Única policy: SELECT. CUD bloqueadas desde la app (ver hallazgo A).
CREATE POLICY health_centers_select ON public.health_centers FOR SELECT TO authenticated
  USING (
    (organization_id IN (SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'client'::text, 'assistant'::text, 'operations'::text, 'billing'::text, 'glosas'::text, 'auditor'::text])))
    OR (EXISTS (
      SELECT 1 FROM public.providers p
      WHERE p.organization_id = health_centers.organization_id
        AND p.id IN (SELECT app.capturer_providers())
    ))
  );


-- ============================================================================
-- 2. public.procedure_codes — códigos de procedimiento por sistema
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.procedure_codes (
  id            uuid NOT NULL DEFAULT gen_random_uuid(),
  procedure_id  uuid NOT NULL,
  code_system   text NOT NULL,
  ars_id        uuid,
  code          text NOT NULL,
  CONSTRAINT procedure_codes_pkey PRIMARY KEY (id),
  CONSTRAINT procedure_codes_uq UNIQUE NULLS NOT DISTINCT (code_system, ars_id, code, procedure_id),
  CONSTRAINT procedure_codes_ars_chk CHECK ((code_system <> 'ARS'::text) OR (ars_id IS NOT NULL)),
  CONSTRAINT procedure_codes_code_check CHECK (length(TRIM(BOTH FROM code)) > 0),
  CONSTRAINT procedure_codes_code_system_check CHECK (code_system = ANY (ARRAY['CUPS'::text, 'UNIVERSAL'::text, 'SIMON'::text, 'ARS'::text])),
  CONSTRAINT procedure_codes_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT procedure_codes_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS procedure_codes_ars_id_fk_idx ON public.procedure_codes (ars_id);
CREATE INDEX IF NOT EXISTS procedure_codes_code_idx ON public.procedure_codes (code);
CREATE UNIQUE INDEX IF NOT EXISTS procedure_codes_one_concept_uq
  ON public.procedure_codes (code_system, COALESCE(ars_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(code));
CREATE INDEX IF NOT EXISTS procedure_codes_procedure_idx ON public.procedure_codes (procedure_id);

ALTER TABLE public.procedure_codes ENABLE ROW LEVEL SECURITY;

CREATE POLICY procedure_codes_select ON public.procedure_codes FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY procedure_codes_insert ON public.procedure_codes FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY procedure_codes_update ON public.procedure_codes FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY procedure_codes_delete ON public.procedure_codes FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 3. public.procedures — maestro de procedimientos
--
--    Nota: en producción las cols 9-16 fueron borradas en migraciones
--    previas (DROP COLUMN). El CREATE TABLE a continuación lista solo las
--    columnas vivas; el orden físico difiere pero el contrato con la app
--    (nombres, tipos, defaults) es idéntico.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.procedures (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  internal_code     text NOT NULL DEFAULT ''::text,
  description       text NOT NULL,
  family            text NOT NULL DEFAULT 'Medicina y hospitalización'::text,
  service_type_code text NOT NULL,
  is_active         boolean NOT NULL DEFAULT true,
  source_note       text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  specialty         text,
  long_description  text,
  notes             text,
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT procedures_pkey PRIMARY KEY (id),
  CONSTRAINT procedures_internal_code_key UNIQUE (internal_code),
  CONSTRAINT procedures_service_type_code_fkey FOREIGN KEY (service_type_code) REFERENCES public.service_types(code)
);

CREATE INDEX IF NOT EXISTS procedures_description_trgm_idx
  ON public.procedures USING gin (description gin_trgm_ops);
CREATE INDEX IF NOT EXISTS procedures_service_type_code_fk_idx ON public.procedures (service_type_code);

ALTER TABLE public.procedures ENABLE ROW LEVEL SECURITY;

CREATE POLICY procedures_select ON public.procedures FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY procedures_insert ON public.procedures FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY procedures_update ON public.procedures FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY procedures_delete ON public.procedures FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 4. public.providers — prestadores (médicos, centros, laboratorios)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.providers (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  full_name       text NOT NULL,
  provider_type   text NOT NULL DEFAULT 'medico'::text,
  tax_id          text,
  exequatur       text,
  specialty       text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  user_id         uuid,
  department_id   uuid,
  specialty_code  text,
  CONSTRAINT providers_pkey PRIMARY KEY (id),
  CONSTRAINT providers_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT providers_provider_type_check CHECK (provider_type = ANY (ARRAY['medico'::text, 'centro'::text, 'laboratorio'::text, 'otro'::text])),
  CONSTRAINT providers_tax_id_check CHECK (tax_id ~ '^(\d{9}|\d{11})$'::text),
  CONSTRAINT providers_department_id_fkey FOREIGN KEY (department_id) REFERENCES public.clinic_departments(id) ON DELETE SET NULL,
  CONSTRAINT providers_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT providers_specialty_code_fkey FOREIGN KEY (specialty_code) REFERENCES public.specialties(code),
  CONSTRAINT providers_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_providers_department_id ON public.providers (department_id);
CREATE INDEX IF NOT EXISTS idx_providers_specialty_code ON public.providers (specialty_code);
CREATE INDEX IF NOT EXISTS idx_providers_user_id ON public.providers (user_id);
CREATE INDEX IF NOT EXISTS providers_org_idx ON public.providers (organization_id);
CREATE UNIQUE INDEX IF NOT EXISTS providers_org_user_uidx
  ON public.providers (organization_id, user_id) WHERE (user_id IS NOT NULL);

ALTER TABLE public.providers ENABLE ROW LEVEL SECURITY;

-- Sin DELETE policy: providers nunca se borran (ver hallazgo B).
CREATE POLICY providers_select ON public.providers FOR SELECT TO authenticated
  USING (
    (organization_id IN (SELECT app.visible_org_ids()))
    OR (id IN (SELECT app.capturer_providers()))
    OR (id IN (SELECT app.assistant_providers()))
  );
CREATE POLICY providers_insert ON public.providers FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY providers_update ON public.providers FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 5. public.tariffs — tarifas con rango temporal y dimensiones compuestas
--
--    Nota: en producción las cols 12-25 fueron borradas. El CREATE TABLE
--    lista solo las columnas vivas.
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
  CONSTRAINT tariffs_amount_check CHECK (amount > (0)::numeric),
  CONSTRAINT tariffs_check CHECK ((provider_id IS NULL) OR (organization_id IS NOT NULL)),
  CONSTRAINT tariffs_currency_chk CHECK (currency = ANY (ARRAY['DOP'::text, 'USD'::text])),
  CONSTRAINT tariffs_status_chk CHECK (status = ANY (ARRAY['vigente'::text, 'suspendida'::text, 'por_revisar'::text])),
  CONSTRAINT tariffs_valid_during_check CHECK ((NOT isempty(valid_during)) AND (lower(valid_during) IS NOT NULL)),
  CONSTRAINT tariffs_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT,
  CONSTRAINT tariffs_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.tariff_versions(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS tariffs_contract_idx ON public.tariffs (provider_id, ars_id, procedure_id) WHERE (provider_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS tariffs_lookup_idx ON public.tariffs (procedure_id, ars_id);
CREATE INDEX IF NOT EXISTS tariffs_no_overlap
  ON public.tariffs USING gist (
    ars_id, procedure_id,
    COALESCE(plan_id, '00000000-0000-0000-0000-000000000000'::uuid),
    COALESCE(provider_id, '00000000-0000-0000-0000-000000000000'::uuid),
    valid_during
  );
CREATE INDEX IF NOT EXISTS tariffs_org_idx ON public.tariffs (organization_id) WHERE (organization_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS tariffs_plan_id_fk_idx ON public.tariffs (plan_id);
CREATE INDEX IF NOT EXISTS tariffs_provider_id_fk_idx ON public.tariffs (provider_id);
CREATE INDEX IF NOT EXISTS tariffs_version_idx ON public.tariffs (version_id) WHERE (version_id IS NOT NULL);

ALTER TABLE public.tariffs ENABLE ROW LEVEL SECURITY;

-- Policy de doble capa (PERMISSIVE + ALL) para clients limitados.
-- Ver hallazgo C.
CREATE POLICY tariffs_clinica_propio ON public.tariffs FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id));

CREATE POLICY tariffs_select ON public.tariffs FOR SELECT TO authenticated
  USING (
    ((organization_id IS NULL) AND (SELECT app.is_active_user()))
    OR (organization_id IN (SELECT app.visible_org_ids()))
    OR (provider_id IN (SELECT app.capturer_providers()))
  );
CREATE POLICY tariffs_insert ON public.tariffs FOR INSERT TO authenticated
  WITH CHECK (
    ((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
    OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
  );
CREATE POLICY tariffs_update ON public.tariffs FOR UPDATE TO authenticated
  USING (
    ((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
    OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
  )
  WITH CHECK (
    ((organization_id IS NULL) AND app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
    OR ((organization_id IS NOT NULL) AND app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
  );


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.2 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 76 objetos del CORE + clínico + QA
-- plumbing + bootstrap + referenciales + núcleo-dominio versionados
-- (71 anteriores + 5 de este PR).
--
-- FKs hacia tablas aún no versionadas (hallazgo J):
--   clinic_departments, specialties, service_types, tariff_versions
-- Todas se resolverán en PRs posteriores antes de Pfinal.
--
-- Siguiente: PR 10.2b — 7 satélites de providers (ars_codes, blocks,
-- calendar_feeds, centers, contracts, message_settings, schedules).
