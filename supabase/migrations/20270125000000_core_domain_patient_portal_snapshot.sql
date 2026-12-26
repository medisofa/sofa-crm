-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 8 tablas del dominio paciente
--                   externo (portal + identidad cross-org) ya estan
--                   aplicadas alli; este archivo las versiona por primera
--                   vez. Parte de ETAPA 02 (#360), PR 22 - paciente portal.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 22 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270125000000_core_domain_patient_portal_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 22 - paciente portal + identidad)
--
-- QUE ES ESTO
-- -----------
-- 8 tablas del subsistema PACIENTE EXTERNO: identidad cross-org
-- (global_patients) + portal publico via token + auditorias de
-- identidad y acceso + config de avisos por org.
--
-- 6 de 8 DEFINER-only (dominio PII sensible con token-gated access).
--
-- 8 TABLAS:
--   global_patients (16)           - identidad cross-org + 2 UNIQUE normalizados
--   patient_global_links (5)       - PK compuesta + UNIQUE unilateral 1:1
--   patient_identity_changes (10)  - audit 3-tipo tracking (fields+old+new)
--   patient_access_log (6)         - audit action 4-enum + 1 policy SELECT
--   patient_notice_settings (7)    - config avisos + balance_every 7-90
--   patient_portal_links (12)      - token + PARTIAL UNIQUE active + views
--   patient_portal_access (5)      - audit accesos portal
--   patient_portal_requests (12)   - kind 2-enum + status 2-enum
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. global_patients 2 PARTIAL UNIQUE con NORMALIZACION regex (PATRON NUEVO)
--
--      UNIQUE INDEX global_patients_cedula_uq
--        ON (regexp_replace(cedula, '\D', '', 'g'))
--        WHERE (NULLIF(regexp_replace(COALESCE(cedula, ''), '\D', '', 'g'), '') IS NOT NULL)
--
--      UNIQUE INDEX global_patients_nss_uq
--        ON (lower(trim(nss)))
--        WHERE (NULLIF(trim(COALESCE(nss, '')), '') IS NOT NULL)
--
--    Patron NUEVO UNIQUE CON NORMALIZACION:
--    - cedula: UNIQUE sobre solo-digitos (ignora guiones y espacios:
--              "001-1234567-8" == "00112345678")
--    - nss:    UNIQUE sobre lower+trim (case + whitespace insensitive)
--    - ambos:  WHERE NULLIF(COALESCE) ignora vacios/NULL
--
--    Previene duplicados por formato: mismo paciente con cedula
--    "001-1234567-8" vs "00112345678" se detecta como duplicado.
--
-- B. global_patients identity_status 2-enum PROVISIONAL vs VERIFIED
--
--      identity_status IN ('verified','provisional')
--      DEFAULT 'verified'
--
--    Provisional = recepcion creo paciente con datos basicos pero no
--    valido cedula contra documento oficial. Verified = identidad
--    confirmada. Permite workflow "crear ahora, validar despues".
--
-- C. patient_global_links PK COMPUESTA + UNIQUE unilateral 1:1
--
--      PRIMARY KEY (global_patient_id, organization_id)
--      UNIQUE (patient_id)
--
--    PK (global, org) = una fila por (global_patient, org) tuple
--    (1 global en N orgs pero una vez por org).
--    UNIQUE (patient_id) = cada paciente local (patients) pertenece
--    a MAX 1 global = enforza relacion 1:1 local→global.
--
-- D. patient_identity_changes 3-TIPO tracking audit (PATRON NUEVO)
--
--      fields     text[] NOT NULL  (columnas cambiadas)
--      old_values jsonb  NOT NULL  (valores previos)
--      new_values jsonb  NOT NULL  (valores nuevos)
--      reason     text   NOT NULL  (justificacion)
--
--    Patron 3-TIPO tracking: fields enumera que cambio, old/new
--    guardan antes/despues, reason justifica. Mas granular que
--    un simple audit log (sabes exactamente que atributo cambio).
--
-- E. patient_portal_links PARTIAL UNIQUE active (reutiliza patron)
--
--      PARTIAL UNIQUE (patient_id) WHERE revoked_at IS NULL
--
--    Max un portal activo por paciente. Patron ONE-ACTIVE reutilizado
--    (ver PR 19 provider_calendar_feeds + PR 21 glosa_reconsiderations).
--
-- F. patient_portal_links sin CHECK regex SHA-256 (DIFERENCIA)
--
--    token_hash text NOT NULL UNIQUE
--    (sin CHECK de formato)
--
--    Diferencia con provider_calendar_feeds (que si valida regex
--    SHA-256). Ese CHECK aqui queda para validacion en app layer.
--    Si la RPC produce otro formato, no se cae a nivel DB.
--
-- G. patient_notice_settings balance_every 7-90 bounds-check
--
--      balance_every_days integer CHECK (>= 7 AND <= 90)
--      balance_min numeric(12,2) CHECK (>= 0) DEFAULT 500
--      balance_auto boolean DEFAULT false (NO enviar sin consent)
--
--    Avisos saldo pendiente:
--    - balance_every: entre 7 dias (semanal) y 90 (trimestral)
--    - balance_min: no enviar por saldos chicos (default RD$500)
--    - balance_auto: default FALSE (opt-in explicito al modulo)
--
-- H. patient_access_log action 4-enum (vs clinical 17-enum)
--
--      action IN ('ver','crear','editar','usar_registro_universal')
--
--    Mucho mas corto que clinical_access_log (17 valores). 'usar_
--    registro_universal' = marca cuando usuario adjunta paciente
--    existente a nuevo registro (patron cross-org).
--
-- I. patient_portal_requests kind + status 2-enum ambos
--
--      kind   IN ('confirmar','cambio_cita')
--      status IN ('pendiente','atendida')
--
--    Enums simples de 2 valores: 2 tipos de solicitud (confirmar
--    cita, pedir cambio) y 2 estados workflow. handled_by/at/note
--    cierra el ticket.
--
-- J. 6 de 8 tablas DEFINER-only (dominio PII sensible)
--
--    DEFINER-only: global_patients, patient_global_links,
--    patient_identity_changes, patient_notice_settings,
--    patient_portal_links, patient_portal_access,
--    patient_portal_requests (todas con COMMENT exacto).
--
--    Con policy: patient_access_log (1 SELECT) - audit log
--    legible por admins + clients.
--
-- K. IDENTITY bigint ALWAYS en 3 audit logs
--
--    patient_access_log, patient_identity_changes,
--    patient_portal_access: id bigint GENERATED ALWAYS AS IDENTITY.
--    Patron audit log append-only reutilizado.
--
-- L. patient_portal_links views + last_view_at telemetria
--
--      views integer NOT NULL DEFAULT 0
--      last_view_at timestamptz
--
--    Telemetria uso: cuantas veces se abrio el link + ultima
--    vez. Permite detectar links sin uso para invalidarlos.
--
-- M. patient_portal_links expires_at NOT NULL
--
--    Links SIEMPRE tienen vencimiento (no eterno). revoked_at
--    permite revocacion manual antes de expiracion.
--
-- N. patient_portal_links.show_orders flag
--
--      show_orders boolean NOT NULL DEFAULT true
--
--    Permite ocultar ordenes del paciente en el portal si el
--    operador prefiere (ej. ordenes sensibles sin consentimiento
--    del paciente para compartir externamente).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 22 de #360) - no ejecutable '
    'en limpio todavia. Versiona 8 tablas paciente externo + portal. '
    'Ver hallazgos A (UNIQUE CON NORMALIZACION regex cedula/nss, PATRON '
    'NUEVO), C (PK compuesta + UNIQUE unilateral 1:1), D (3-TIPO tracking '
    'fields+old+new jsonb, PATRON NUEVO), E (PARTIAL UNIQUE active) y '
    'J (6/8 DEFINER-only para PII).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.global_patients - identidad cross-org + 2 UNIQUE normalizados
--    (A, B) DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.global_patients (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  full_name       text NOT NULL,
  cedula          text,
  nss             text,
  birth_date      date,
  sex             text,
  phone           text,
  email           text,
  ars_id          uuid,
  member_number   text,
  identity_status text NOT NULL DEFAULT 'verified'::text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  updated_by      uuid DEFAULT auth.uid(),
  CONSTRAINT global_patients_pkey PRIMARY KEY (id),
  CONSTRAINT global_patients_identity_status_check CHECK ((identity_status = ANY (ARRAY['verified'::text, 'provisional'::text]))),
  CONSTRAINT global_patients_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id)
);
CREATE UNIQUE INDEX IF NOT EXISTS global_patients_cedula_uq ON public.global_patients USING btree (regexp_replace(cedula, '\D'::text, ''::text, 'g'::text)) WHERE (NULLIF(regexp_replace(COALESCE(cedula, ''::text), '\D'::text, ''::text, 'g'::text), ''::text) IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS global_patients_nss_uq ON public.global_patients USING btree (lower(TRIM(BOTH FROM nss))) WHERE (NULLIF(TRIM(BOTH FROM COALESCE(nss, ''::text)), ''::text) IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_global_patients_ars_id ON public.global_patients USING btree (ars_id);
ALTER TABLE public.global_patients ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.global_patients IS '[rls: DEFINER-only] Pacientes globales (identidad cross-org). Acceso via RPCs global_patient_* + attach_global_patient. RLS enabled sin policy es intencional (datos PII cross-org).';


-- ============================================================================
-- 2. public.patient_global_links - PK compuesta + UNIQUE 1:1 (C) DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_global_links (
  global_patient_id uuid NOT NULL,
  patient_id        uuid NOT NULL,
  organization_id   uuid NOT NULL,
  linked_at         timestamptz NOT NULL DEFAULT now(),
  linked_by         uuid DEFAULT auth.uid(),
  CONSTRAINT patient_global_links_pkey PRIMARY KEY (global_patient_id, organization_id),
  CONSTRAINT patient_global_links_patient_id_key UNIQUE (patient_id),
  CONSTRAINT patient_global_links_global_patient_id_fkey FOREIGN KEY (global_patient_id) REFERENCES public.global_patients(id) ON DELETE RESTRICT,
  CONSTRAINT patient_global_links_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patient_global_links_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_patient_global_links_organization_id ON public.patient_global_links USING btree (organization_id);
ALTER TABLE public.patient_global_links ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_global_links IS '[rls: DEFINER-only] Links entre paciente de la org y paciente global. Acceso via RPCs global_patient_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 3. public.patient_identity_changes - 3-TIPO tracking audit (D, K) DEFINER
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_identity_changes (
  id                bigint GENERATED ALWAYS AS IDENTITY,
  global_patient_id uuid NOT NULL,
  patient_id        uuid,
  organization_id   uuid,
  user_id           uuid,
  changed_at        timestamptz NOT NULL DEFAULT now(),
  reason            text NOT NULL,
  fields            text[] NOT NULL,
  old_values        jsonb NOT NULL,
  new_values        jsonb NOT NULL,
  CONSTRAINT patient_identity_changes_pkey PRIMARY KEY (id),
  CONSTRAINT patient_identity_changes_global_patient_id_fkey FOREIGN KEY (global_patient_id) REFERENCES public.global_patients(id) ON DELETE RESTRICT,
  CONSTRAINT patient_identity_changes_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE SET NULL,
  CONSTRAINT patient_identity_changes_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_patient_identity_changes_global_patient_id ON public.patient_identity_changes USING btree (global_patient_id);
CREATE INDEX IF NOT EXISTS idx_patient_identity_changes_organization_id ON public.patient_identity_changes USING btree (organization_id);
CREATE INDEX IF NOT EXISTS idx_patient_identity_changes_patient_id ON public.patient_identity_changes USING btree (patient_id);
ALTER TABLE public.patient_identity_changes ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_identity_changes IS '[rls: DEFINER-only] Cambios de identidad de paciente (auditoria). Acceso via RPCs. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 4. public.patient_access_log - action 4-enum + 1 policy SELECT (H, K)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_access_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  patient_id      uuid NOT NULL,
  organization_id uuid NOT NULL,
  user_id         uuid,
  action          text NOT NULL,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT patient_access_log_pkey PRIMARY KEY (id),
  CONSTRAINT patient_access_log_action_check CHECK ((action = ANY (ARRAY['ver'::text, 'crear'::text, 'editar'::text, 'usar_registro_universal'::text]))),
  CONSTRAINT patient_access_log_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patient_access_log_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS patient_access_log_org_ix ON public.patient_access_log USING btree (organization_id, at DESC);
CREATE INDEX IF NOT EXISTS patient_access_log_patient_ix ON public.patient_access_log USING btree (patient_id, at DESC);
ALTER TABLE public.patient_access_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY patient_access_log_select ON public.patient_access_log FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'client'::text]) AS can_orgs)));


-- ============================================================================
-- 5. public.patient_notice_settings - balance_every 7-90 + opt-in (G) DEFINER
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_notice_settings (
  organization_id    uuid NOT NULL,
  portal_in_messages boolean NOT NULL DEFAULT true,
  balance_auto       boolean NOT NULL DEFAULT false,
  balance_min        numeric(12,2) NOT NULL DEFAULT 500,
  balance_every_days integer NOT NULL DEFAULT 15,
  updated_by         uuid,
  updated_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT patient_notice_settings_pkey PRIMARY KEY (organization_id),
  CONSTRAINT patient_notice_settings_balance_every_days_check CHECK (((balance_every_days >= 7) AND (balance_every_days <= 90))),
  CONSTRAINT patient_notice_settings_balance_min_check CHECK ((balance_min >= (0)::numeric)),
  CONSTRAINT patient_notice_settings_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patient_notice_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.patient_notice_settings ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_notice_settings IS '[rls: DEFINER-only] Configuracion de avisos a pacientes por org. Acceso via RPCs. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 6. public.patient_portal_links - token + PARTIAL UNIQ active + views (E,L,M,N)
--    DEFINER-only (token-gated access)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_portal_links (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  patient_id      uuid NOT NULL,
  token_hash      text NOT NULL,
  show_orders     boolean NOT NULL DEFAULT true,
  created_by      uuid NOT NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  expires_at      timestamptz NOT NULL,
  revoked_at      timestamptz,
  revoked_by      uuid,
  views           integer NOT NULL DEFAULT 0,
  last_view_at    timestamptz,
  CONSTRAINT patient_portal_links_pkey PRIMARY KEY (id),
  CONSTRAINT patient_portal_links_token_hash_key UNIQUE (token_hash),
  CONSTRAINT patient_portal_links_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT patient_portal_links_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patient_portal_links_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE CASCADE,
  CONSTRAINT patient_portal_links_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_patient_portal_links_organization_id ON public.patient_portal_links USING btree (organization_id);
CREATE UNIQUE INDEX IF NOT EXISTS patient_portal_links_active_ux ON public.patient_portal_links USING btree (patient_id) WHERE (revoked_at IS NULL);
ALTER TABLE public.patient_portal_links ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_portal_links IS '[rls: DEFINER-only] Portal de pacientes. Acceso via RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';


-- ============================================================================
-- 7. public.patient_portal_access - audit accesos (K) DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_portal_access (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  link_id         uuid NOT NULL,
  organization_id uuid NOT NULL,
  patient_id      uuid NOT NULL,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT patient_portal_access_pkey PRIMARY KEY (id),
  CONSTRAINT patient_portal_access_link_id_fkey FOREIGN KEY (link_id) REFERENCES public.patient_portal_links(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS patient_portal_access_link_ix ON public.patient_portal_access USING btree (link_id, at DESC);
ALTER TABLE public.patient_portal_access ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_portal_access IS '[rls: DEFINER-only] Portal de pacientes. Acceso via RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';


-- ============================================================================
-- 8. public.patient_portal_requests - kind + status 2-enum (I) DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patient_portal_requests (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  patient_id      uuid NOT NULL,
  appointment_id  uuid,
  link_id         uuid,
  kind            text NOT NULL,
  note            text,
  status          text NOT NULL DEFAULT 'pendiente'::text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  handled_by      uuid,
  handled_at      timestamptz,
  handled_note    text,
  CONSTRAINT patient_portal_requests_pkey PRIMARY KEY (id),
  CONSTRAINT patient_portal_requests_kind_check CHECK ((kind = ANY (ARRAY['confirmar'::text, 'cambio_cita'::text]))),
  CONSTRAINT patient_portal_requests_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'atendida'::text]))),
  CONSTRAINT patient_portal_requests_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE CASCADE,
  CONSTRAINT patient_portal_requests_handled_by_fkey FOREIGN KEY (handled_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT patient_portal_requests_link_id_fkey FOREIGN KEY (link_id) REFERENCES public.patient_portal_links(id) ON DELETE SET NULL,
  CONSTRAINT patient_portal_requests_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patient_portal_requests_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_patient_portal_requests_appointment_id ON public.patient_portal_requests USING btree (appointment_id);
CREATE INDEX IF NOT EXISTS idx_patient_portal_requests_link_id ON public.patient_portal_requests USING btree (link_id);
CREATE INDEX IF NOT EXISTS idx_patient_portal_requests_patient_id ON public.patient_portal_requests USING btree (patient_id);
CREATE INDEX IF NOT EXISTS patient_portal_requests_org_ix ON public.patient_portal_requests USING btree (organization_id, status, created_at DESC);
ALTER TABLE public.patient_portal_requests ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patient_portal_requests IS '[rls: DEFINER-only] Portal de pacientes. Acceso via RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 22 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 338 objetos versionados
-- (330 anteriores + 8 tablas).
--
-- Siguiente: PR 23 - tariffs extendidos, service_requests, intel+marketing,
-- operaciones, compliance, onboarding+go-live, catalogos auxiliares, e-CF,
-- data quality, insumos, SOFA interno, perf. Luego Pfinal.
