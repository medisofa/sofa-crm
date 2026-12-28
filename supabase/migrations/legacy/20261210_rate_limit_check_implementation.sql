-- P-EDGE · Implementar `public.rate_limit_check` (antes referenciado por admin-users
-- pero inexistente en el catálogo → `rate_limit_check` llamado desde admin-users caía
-- en el `.catch(() => true)` del código y el rate limit era puro teatro).
--
-- CRÍTICO detectado durante el audit de Edge Functions: con la función inexistente, un
-- atacante con JWT de super_admin podía reemitir invitaciones, grants o resets sin tope.
-- Esta migración entrega la función real y la usa desde crear-usuario y restablecer-clave
-- además de admin-users (deploy aparte en el mismo PR).
--
-- Diseño: tabla fila-por-clave + ventana rodante + upsert atómico.
--
-- Semántica: `rate_limit_check(key, max, window_seconds)` devuelve true si la operación
-- puede proceder, false si la clave ya excedió `max` en la ventana rodante. No bloquea,
-- no hace sleep: el caller decide el status 429.
--
-- Fail-open ante argumentos inválidos (key vacía, max<=0, window<=0): devuelve true para
-- no romper el camino crítico por bugs del caller. El caller tiene responsabilidad de
-- pasar claves bien formadas.
--
-- Cleanup: tabla con `updated_at` y pruning de >7 días vía función aparte invocada por
-- cron (hay pg_cron disponible; la invocación del cron se hace en migración separada o
-- vía supabase web dashboard, no en esta migración).
--
-- YA APLICADO EN PRODUCCIÓN 2026-12-10 — ver PR #303.

create table if not exists app.rate_limits (
  key text primary key,
  window_start timestamptz not null default now(),
  count integer not null default 0,
  updated_at timestamptz not null default now()
);

-- Índice BRIN para pruning eficiente de filas viejas
create index if not exists rate_limits_updated_at_brin on app.rate_limits using brin (updated_at);

comment on table app.rate_limits is
  'P-EDGE · Contador de rate limiting por clave (típicamente `<slug>:ip:<ip>` o `<slug>:user:<uid>`). Lo mantiene `public.rate_limit_check` llamado desde Edge Functions.';

create or replace function public.rate_limit_check(
  p_key text,
  p_max integer,
  p_window_seconds integer
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := now();
  v_row app.rate_limits%rowtype;
begin
  -- Fail-open ante input inválido (ver comentario del archivo).
  if p_key is null or length(trim(p_key)) = 0 then return true; end if;
  if p_max is null or p_max <= 0 then return true; end if;
  if p_window_seconds is null or p_window_seconds <= 0 then return true; end if;

  -- Upsert atómico: si la ventana expiró, reset; si no, incrementar.
  insert into app.rate_limits (key, window_start, count, updated_at)
  values (p_key, v_now, 1, v_now)
  on conflict (key) do update set
    window_start = case
      when app.rate_limits.window_start + make_interval(secs => p_window_seconds) < v_now
      then v_now
      else app.rate_limits.window_start
    end,
    count = case
      when app.rate_limits.window_start + make_interval(secs => p_window_seconds) < v_now
      then 1
      else app.rate_limits.count + 1
    end,
    updated_at = v_now
  returning * into v_row;

  -- Permite la operación si no excedió el tope.
  return v_row.count <= p_max;
end;
$$;

-- Patrón P-DEFINER: solo service_role (vía edge functions) y postgres (owner) pueden invocar.
revoke execute on function public.rate_limit_check(text, integer, integer) from public, authenticated, anon;

comment on function public.rate_limit_check(text, integer, integer) is
  'P-EDGE · Rate limit genérico por clave. Solo service_role (via edge functions) debe llamarlo; REVOKE a authenticated/anon/public. Fail-open ante input inválido para no romper el camino crítico.';

-- Pruning de filas viejas (invocable desde pg_cron, se configura aparte).
create or replace function app.rate_limit_prune(p_days integer default 7)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare v_count integer;
begin
  if p_days is null or p_days <= 0 then p_days := 7; end if;
  delete from app.rate_limits where updated_at < now() - make_interval(days => p_days);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function app.rate_limit_prune(integer) from public, authenticated, anon;

comment on function app.rate_limit_prune(integer) is
  'P-EDGE · Limpia filas viejas de app.rate_limits. Invocable solo por postgres/service_role (pg_cron corre como postgres).';
