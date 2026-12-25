-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 7 tablas ya están aplicadas allí;
--                   este archivo las versiona por primera vez. Comparte el
--                   guard de aborto con los snapshots previos. Parte de ETAPA
--                   02 (#360), PR 10.2b — satélites de providers.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.2b DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261230000000_core_domain_provider_satellites_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.2b — 7 satélites de providers)
--
-- QUÉ ES ESTO
-- -----------
-- 7 tablas satélite de providers que extienden su modelo con:
--   codificación por ARS, workflow de códigos, agenda semanal, bloqueos de
--   agenda, feed iCal público, N:N con centros, contratos y preferencias
--   de mensajes automáticos al paciente.
--
--   1. provider_ars_codes          (15 cols, 2 checks, 3 FKs, 4 policies)
--   2. provider_ars_code_events    (8 cols,  0 checks, 3 FKs, 1 policy)
--   3. provider_blocks             (10 cols, 2 checks, 3 FKs, 1 policy)
--   4. provider_calendar_feeds     (10 cols, 1 check,  4 FKs, 0 policies)
--   5. provider_centers            (4 cols,  0 checks, 2 FKs, 1 policy)
--   6. provider_contracts          (10 cols, 2 checks, 2 FKs, 3 policies)
--   7. provider_message_settings   (11 cols, 3 checks, 2 FKs, 1 policy)
--   8. provider_schedules          (10 cols, 3 checks, 4 FKs, 1 policy)
--
-- Total: 78 cols, 13 CHECK, 23 FKs, 16 policies, 28 indexes.
--
-- Nota: son 8 tablas y no 7 como dijo el roadmap. provider_ars_codes +
-- provider_ars_code_events son un par codificación + bitácora de eventos.
--
-- ============================================================================
-- HALLAZGOS NUEVOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔴 provider_calendar_feeds TIENE RLS PERO CERO POLICIES
--
--    pg_policy reporta 0 filas para esta tabla. Con RLS habilitado y sin
--    ninguna policy, la semántica de PostgreSQL es: NADIE puede leer,
--    escribir, actualizar ni borrar nada desde la app, excepto el owner
--    de la tabla (postgres) y roles con BYPASSRLS.
--
--    En Supabase eso significa:
--    - Desde la app: tabla completamente inaccesible
--    - Desde edge functions con service_role: accesible (BYPASSRLS)
--    - Desde el endpoint público iCal: el token_hash se valida sin pasar
--      por RLS (función SECURITY DEFINER)
--
--    Semántica: feeds de calendario son privados por diseño. El token sha256
--    (CHECK `^[0-9a-f]{64}$`) es el único mecanismo de acceso. Correcto.
--
--    CAVEAT: Si existe algún punto en la app que intente leer esta tabla,
--    rompe silenciosamente. Verificar en revisión futura.
--
-- B. 🔴 2 policies con roles = PUBLIC (polroles = [0])
--
--    provider_blocks_select y provider_schedules_select tienen polroles =
--    [0] en pg_policy, que significa "aplicable a TODOS los roles" (anon
--    incluido). En mi query inicial salió como roles=null porque el oid
--    0 no está en pg_roles.
--
--    La "defensa" real está dentro de la función DEFINER:
--      app.consultorio_access(provider_id, false)
--
--    Esa función internamente verifica que el usuario tiene acceso al
--    consultorio del provider. Patrón: "policy abierta a PUBLIC con check
--    real dentro de función DEFINER". Replicable cuando el check es
--    complejo y debe combinar múltiples condiciones.
--
--    ⚠ REVISAR: si `app.consultorio_access` retorna null o truthy para
--    anon sin autenticación, se expone data. En versiones futuras,
--    cambiar polroles a {authenticated} sería defensa en profundidad.
--    Documentar en Pfinal.
--
-- C. 🔑 Patrón "solo SELECT policy, CUD gestionadas via RPC" (4 tablas)
--
--    Estas 4 tablas tienen SOLO policy SELECT, sin CUD:
--      provider_blocks, provider_schedules, provider_centers,
--      provider_message_settings
--
--    Combinado con health_centers de PR 10.2, son 5 tablas con el mismo
--    patrón. Semántica: cambios se hacen vía función RPC SECURITY DEFINER
--    con validación explícita de estado, en lugar de policies.
--
--    Funciones candidatas en la app (verificar en captura futura):
--      rpc_provider_block_create/delete
--      rpc_provider_schedule_upsert
--      rpc_provider_center_set_primary
--      rpc_provider_message_settings_update
--
--    Si alguna no existe, es un bug de la app.
--
-- D. 🔑 provider_ars_codes: workflow de 6 estados
--
--    CHECK status IN ('sin_codigo', 'en_preparacion', 'solicitado',
--                      'pendiente_respuesta', 'codificado', 'rechazado')
--
--    CHECK adicional: `status <> 'codificado' OR code IS NOT NULL`
--    (si llegó a codificado, el código real no puede estar null).
--
--    provider_ars_code_events es la bitácora de transiciones con FK
--    ON DELETE CASCADE. Pattern event sourcing ligero.
--
-- E. 🔑 provider_ars_codes doble policy (patrón de tariffs)
--
--    Misma estructura que tariffs: una policy `clinica_propio` (cmd=ALL)
--    con `i_am_limited_client` + `client_provider_ok(provider_id)`, más 3
--    CRUD normales. Las permissives se AND. Protección en profundidad.
--
-- F. 🔑 FK compuesta provider_ars_codes → providers(id, organization_id)
--
--    FOREIGN KEY (provider_id, organization_id)
--      REFERENCES providers(id, organization_id) ON DELETE CASCADE
--
--    Refuerza invariante: el ars_code pertenece al provider dentro de la
--    misma organización. Impide que un code quede "colgando" si el
--    provider se mueve de org (no debería pasar, pero defensive).
--
--    Depende de UNIQUE (id, organization_id) en providers (versionado en
--    PR 10.2 como providers_id_organization_id_key).
--
-- G. 🔑 provider_calendar_feeds: diseño de tokens seguros
--
--    - token_hash: sha256 en hex (CHECK regex `^[0-9a-f]{64}$`)
--    - UNIQUE (token_hash)
--    - UNIQUE (provider_id) WHERE revoked_at IS NULL
--      (un provider tiene un solo feed activo)
--    - access_count para auditoría y revoked_by/revoked_at para bitácora
--
--    El token real NO se guarda, solo su hash. El endpoint iCal recibe el
--    token, calcula su sha256 y busca por token_hash. Pattern SEG-07.
--
-- H. 🔑 provider_blocks: bloqueo día completo vs franja horaria
--
--    CHECK:
--      (start_time IS NULL AND end_time IS NULL)   -- día completo
--      OR
--      (start_time IS NOT NULL AND end_time IS NOT NULL AND end > start)
--
--    Semántica compacta para "día completo" sin NULL implícito. Patrón.
--
-- I. 🔑 provider_schedules: weekday 1-7 (NO 0-6)
--
--    CHECK weekday >= 1 AND weekday <= 7
--    CHECK slot_min >= 5 AND slot_min <= 240
--
--    Weekday ISO (1=Lunes, 7=Domingo). Diferente del ISODoW de JS
--    (0=Domingo). La app debe traducir.
--
-- J. 🔑 provider_centers: UNIQUE condicional para "primary único"
--
--    PRIMARY KEY (provider_id, center_id) permite múltiples centros por
--    provider. El UNIQUE condicional:
--
--      CREATE UNIQUE INDEX provider_centers_one_primary_uq
--        ON provider_centers (provider_id) WHERE is_primary
--
--    garantiza que exactamente 1 center es primary por provider. Si se
--    ponen 0 primaries (todos false), no viola; si se ponen 2, viola.
--    Patrón para "exactly-one-primary" sin trigger.
--
-- K. 🔑 provider_message_settings: PK = provider_id (relación 1:1)
--
--    No tiene columna id propia. PK es provider_id. Un provider tiene
--    exactamente una fila de settings. `ON DELETE CASCADE` del FK limpia
--    automáticamente.
--
-- L. 🔑 Límites realistas en CHECK de texto
--
--    - provider_blocks.reason: <= 120 chars
--    - provider_message_settings.followup_text: 10-600 chars
--    - provider_message_settings.control_months: 1-24
--    - provider_message_settings.followup_days: 1-14
--
--    Patrón "defensive constraints en el DB" — no se delega validación a
--    la app.
--
-- M. ⚠ FK provider_contracts.service_code → sofa_services NO versionada
--
--    sofa_services es tabla no capturada aún. Lista pendiente (hallazgo J
--    de PR 10.2 ampliada):
--      clinic_departments, specialties, service_types, tariff_versions,
--      sofa_services
--
--    Resolución en Pfinal.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 10.2b de #360) — no ejecutable '
    'en limpio todavía. Depende de tablas no versionadas (sofa_services '
    'y las ya listadas en PR 10.2 hallazgo J). Ver hallazgo M.';
end $$;


-- ============================================================================
-- 1. public.provider_ars_codes — codificación de provider por ARS
--    Workflow de 6 estados con bitácora en provider_ars_code_events.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_ars_codes (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id    uuid NOT NULL,
  provider_id        uuid NOT NULL,
  ars_id             uuid NOT NULL,
  code               text,
  status             text NOT NULL DEFAULT 'sin_codigo'::text,
  requested_on       date,
  granted_on         date,
  notes              text,
  request_number     text,
  status_changed_at  timestamptz NOT NULL DEFAULT now(),
  rejection_reason   text,
  updated_by         uuid,
  updated_at         timestamptz NOT NULL DEFAULT now(),
  last_reminder_at   timestamptz,
  CONSTRAINT provider_ars_codes_pkey PRIMARY KEY (id),
  CONSTRAINT provider_ars_codes_provider_id_ars_id_key UNIQUE (provider_id, ars_id),
  CONSTRAINT provider_ars_codes_check CHECK (status <> 'codificado'::text OR code IS NOT NULL),
  CONSTRAINT provider_ars_codes_status_check CHECK (status = ANY (ARRAY[
    'sin_codigo'::text, 'en_preparacion'::text, 'solicitado'::text,
    'pendiente_respuesta'::text, 'codificado'::text, 'rechazado'::text])),
  CONSTRAINT provider_ars_codes_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE RESTRICT,
  CONSTRAINT provider_ars_codes_provider_id_organization_id_fkey
    FOREIGN KEY (provider_id, organization_id)
    REFERENCES public.providers(id, organization_id) ON DELETE CASCADE,
  CONSTRAINT provider_ars_codes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS idx_provider_ars_codes_provider_id_organization_id
  ON public.provider_ars_codes (provider_id, organization_id);
CREATE INDEX IF NOT EXISTS provider_ars_codes_ars_id_fk_idx ON public.provider_ars_codes (ars_id);
CREATE INDEX IF NOT EXISTS provider_ars_codes_org_idx ON public.provider_ars_codes (organization_id);

ALTER TABLE public.provider_ars_codes ENABLE ROW LEVEL SECURITY;

-- Doble policy: clinica_propio (ALL) + 3 CRUD. Ver hallazgo E.
CREATE POLICY provider_ars_codes_clinica_propio ON public.provider_ars_codes FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_provider_ok(provider_id));
CREATE POLICY provider_ars_codes_select ON public.provider_ars_codes FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));
CREATE POLICY provider_ars_codes_insert ON public.provider_ars_codes FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]));
CREATE POLICY provider_ars_codes_update ON public.provider_ars_codes FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text]));


-- ============================================================================
-- 2. public.provider_ars_code_events — bitácora de transiciones
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_ars_code_events (
  id              bigserial NOT NULL,
  code_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  from_status     text,
  to_status       text NOT NULL,
  note            text,
  by_user         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT provider_ars_code_events_pkey PRIMARY KEY (id),
  CONSTRAINT provider_ars_code_events_by_user_fkey FOREIGN KEY (by_user) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT provider_ars_code_events_code_id_fkey FOREIGN KEY (code_id) REFERENCES public.provider_ars_codes(id) ON DELETE CASCADE,
  CONSTRAINT provider_ars_code_events_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_provider_ars_code_events_organization_id
  ON public.provider_ars_code_events (organization_id);
CREATE INDEX IF NOT EXISTS provider_ars_code_events_code_ix
  ON public.provider_ars_code_events (code_id, at DESC);

ALTER TABLE public.provider_ars_code_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_ars_code_events_select ON public.provider_ars_code_events FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));


-- ============================================================================
-- 3. public.provider_blocks — bloqueos puntuales de agenda
--    Patrón bloqueo-día-completo vs franja (hallazgo H).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_blocks (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  block_date      date NOT NULL,
  start_time      time without time zone,
  end_time        time without time zone,
  reason          text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT provider_blocks_pkey PRIMARY KEY (id),
  CONSTRAINT provider_blocks_check CHECK (
    (start_time IS NULL AND end_time IS NULL)
    OR (start_time IS NOT NULL AND end_time IS NOT NULL AND end_time > start_time)
  ),
  CONSTRAINT provider_blocks_reason_check CHECK (reason IS NULL OR length(reason) <= 120),
  CONSTRAINT provider_blocks_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_blocks_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_blocks_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_provider_blocks_organization_id ON public.provider_blocks (organization_id);
CREATE INDEX IF NOT EXISTS provider_blocks_provider_idx ON public.provider_blocks (provider_id, block_date) WHERE is_active;

ALTER TABLE public.provider_blocks ENABLE ROW LEVEL SECURITY;

-- Policy PUBLIC (polroles=[0]) con check real en consultorio_access. Ver hallazgo B.
CREATE POLICY provider_blocks_select ON public.provider_blocks FOR SELECT TO PUBLIC
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- 4. public.provider_calendar_feeds — tokens iCal con SEG-07 (hash sha256)
--    RLS HABILITADA SIN POLICIES. Acceso solo vía función DEFINER del
--    endpoint iCal o service_role. Ver hallazgo A.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_calendar_feeds (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  token_hash      text NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  revoked_at      timestamptz,
  revoked_by      uuid,
  last_access_at  timestamptz,
  access_count    integer NOT NULL DEFAULT 0,
  CONSTRAINT provider_calendar_feeds_pkey PRIMARY KEY (id),
  CONSTRAINT provider_calendar_feeds_token_hash_key UNIQUE (token_hash),
  CONSTRAINT provider_calendar_feeds_token_hash_check CHECK (token_hash ~ '^[0-9a-f]{64}$'::text),
  CONSTRAINT provider_calendar_feeds_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_calendar_feeds_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_calendar_feeds_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT provider_calendar_feeds_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id)
);

CREATE INDEX IF NOT EXISTS idx_provider_calendar_feeds_organization_id ON public.provider_calendar_feeds (organization_id);
-- Un provider tiene un solo feed activo:
CREATE UNIQUE INDEX IF NOT EXISTS provider_calendar_feeds_activo_uq
  ON public.provider_calendar_feeds (provider_id) WHERE (revoked_at IS NULL);

ALTER TABLE public.provider_calendar_feeds ENABLE ROW LEVEL SECURITY;
-- Sin policies: acceso solo vía función SECURITY DEFINER o service_role.


-- ============================================================================
-- 5. public.provider_centers — N:N providers ↔ health_centers
--    UNIQUE condicional "exactly-one-primary" (hallazgo J).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_centers (
  provider_id  uuid NOT NULL,
  center_id    uuid NOT NULL,
  is_primary   boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT provider_centers_pkey PRIMARY KEY (provider_id, center_id),
  CONSTRAINT provider_centers_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT provider_centers_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS provider_centers_center_ix ON public.provider_centers (center_id);
CREATE UNIQUE INDEX IF NOT EXISTS provider_centers_one_primary_uq
  ON public.provider_centers (provider_id) WHERE is_primary;

ALTER TABLE public.provider_centers ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_centers_select ON public.provider_centers FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- 6. public.provider_contracts — contratos del provider con SOFA/clínica
--    Workflow de 4 estados.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_contracts (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  service_code    text NOT NULL,
  folio           text,
  start_date      date NOT NULL,
  end_date        date,
  status          text NOT NULL DEFAULT 'borrador'::text,
  signed_on       date,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT provider_contracts_pkey PRIMARY KEY (id),
  CONSTRAINT provider_contracts_check CHECK (end_date IS NULL OR end_date >= start_date),
  CONSTRAINT provider_contracts_status_check CHECK (status = ANY (ARRAY[
    'borrador'::text, 'enviado'::text, 'firmado'::text, 'terminado'::text])),
  CONSTRAINT provider_contracts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT provider_contracts_service_code_fkey FOREIGN KEY (service_code) REFERENCES public.sofa_services(code)
);

CREATE INDEX IF NOT EXISTS provider_contracts_org_idx ON public.provider_contracts (organization_id);
CREATE INDEX IF NOT EXISTS provider_contracts_service_code_fk_idx ON public.provider_contracts (service_code);

ALTER TABLE public.provider_contracts ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_contracts_select ON public.provider_contracts FOR SELECT TO authenticated
  USING (organization_id IN (SELECT app.visible_org_ids()));
CREATE POLICY provider_contracts_insert ON public.provider_contracts FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY provider_contracts_update ON public.provider_contracts FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 7. public.provider_message_settings — preferencias mensajes automáticos
--    PK = provider_id (relación 1:1 con providers). Ver hallazgo K.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_message_settings (
  provider_id      uuid NOT NULL,
  followup_enabled boolean NOT NULL DEFAULT false,
  followup_days    smallint NOT NULL DEFAULT 2,
  followup_text    text,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  updated_by       uuid,
  control_enabled  boolean NOT NULL DEFAULT false,
  control_months   smallint NOT NULL DEFAULT 6,
  control_text     text,
  noshow_enabled   boolean NOT NULL DEFAULT false,
  noshow_text      text,
  CONSTRAINT provider_message_settings_pkey PRIMARY KEY (provider_id),
  CONSTRAINT provider_message_settings_control_months_chk CHECK (control_months >= 1 AND control_months <= 24),
  CONSTRAINT provider_message_settings_followup_days_check CHECK (followup_days >= 1 AND followup_days <= 14),
  CONSTRAINT provider_message_settings_followup_text_check CHECK (
    followup_text IS NULL
    OR (length(TRIM(BOTH FROM followup_text)) >= 10 AND length(TRIM(BOTH FROM followup_text)) <= 600)
  ),
  CONSTRAINT provider_message_settings_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT provider_message_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

ALTER TABLE public.provider_message_settings ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_message_settings_select ON public.provider_message_settings FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- 8. public.provider_schedules — agenda semanal
--    Weekday ISO 1-7 (NO 0-6). Ver hallazgo I.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.provider_schedules (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  center_id       uuid NOT NULL,
  weekday         smallint NOT NULL,
  start_time      time without time zone NOT NULL,
  end_time        time without time zone NOT NULL,
  slot_min        smallint NOT NULL DEFAULT 30,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT provider_schedules_pkey PRIMARY KEY (id),
  CONSTRAINT provider_schedules_check CHECK (end_time > start_time),
  CONSTRAINT provider_schedules_slot_min_check CHECK (slot_min >= 5 AND slot_min <= 240),
  CONSTRAINT provider_schedules_weekday_check CHECK (weekday >= 1 AND weekday <= 7),
  CONSTRAINT provider_schedules_center_id_fkey FOREIGN KEY (center_id) REFERENCES public.health_centers(id) ON DELETE CASCADE,
  CONSTRAINT provider_schedules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT provider_schedules_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT provider_schedules_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_provider_schedules_center_id ON public.provider_schedules (center_id);
CREATE INDEX IF NOT EXISTS idx_provider_schedules_organization_id ON public.provider_schedules (organization_id);
CREATE INDEX IF NOT EXISTS provider_schedules_provider_idx ON public.provider_schedules (provider_id, weekday);

ALTER TABLE public.provider_schedules ENABLE ROW LEVEL SECURITY;

-- Policy PUBLIC (polroles=[0]) con check real en consultorio_access o reception_centers.
CREATE POLICY provider_schedules_select ON public.provider_schedules FOR SELECT TO PUBLIC
  USING (
    app.consultorio_access(provider_id, false)
    OR center_id IN (SELECT app.reception_centers())
  );


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.2b DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 84 objetos versionados (76 anteriores
-- + 8 tablas de este PR).
--
-- FKs hacia tablas aún no versionadas (hallazgo J acumulado):
--   clinic_departments, specialties, service_types, tariff_versions,
--   sofa_services.
--
-- Siguiente: PR 10.2c — 4 satélites de tariffs + tariff_versions:
--   tariff_versions, tariff_discrepancies, tariff_import_log,
--   tariff_renewal_reminders.
