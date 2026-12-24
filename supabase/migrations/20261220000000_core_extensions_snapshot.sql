-- aplicada-primero: no aplica, snapshot informativo. Las extensiones ya están
--                   instaladas en producción; este archivo las versiona por
--                   primera vez. Comparte el guard de aborto con el resto de
--                   snapshots del CORE (3.1, 3.2, 3.2.b, 3.3, 3.3.b).
--                   Parte del PR 3.4 del roadmap de #346 (cierre documental).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PASO 3.4 DEL PR 3) — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261220000000_core_extensions_snapshot.sql
-- Fecha de captura: 2026-12-24 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3.4 del roadmap de #346)
--
-- Timestamp anterior al resto de snapshots para que, cuando el guard se
-- remueva en ETAPA 02, las extensiones se instalen antes que cualquier
-- función/tabla que dependa de ellas.
--
-- QUÉ ES ESTO
-- -----------
-- Captura las dos extensiones de las que dependen las 23 funciones y 14
-- tablas del CORE ya versionadas:
--
--   1. pgcrypto  — `gen_random_uuid()` (defaults de PK en varias tablas)
--                   y utilidades cripto (encryption de ancillares)
--   2. pg_trgm   — índice `gin_trgm_ops` sobre service_lines.patient_name
--                   para búsqueda trigram
--
-- Ambas ya están instaladas en producción. Este archivo las versiona para
-- que un `supabase db reset` futuro tenga las dependencias correctas.
--
-- POR QUÉ NO SE EJECUTA TODAVÍA
-- -----------------------------
-- El PR 3 original pretendía dejar el CORE ejecutable en limpio. Durante
-- los pasos 3.3 y 3.3.b descubrimos que el "CORE" semántico que inventariamos
-- en ETAPA 00 (23 funciones + 14 tablas) depende de un conjunto MAYOR que
-- aún no está versionado:
--
--   - 12 tablas de `public` referenciadas por FK desde las tablas CORE
--     (procedures, tariffs, health_centers, claim_statuses, claim_locations,
--      ars, ars_plans, providers, documents, patients, submission_statuses,
--      receptions).
--
--   - 6+ funciones `app.*` referenciadas por policies/comentarios de tablas
--     CORE (i_am_limited_client, client_submission_ok, capturer_any,
--     capturer_submission_ok, client_provider_ok, can_clinical).
--
--   - ~595 funciones adicionales del schema `app` que cubren los dominios
--     de negocio (suscripciones, glosas, reclamaciones, clínica, hospital,
--     email, QA harness, etc.) — ver #357.
--
-- Con solo el 4% del schema `app` versionado, un `db reset` no puede
-- funcionar aunque removamos los guards. Decisión documentada en #346:
-- el `db reset` ejecutable es trabajo de ETAPA 02 (PR 8+), no del PR 3.
--
-- Ver `supabase/migrations/README.md` para el estado completo del
-- inventario y el roadmap ETAPA 02.
-- ============================================================================

-- Guard: aborta antes de ejecutar nada hasta que ETAPA 02 complete el inventario.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-24, paso 3.4 del PR 3) — no ejecutable '
    'en limpio todavía. El CORE requiere ~595 funciones + 12 tablas + '
    'app.can_clinical() adicionales antes de poder correr db reset. Ver '
    '#346 y supabase/migrations/README.md para el roadmap completo.';
end $$;


-- ============================================================================
-- Extensiones del CORE
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
-- Usada por:
--   - gen_random_uuid() en los DEFAULT de:
--       public.organizations.id, profiles.id, organization_users.id,
--       trusted_devices.id, app_settings.id, support_view_sessions.id,
--       service_lines.id, submissions.id, clinical_emergency_access.id
--   - app.* functions (digest, encrypt_iv, decrypt_iv — en el núcleo
--     de 595 funciones no versionadas aún)

CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
-- Usada por:
--   - service_lines.service_lines_patient_trgm_idx
--     (gin (patient_name gin_trgm_ops) para búsqueda trigram)
--   - (en el dominio no versionado) múltiples índices trigram sobre nombres
--     de personas: providers, patients, inbox_threads, etc.


-- ============================================================================
-- FIN DEL SNAPSHOT (PASO 3.4 DEL PR 3)
-- ============================================================================
-- Con este merge, el PR 3 queda cerrado con el CORE semántico versionado:
--
--   2 extensiones (este archivo)
--   23 funciones app.* (3.1, 3.2, 3.2.b)
--   14 tablas public (3.3, 3.3.b)
--   = 39 objetos del CORE bajo versión por primera vez
--
-- Lo que sigue (ETAPA 02, nuevo trayecto):
--   - PR 8+: capturar las 595 funciones de dominio en ~20 PRs por dominio
--   - PR 8+: capturar las 12 tablas de dominio nuevas y ~277 más
--   - PR 8+: remover los 6 guards de aborto en orden topológico correcto
--   - PR 8+: hacer `supabase db reset` ejecutable
