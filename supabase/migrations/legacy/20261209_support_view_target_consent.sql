-- P3.B · Consentimiento explícito del target antes de "Ver como".
-- Super Admin solicita → target aprueba/rechaza → recién entonces app.view_as_user()
-- devuelve target_user_id. Sesiones históricas se grandfatherean como aprobadas.
-- YA APLICADO EN PRODUCCIÓN 2026-12-09 — ver PR #296.

-- 1. Nuevas columnas en support_view_sessions.
alter table public.support_view_sessions
  add column if not exists approved_at timestamptz,
  add column if not exists denied_at timestamptz,
  add column if not exists denied_reason text,
  add column if not exists request_reason text,
  add column if not exists requested_minutes integer;

-- 2. Backfill: toda sesión histórica con target queda aprobada (no se puede
-- recuperar el consentimiento retroactivo; se congela el estado como estaba).
update public.support_view_sessions
   set approved_at = coalesce(approved_at, started_at)
 where target_user_id is not null and denied_at is null and approved_at is null;

-- 3. Mutex: no puede estar aprobada y denegada a la vez.
alter table public.support_view_sessions
  drop constraint if exists support_view_sessions_approve_deny_mutex;
alter table public.support_view_sessions
  add constraint support_view_sessions_approve_deny_mutex
    check (approved_at is null or denied_at is null);

-- 4. app.view_as_user(): solo sesiones aprobadas, no denegadas y no vencidas.
create or replace function app.view_as_user()
returns uuid language sql stable security definer set search_path to ''
as $$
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
$$;

-- 5. support_view_start: motivo obligatorio ≥30 char si p_target_user no es null;
-- sesión queda pendiente de aprobación hasta que el target conteste.
drop function if exists public.support_view_start(uuid, uuid, integer);

create or replace function public.support_view_start(
  p_org uuid,
  p_target_user uuid default null,
  p_minutes integer default 30,
  p_reason text default null)
returns uuid language plpgsql security definer set search_path to ''
as $$
declare
  v_id uuid; v_kind text; v_role text; v_minutes int;
  v_actor_name text; v_org_name text; v_reason text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede usar "Ver como"' using errcode='42501';
  end if;

  v_minutes := greatest(5, least(coalesce(p_minutes, 30), 60));

  update public.support_view_sessions set ended_at = now()
   where actor_id = auth.uid() and ended_at is null and expires_at <= now();

  select kind into v_kind from public.organizations where id = p_org;
  if v_kind is distinct from 'client' then
    raise exception 'Solo se puede "ver como" una organización cliente' using errcode='22023';
  end if;

  if p_target_user is not null then
    select role_code into v_role from public.organization_users
     where user_id = p_target_user and organization_id = p_org and is_active;
    if v_role is null or v_role not in ('client','capturer') then
      raise exception 'Esa persona no tiene un acceso activo de Médico o Secretaria en este consultorio'
        using errcode='22023';
    end if;

    v_reason := nullif(btrim(p_reason), '');
    if v_reason is null or length(v_reason) < 30 then
      raise exception 'Para ver como una persona concreta hace falta un motivo de al menos 30 caracteres'
        using errcode='22023';
    end if;
  end if;

  insert into public.support_view_sessions (
      actor_id, target_org_id, target_user_id, expires_at,
      request_reason, requested_minutes, approved_at)
  values (
      auth.uid(), p_org, p_target_user,
      now() + make_interval(mins => v_minutes),
      v_reason, v_minutes,
      case when p_target_user is null then now() else null end)
  returning id into v_id;

  if p_target_user is not null then
    select full_name into v_actor_name from public.profiles where id = auth.uid();
    select coalesce(trade_name, legal_name) into v_org_name from public.organizations where id = p_org;
    insert into public.notifications (user_id, title, body, link)
    values (
      p_target_user,
      'Solicitud de acceso de soporte',
      coalesce(v_actor_name, 'El personal de SOFA') || ' solicita ver tu cuenta en ' ||
      coalesce(v_org_name, 'tu consultorio') || '. Motivo: ' || v_reason,
      '#/soporte-acceso/' || v_id::text);
  end if;

  return v_id;
end $$;

grant execute on function public.support_view_start(uuid, uuid, integer, text) to authenticated;

-- 6. support_view_approve: target aprueba; reset de 30 min desde este momento.
create or replace function public.support_view_approve(p_session uuid)
returns timestamptz language plpgsql security definer set search_path to ''
as $$
declare
  v_actor uuid; v_target_org_id uuid; v_expires timestamptz;
  v_target_name text; v_org_name text;
begin
  update public.support_view_sessions
     set approved_at = now(),
         expires_at  = now() + interval '30 minutes'
   where id = p_session
     and target_user_id = auth.uid()
     and approved_at is null
     and denied_at is null
     and ended_at is null
     and expires_at > now()
  returning actor_id, target_org_id, expires_at
      into v_actor, v_target_org_id, v_expires;

  if v_actor is null then
    raise exception 'La solicitud de acceso ya no está disponible o no es tuya'
      using errcode='P0002';
  end if;

  select full_name into v_target_name from public.profiles where id = auth.uid();
  select coalesce(trade_name, legal_name) into v_org_name
    from public.organizations where id = v_target_org_id;

  insert into public.notifications (user_id, title, body, link)
  values (
    v_actor,
    'Acceso de soporte aprobado',
    coalesce(v_target_name, 'El usuario destino') || ' aprobó tu solicitud de ver como en ' ||
    coalesce(v_org_name, 'el consultorio') || '. Dispone de 30 minutos a partir de ahora.',
    '#/users');

  return v_expires;
end $$;

grant execute on function public.support_view_approve(uuid) to authenticated;

-- 7. support_view_deny: target rechaza, cierra la sesión.
create or replace function public.support_view_deny(p_session uuid, p_reason text default null)
returns void language plpgsql security definer set search_path to ''
as $$
declare
  v_actor uuid; v_target_org_id uuid;
  v_target_name text; v_org_name text; v_reason text;
begin
  v_reason := nullif(btrim(p_reason), '');

  update public.support_view_sessions
     set denied_at     = now(),
         ended_at      = now(),
         denied_reason = v_reason
   where id = p_session
     and target_user_id = auth.uid()
     and approved_at is null
     and denied_at is null
     and ended_at is null
  returning actor_id, target_org_id into v_actor, v_target_org_id;

  if v_actor is null then
    raise exception 'La solicitud de acceso ya no está disponible o no es tuya'
      using errcode='P0002';
  end if;

  select full_name into v_target_name from public.profiles where id = auth.uid();
  select coalesce(trade_name, legal_name) into v_org_name
    from public.organizations where id = v_target_org_id;

  insert into public.notifications (user_id, title, body, link)
  values (
    v_actor,
    'Acceso de soporte rechazado',
    coalesce(v_target_name, 'El usuario destino') || ' rechazó tu solicitud en ' ||
    coalesce(v_org_name, 'el consultorio') ||
    case when v_reason is null then '.' else '. Motivo: ' || v_reason end,
    '#/users');
end $$;

grant execute on function public.support_view_deny(uuid, text) to authenticated;

-- 8. support_view_pending_for_me: lista solicitudes pendientes para el target.
create or replace function public.support_view_pending_for_me()
returns table(
  id uuid, actor_name text, target_org_name text,
  request_reason text, requested_at timestamptz, expires_at timestamptz)
language sql stable security definer set search_path to ''
as $$
  select s.id, pr.full_name, coalesce(o.trade_name, o.legal_name),
         s.request_reason, s.started_at, s.expires_at
  from public.support_view_sessions s
  join public.profiles pr on pr.id = s.actor_id
  join public.organizations o on o.id = s.target_org_id
  where s.target_user_id = auth.uid()
    and s.approved_at is null
    and s.denied_at is null
    and s.ended_at is null
    and s.expires_at > now()
  order by s.started_at desc;
$$;

grant execute on function public.support_view_pending_for_me() to authenticated;

-- 9. support_view_sessions_about_me: extiende con estado derivado + motivo + denied_reason.
-- La función existe en producción con una fila RETURNS TABLE distinta, así que hay que
-- dropearla antes (Postgres 42P13: cannot change return type of existing function).
drop function if exists public.support_view_sessions_about_me();

create function public.support_view_sessions_about_me()
returns table(
  id uuid, actor_name text, target_org_name text,
  started_at timestamptz, ended_at timestamptz, expires_at timestamptz,
  approved_at timestamptz, denied_at timestamptz,
  request_reason text, denied_reason text, state text)
language sql stable security definer set search_path to ''
as $$
  select
    s.id, pr.full_name, coalesce(o.trade_name, o.legal_name),
    s.started_at, s.ended_at, s.expires_at,
    s.approved_at, s.denied_at,
    s.request_reason, s.denied_reason,
    case
      when s.denied_at is not null                              then 'denied'
      when s.approved_at is not null and s.ended_at is not null then 'closed'
      when s.approved_at is not null and s.expires_at <= now()  then 'expired'
      when s.approved_at is not null                            then 'approved'
      when s.expires_at <= now()                                then 'expired'
      when s.ended_at is not null                               then 'closed'
      else 'pending'
    end
  from public.support_view_sessions s
  join public.profiles pr on pr.id = s.actor_id
  join public.organizations o on o.id = s.target_org_id
  where s.target_user_id = auth.uid()
    and s.started_at >= now() - interval '90 days'
  order by s.started_at desc;
$$;

grant execute on function public.support_view_sessions_about_me() to authenticated;

-- 10. Comentarios de documentación.
comment on column public.support_view_sessions.request_reason is
  'P3.B · Motivo que el Super Admin dio al pedir ver como. Mínimo 30 caracteres cuando target_user_id no es null. Null para sesiones org-level o históricas.';
comment on column public.support_view_sessions.approved_at is
  'P3.B · Marca de consentimiento del target. Null = pendiente; not null = aprobado. Para sesiones org-level (target_user_id null) se setea igual a started_at al insertar. En sesiones históricas se grandfathereó al started_at por la migración.';
comment on column public.support_view_sessions.denied_at is
  'P3.B · Null hasta que el target rechaza. Setear tanto denied_at como ended_at cierra la sesión definitivamente.';
comment on column public.support_view_sessions.denied_reason is
  'P3.B · Motivo libre que el target puede dar al rechazar.';
comment on column public.support_view_sessions.requested_minutes is
  'P3.B · Minutos pedidos originalmente por el Super Admin (5..60). Informativo; al aprobar siempre se recrea un TTL fresco de 30 min.';
