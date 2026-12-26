-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 7 tablas de inbox, mensajes
--                   y notificaciones ya estan aplicadas alli; este
--                   archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 17b - inbox + notif
--                   (cierra PR 17).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 17b DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270120000000_core_domain_inbox_notifications_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 17b - inbox + notificaciones)
--
-- QUE ES ESTO
-- -----------
-- 7 tablas del sistema de INBOX staff SOFA (asignaciones, ausencias,
-- cierre diario, params), MENSAJES operativos (WhatsApp/SMS a medicos
-- y pacientes) y NOTIFICACIONES in-app.
--
-- 7 TABLAS:
--   inbox_params (6) DEFINER       - params operaciones
--   inbox_assignments (10) DEFINER - asignaciones con PARTIAL UNIQUE
--   inbox_absences (9) DEFINER     - ausencias con backup
--   inbox_daily_close (11) DEFINER - cierre diario por task_type
--   message_queue (15)             - cola mensajes WhatsApp/SMS
--   notifications (7)              - notificaciones in-app
--   provider_message_settings (11) - config 3-subsistema
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. inbox_* todas DEFINER-only con mismo COMMENT
--
--    4 tablas (params, assignments, absences, daily_close) tienen
--    RLS enabled sin policies. Acceso via RPCs inbox_* con guarda
--    app.is_staff(). El COMMENT:
--
--      [rls: DEFINER-only] Inbox de staff SOFA (asignaciones,
--      ausencias, cierre diario, params). Acceso via RPCs inbox_*
--      con guarda app.is_staff(). RLS enabled sin policy es
--      intencional.
--
--    Razon: inbox es herramienta interna solo staff. Nunca se expone
--    a clientes aunque sean admin de su org.
--
-- B. inbox_assignments PARTIAL UNIQUE con COALESCE sentinel '*'
--
--      CREATE UNIQUE INDEX inbox_assignments_one_active_uidx
--        ON inbox_assignments (organization_id, COALESCE(task_type, '*'))
--        WHERE is_active
--
--    Patron COALESCE sentinel: task_type NULL se trata como '*' para
--    UNIQUE. Permite "una asignacion general" (task_type NULL = '*')
--    + "una por cada tipo especifico". Previene conflictos NULL en
--    UNIQUE (dos NULLs son distintos por default).
--
-- C. inbox_absences limites estrictos
--
--      CHECK (ends_on >= starts_on)
--      CHECK ((ends_on - starts_on) <= 180)
--      CHECK (backup_id IS NULL OR backup_id <> user_id)
--
--    Maximo 180 dias de ausencia (6 meses). Backup no puede ser uno
--    mismo (anti-self-backup). Note length 300 chars.
--
-- D. inbox_daily_close invariante matematico
--
--      CHECK (overdue_tasks <= open_tasks)
--
--    No pueden haber mas vencidas que abiertas. Invariante integridad.
--
-- E. inbox_daily_close assignee_name snapshot
--
--    Preserva el nombre del asignado al cierre (snapshot). Si cambia
--    nombre despues, el reporte historico mantiene el original.
--    Patron auditoria.
--
-- F. inbox_assignments task_type 4-enum nullable
--
--      task_type = ANY (ARRAY[
--        'captura_incompleta', 'lote_por_radicar',
--        'glosa_responder', 'cobro_escalar'
--      ])
--
--    NULL = asignacion general sin tipo especifico.
--
-- G. inbox_assignments soft-end pattern
--
--      ended_at timestamptz, ended_by uuid
--      is_active boolean DEFAULT true
--
--    Soft-end: en vez de DELETE, marca is_active=false + ended_at/by.
--    Preserva historial.
--
-- H. message_queue kind 7-enum operativo
--
--      kind = ANY (ARRAY[
--        'resumen_semanal', 'recordatorio_cita', 'seguimiento_cita',
--        'control_pendiente', 'reprogramar_cita', 'cobro_pendiente',
--        'agenda_medico'
--      ])
--
--    7 tipos de mensaje operativo. Destinatario y canal varian:
--      - resumen_semanal, agenda_medico -> medico
--      - resto -> paciente
--
-- I. message_queue 5 PARTIAL UNIQUE dedupe fino por kind
--
--      - agenda_medico_uq: (provider_id, scheduled_for) WHERE kind='agenda_medico'
--      - resumen_uq:       (provider_id, scheduled_for) WHERE kind='resumen_semanal'
--      - cita_uq:          (appointment_id, kind) WHERE kind='recordatorio_cita'
--      - reprogramar_uq:   (appointment_id, kind) WHERE kind='reprogramar_cita'
--      - seguimiento_uq:   (appointment_id, kind) WHERE kind='seguimiento_cita'
--
--    Dedupe granular: cada tipo de mensaje tiene su propia regla de
--    unicidad. Un mismo appointment no recibe dos recordatorios, un
--    medico no recibe dos agendas el mismo dia, etc.
--
-- J. message_queue 2 policies con split por kind
--
--    - message_queue_clinica_propio ALL: visibilidad por provider
--    - message_queue_select SELECT TO PUBLIC: split por kind:
--        - kinds operativos (cita/control/cobro/reprogramar/agenda):
--          consultorio_access + capturer_can('whatsapp')
--        - kind resumen_semanal: can_orgs con 7 roles (super_admin,
--          admin, client, assistant, operations, glosas, auditor)
--
--    Primera vez que se ve split por kind dentro de policy. Patron
--    para tabla "tipos mixtos" con permisos distintos.
--
-- K. message_queue status 3-enum con 'omitido' terminal
--
--      status = ANY (ARRAY['pendiente', 'enviado', 'omitido'])
--
--    'omitido' = no se envio por razon valida (paciente sin telefono,
--    opt-out, etc.). Estado terminal distinto a 'fallido'.
--
-- L. notifications PARTIAL INDEX unread (query pattern comun)
--
--      CREATE INDEX notifications_user_idx
--        ON notifications (user_id, created_at DESC) WHERE read_at IS NULL
--
--    Indice pequeno para UI "mis no leidas" (query mas frecuente).
--
-- M. notifications policies self-only
--
--      USING (user_id = auth.uid())
--
--    Clasico: cada usuario solo ve sus propias notifications.
--
-- N. provider_message_settings 3 subsistemas independientes
--
--    Cada provider puede activar/configurar:
--      - followup:  mensaje post-consulta (dias 1-14, texto 10-600)
--      - control:   recordatorio chequeo (meses 1-24)
--      - noshow:    mensaje a quien no asistio
--
--    Cada subsistema con enabled + text + parametro de tiempo.
--    Flexibilidad maxima por medico.
--
-- O. provider_message_settings PK=provider_id (uno por medico)
--
--    PK en la referencia (no id surrogate). Patron catalogo lookup
--    1-a-1 con providers.
--
-- P. inbox_params limites defensivos operaciones
--
--      collection_grace_days 0-30
--      soon_days 0-10
--      high_amount >= 0
--
--    Parametros para "alertar cobro tras N dias", "mostrar 'vence
--    pronto' si quedan <= M dias", "destacar monto si >= X".
--
-- Q. message_queue FKs a 4 entidades CASCADE
--
--    patients, providers, appointments, organizations (todas CASCADE).
--    Si se borra el appointment, todos los mensajes relacionados se
--    borran. Simplifica housekeeping.
--
-- R. message_queue has_portal_link bool
--
--    Flag para indicar si el mensaje incluye link al portal del
--    paciente. UX relevante para medir conversion de clicks.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 17b de #360) - no ejecutable '
    'en limpio todavia. Versiona 7 tablas inbox + mensajes + notif. '
    'Cierra PR 17. Ver hallazgos A (inbox DEFINER-only), B (COALESCE '
    'sentinel UNIQUE), I (5 PARTIAL UNIQUE dedupe por kind) y J '
    '(policy split por kind).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.inbox_params - params operaciones por operator
--    DEFINER-only (A). Limites defensivos (P). PK=operator_id.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.inbox_params (
  operator_id           uuid NOT NULL,
  collection_grace_days smallint NOT NULL DEFAULT 5,
  soon_days             smallint NOT NULL DEFAULT 2,
  high_amount           numeric(14,2) NOT NULL DEFAULT 50000,
  updated_at            timestamptz NOT NULL DEFAULT now(),
  updated_by            uuid DEFAULT auth.uid(),
  CONSTRAINT inbox_params_pkey PRIMARY KEY (operator_id),
  CONSTRAINT inbox_params_collection_grace_days_check CHECK (((collection_grace_days >= 0) AND (collection_grace_days <= 30))),
  CONSTRAINT inbox_params_high_amount_check CHECK ((high_amount >= (0)::numeric)),
  CONSTRAINT inbox_params_soon_days_check CHECK (((soon_days >= 0) AND (soon_days <= 10))),
  CONSTRAINT inbox_params_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.inbox_params ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.inbox_params IS '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso via RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';


-- ============================================================================
-- 2. public.inbox_assignments - asignaciones de staff
--    PARTIAL UNIQUE COALESCE sentinel (B). task_type 4-enum nullable (F).
--    Soft-end pattern (G). DEFINER-only (A).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.inbox_assignments (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  task_type       text,
  assignee_id     uuid NOT NULL,
  is_active       boolean NOT NULL DEFAULT true,
  note            text,
  created_by      uuid DEFAULT auth.uid(),
  created_at      timestamptz NOT NULL DEFAULT now(),
  ended_at        timestamptz,
  ended_by        uuid,
  CONSTRAINT inbox_assignments_pkey PRIMARY KEY (id),
  CONSTRAINT inbox_assignments_note_check CHECK (((note IS NULL) OR (length(note) <= 300))),
  CONSTRAINT inbox_assignments_task_type_check CHECK (((task_type IS NULL) OR (task_type = ANY (ARRAY['captura_incompleta'::text, 'lote_por_radicar'::text, 'glosa_responder'::text, 'cobro_escalar'::text])))),
  CONSTRAINT inbox_assignments_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.profiles(id) ON DELETE CASCADE,
  CONSTRAINT inbox_assignments_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS inbox_assignments_assignee_idx ON public.inbox_assignments USING btree (assignee_id) WHERE is_active;
CREATE UNIQUE INDEX IF NOT EXISTS inbox_assignments_one_active_uidx ON public.inbox_assignments USING btree (organization_id, COALESCE(task_type, '*'::text)) WHERE is_active;
ALTER TABLE public.inbox_assignments ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.inbox_assignments IS '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso via RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';


-- ============================================================================
-- 3. public.inbox_absences - ausencias con backup
--    Limites estrictos (C). DEFINER-only (A).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.inbox_absences (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL,
  starts_on  date NOT NULL,
  ends_on    date NOT NULL,
  backup_id  uuid,
  note       text,
  is_active  boolean NOT NULL DEFAULT true,
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inbox_absences_pkey PRIMARY KEY (id),
  CONSTRAINT inbox_absences_check CHECK ((ends_on >= starts_on)),
  CONSTRAINT inbox_absences_check1 CHECK (((ends_on - starts_on) <= 180)),
  CONSTRAINT inbox_absences_check2 CHECK (((backup_id IS NULL) OR (backup_id <> user_id))),
  CONSTRAINT inbox_absences_note_check CHECK (((note IS NULL) OR (length(note) <= 300))),
  CONSTRAINT inbox_absences_backup_id_fkey FOREIGN KEY (backup_id) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT inbox_absences_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS inbox_absences_backup_idx ON public.inbox_absences USING btree (backup_id) WHERE is_active;
CREATE INDEX IF NOT EXISTS inbox_absences_user_idx ON public.inbox_absences USING btree (user_id, starts_on) WHERE is_active;
ALTER TABLE public.inbox_absences ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.inbox_absences IS '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso via RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';


-- ============================================================================
-- 4. public.inbox_daily_close - cierre diario por task_type
--    Invariante matematico (D). assignee_name snapshot (E). DEFINER-only (A).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.inbox_daily_close (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  day             date NOT NULL,
  operator_id     uuid NOT NULL,
  organization_id uuid NOT NULL,
  task_type       text NOT NULL,
  assignee_id     uuid,
  assignee_name   text,
  open_tasks      integer NOT NULL,
  overdue_tasks   integer NOT NULL,
  overdue_amount  numeric(14,2) NOT NULL DEFAULT 0,
  closed_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inbox_daily_close_pkey PRIMARY KEY (id),
  CONSTRAINT inbox_daily_close_check CHECK ((overdue_tasks <= open_tasks)),
  CONSTRAINT inbox_daily_close_open_tasks_check CHECK ((open_tasks >= 0)),
  CONSTRAINT inbox_daily_close_overdue_tasks_check CHECK ((overdue_tasks >= 0)),
  CONSTRAINT inbox_daily_close_task_type_check CHECK ((task_type = ANY (ARRAY['captura_incompleta'::text, 'lote_por_radicar'::text, 'glosa_responder'::text, 'cobro_escalar'::text]))),
  CONSTRAINT inbox_daily_close_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT inbox_daily_close_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_inbox_daily_close_operator_id ON public.inbox_daily_close USING btree (operator_id);
CREATE INDEX IF NOT EXISTS idx_inbox_daily_close_organization_id ON public.inbox_daily_close USING btree (organization_id);
CREATE INDEX IF NOT EXISTS inbox_daily_close_assignee_idx ON public.inbox_daily_close USING btree (assignee_id, day);
CREATE UNIQUE INDEX IF NOT EXISTS inbox_daily_close_uidx ON public.inbox_daily_close USING btree (day, organization_id, task_type);
ALTER TABLE public.inbox_daily_close ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.inbox_daily_close IS '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso via RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';


-- ============================================================================
-- 5. public.message_queue - cola mensajes WhatsApp/SMS
--    kind 7-enum (H). 5 PARTIAL UNIQUE dedupe por kind (I). 2 policies
--    split (J). status 3-enum con 'omitido' (K). has_portal_link (R).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.message_queue (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id  uuid NOT NULL,
  provider_id      uuid,
  kind             text NOT NULL,
  appointment_id   uuid,
  to_phone         text,
  subject          text NOT NULL,
  body             text NOT NULL,
  scheduled_for    date NOT NULL,
  status           text NOT NULL DEFAULT 'pendiente'::text,
  sent_at          timestamptz,
  sent_by          uuid,
  created_at       timestamptz NOT NULL DEFAULT now(),
  patient_id       uuid,
  has_portal_link  boolean NOT NULL DEFAULT false,
  CONSTRAINT message_queue_pkey PRIMARY KEY (id),
  CONSTRAINT message_queue_kind_check CHECK ((kind = ANY (ARRAY['resumen_semanal'::text, 'recordatorio_cita'::text, 'seguimiento_cita'::text, 'control_pendiente'::text, 'reprogramar_cita'::text, 'cobro_pendiente'::text, 'agenda_medico'::text]))),
  CONSTRAINT message_queue_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'enviado'::text, 'omitido'::text]))),
  CONSTRAINT message_queue_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE CASCADE,
  CONSTRAINT message_queue_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT message_queue_patient_id_fkey FOREIGN KEY (patient_id) REFERENCES public.patients(id) ON DELETE CASCADE,
  CONSTRAINT message_queue_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT message_queue_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS message_queue_agenda_medico_uq ON public.message_queue USING btree (provider_id, scheduled_for) WHERE (kind = 'agenda_medico'::text);
CREATE INDEX IF NOT EXISTS message_queue_appointment_idx ON public.message_queue USING btree (appointment_id);
CREATE UNIQUE INDEX IF NOT EXISTS message_queue_cita_uq ON public.message_queue USING btree (appointment_id, kind) WHERE (kind = 'recordatorio_cita'::text);
CREATE INDEX IF NOT EXISTS message_queue_org_idx ON public.message_queue USING btree (organization_id, status, scheduled_for);
CREATE INDEX IF NOT EXISTS message_queue_patient_ix ON public.message_queue USING btree (patient_id) WHERE (patient_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS message_queue_provider_idx ON public.message_queue USING btree (provider_id);
CREATE UNIQUE INDEX IF NOT EXISTS message_queue_reprogramar_uq ON public.message_queue USING btree (appointment_id, kind) WHERE (kind = 'reprogramar_cita'::text);
CREATE UNIQUE INDEX IF NOT EXISTS message_queue_resumen_uq ON public.message_queue USING btree (provider_id, scheduled_for) WHERE (kind = 'resumen_semanal'::text);
CREATE UNIQUE INDEX IF NOT EXISTS message_queue_seguimiento_uq ON public.message_queue USING btree (appointment_id, kind) WHERE (kind = 'seguimiento_cita'::text);
CREATE INDEX IF NOT EXISTS message_queue_sent_by_idx ON public.message_queue USING btree (sent_by);
ALTER TABLE public.message_queue ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.message_queue IS '18-C: cola de mensajes (resumen semanal al médico y recordatorio de cita). Solo se escribe con funciones.';

CREATE POLICY message_queue_clinica_propio ON public.message_queue FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id)))))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id)))));
CREATE POLICY message_queue_select ON public.message_queue FOR SELECT TO PUBLIC
  USING (((kind = ANY (ARRAY['recordatorio_cita'::text, 'seguimiento_cita'::text, 'control_pendiente'::text, 'reprogramar_cita'::text, 'cobro_pendiente'::text, 'agenda_medico'::text])) AND app.consultorio_access(provider_id, false) AND app.capturer_can(provider_id, 'whatsapp'::text)) OR ((kind = 'resumen_semanal'::text) AND (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'client'::text, 'assistant'::text, 'operations'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs))));


-- ============================================================================
-- 6. public.notifications - notificaciones in-app simples
--    PARTIAL INDEX unread (L). Policies self-only (M).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.notifications (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL,
  title      text NOT NULL,
  body       text,
  link       text,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at    timestamptz,
  CONSTRAINT notifications_pkey PRIMARY KEY (id),
  CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS notifications_user_idx ON public.notifications USING btree (user_id, created_at DESC) WHERE (read_at IS NULL);
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

CREATE POLICY notifications_select ON public.notifications FOR SELECT TO authenticated
  USING ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY notifications_update ON public.notifications FOR UPDATE TO authenticated
  USING ((user_id = ( SELECT auth.uid() AS uid)))
  WITH CHECK ((user_id = ( SELECT auth.uid() AS uid)));


-- ============================================================================
-- 7. public.provider_message_settings - config 3-subsistema por medico
--    3 subsistemas independientes (N). PK=provider_id (O).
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
  CONSTRAINT provider_message_settings_control_months_chk CHECK (((control_months >= 1) AND (control_months <= 24))),
  CONSTRAINT provider_message_settings_followup_days_check CHECK (((followup_days >= 1) AND (followup_days <= 14))),
  CONSTRAINT provider_message_settings_followup_text_check CHECK (((followup_text IS NULL) OR ((length(TRIM(BOTH FROM followup_text)) >= 10) AND (length(TRIM(BOTH FROM followup_text)) <= 600)))),
  CONSTRAINT provider_message_settings_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT provider_message_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.provider_message_settings ENABLE ROW LEVEL SECURITY;

CREATE POLICY provider_message_settings_select ON public.provider_message_settings FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id, false));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 17b DE ETAPA 02) - CIERRA PR 17 COMPLETO
-- ============================================================================
-- Totales acumulados tras este merge: 278 objetos versionados
-- (271 anteriores + 7 tablas).
--
-- CIERRA PR 17 COMPLETO:
--   PR 17a: 6 tablas sistema correos SOFA (DEFINER-only)
--   PR 17b: 7 tablas inbox + mensajes + notif (este)
--
-- TOTAL PR 17: 13 tablas (correos + inbox + notif).
--
-- Siguiente: PR 18 - dominios menores restantes (clinical_attachments,
-- resto de secundarios).
