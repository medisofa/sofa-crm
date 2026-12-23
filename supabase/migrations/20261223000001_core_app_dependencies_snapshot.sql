-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   desde producción. Las 6 funciones ya están aplicadas allí; este
--                   archivo las versiona por primera vez. Comparte el guard de aborto
--                   con el paso 1 (migración 20261223_core_app_functions_snapshot.sql).
--                   Parte del PR 3.2 del roadmap de #346.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PASO 2 DEL PR 3) — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261223000001_core_app_dependencies_snapshot.sql
-- Fecha de captura: 2026-12-23 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3.2 del roadmap de #346)
-- Precede: 20261223_core_app_functions_snapshot.sql (paso 1, ya en main — PR #353)
--
-- QUÉ ES ESTO
-- -----------
-- Captura literal de las 6 funciones helper del schema `app` que son
-- dependencias del paso 1 (las 15 funciones del CORE).
--
-- Estas 6 funciones NO llaman a funciones `app.*` más allá de las ya
-- capturadas en el paso 1 (`mfa_ok`). Son autoconsistentes y cierran el
-- grafo de funciones del schema `app` necesarias para el núcleo del
-- modelo de autorización.
--
-- POR QUÉ NO SE EJECUTA TODAVÍA
-- -----------------------------
-- Dependen de tablas de `public` cuya DDL aún no está versionada:
--
--     public.support_view_sessions   (view_as_user)
--     public.clinical_settings       (clinical_mode) ← tabla NUEVA detectada hoy
--     public.organization_users      (is_staff, assistant_providers, capturer_providers, live_capturer_scopes)
--     public.organizations           (is_staff)
--     public.roles                   (is_staff)
--     public.profiles                (is_staff, assistant_providers, capturer_providers, live_capturer_scopes)
--     public.assistant_scopes        (assistant_providers)
--     public.capturer_scopes         (capturer_providers, live_capturer_scopes — también usada como ROW TYPE)
--
-- El paso 3.3 del PR 3 se dedicará a extraer las 13 tablas de public
-- (que ahora suman 14 con clinical_settings — hallazgo nuevo).
--
-- GUARD DE ABORTO
-- ---------------
-- Idéntico al del paso 1: raise exception para prevenir ejecución en
-- limpio. Al completar el PR 3.4 (todas las dependencias + orden final)
-- se eliminarán ambos guards.
--
-- ROL DE CADA FUNCIÓN EN LA RLS
-- -----------------------------
-- 1. app.view_as_user()         : devuelve target_user_id de una support_view
--                                  activa + aprobada + no vencida, o auth.uid().
--                                  CRÍTICO: respetar la cadena de aprobación
--                                  (approved_at, denied_at, expires_at).
-- 2. app.clinical_mode(uuid)    : 'activa' | 'opcional' | 'desactivada' por org.
--                                  Si no hay fila: 'desactivada' (seguro-fail-closed).
-- 3. app.is_staff(text[])       : ¿usuario es staff del operator con MFA fresca?
-- 4. app.assistant_providers()  : providers que el usuario asiste y puede flujar.
-- 5. app.capturer_providers()   : providers que el usuario captura.
-- 6. app.live_capturer_scopes(uuid): scopes activos (con role_code='capturer' y
--                                  perfil activo). Devuelve SETOF capturer_scopes
--                                  como row type → la tabla debe existir antes.
--
-- HALLAZGOS NUEVOS DURANTE LA EXTRACCIÓN
-- --------------------------------------
-- 1. `app.clinical_mode` lee de `public.clinical_settings` → tabla NO
--    documentada en inventario previo. Agrega 1 tabla más al listado
--    de las que falta versionar (el PR 3.3 extraerá 14, no 13).
-- 2. `app.view_as_user` usa un patrón break-glass: al "ver como X" se
--    requiere approved_at, no denied_at y expires_at > now(). Robusto.
-- 3. Las 6 usan `SET search_path TO ''` ← consistente con las 15 del paso 1.
--    Confirma hipótesis: la mitigación de RCE está aplicada uniformemente.
-- 4. `app.assistant_providers` filtra por `role_code = 'asistente'` (español).
--    Confirma el hallazgo del paso 1: unificar roles a 'assistant' rompe RLS.
-- 5. `app.live_capturer_scopes` filtra por `role_code = 'capturer'` (inglés).
--    Así que la RLS usa ambos lenguajes según el rol:
--        'asistente' (es), 'capturer' (en), 'client' (en), 'glosas' (es),
--        'billing' (en), 'super_admin' (en), 'admin' (en), 'auditor' (es/en)
--    Es consistentemente inconsistente. Trabajo de normalización pendiente.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada mientras los pasos 3-4 no estén listos.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-23, paso 3.2 del PR 3) — no ejecutable en '
    'limpio todavía. Faltan 14 tablas de public y el orden final de dependencias. '
    'Ver #346 para el roadmap completo.';
end $$;


-- ============================================================================
-- 1. app.view_as_user() — independiente en funciones app.*
--    (solo depende de public.support_view_sessions)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.view_as_user()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    (select s.target_user_id from public.support_view_sessions s
      where s.actor_id = auth.uid()
        and s.ended_at is null
        and s.expires_at > now()
        and s.target_user_id is not null
        and s.approved_at is not null
        and s.denied_at is null
      order by s.started_at desc limit 1),
    auth.uid());
$function$;


-- ============================================================================
-- 2. app.clinical_mode(uuid) — independiente
--    (solo depende de public.clinical_settings — tabla NUEVA en el inventario)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_mode(p_org uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select mode from public.clinical_settings where organization_id = p_org), 'desactivada');
$function$;


-- ============================================================================
-- 3. app.is_staff(text[]) — depende de app.mfa_ok() (del paso 1)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.is_staff(p_roles text[] DEFAULT NULL::text[])
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return exists (
    select 1 from public.organization_users ou
      join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
      join public.roles r on r.code = ou.role_code and r.is_staff
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
     where ou.user_id = auth.uid() and ou.is_active and app.mfa_ok()
       and (p_roles is null or ou.role_code = any (p_roles)));
end $function$;


-- ============================================================================
-- 4. app.assistant_providers() — depende de app.view_as_user() (anterior)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.assistant_providers()
 RETURNS SETOF uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  select asg.provider_id from public.assistant_scopes asg
    join public.organization_users ou on ou.user_id = asg.user_id and ou.organization_id = asg.organization_id
      and ou.role_code = 'asistente' and ou.is_active
    join public.profiles p on p.id = asg.user_id and p.is_active
   where asg.user_id = app.view_as_user() and asg.can_flow;
end $function$;


-- ============================================================================
-- 5. app.capturer_providers() — depende de app.view_as_user() (anterior)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.capturer_providers()
 RETURNS SETOF uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  select cs.provider_id from public.capturer_scopes cs
    join public.organization_users ou on ou.user_id = cs.user_id and ou.organization_id = cs.organization_id and ou.role_code = 'capturer' and ou.is_active
    join public.profiles p on p.id = cs.user_id and p.is_active
   where cs.user_id = app.view_as_user();
end $function$;


-- ============================================================================
-- 6. app.live_capturer_scopes(uuid) — independiente en funciones app.*
--    Nota: devuelve SETOF public.capturer_scopes (row type → tabla debe existir antes)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.live_capturer_scopes(p_user uuid)
 RETURNS SETOF public.capturer_scopes
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select cs.* from public.capturer_scopes cs
    join public.organization_users ou on ou.user_id = cs.user_id and ou.organization_id = cs.organization_id
         and ou.role_code = 'capturer' and ou.is_active
    join public.profiles p on p.id = cs.user_id and p.is_active
   where cs.user_id = p_user;
$function$;


-- ============================================================================
-- FIN DEL SNAPSHOT (PASO 2 DEL PR 3)
-- ============================================================================
-- Al completar los pasos 3.3 (tablas) y 3.4 (pgcrypto + orden final), se
-- eliminará el guard de aborto de arriba y de la migración 20261223_core_app_functions_snapshot.sql
-- para que `supabase db reset` pueda ejecutar ambas en secuencia.
