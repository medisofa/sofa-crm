-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 4 tablas ya están aplicadas allí;
--                   este archivo las versiona por primera vez. Comparte el
--                   guard de aborto con los snapshots previos. Parte de
--                   ETAPA 02 (#360), PR 10.2c — satélites de tariffs.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.2c DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261231000000_core_domain_tariff_satellites_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.2c — satélites de tariffs)
--
-- QUÉ ES ESTO
-- -----------
-- 4 tablas satélite de tariffs que extienden el motor de tarifas con:
--   versionado histórico, logs de importación CSV, discrepancias detectadas
--   contra reclamaciones, y bitácora de recordatorios de renovación.
--
--   1. public.tariff_versions           (13 cols, 4 checks, 4 FKs, 0 policies)
--   2. public.tariff_import_log         (16 cols, 0 checks, 5 FKs, 2 policies)
--   3. public.tariff_discrepancies      (15 cols, 1 check,  4 FKs, 2 policies)
--   4. public.tariff_renewal_reminders  (8 cols,  0 checks, 3 FKs, 0 policies)
--
-- Total: 52 cols, 5 CHECK, 16 FKs, 4 policies, 22 indexes.
--
-- Con este merge, la FK `tariffs.version_id → tariff_versions(id)` que PR
-- 10.2 capturó queda resuelta.
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔴 2 tablas con RLS habilitado SIN POLICIES
--
--    - tariff_versions (0 policies)
--    - tariff_renewal_reminders (0 policies)
--
--    Suman a provider_calendar_feeds (PR 10.2b) para total de 3 tablas
--    inaccesibles desde la app vía queries normales. Acceso solo vía:
--      a) service_role (BYPASSRLS) desde edge functions
--      b) funciones SECURITY DEFINER internas
--
--    Para tariff_versions: motor de resolución de tarifas las lee
--    internamente via funciones. Nadie debe insertar/leer directo.
--
--    Para tariff_renewal_reminders: bitácora de "ya recordé a X por el
--    plan Y en la fecha Z". Idempotencia via UNIQUE. Solo funciones de
--    recordatorio las escriben.
--
-- B. 🔴 tariff_import_log con policy PUBLIC
--
--    tariff_import_log_clinica_propio tiene polroles=[0] (PUBLIC, incluido
--    anon). Mismo patrón que provider_blocks/provider_schedules (PR 10.2b
--    hallazgo B).
--
--    Defensa real: expresión más compleja que en provider_*:
--      i_am_limited_client IS NOT TRUE
--      OR (client_provider_ok(provider_id)
--          AND (provider_id IS NOT NULL
--               OR NOT client_limited(organization_id)))
--
--    Semántica: cliente limitado solo ve logs de sus providers; si el log
--    no tiene provider_id (import de clínica entera), solo pasa si el
--    cliente NO es "limited" en esa organización (típicamente un rol
--    administrativo de la propia clínica, no un cliente externo).
--
--    Igual que B de PR 10.2b: cambiar TO authenticated → TO authenticated en
--    Pfinal para defensa en profundidad. Dentro de tariff_import_log_
--    clinica_propio, la segunda rama del OR (i_am_limited_client IS NOT
--    TRUE) es TRUE para anon porque anon no es un limited_client. Pero
--    la policy coexiste con tariff_import_log_select que SÍ requiere
--    authenticated. En policies PERMISSIVE con mismo cmd, "any pasa";
--    en policies PERMISSIVE con cmds diferentes (ALL vs SELECT), SE
--    COMBINAN con AND por operación. Entonces para SELECT, debe pasar
--    AMBAS: la PUBLIC (que anon pasa) Y la authenticated (que anon no
--    pasa). Resultado: anon NO puede leer. OK en práctica.
--
--    Pero es frágil: un cambio futuro que elimine la segunda policy, o
--    que no sepa de esta interacción, abriría la puerta. REMEDIAR en
--    Pfinal explicitando `TO authenticated` en ambas.
--
-- C. 🔑 tariff_versions con GIST no-overlap (hermano de tariffs)
--
--      CREATE INDEX tariff_versions_no_overlap
--        ON tariff_versions USING gist (
--          ars_id,
--          COALESCE(plan_id, '00000000-...'::uuid),
--          COALESCE(provider_id, '00000000-...'::uuid),
--          valid_during
--        );
--
--    Mismo patrón que tariffs. Garantiza que para cada (ars, plan,
--    provider) no hay dos versiones solapadas. Pero NOTA: no incluye
--    procedure_id (como tariffs sí). Eso es porque una tariff_version
--    agrupa MÚLTIPLES procedures (toda la lista de tarifas de ese
--    contrato), y la overlap es "¿hay dos contratos para el mismo (ars,
--    plan, provider) solapándose?" independiente del procedure.
--
-- D. 🔑 tariff_discrepancies tiene GENERATED COLUMNS
--
--    Dos columnas computadas automáticamente:
--
--      diff_amount = (registered_amount - tariff_amount)
--      diff_pct    = CASE WHEN tariff_amount > 0
--                    THEN round((100 * (registered_amount - tariff_amount))
--                               / tariff_amount, 2)
--                    ELSE NULL END
--
--    Las guarda como default NO como generated — eso significa que si se
--    update registered_amount o tariff_amount SIN pasar diff_*, no se
--    recalculan. Es "default-on-insert" solamente. Cuidado: la app DEBE
--    volver a calcular en cada UPDATE que toque esos campos. (La app
--    correcta nunca debería hacer update directo; usa función RPC).
--
--    ⚠ CAVEAT: si una migración futura cambia estos defaults a GENERATED
--    ALWAYS AS, hay que considerar que ALTER COLUMN TYPE requiere drop
--    del default. Documentar.
--
-- E. 🔑 tariff_discrepancies FK compuesta a service_lines
--
--      FOREIGN KEY (service_line_id, organization_id)
--        REFERENCES service_lines(id, organization_id) ON DELETE CASCADE
--
--    Mismo patrón que provider_ars_codes de PR 10.2b: refuerza invariante
--    multitenant. La discrepancia pertenece a la línea DENTRO de la
--    misma organización.
--
--    Depende de UNIQUE compuesto en service_lines (versionado en #358).
--
-- F. 🔑 tariff_renewal_reminders usa sentinel UUID en lugar de nullable
--
--      plan_key uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000'::uuid
--      UNIQUE (organization_id, provider_id, ars_id, plan_key, since)
--
--    Semánticamente, plan_key puede ser:
--      - un ars_plan.id real si el recordatorio es para un plan específico
--      - el UUID "cero" si es para "cualquier plan" / "sin plan"
--
--    Alternativa al patrón COALESCE en el índice (tariff_versions_
--    no_overlap) y a UNIQUE NULLS NOT DISTINCT (procedure_codes_uq, PG15+).
--
--    Tres patrones coexistiendo en el CORE para "unicidad con NULL":
--      1. UNIQUE NULLS NOT DISTINCT (PG15+)       — procedure_codes
--      2. UNIQUE INDEX con COALESCE sintético     — tariff_versions, tariffs
--      3. NOT NULL con sentinel UUID              — tariff_renewal_reminders
--
--    Documentar como convención. Preferir el 1 para código nuevo.
--
-- G. 🔑 tariff_discrepancies.diff_pct con NUMERIC(7,2)
--
--    Precisión suficiente para rangos de -99999.99 a +99999.99 por ciento.
--    En la práctica, diffs mayores a ±10000% son errores de dato. Patrón
--    defensive sobre overflow.
--
-- H. 🔑 tariff_import_log tracking fino de ETL
--
--    4 contadores: total_rows, new_rows, changed_rows, same_rows, imported.
--    Permite auditoría: "importé 1000 filas, de las cuales 50 fueron
--    nuevas, 20 cambios, 930 iguales, 970 aplicadas al final".
--
--    Patrón ETL con observabilidad. Replicable para otros imports.
--
-- I. 🔑 tariff_discrepancies workflow de 4 estados
--
--      pendiente → autorizada | rechazada | superada
--
--    "superada" es el estado terminal cuando la discrepancia ya no es
--    relevante (la línea se reversó, el período cerró). Decidir vs
--    "resuelta" en futuros cambios.
--
-- J. 🔑 FKs con ON DELETE SET NULL en tariff_import_log
--
--    Los FKs a ars, plan, provider, by_user son ON DELETE SET NULL.
--    Preserva el log histórico aunque se borren entidades referenciadas.
--    Patrón para bitácoras: nunca CASCADE delete, siempre SET NULL o
--    RESTRICT.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.


-- ============================================================================
-- 1. public.tariff_versions — versionado histórico de contratos tarifarios
--    RLS sin policies: acceso solo vía service_role o funciones DEFINER.
--    Hermano de tariffs: comparte GIST no-overlap sin procedure_id.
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
  CONSTRAINT tariff_versions_items_check CHECK (items >= 0),
  CONSTRAINT tariff_versions_name_check CHECK (length(TRIM(BOTH FROM name)) >= 3 AND length(TRIM(BOTH FROM name)) <= 120),
  CONSTRAINT tariff_versions_scope_chk CHECK (provider_id IS NULL OR organization_id IS NOT NULL),
  CONSTRAINT tariff_versions_valid_during_check CHECK (NOT isempty(valid_during) AND lower(valid_during) IS NOT NULL),
  CONSTRAINT tariff_versions_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE RESTRICT,
  CONSTRAINT tariff_versions_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_tariff_versions_organization_id ON public.tariff_versions (organization_id);
CREATE INDEX IF NOT EXISTS idx_tariff_versions_plan_id ON public.tariff_versions (plan_id);
CREATE INDEX IF NOT EXISTS idx_tariff_versions_provider_id ON public.tariff_versions (provider_id);
CREATE INDEX IF NOT EXISTS tariff_versions_no_overlap
  ON public.tariff_versions USING gist (
    ars_id,
    COALESCE(plan_id, '00000000-0000-0000-0000-000000000000'::uuid),
    COALESCE(provider_id, '00000000-0000-0000-0000-000000000000'::uuid),
    valid_during
  );

ALTER TABLE public.tariff_versions ENABLE ROW LEVEL SECURITY;
-- Sin policies: hallazgo A.


-- ============================================================================
-- 2. public.tariff_import_log — bitácora de importaciones CSV/XLSX
--    Policy PUBLIC con defensa en función + policy authenticated para SELECT.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_import_log (
  id              bigserial NOT NULL,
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

CREATE INDEX IF NOT EXISTS idx_tariff_import_log_ars_id ON public.tariff_import_log (ars_id);
CREATE INDEX IF NOT EXISTS idx_tariff_import_log_plan_id ON public.tariff_import_log (plan_id);
CREATE INDEX IF NOT EXISTS idx_tariff_import_log_provider_id ON public.tariff_import_log (provider_id);
CREATE INDEX IF NOT EXISTS tariff_import_log_org_ix ON public.tariff_import_log (organization_id, at DESC);

ALTER TABLE public.tariff_import_log ENABLE ROW LEVEL SECURITY;

-- Policy PUBLIC (polroles=[0]) con defensa en app.client_provider_ok + client_limited.
CREATE POLICY tariff_import_log_clinica_propio ON public.tariff_import_log FOR ALL TO authenticated
  USING (
    ((SELECT app.i_am_limited_client()) IS NOT TRUE)
    OR (
      app.client_provider_ok(provider_id)
      AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id))
    )
  )
  WITH CHECK (
    ((SELECT app.i_am_limited_client()) IS NOT TRUE)
    OR (
      app.client_provider_ok(provider_id)
      AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id))
    )
  );
CREATE POLICY tariff_import_log_select ON public.tariff_import_log FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));


-- ============================================================================
-- 3. public.tariff_discrepancies — discrepancias de monto facturado
--    GENERATED-like defaults en diff_amount y diff_pct. Ver hallazgo D.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_discrepancies (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  service_line_id   uuid NOT NULL,
  organization_id   uuid NOT NULL,
  tariff_id         uuid,
  tariff_amount     numeric(14,2) NOT NULL,
  registered_amount numeric(14,2) NOT NULL,
  -- Corregido en Pfinal-C de #360: produccion usa GENERATED STORED
  -- (attgenerated='s'), no DEFAULT. Reset limpio debe crear la misma
  -- semantica: re-calculo en cada UPDATE que afecta columnas fuente.
  diff_amount       numeric(14,2) GENERATED ALWAYS AS (registered_amount - tariff_amount) STORED,
  diff_pct          numeric(7,2)  GENERATED ALWAYS AS (
    CASE
      WHEN (tariff_amount > (0)::numeric)
      THEN round((((100)::numeric * (registered_amount - tariff_amount)) / tariff_amount), 2)
      ELSE NULL::numeric
    END
  ) STORED,
  reason            text,
  status            text NOT NULL DEFAULT 'pendiente'::text,
  created_by        uuid DEFAULT auth.uid(),
  created_at        timestamptz NOT NULL DEFAULT now(),
  decided_by        uuid,
  decided_at        timestamptz,
  decision_note     text,
  CONSTRAINT tariff_discrepancies_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_discrepancies_status_check CHECK (status = ANY (ARRAY[
    'pendiente'::text, 'autorizada'::text, 'rechazada'::text, 'superada'::text])),
  CONSTRAINT tariff_discrepancies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT tariff_discrepancies_decided_by_fkey FOREIGN KEY (decided_by) REFERENCES public.profiles(id),
  CONSTRAINT tariff_discrepancies_service_line_id_organization_id_fkey
    FOREIGN KEY (service_line_id, organization_id)
    REFERENCES public.service_lines(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT tariff_discrepancies_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_tariff_discrepancies_service_line_id_organization_id
  ON public.tariff_discrepancies (service_line_id, organization_id);
CREATE INDEX IF NOT EXISTS perf64_tdisc_line_ix ON public.tariff_discrepancies (service_line_id, created_at DESC);
CREATE INDEX IF NOT EXISTS tariff_disc_created_by_idx ON public.tariff_discrepancies (created_by);
CREATE INDEX IF NOT EXISTS tariff_disc_decided_by_idx ON public.tariff_discrepancies (decided_by);
CREATE INDEX IF NOT EXISTS tariff_disc_line_idx ON public.tariff_discrepancies (service_line_id, status);
CREATE INDEX IF NOT EXISTS tariff_disc_org_idx ON public.tariff_discrepancies (organization_id, status);
CREATE INDEX IF NOT EXISTS tariff_disc_tariff_idx ON public.tariff_discrepancies (tariff_id);

ALTER TABLE public.tariff_discrepancies ENABLE ROW LEVEL SECURITY;

CREATE POLICY tariff_discrepancies_clinica_propio ON public.tariff_discrepancies FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_line_ok(service_line_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_line_ok(service_line_id));
CREATE POLICY tariff_discrepancies_select ON public.tariff_discrepancies FOR SELECT TO authenticated
  USING (
    (organization_id IN (SELECT app.visible_org_ids()))
    OR ((SELECT app.capturer_any()) AND app.capturer_line_ok(service_line_id))
  );


-- ============================================================================
-- 4. public.tariff_renewal_reminders — bitácora de recordatorios enviados
--    plan_key uuid sentinel '00000000-...' para UNIQUE sin NULLs.
--    Ver hallazgo F.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.tariff_renewal_reminders (
  id              bigserial NOT NULL,
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  ars_id          uuid NOT NULL,
  plan_key        uuid NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000'::uuid,
  since           date NOT NULL,
  task_id         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tariff_renewal_reminders_pkey PRIMARY KEY (id),
  CONSTRAINT tariff_renewal_reminders_organization_id_provider_id_ars_id_key
    UNIQUE (organization_id, provider_id, ars_id, plan_key, since),
  CONSTRAINT tariff_renewal_reminders_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT tariff_renewal_reminders_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT tariff_renewal_reminders_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_tariff_renewal_reminders_ars_id ON public.tariff_renewal_reminders (ars_id);
CREATE INDEX IF NOT EXISTS idx_tariff_renewal_reminders_provider_id ON public.tariff_renewal_reminders (provider_id);

ALTER TABLE public.tariff_renewal_reminders ENABLE ROW LEVEL SECURITY;
-- Sin policies: hallazgo A.


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.2c DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 88 objetos versionados (84 anteriores
-- + 4 tablas de este PR).
--
-- Cierra el bloque de tariffs: FK tariffs.version_id → tariff_versions
-- queda resuelta.
--
-- FKs hacia tablas aún no versionadas (lista consolidada para Pfinal):
--   clinic_departments, specialties, service_types, sofa_services.
--
-- Siguiente: PR 10.3 — documentos + recepciones.
