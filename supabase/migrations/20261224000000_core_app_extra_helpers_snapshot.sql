-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   desde producción. Las 2 funciones ya están aplicadas allí; este
--                   archivo las versiona por primera vez. Comparte el guard de aborto
--                   con los pasos 3.1, 3.2 y 3.3.
--                   Parte del PR 3.2.b del roadmap de #346 (correctivo).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PASO 3.2.b DEL PR 3) — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261224000000_core_app_extra_helpers_snapshot.sql
-- Fecha de captura: 2026-12-24 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3.2.b del roadmap de #346)
-- Precede:
--   20261223_core_app_functions_snapshot.sql       (paso 3.1, en main — PR #353)
--   20261223000001_core_app_dependencies_snapshot.sql (paso 3.2, en main — PR #354)
--   20261223000002_core_public_tables_snapshot.sql    (paso 3.3, en main — PR #356)
--
-- QUÉ ES ESTO
-- -----------
-- Captura las 2 funciones `app.*` adicionales detectadas durante el paso 3.3
-- (en las RLS policies de las 7 tablas CORE) que no estaban en los pasos
-- 3.1 ni 3.2. Son autoconsistentes: no llaman a funciones `app.*` más allá
-- de las ya versionadas (`app.mfa_ok`).
--
--   1. app.is_active_user()                 — alineado con is_staff pero sin
--                                              filtro por operator: perfil activo
--                                              + no must_change_password + MFA ok
--   2. app.can_operator(uuid, text[])       — equivalente de is_staff pero
--                                              filtrado por operator específico
--                                              (p_roles con DEFAULT NULL)
--
-- CORRECCIÓN A MI HALLAZGO DEL PR 3.3
-- -----------------------------------
-- En el PR 3.3 reporté "3 funciones nuevas" (is_active_user, can_operator en
-- 2 sobrecargas). Al extraer vi que `app.can_operator` es UNA sola función
-- con firma `(p_operator uuid, p_roles text[] DEFAULT NULL::text[])`. Las
-- policies la llaman con 1 o 2 argumentos pero es la misma función.
--
-- El conteo correcto del núcleo de autorización es:
--   21 (pasos 3.1 + 3.2) + 2 (este paso) = 23 funciones
--
-- ============================================================================
-- HALLAZGO MAYOR (requiere decisión de Gustavo y replanteo de ETAPA 02)
-- ============================================================================
--
-- El schema `app` tiene **618 funciones en total** en producción, según
-- `SELECT count(*) FROM pg_proc WHERE pronamespace='app'::regnamespace`.
--
-- Los pasos 3.1 + 3.2 + 3.2.b (este) + 3.3 capturan solo el **núcleo de
-- autorización** (23 funciones + 7 tablas). Faltan ~595 funciones del
-- schema `app` que cubren el resto del dominio de SOFA:
--
--   ~120 funciones `qa_run_tests_*`     (harness de QA interno en Postgres)
--    ~45 funciones `sub_*`              (motor de suscripciones y facturación)
--    ~25 funciones `email_*`            (motor de correos operacionales)
--    ~20 funciones `hospital_*`         (reporte de hospitalización)
--    ~20 funciones `tariff_*`           (motor de tarifas y correcciones)
--    ~15 funciones `glosa_*`/`pm_*`     (motor de glosas y pagos matched)
--    ~15 funciones `claim_*`            (ciclo de vida de reclamaciones)
--    ~15 funciones `clinical_*`         (historia clínica cifrada)
--    ~12 funciones `hab_*`/`habilitation_*` (habilitación MISPAS)
--    ~10 funciones `golive_*`           (onboarding de clientes nuevos)
--    ~10 funciones `plan_*`             (planes y limits)
--    ~10 funciones `recon_*`            (reconsideración de glosas)
--    ~10 funciones `opening_history_*`  (historia de aperturas)
--    ~10 funciones `preaudit_*`         (pre-auditoría de reclamaciones)
--     ~8 funciones `intake_*`           (intake de solicitudes)
--     ~8 funciones `bank_*`             (conciliación bancaria)
--     ~8 funciones `capturer_*`         (reglas del rol capturer)
--     ~8 funciones `dossier_*`          (expediente de reclamación)
--     ~8 funciones `dq_*`               (Data Quality enforcement)
--     ~8 funciones `ecf_*`              (eCF - Comprobante Fiscal Electrónico)
--     ~8 funciones `inbox_*`            (bandeja de entrada)
--     ~8 funciones `perf_*`             (auto-mantenimiento de índices)
--       y ~200 funciones varias (utilidades, guards de triggers, calendario,
--                                portal paciente, agenda, cumplimiento)
--
-- REPLANTEO DEL ROADMAP (propuesto para discusión)
-- ------------------------------------------------
-- El PR 3 original pretendía "versionar el CORE". Con las 23 funciones + 7
-- tablas CORE ya está. Lo que falta no es completar el PR 3, es abrir un
-- nuevo trayecto: **PR 8+** ("Versionar el schema `app` completo") que
-- categorice las 595 restantes por dominio funcional y las capture en
-- grupos de 15-30 funciones por PR, para que sean revisables.
--
-- NO es trabajo de 1 sesión. Es ~20 PRs más, uno por dominio funcional.
-- Priorización sugerida:
--   P0: qa_run_tests_* (harness interno — puede detectar regresiones)
--   P1: handle_new_user() + bootstrap_super_admin() (triggers críticos de
--        onboarding sin los cuales un repo nuevo no funciona)
--   P2: guards de trigger (`guard_*`, ~25 funciones): protegen integridad
--        de datos al INSERT/UPDATE/DELETE
--   P3: motor de suscripciones (`sub_*`): revenue
--   P4: motor de glosas (`glosa_*`, `pm_*`): core del valor diferencial
--   P5: resto del dominio
--
-- HALLAZGOS MENORES DE ESTA EXTRACCIÓN
-- ------------------------------------
-- 1. 🔑 `is_active_user` tiene la condición "no password temporal pendiente".
--    Alineado con `is_staff`. Semánticamente: "usuario activo que ya
--    completó su onboarding de seguridad y tiene MFA cuando se exige".
--    Documentar en `AGENTS.md` o `CLAUDE.md`.
--
-- 2. 🔑 `can_operator` es el GEMELO de `can` pero contra el SOFA-operator
--    directamente, sin pasar por `role_for_org` ni cadenas de membresía.
--    Se usa para operaciones administrativas del propio SOFA (crear
--    orgs client, editar app_settings).
--
-- 3. ⚠ `app.handle_new_user()` (en la lista no capturada) es casi con
--    certeza un trigger sobre `auth.users AFTER INSERT` que crea el
--    perfil. Sin versionarlo, un reset de dev da perfiles huérfanos.
--    Priorizar para el P1 del replanteo.
--
-- 4. ⚠ Hay 3 funciones `app._test_*` (internas de test): `_test_uid()`,
--    `_test_visible_org_ids_sql()`, `_test_branch2()`. Son usadas por
--    `app.qa_run_tests_*`. Revisar que no se puedan ejecutar desde
--    anon o authenticated por error.
--
-- 5. ⚠ `app.bootstrap_super_admin(email text, full_name text)` existe
--    en prod. Sin versionarlo, un entorno nuevo no tiene cómo crear
--    el primer super_admin. Priorizar para el P1.
-- ============================================================================

-- Guard: aborta antes de ejecutar nada mientras los pasos 3.3.b y 3.4 no
-- estén listos.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-24, paso 3.2.b del PR 3) — no ejecutable '
    'en limpio todavía. Ver #346 para el roadmap completo y hallazgo de las '
    '595 funciones app.* todavía no versionadas.';
end $$;


-- ============================================================================
-- 1. app.is_active_user()
--
--    Dependencias:
--      - public.profiles (versionado en paso 3.3, #356)
--      - app.mfa_ok() (versionado en paso 3.1, #353)
--
--    Usado por: policy roles_select
--
--    Semántica: "este usuario puede ver cosas que requieren un perfil
--    saneado": is_active + no must_change_password + MFA fresca cuando el
--    operator lo requiere.
-- ============================================================================
CREATE OR REPLACE FUNCTION app.is_active_user()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Alineado con is_staff: además de p.is_active, exige que no haya password temporal
  -- pendiente de resetear y que la sesión tenga MFA cuando el proyecto lo requiere.
  return exists (
    select 1 from public.profiles p
     where p.id = auth.uid()
       and p.is_active
       and not coalesce(p.must_change_password, false)
  ) and app.mfa_ok();
end $function$;


-- ============================================================================
-- 2. app.can_operator(uuid, text[])
--
--    Dependencias:
--      - public.organization_users, organizations, roles, profiles
--        (todas versionadas en paso 3.3, #356)
--      - app.mfa_ok() (versionado en paso 3.1, #353)
--
--    Usado por: policies organizations_insert/update, app_settings_*
--
--    Semántica: ¿el usuario es staff del operator `p_operator` con rol en
--    `p_roles` (si p_roles is null, cualquier rol staff), MFA fresca y
--    perfil saneado?
--
--    Nota: el DEFAULT NULL::text[] permite llamarla con 1 argumento para
--    "cualquier rol staff del operator", o con 2 para "roles específicos".
-- ============================================================================
CREATE OR REPLACE FUNCTION app.can_operator(p_operator uuid, p_roles text[] DEFAULT NULL::text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.organization_users ou
      join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
      join public.roles r on r.code = ou.role_code and r.is_staff
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
     where ou.organization_id = p_operator and ou.user_id = auth.uid() and ou.is_active
       and (p_roles is null or ou.role_code = any (p_roles))
       and app.mfa_ok());
$function$;


-- ============================================================================
-- FIN DEL SNAPSHOT (PASO 3.2.b DEL PR 3)
-- ============================================================================
-- Con este merge, el núcleo de autorización de SOFA queda completo en 23
-- funciones + 7 tablas. Lo que queda del PR 3 original:
--
--   3.3.b: 7 tablas restantes del dominio (assistant_scopes, capturer_scopes,
--          service_lines, staff_client_access, submissions,
--          clinical_emergency_access, clinical_settings).
--   3.4:   pgcrypto + orden topológico final + remover los 4 guards de aborto
--          (snapshot 3.1, 3.2, 3.2.b, 3.3).
--
-- Fuera del PR 3 (nuevo trayecto a discutir): versionar las ~595 funciones
-- restantes del schema `app` en ~20 PRs por dominio funcional.
