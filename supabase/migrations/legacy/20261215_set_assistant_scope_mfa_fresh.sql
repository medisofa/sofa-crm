-- 2026-12-15 — Barrida Radicaciones (SEG): cierra inconsistencia MFA-fresh en set_assistant_scope.
--
-- Contexto
--   `public.set_capturer_scope(p_user, p_providers)` ya pedía `app.require_mfa_fresh('set_capturer_scope')`
--   antes de reasignar los médicos que un capturador puede capturar. Su gemela
--   `public.set_assistant_scope(p_user, p_providers)` NO lo pedía, aunque reasigna los médicos a los que
--   un asistente de consulta tiene acceso al expediente (via `assistant_scopes`, consumida por
--   `app.assistant_providers()` y `app.assistant_orgs()`). El impacto es idéntico al del capturer: una
--   sesión admin comprometida (aal1) podía ampliar el alcance del asistente sin segunda verificación.
--
-- Cambio
--   Añadir `perform app.require_mfa_fresh('set_assistant_scope');` como primera instrucción del cuerpo.
--   El body posterior se preserva exactamente como lo creó 20261029_flujo_pacientes_rol_asistente.sql
--   (delete selectivo, insert on conflict do nothing, conteo final).
--
-- Verificación en producción (2026-12-15)
--   1. Admin global (medicasofa@gmail.com) con aal1 → set_assistant_scope(...) devuelve 42501
--      "mfa_fresh_required:set_assistant_scope" antes de tocar `assistant_scopes`.
--   2. Body original del migration de creación localizado y re-emitido verbatim para evitar regresión
--      (misma tabla `assistant_scopes`, misma columna `created_by`, mismo `on conflict do nothing`).
--
-- CLAUDE.md §2 — ya aplicado en producción vía execute_sql. Este archivo deja el código de la función
-- al día con el estado real de la base, para que cualquier replay de migraciones desde un entorno
-- nuevo llegue a la misma definición.
--
-- Reversión (no recomendada):
--   drop function public.set_assistant_scope(uuid, uuid[]);
--   -- y re-aplicar la versión sin la línea `perform app.require_mfa_fresh(...)` del migration
--   -- 20261029_flujo_pacientes_rol_asistente.sql.

create or replace function public.set_assistant_scope(p_user uuid, p_providers uuid[])
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_org uuid; v_n int;
begin
  perform app.require_mfa_fresh('set_assistant_scope');   -- NUEVO (2026-12-15): consistencia con set_capturer_scope
  select organization_id into v_org from public.organization_users where user_id = p_user and role_code = 'asistente' and is_active limit 1;
  if v_org is null then raise exception 'El usuario no tiene el rol Asistente de consulta' using errcode = '23514'; end if;
  if coalesce(app.role_for_org(v_org), '') not in ('super_admin', 'admin') then raise exception 'Solo un administrador asigna médicos a un asistente' using errcode = '42501'; end if;
  if exists (select 1 from unnest(coalesce(p_providers, '{}')) x(id) left join public.providers p on p.id = x.id where p.id is null or p.organization_id <> v_org) then
    raise exception 'Todos los médicos deben pertenecer al mismo cliente del asistente' using errcode = '23514';
  end if;
  delete from public.assistant_scopes where user_id = p_user and not (provider_id = any (coalesce(p_providers, '{}')));
  insert into public.assistant_scopes (user_id, provider_id, organization_id, created_by)
  select p_user, x.id, v_org, auth.uid() from unnest(coalesce(p_providers, '{}')) x(id) on conflict do nothing;
  select count(*) into v_n from public.assistant_scopes where user_id = p_user;
  return v_n;
end $function$;
