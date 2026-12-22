-- SOFA — P3 · Impersonación ("Ver como") y break-glass de HC
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) 2026-12-09.
-- Verificado post-apply: expires_at presente, cron support_view_auto_close
-- activo, policy support_view_sessions_target_read creada, funciones
-- view_as_user/support_view_start/support_view_sessions_about_me/clinical_break_glass
-- actualizadas, conforme a CLAUDE.md §2.
--
-- DECISIONES DE DISEÑO (acordadas con el usuario 2026-12-09):
--   · TTL default 30 min para support_view_sessions (clamp 5..60).
--   · Break-glass endurecido (P3.C). Consentimiento explícito del target (P3.B)
--     queda fuera, en iteración siguiente.
--   · Visibilidad del titular ("¿quién me vió como yo?") incluida en el mismo PR.
--
-- CIERRA:
--   P3.A [CRÍTICO] support_view_sessions sin TTL ni auto-close. En producción
--     había 4 sesiones vivas, una abierta 39 días → la impersonación "sobrevive
--     al refresh de la sesión del operador" (literal del brief).
--   P3.C [SUGERIDO→endurecido] clinical_break_glass permitía 60 min de acceso a HC
--     sin aprobación, con motivo ≥20 car. y sin notificación activa al médico.
--     Ahora: 30 min, motivo ≥50 car., rate-limit 1/hora/org, y notificación
--     proactiva a los médicos de la org via public.notifications.
--   P3.D (parcial) support_view_sessions era opaca al titular; se expone una
--     función + policy SELECT para que el impersonado vea las últimas 90 días
--     de sesiones que lo apuntaron.
--
-- QUEDA PENDIENTE (otra iteración):
--   P3.B — consentimiento explícito del target antes de permitir impersonación
--          dirigida. Requiere UX nueva (petición → aprobación/rechazo con TTL).

-- ─────────────────────────────────────────────────────────────────────────────
-- Bloque 1 — support_view_sessions con TTL + auto-close + visibilidad al titular
-- ─────────────────────────────────────────────────────────────────────────────
alter table public.support_view_sessions
  add column if not exists expires_at timestamptz;

-- Backfill: las sesiones ya cerradas heredan su ended_at; las vivas quedan con
-- 30 min desde ahora para dar aviso corto a los operadores en curso.
update public.support_view_sessions
   set expires_at = coalesce(ended_at, now() + interval '30 minutes')
 where expires_at is null;

alter table public.support_view_sessions
  alter column expires_at set default (now() + interval '30 minutes');
alter table public.support_view_sessions
  alter column expires_at set not null;

-- app.view_as_user ahora exige sesión vigente (no basta con ended_at is null)
create or replace function app.view_as_user()
 returns uuid language sql stable security definer set search_path to ''
as $$
  select coalesce(
    (select s.target_user_id from public.support_view_sessions s
      where s.actor_id = auth.uid()
        and s.ended_at is null
        and s.expires_at > now()
        and s.target_user_id is not null
      order by s.started_at desc limit 1),
    auth.uid());
$$;

-- support_view_start con duración configurable (5..60, default 30) y limpieza
-- previa de sesiones expiradas del mismo actor.
drop function if exists public.support_view_start(uuid, uuid);
create or replace function public.support_view_start(
  p_org uuid, p_target_user uuid default null, p_minutes integer default 30
) returns uuid language plpgsql security definer set search_path to '' as $$
declare v_id uuid; v_kind text; v_role text; v_minutes int;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede usar "Ver como"' using errcode='42501';
  end if;
  v_minutes := greatest(5, least(coalesce(p_minutes, 30), 60));
  update public.support_view_sessions
     set ended_at = now()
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
  end if;
  insert into public.support_view_sessions (actor_id, target_org_id, target_user_id, expires_at)
  values (auth.uid(), p_org, p_target_user, now() + make_interval(mins => v_minutes))
  returning id into v_id;
  return v_id;
end $$;
grant execute on function public.support_view_start(uuid, uuid, integer) to authenticated;

-- Cron: cierra sesiones vencidas cada 5 minutos (reemplaza job previo si existe)
do $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron no disponible: schedule ''support_view_auto_close'' salteado (prod ya lo tiene aplicado; este guard es para entornos locales/CI)';
  else
    begin
      perform cron.unschedule('support_view_auto_close');
    exception when others then null;
    end;
    perform cron.schedule('support_view_auto_close', '*/5 * * * *', $cron$
      update public.support_view_sessions set ended_at = now()
       where ended_at is null and expires_at <= now();
    $cron$);
  end if;
end $$;

-- P3.D (parcial): el titular impersonado consulta quién lo "vió como" (90 d)
create or replace function public.support_view_sessions_about_me()
 returns table(id uuid, actor_name text, target_org_name text,
               started_at timestamptz, ended_at timestamptz, expires_at timestamptz)
 language sql stable security definer set search_path to '' as $$
  select s.id, pr.full_name, coalesce(o.trade_name, o.legal_name),
         s.started_at, s.ended_at, s.expires_at
  from public.support_view_sessions s
  join public.profiles pr on pr.id = s.actor_id
  join public.organizations o on o.id = s.target_org_id
  where s.target_user_id = auth.uid()
    and s.started_at >= now() - interval '90 days'
  order by s.started_at desc;
$$;
grant execute on function public.support_view_sessions_about_me() to authenticated;

-- Policy adicional de SELECT: el target puede leer sus propias filas.
-- Convive con support_view_sessions_all (FOR ALL para super_admin).
drop policy if exists support_view_sessions_target_read on public.support_view_sessions;
create policy support_view_sessions_target_read on public.support_view_sessions
  for select using (target_user_id = auth.uid());

-- ─────────────────────────────────────────────────────────────────────────────
-- Bloque 2 — clinical_break_glass endurecido (P3.C)
--   · TTL 60 → 30 min
--   · motivo ≥ 50 caracteres (vs 20)
--   · rate-limit: máx 1 break-glass por super_admin por org cada 60 minutos
--   · notificación proactiva a los médicos de la org (public.notifications)
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.clinical_break_glass(p_org uuid, p_reason text)
 returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_until timestamptz := now() + interval '30 minutes';
  v_reason text;
  v_recent int;
  v_actor_name text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede pedir acceso de emergencia.' using errcode='42501';
  end if;
  if app.clinical_mode(p_org) = 'desactivada' then
    raise exception 'La historia clínica no está activada en este consultorio: no hay nada que consultar.'
      using errcode='22023';
  end if;
  v_reason := trim(coalesce(p_reason,''));
  if length(v_reason) < 50 then
    raise exception 'Escriba el motivo del acceso de emergencia con al menos 50 caracteres explicando qué pasó, a quién avisó y por qué no espera la aprobación. Quedará en la bitácora que ve el médico.'
      using errcode='22023';
  end if;
  -- rate-limit: evita cadenas de break-glass consecutivos sobre la misma org
  select count(*) into v_recent from public.clinical_emergency_access
    where user_id = auth.uid() and organization_id = p_org
      and granted_at > now() - interval '60 minutes';
  if v_recent > 0 then
    raise exception 'Ya hay un acceso de emergencia reciente sobre este consultorio. Si necesita más tiempo, pida autorización al médico en «Pedir autorización al médico».'
      using errcode='42501';
  end if;
  insert into public.clinical_emergency_access (user_id, organization_id, reason, expires_at)
  values (auth.uid(), p_org, v_reason, v_until);
  perform app.clinical_log(p_org, null, null, 'acceso_emergencia', v_reason);
  -- Notificación proactiva a los médicos de la org (no bloquear si falla)
  select full_name into v_actor_name from public.profiles where id = auth.uid();
  begin
    insert into public.notifications (user_id, title, body, link)
    select ou.user_id,
           'ACCESO DE EMERGENCIA a la historia clínica',
           format('%s (SOFA) abrió 30 min de acceso de emergencia a la historia clínica de su consultorio. Motivo: %s',
                  coalesce(v_actor_name, 'Super Admin'),
                  left(v_reason, 500)),
           '#/historia-clinica'
    from public.organization_users ou
    where ou.organization_id = p_org and ou.role_code='client' and ou.is_active;
  exception when others then
    raise warning 'break_glass: falló notificación a médicos: %', sqlerrm;
  end;
  return jsonb_build_object('until', v_until);
end $$;

comment on column public.support_view_sessions.expires_at is
  'TTL del "Ver como" (P3.A). app.view_as_user() ignora sesiones con expires_at<=now(); cron support_view_auto_close las cierra cada 5 min.';
comment on function public.support_view_start(uuid, uuid, integer) is
  'Inicia "Ver como" con TTL configurable (5..60 min, default 30). Cierra sesiones vencidas del mismo actor antes de abrir otra (P3.A).';
comment on function public.support_view_sessions_about_me() is
  'Permite al titular impersonado consultar quién lo vio como él en los últimos 90 días (P3.D parcial).';
comment on function public.clinical_break_glass(uuid, text) is
  'Break-glass endurecido (P3.C, 2026-12-09): TTL 30 min, motivo ≥50 car., rate-limit 1/hora/org, notificación proactiva a los médicos de la org vía public.notifications.';
