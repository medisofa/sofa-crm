-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   desde producción. Las 15 funciones ya están aplicadas allí; este
--                   archivo las versiona por primera vez. El header incluye un
--                   `raise exception` que impide ejecutarlo en limpio mientras no
--                   estén resueltas sus dependencias faltantes (ver bloque siguiente).
--                   Parte del PR 3 del roadmap de #346.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO — NO EJECUTAR EN LIMPIO AÚN
-- ============================================================================
--
-- Archivo: 20261223_core_app_functions_snapshot.sql
-- Fecha de captura: 2026-12-23 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 01, PR 3 del roadmap de #346)
--
-- QUÉ ES ESTO
-- -----------
-- Snapshot literal, extraído con `pg_get_functiondef`, de las 15 funciones
-- helper del schema `app` que conforman el núcleo del modelo de autorización
-- de SOFA. Estas funciones son referenciadas por decenas de políticas RLS
-- en producción pero no estaban versionadas en el repositorio.
--
-- POR QUÉ NO SE EJECUTA TODAVÍA
-- -----------------------------
-- Estas 15 funciones dependen de otras 6 funciones del schema `app` que
-- NO están incluidas aquí (se deben extraer en una próxima iteración):
--
--     app.view_as_user()           -- usada en capturer_org_ids, assistant_org_ids, patient_access
--     app.assistant_providers()    -- usada en assistant_org_ids
--     app.capturer_providers()     -- usada en capturer_org_ids, capturer_line_ok
--     app.is_staff(text[])         -- usada en clinical_role
--     app.clinical_mode(uuid)      -- usada en clinical_role
--     app.live_capturer_scopes(uuid) -- usada en patient_access
--
-- Y referencia 13 tablas de `public` cuya creación debe quedar antes:
--
--     public.assistant_scopes, public.organization_users, public.profiles,
--     public.roles, public.organizations, public.staff_client_access,
--     public.capturer_scopes, public.service_lines, public.submissions,
--     public.app_settings, public.trusted_devices,
--     public.support_view_sessions, public.clinical_emergency_access
--
-- Más la extensión `pgcrypto` (usada por `extensions.digest` en mfa_ok).
--
-- Mientras estas dependencias no estén también versionadas y ordenadas,
-- este archivo NO debe ejecutarse en `supabase db reset`. La migración
-- comienza con un bloque de aborto para evitar ejecución accidental.
-- Cuando el PR 3 complete el dump ordenado, se eliminará ese bloque.
--
-- CÓMO LEER ESTE ARCHIVO
-- ----------------------
-- Las 15 definiciones aparecen ordenadas por sus dependencias internas:
-- lo más abajo depende de lo más arriba. Cada función está envuelta en su
-- propio bloque. El cuerpo es byte-idéntico al que `pg_get_functiondef`
-- devolvió desde producción el 2026-12-23.
--
-- ROL EN LA RLS DE SOFA
-- ---------------------
-- 1.  mfa_ok()          : ¿sesión tiene MFA (aal2) o device trust válido?
-- 2.  mfa_fresh()       : ¿aal2 es fresco para operación sensible?
-- 3.  require_mfa_fresh : raise 42501 si mfa_fresh() = false.
-- 4.  role_for_org      : rol del usuario sobre una org (directo o delegado).
-- 5.  can               : ¿el rol está en el array esperado?
-- 6.  can_orgs          : orgs donde el usuario tiene al menos uno de esos roles.
-- 7.  visible_org_ids   : orgs visibles al usuario (incluye override por support_view).
-- 8.  clinical_role     : rol clínico efectivo (medico / asistente / emergencia).
-- 9.  my_operator_ids   : orgs operador donde el usuario es staff.
-- 10. patient_access    : ¿puede ver pacientes de esa org?
-- 11. capturer_org_ids  : orgs donde captura + providers permitidos.
-- 12. capturer_line_ok  : ¿puede capturar esta línea de reclamación?
-- 13. assistant_org_ids : orgs donde es asistente de uno o más médicos.
-- 14. email_user_orgs   : orgs cuyos correos puede ver (según scope).
-- 15. inbox_user_sees   : ¿puede ver la bandeja de inbox de esa org?
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada mientras el snapshot sea incompleto.
-- Eliminar este bloque en el PR 3 final, cuando el dump completo esté listo.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-23) — no ejecutable en limpio todavía. '
    'Faltan 6 funciones app.* y 13 tablas de dependencia. Ver PR 3 de #346 '
    'para el dump completo. Para re-aplicar estas 15 funciones sobre producción '
    '(que ya las tiene) comenta esta línea bajo tu riesgo.';
end $$;


-- ============================================================================
-- 1. app.mfa_ok() — independiente (depende solo de public.app_settings,
--    public.trusted_devices y extensions.digest)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.mfa_ok()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_require boolean;
  v_aal     text;
  v_token   text;
  v_hash    text;
begin
  select coalesce(bool_or(require_staff_mfa), false) into v_require from public.app_settings;
  if not v_require then return true; end if;

  v_aal := coalesce(auth.jwt()->>'aal', 'aal1');
  if v_aal = 'aal2' then return true; end if;

  begin
    v_token := current_setting('request.headers', true)::jsonb ->> 'x-sofa-trusted-device';
  exception when others then
    v_token := null;
  end;

  if v_token is null or length(v_token) < 40 then return false; end if;
  v_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');

  if exists (
    select 1 from public.trusted_devices td
     where td.user_id = auth.uid()
       and td.device_token_hash = v_hash
       and td.revoked_at is null
       and td.expires_at > now()
  ) then
    begin
      update public.trusted_devices
         set last_seen_at = now()
       where user_id = auth.uid() and device_token_hash = v_hash;
    exception when others then null; end;
    return true;
  end if;

  return false;
end $function$;


-- ============================================================================
-- 2. app.mfa_fresh() — independiente (depende solo de public.app_settings)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.mfa_fresh()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    case
      when auth.uid() is null then true                                  -- pg_cron / postgres
      when not (select coalesce(bool_or(require_staff_mfa), false)
                  from public.app_settings) then true                    -- política desactivada
      else coalesce(auth.jwt()->>'aal','aal1') = 'aal2'                  -- sólo aal2 fresco
    end;
$function$;


-- ============================================================================
-- 3. app.require_mfa_fresh(text) — depende de app.mfa_fresh()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.require_mfa_fresh(p_operation text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not app.mfa_fresh() then
    raise exception 'Esta acción requiere verificación en dos pasos ahora. Confirme su código y vuelva a intentarlo.'
      using errcode = '42501',
            detail  = 'mfa_fresh_required' || case when p_operation is not null then ':' || p_operation else '' end,
            hint    = 'El equipo de confianza evita el código al entrar, pero no lo evita para esta acción.';
  end if;
end $function$;


-- ============================================================================
-- 4. app.role_for_org(uuid) — depende de app.mfa_ok()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.role_for_org(p_org uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid := auth.uid(); v_r text;
begin
  select ou.role_code into v_r
    from public.organization_users ou
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
    join public.roles r0 on r0.code = ou.role_code
   where ou.organization_id = p_org and ou.user_id = v_uid and ou.is_active and (not r0.is_staff or app.mfa_ok());
  if v_r is not null then return v_r; end if;
  select ou.role_code into v_r
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = v_uid and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where c.id = p_org and c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = v_uid and a.client_org_id = c.id) );
  return v_r;
end $function$;


-- ============================================================================
-- 5. app.can(uuid, text[]) — depende de app.role_for_org()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.can(p_org uuid, p_roles text[] DEFAULT NULL::text[])
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_r text;
begin
  if p_org is null then return false; end if;
  v_r := app.role_for_org(p_org);
  if p_roles is null then return v_r is not null; end if;
  return coalesce(v_r = any (p_roles), false);
end $function$;


-- ============================================================================
-- 6. app.can_orgs(text[]) — depende de app.mfa_ok()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.can_orgs(p_roles text[] DEFAULT NULL::text[])
 RETURNS SETOF uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  with directo as (
    select ou.organization_id as org, ou.role_code as role_code
      from public.organization_users ou
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
      join public.roles r0 on r0.code = ou.role_code
     where ou.user_id = auth.uid() and ou.is_active and (not r0.is_staff or app.mfa_ok())
  ), delegado as (
    select c.id as org, ou.role_code as role_code
      from public.organizations c
      join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = auth.uid() and ou.is_active
      join public.roles r    on r.code = ou.role_code and r.is_staff
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
     where c.kind = 'client' and app.mfa_ok()
       and ( ou.role_code in ('super_admin','admin')
             or exists (select 1 from public.staff_client_access a where a.user_id = auth.uid() and a.client_org_id = c.id) )
  )
  select d.org from directo d where p_roles is null or d.role_code = any (p_roles)
  union
  select g.org from delegado g
   where not exists (select 1 from directo d where d.org = g.org)
     and (p_roles is null or g.role_code = any (p_roles))
  ;
end $function$;


-- ============================================================================
-- 7. app.visible_org_ids() — depende de app.mfa_ok() (más public.support_view_sessions)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.visible_org_ids()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with override as (
    select s.target_org_id as id
      from public.support_view_sessions s
     where s.actor_id = auth.uid() and s.ended_at is null and s.started_at > now() - interval '4 hours'
     order by s.started_at desc limit 1
  )
  select id from override
  union all
  select ou.organization_id
    from public.organization_users ou
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
    join public.roles r0 on r0.code = ou.role_code
   where not exists (select 1 from override)
     and ou.user_id = auth.uid() and ou.is_active and ou.role_code not in ('capturer', 'asistente')
     and (not r0.is_staff or app.mfa_ok())
  union
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = auth.uid() and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where not exists (select 1 from override)
     and c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = auth.uid() and a.client_org_id = c.id) );
$function$;


-- ============================================================================
-- 8. app.clinical_role(uuid) — depende de app.role_for_org()
--    ⚠ DEPENDENCIAS FALTANTES: app.clinical_mode(uuid), app.is_staff(text[])
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_role(p_org uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when p_org is null or auth.uid() is null then null
    when app.clinical_mode(p_org) = 'desactivada' then null
    when app.role_for_org(p_org) = 'client' then 'medico'
    when app.role_for_org(p_org) = 'asistente' and exists (
           select 1 from public.assistant_scopes a
            where a.user_id = auth.uid() and a.organization_id = p_org and a.can_hc) then 'asistente'
    when app.is_staff(array['super_admin']) and exists (
           select 1 from public.clinical_emergency_access e
            where e.user_id = auth.uid() and e.organization_id = p_org and e.expires_at > now()) then 'emergencia'
    else null end;
$function$;


-- ============================================================================
-- 9. app.my_operator_ids() — independiente
-- ============================================================================
CREATE OR REPLACE FUNCTION app.my_operator_ids()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select ou.organization_id
  from public.organization_users ou
  join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
  join public.roles r        on r.code = ou.role_code and r.is_staff
  join public.profiles p     on p.id = ou.user_id and p.is_active
  where ou.user_id = auth.uid() and ou.is_active;
$function$;


-- ============================================================================
-- 10. app.patient_access(uuid) — depende de app.can()
--     ⚠ DEPENDENCIAS FALTANTES: app.view_as_user(), app.live_capturer_scopes(uuid)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.patient_access(p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.can(p_org, array['super_admin','admin','client'])
      or exists (select 1 from app.live_capturer_scopes(app.view_as_user()) cs where cs.organization_id = p_org);
$function$;


-- ============================================================================
-- 11. app.capturer_org_ids() — ⚠ DEPENDENCIAS FALTANTES:
--     app.view_as_user(), app.capturer_providers()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.capturer_org_ids()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct cs.organization_id from public.capturer_scopes cs where cs.user_id = app.view_as_user() and cs.provider_id in (select app.capturer_providers())
$function$;


-- ============================================================================
-- 12. app.capturer_line_ok(uuid) — ⚠ DEPENDENCIAS FALTANTES:
--     app.capturer_providers()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.capturer_line_ok(p_line uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.service_lines l join public.submissions s on s.id = l.submission_id
                  where l.id = p_line and s.provider_id in (select app.capturer_providers()))
$function$;


-- ============================================================================
-- 13. app.assistant_org_ids() — ⚠ DEPENDENCIAS FALTANTES:
--     app.view_as_user(), app.assistant_providers()
-- ============================================================================
CREATE OR REPLACE FUNCTION app.assistant_org_ids()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct asg.organization_id from public.assistant_scopes asg where asg.user_id = app.view_as_user() and asg.provider_id in (select app.assistant_providers())
$function$;


-- ============================================================================
-- 14. app.email_user_orgs(uuid, text) — independiente
-- ============================================================================
CREATE OR REPLACE FUNCTION app.email_user_orgs(p_user uuid, p_scope text)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select ou.organization_id
    from public.organization_users ou
    join public.organizations o on o.id = ou.organization_id and o.kind = 'client' and o.status <> 'inactivo'
    join public.profiles p on p.id = ou.user_id and p.is_active
   where ou.user_id = p_user and ou.is_active and ou.role_code = 'client'
  union
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = p_user and ou.is_active
         and ou.role_code in ('super_admin', 'admin', 'operations', 'billing', 'glosas')
    join public.profiles p on p.id = ou.user_id and p.is_active
   where p_scope = 'equipo' and c.kind = 'client' and c.status <> 'inactivo'
     and (ou.role_code in ('super_admin', 'admin')
          or exists (select 1 from public.staff_client_access a where a.user_id = p_user and a.client_org_id = c.id));
$function$;


-- ============================================================================
-- 15. app.inbox_user_sees(uuid, uuid) — independiente
-- ============================================================================
CREATE OR REPLACE FUNCTION app.inbox_user_sees(p_user uuid, p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff_client_access a where a.user_id = p_user and a.client_org_id = p_org)
      or exists (select 1 from public.organization_users ou join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
                  where ou.user_id = p_user and ou.is_active and ou.role_code in ('super_admin','admin'));
$function$;


-- ============================================================================
-- FIN DEL SNAPSHOT
-- ============================================================================
-- Hallazgos nuevos durante la extracción (reportar en PR y en #346):
--
-- 1. Todas las 15 funciones usan `SET search_path TO ''` → MITIGACIÓN
--    INTEGRADA del vector de RCE más común en SECURITY DEFINER. Buena
--    práctica ya establecida. La auditoría R3 de BACKEND_PENDING.md
--    probablemente encontrará que la mayoría de las 948 DEFINER lo hacen.
--
-- 2. En `role_for_org` y otras, aparece el role_code literal 'asistente'
--    (en español). El inventario encontró coexistiendo `assistant` (inglés,
--    activo) y `asistente` (español, inactivo). La RLS usa `asistente`.
--    Cualquier unificación a `assistant` ROMPERÍA la RLS — decisión D7
--    debe ir a `asistente` o requerir migración de datos + funciones.
--
-- 3. `visible_org_ids` acepta OVERRIDE por `support_view_sessions` activa
--    (ventana de 4 horas). Esto es el break-glass documentado. Importante
--    para que la RLS respete "ver como ..." en soporte técnico.
--
-- 4. `clinical_role` solo devuelve rol clínico si `clinical_mode(p_org)`
--    NO es 'desactivada'. Esta función faltante gobierna qué orgs tienen
--    historia clínica habilitada. Prioridad alta extraerla también.
--
-- 5. `mfa_fresh` devuelve true cuando `auth.uid() is null` (pg_cron,
--    postgres). Confirmado que su GRANT A ANON es intencional: pg_cron
--    corre con uid null y debe pasar el gate. Pero `require_mfa_fresh`
--    con anon EXECUTE sí parece residuo (su cuerpo solo llama `mfa_fresh`
--    y si pasa, no hace nada — para anon no hay riesgo real).
--    → Hallazgo A4 de ADDENDUM_ETAPA01.md se refina: NO revocar
--      `mfa_fresh` de anon (lo rompería para cron). Verificar
--      `require_mfa_fresh`.
