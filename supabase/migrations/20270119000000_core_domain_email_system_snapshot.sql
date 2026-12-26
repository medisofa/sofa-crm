-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 6 tablas del sistema de
--                   correos SOFA ya estan aplicadas alli; este archivo
--                   las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 17a - correos SOFA.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 17a DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270119000000_core_domain_email_system_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 17a - correos SOFA)
--
-- QUE ES ESTO
-- -----------
-- 6 tablas del SISTEMA DE CORREOS SOFA. Catalogo de topics y templates
-- versionados, cola idempotente con tracking de aperturas, log 7-evento
-- y preferencias por usuario. Procesado por Edge Function
-- "enviar-correos" + Resend.
--
-- 6 TABLAS (todas DEFINER-only):
--   email_topics (9)      - catalogo topics (PK=code text)
--   email_templates (10)  - templates versionados con "one active"
--   email_settings (8)    - config por operator_id
--   email_preferences (5) - PK compuesta (user_id, topic)
--   email_queue (29)      - cola con worker pattern + tracking
--   email_log (6)         - log 7-evento con IDENTITY bigint
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. Todo DEFINER-only (RLS enabled sin policies)
--
--    Las 6 tablas tienen RLS enabled sin ninguna policy. Acceso exclusivo
--    via RPC email_* + Edge Function "enviar-correos". El COMMENT lo
--    documenta:
--
--      [rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs
--      email_* + Edge Function enviar-correos. RLS enabled sin policy
--      es intencional (contiene templates y cola con datos cross-org).
--
--    Razon: cross-org data (templates compartidos, cola con correos
--    para multiples organizaciones). Un INSERT/SELECT libre expondria
--    correos privados.
--
-- B. email_topics PK=code text sin id
--
--      CREATE TABLE email_topics (
--        code text PRIMARY KEY CHECK (code ~ '^[a-z_]{3,40}$'),
--        ...
--      )
--
--    Catalogo lookup puro. Patron consolidado con habilitation_fees
--    (PR 15a).
--
-- C. email_topics regex `^[a-z_]{3,40}$` snake_case enforced
--
--    Nombres de topic van en snake_case (ej. `glosa_pendiente`,
--    `renovacion_90`). Length 3-40 evita abusos.
--
-- D. email_topics checkeo cruzado (default_frequency in frequencies)
--
--      CHECK (default_frequency = ANY (frequencies))
--      CHECK (can_disable OR default_enabled)
--
--    Primer check cruzado: el default debe estar en la lista de
--    permitidas. Segundo check: si no se puede deshabilitar
--    (can_disable=false), entonces debe venir habilitado por
--    default. No hay "topic desactivado obligatoriamente".
--
-- E. email_templates PARTIAL UNIQUE "one active per code"
--
--      CREATE UNIQUE INDEX email_templates_one_active_uidx
--        ON email_templates (code) WHERE is_active
--
--    Solo UNA version activa por topic a la vez. Permite tener varias
--    versiones historicas (para audit) con una sola "en produccion".
--
-- F. email_templates versioning (code, version) UNIQUE + version >= 1
--
--      UNIQUE (code, version)
--      CHECK (version >= 1)
--
--    Permite actualizar template sin perder historico.
--
-- G. email_queue dedupe_key UNIQUE idempotencia
--
--      dedupe_key text UNIQUE
--      CHECK (length(dedupe_key) <= 200)
--
--    Encolar dos veces el mismo correo (mismo dedupe_key) hace
--    CONFLICT. Patron idempotencia de envios.
--
-- H. email_queue anti-header-injection
--
--      CHECK (subject !~ '[\r\n]')
--
--    El subject no puede contener CR/LF. Previene SMTP header injection
--    cuando el subject viene de datos de usuario.
--
-- I. email_queue email regex + length 254 (RFC 5321)
--
--      CHECK (recipient_email ~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$'
--             AND length(recipient_email) <= 254)
--
--    Validacion de correo con TLD minimo 2 chars. Length 254 es el
--    maximo permitido por RFC 5321.
--
-- J. email_queue worker pattern (scheduled_for + locked_at + partial)
--
--      CREATE INDEX email_queue_work_idx ON email_queue
--        (scheduled_for) WHERE status IN ('pendiente', 'enviando')
--
--    PARTIAL INDEX solo filas pendientes/enviando. Worker hace
--    SELECT ... FOR UPDATE SKIP LOCKED WHERE scheduled_for <= now()
--    ordenando por scheduled_for. Indice pequeno aun con millones de
--    correos enviados.
--
-- K. email_queue open tracking (open_token UNIQUE + open_count)
--
--      open_token uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE
--      open_count integer DEFAULT 0
--      opened_at timestamptz
--
--    Pixel de tracking: la Edge Function inserta en el HTML una
--    imagen 1x1 con el open_token. Al cargarse, incrementa open_count.
--    opened_at = primera apertura.
--
-- L. email_queue Resend integration
--
--      provider text
--      provider_message_id text  CHECK length <= 200
--
--    provider dice "resend", provider_message_id es el id que Resend
--    devuelve al encolar. Permite rastrear deliveries y webhook events.
--
-- M. email_queue flags criticos
--
--      is_critical boolean DEFAULT false
--      track_opens boolean DEFAULT false
--
--    is_critical=true no respeta preferences del usuario (correos
--    obligatorios como password reset). track_opens es config por
--    envio.
--
-- N. email_log event 7-enum rico
--
--      event IN ('encolado', 'enviando', 'enviado', 'fallido',
--                'reintento', 'cancelado', 'abierto')
--
--    Log mas granular que el status 5-enum de queue. Captura
--    "reintento" (nuevo attempt tras fail) y "abierto" (tracking pixel).
--
-- O. email_log id bigint GENERATED ALWAYS AS IDENTITY
--
--    attidentity='a' (ALWAYS). Patron diferente a hospital_report_log
--    (que usa sequence explicita con OWNED BY). Mas moderno (SQL:2003).
--
-- P. email_settings PK=operator_id (uno por org)
--
--    Config de envio por organizacion operadora (SOFA gestora). Sin
--    organization_id separado = la config aplica a correos que SOFA
--    envia desde esa org.
--
-- Q. email_settings limites defensivos
--
--      backoff_minutes 1-240 (max 4h entre reintentos)
--      max_attempts 1-10
--      glosa_days_ahead 1-14
--
-- R. email_preferences PK compuesta (user_id, topic)
--
--    Un usuario puede tener preferencia distinta por cada topic.
--    Nullable frequency = override del default.
--
-- S. email_settings col 7 DROPPED (gap evolucion)
--
--    pg_attribute llega a 9, activas 8. Columna 7 dropped sin migracion.
--
-- T. email_log actor default auth.uid()
--
--    Quien encola el correo queda registrado. Util para auditar quien
--    disparo el envio.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 17a de #360) - no ejecutable '
    'en limpio todavia. Versiona 6 tablas del sistema de correos SOFA. '
    'Todas DEFINER-only (acceso solo via RPCs + Edge Function). Ver '
    'hallazgos A (DEFINER-only cross-org), E (one active template), '
    'G (dedupe_key idempotencia), H (anti-header-injection), J (worker '
    'pattern con partial index) y O (IDENTITY bigint).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.email_topics - catalogo topics
--    PK=code text (B). regex snake_case (C). checks cruzados (D).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_topics (
  code              text NOT NULL,
  label             text NOT NULL,
  description       text NOT NULL,
  default_enabled   boolean NOT NULL,
  default_frequency text NOT NULL,
  frequencies       text[] NOT NULL,
  can_disable       boolean NOT NULL DEFAULT true,
  audience          text[],
  sort_order        smallint NOT NULL DEFAULT 0,
  CONSTRAINT email_topics_pkey PRIMARY KEY (code),
  CONSTRAINT email_topics_check CHECK ((default_frequency = ANY (frequencies))),
  CONSTRAINT email_topics_check1 CHECK ((can_disable OR default_enabled)),
  CONSTRAINT email_topics_code_check CHECK ((code ~ '^[a-z_]{3,40}$'::text))
);
ALTER TABLE public.email_topics ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_topics IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- 2. public.email_templates - templates versionados
--    PARTIAL UNIQUE one active (E). versioning (F). length defensivos.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_templates (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  code       text NOT NULL,
  version    integer NOT NULL,
  subject    text NOT NULL,
  body_html  text NOT NULL,
  body_text  text NOT NULL,
  is_active  boolean NOT NULL DEFAULT false,
  note       text,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT email_templates_pkey PRIMARY KEY (id),
  CONSTRAINT email_templates_code_version_key UNIQUE (code, version),
  CONSTRAINT email_templates_body_html_check CHECK (((length(body_html) >= 20) AND (length(body_html) <= 20000))),
  CONSTRAINT email_templates_body_text_check CHECK (((length(body_text) >= 20) AND (length(body_text) <= 10000))),
  CONSTRAINT email_templates_note_check CHECK (((note IS NULL) OR (length(note) <= 300))),
  CONSTRAINT email_templates_subject_check CHECK (((length(subject) >= 1) AND (length(subject) <= 150))),
  CONSTRAINT email_templates_version_check CHECK ((version >= 1)),
  CONSTRAINT email_templates_code_fkey FOREIGN KEY (code) REFERENCES public.email_topics(code) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS email_templates_one_active_uidx ON public.email_templates USING btree (code) WHERE is_active;
ALTER TABLE public.email_templates ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_templates IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- 3. public.email_settings - config por operator
--    PK=operator_id (P). Limites defensivos (Q). col 7 DROPPED (S).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_settings (
  operator_id      uuid NOT NULL,
  enabled          boolean NOT NULL DEFAULT false,
  track_opens      boolean NOT NULL DEFAULT false,
  max_attempts     smallint NOT NULL DEFAULT 3,
  backoff_minutes  smallint NOT NULL DEFAULT 15,
  glosa_days_ahead smallint NOT NULL DEFAULT 3,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  updated_by       uuid DEFAULT auth.uid(),
  CONSTRAINT email_settings_pkey PRIMARY KEY (operator_id),
  CONSTRAINT email_settings_backoff_minutes_check CHECK (((backoff_minutes >= 1) AND (backoff_minutes <= 240))),
  CONSTRAINT email_settings_glosa_days_ahead_check CHECK (((glosa_days_ahead >= 1) AND (glosa_days_ahead <= 14))),
  CONSTRAINT email_settings_max_attempts_check CHECK (((max_attempts >= 1) AND (max_attempts <= 10))),
  CONSTRAINT email_settings_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.email_settings ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_settings IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- 4. public.email_preferences - preferencias por usuario/topic
--    PK compuesta (R).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_preferences (
  user_id    uuid NOT NULL,
  topic      text NOT NULL,
  enabled    boolean NOT NULL,
  frequency  text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT email_preferences_pkey PRIMARY KEY (user_id, topic),
  CONSTRAINT email_preferences_topic_fkey FOREIGN KEY (topic) REFERENCES public.email_topics(code) ON DELETE CASCADE,
  CONSTRAINT email_preferences_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
ALTER TABLE public.email_preferences ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_preferences IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- 5. public.email_queue - cola con worker pattern + tracking
--    dedupe_key (G). anti-header-injection (H). email regex 254 (I).
--    worker pattern partial (J). open tracking (K). Resend (L).
--    is_critical flag (M).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_queue (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id         uuid,
  organization_id     uuid,
  topic               text NOT NULL,
  template_code       text NOT NULL,
  template_version    integer NOT NULL,
  recipient_id        uuid,
  recipient_email     text NOT NULL,
  recipient_name      text,
  subject             text NOT NULL,
  body_html           text NOT NULL,
  body_text           text NOT NULL,
  status              text NOT NULL DEFAULT 'pendiente'::text,
  attempts            smallint NOT NULL DEFAULT 0,
  max_attempts        smallint NOT NULL DEFAULT 3,
  last_error          text,
  scheduled_for       timestamptz NOT NULL DEFAULT now(),
  locked_at           timestamptz,
  sent_at             timestamptz,
  provider            text,
  provider_message_id text,
  dedupe_key          text,
  is_critical         boolean NOT NULL DEFAULT false,
  track_opens         boolean NOT NULL DEFAULT false,
  open_token          uuid NOT NULL DEFAULT gen_random_uuid(),
  opened_at           timestamptz,
  open_count          integer NOT NULL DEFAULT 0,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT email_queue_pkey PRIMARY KEY (id),
  CONSTRAINT email_queue_dedupe_key_key UNIQUE (dedupe_key),
  CONSTRAINT email_queue_attempts_check CHECK ((attempts >= 0)),
  CONSTRAINT email_queue_body_html_check CHECK ((length(body_html) <= 200000)),
  CONSTRAINT email_queue_body_text_check CHECK ((length(body_text) <= 100000)),
  CONSTRAINT email_queue_dedupe_key_check CHECK (((dedupe_key IS NULL) OR (length(dedupe_key) <= 200))),
  CONSTRAINT email_queue_last_error_check CHECK (((last_error IS NULL) OR (length(last_error) <= 500))),
  CONSTRAINT email_queue_max_attempts_check CHECK (((max_attempts >= 1) AND (max_attempts <= 10))),
  CONSTRAINT email_queue_provider_message_id_check CHECK (((provider_message_id IS NULL) OR (length(provider_message_id) <= 200))),
  CONSTRAINT email_queue_recipient_email_check CHECK (((recipient_email ~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$'::text) AND (length(recipient_email) <= 254))),
  CONSTRAINT email_queue_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'enviando'::text, 'enviado'::text, 'fallido'::text, 'cancelado'::text]))),
  CONSTRAINT email_queue_subject_check CHECK ((((length(subject) >= 1) AND (length(subject) <= 200)) AND (subject !~ '[\r\n]'::text))),
  CONSTRAINT email_queue_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE SET NULL,
  CONSTRAINT email_queue_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE SET NULL,
  CONSTRAINT email_queue_recipient_id_fkey FOREIGN KEY (recipient_id) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT email_queue_topic_fkey FOREIGN KEY (topic) REFERENCES public.email_topics(code)
);
CREATE INDEX IF NOT EXISTS email_queue_operator_idx ON public.email_queue USING btree (operator_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS email_queue_recipient_idx ON public.email_queue USING btree (recipient_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS email_queue_token_uidx ON public.email_queue USING btree (open_token);
CREATE INDEX IF NOT EXISTS email_queue_work_idx ON public.email_queue USING btree (scheduled_for) WHERE (status = ANY (ARRAY['pendiente'::text, 'enviando'::text]));
CREATE INDEX IF NOT EXISTS idx_email_queue_organization_id ON public.email_queue USING btree (organization_id);
ALTER TABLE public.email_queue ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_queue IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- 6. public.email_log - log 7-evento
--    event 7-enum (N). id bigint IDENTITY ALWAYS (O). actor (T).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.email_log (
  id       bigint GENERATED ALWAYS AS IDENTITY,
  queue_id uuid NOT NULL,
  event    text NOT NULL,
  detail   text,
  actor    uuid DEFAULT auth.uid(),
  at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT email_log_pkey PRIMARY KEY (id),
  CONSTRAINT email_log_detail_check CHECK (((detail IS NULL) OR (length(detail) <= 500))),
  CONSTRAINT email_log_event_check CHECK ((event = ANY (ARRAY['encolado'::text, 'enviando'::text, 'enviado'::text, 'fallido'::text, 'reintento'::text, 'cancelado'::text, 'abierto'::text]))),
  CONSTRAINT email_log_queue_id_fkey FOREIGN KEY (queue_id) REFERENCES public.email_queue(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS email_log_queue_idx ON public.email_log USING btree (queue_id, id);
ALTER TABLE public.email_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.email_log IS '[rls: DEFINER-only] Sistema de correos SOFA. Acceso via RPCs email_* + Edge Function enviar-correos. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 17a DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 271 objetos versionados
-- (265 anteriores + 6 tablas).
--
-- Siguiente: PR 17b - inbox + notifications + message_queue (7 tablas)
-- para cerrar PR 17.
