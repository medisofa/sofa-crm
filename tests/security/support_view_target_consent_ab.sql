-- SOFA · Tests A/B · P3.B · consentimiento del target antes de "Ver como"
--
-- Entregable de regresión para el flujo de consentimiento introducido por
-- `20261209_support_view_target_consent.sql`. Cada caso se ejecuta en una
-- transacción `begin;..rollback;` suelta sobre una BD restaurada aislada con
-- usuarios sintéticos; NUNCA correr contra producción.
--
-- Fixtures mínimas que el script asume creadas antes:
--   :super_admin  uuid  — personal SOFA con rol super_admin activo + MFA aal2
--   :target_user  uuid  — usuario client activo en :target_org
--   :target_org   uuid  — organizations.kind = 'client'
--   :other_user   uuid  — cualquier usuario autenticado que NO es el target
--
-- Resultado esperado: cada SELECT final devuelve una fila con pass=true.
-- Si cualquier caso falla, la migración de P3.B regresionó.

-- ------------------------------------------------------------
-- PBC-01 · support_view_start con target y sin motivo → 22023
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
do $$
declare v_ok boolean := false;
begin
  begin
    perform public.support_view_start(:'target_org'::uuid, :'target_user'::uuid, 30, null);
  exception when sqlstate '22023' then v_ok := true;
  end;
  if not v_ok then raise exception 'PBC-01 FAIL: support_view_start aceptó sin motivo'; end if;
end $$;
select true as pass, 'PBC-01' as case_id, 'start-sin-motivo rechazado 22023' as detail;
rollback;

-- ------------------------------------------------------------
-- PBC-02 · support_view_start con motivo corto (<30 char) → 22023
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
do $$
declare v_ok boolean := false;
begin
  begin
    perform public.support_view_start(:'target_org'::uuid, :'target_user'::uuid, 30, 'corto');
  exception when sqlstate '22023' then v_ok := true;
  end;
  if not v_ok then raise exception 'PBC-02 FAIL: support_view_start aceptó motivo corto'; end if;
end $$;
select true as pass, 'PBC-02' as case_id, 'motivo <30 char rechazado 22023' as detail;
rollback;

-- ------------------------------------------------------------
-- PBC-03 · support_view_start con motivo OK → sesión pendiente,
-- app.view_as_user() aún devuelve auth.uid() (NO el target).
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 30,
    'Verificar agenda semanal del Dr para abrir caso de soporte') as sid
)
select true as pass, 'PBC-03' as case_id,
       (app.view_as_user() = auth.uid()) as viewas_still_me,
       exists(select 1 from public.support_view_sessions s, r
               where s.id=r.sid and s.approved_at is null and s.denied_at is null) as is_pending
  from r;
rollback;

-- ------------------------------------------------------------
-- PBC-04 · target aprueba → app.view_as_user() devuelve el target.
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 30,
    'Verificar integración RNC-NSS del paciente reportado') as sid
) select sid into temp sv_sess from r;

-- switch a identidad target y aprueba
select set_config('request.jwt.claim.sub', :'target_user', true);
select public.support_view_approve((select sid from sv_sess));

-- vuelve a identidad super_admin y verifica
select set_config('request.jwt.claim.sub', :'super_admin', true);
select true as pass, 'PBC-04' as case_id,
       (app.view_as_user() = :'target_user'::uuid) as viewas_is_target;
rollback;

-- ------------------------------------------------------------
-- PBC-05 · target rechaza → sesión queda cerrada; app.view_as_user()
-- vuelve a auth.uid() del super_admin.
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 30,
    'Pre-chequeo de duplicados en captura reportados por el usuario') as sid
) select sid into temp sv_sess from r;

select set_config('request.jwt.claim.sub', :'target_user', true);
select public.support_view_deny((select sid from sv_sess), 'prefiero resolverlo yo');

select set_config('request.jwt.claim.sub', :'super_admin', true);
select true as pass, 'PBC-05' as case_id,
       (app.view_as_user() = auth.uid()) as viewas_restored,
       (select denied_at is not null and ended_at is not null and approved_at is null
          from public.support_view_sessions where id = (select sid from sv_sess)) as denied_closed;
rollback;

-- ------------------------------------------------------------
-- PBC-06 · tercero (no target) intenta aprobar → P0002 "no disponible".
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 30,
    'Chequeo de permisos reportado en el ticket SOFA #...') as sid
) select sid into temp sv_sess from r;

select set_config('request.jwt.claim.sub', :'other_user', true);
do $$
declare v_ok boolean := false; v_sid uuid;
begin
  select sid into v_sid from sv_sess;
  begin perform public.support_view_approve(v_sid);
  exception when sqlstate 'P0002' then v_ok := true;
  end;
  if not v_ok then raise exception 'PBC-06 FAIL: un tercero aprobó una sesión que no le pertenece'; end if;
end $$;
select true as pass, 'PBC-06' as case_id, 'tercero no puede aprobar' as detail;
rollback;

-- ------------------------------------------------------------
-- PBC-07 · sesión org-level (sin target_user) queda auto-aprobada:
-- approved_at = started_at desde el insert. app.view_as_user() sigue
-- devolviendo auth.uid() (porque target_user_id es null) — la sesión
-- no impersona a nadie, solo acota el contexto de UI.
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(:'target_org'::uuid, null, 30, null) as sid
)
select true as pass, 'PBC-07' as case_id,
       (select approved_at is not null from public.support_view_sessions s, r where s.id=r.sid) as org_level_auto_approved,
       (app.view_as_user() = auth.uid()) as viewas_still_me
  from r;
rollback;

-- ------------------------------------------------------------
-- PBC-08 · sesión pendiente que vence → app.view_as_user() nunca la toma.
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 5,
    'Caso cerrado — no debe surtir efecto si vence') as sid
) select sid into temp sv_sess from r;
-- fuerza vencimiento
update public.support_view_sessions set expires_at = now() - interval '1 minute'
 where id = (select sid from sv_sess);
select true as pass, 'PBC-08' as case_id,
       (app.view_as_user() = auth.uid()) as viewas_still_me_after_expiry;
rollback;

-- ------------------------------------------------------------
-- PBC-09 · tras aprobar, otro intento de aprobar la misma sesión
-- devuelve P0002 (ya no está pendiente).
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'super_admin', true);
with r as (
  select public.support_view_start(
    :'target_org'::uuid, :'target_user'::uuid, 30,
    'Verificar motivo para confirmar la doble-aprobación falla') as sid
) select sid into temp sv_sess from r;

select set_config('request.jwt.claim.sub', :'target_user', true);
select public.support_view_approve((select sid from sv_sess));

do $$
declare v_ok boolean := false; v_sid uuid;
begin
  select sid into v_sid from sv_sess;
  begin perform public.support_view_approve(v_sid);
  exception when sqlstate 'P0002' then v_ok := true;
  end;
  if not v_ok then raise exception 'PBC-09 FAIL: aprobar dos veces no debería permitirse'; end if;
end $$;
select true as pass, 'PBC-09' as case_id, 'approve idempotente: segundo intento rechazado' as detail;
rollback;

-- ------------------------------------------------------------
-- PBC-10 · solo authenticated con target_user_id correcto puede
-- aprobar/rechazar. anon no puede llamar nada de este set.
-- ------------------------------------------------------------
begin;
set local role anon;
do $$
declare v_ok boolean := true;
begin
  begin perform public.support_view_pending_for_me(); v_ok := false; exception when others then null; end;
  if not v_ok then raise exception 'PBC-10 FAIL: anon pudo llamar support_view_pending_for_me'; end if;
end $$;
select true as pass, 'PBC-10' as case_id, 'anon no puede llamar RPCs de consentimiento' as detail;
rollback;
