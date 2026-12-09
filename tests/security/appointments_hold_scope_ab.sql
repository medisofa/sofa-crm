-- SOFA — P2 · Pruebas A/B para el motor de hold/confirm/release
-- Verifica que las 3 funciones aplican correctamente el modelo de delegación
-- `app.appointment_can_book(provider, center)` cerrando P2.1 / P2.2 / P2.3.
--
-- Parámetros requeridos (-v):
--   user_a                 — UID de un usuario autenticado SIN scope sobre el provider objetivo
--   user_b_titular         — UID de la secretaria titular (capturer con can_book sobre provider_b)
--   user_b_colega          — UID de otra secretaria con can_book sobre el mismo provider_b (delegación)
--   provider_b             — UUID de un provider de otra organización respecto a user_a
--   center_b               — UUID de un centro que acepta a provider_b
--   expired_hold_b         — UUID de un hold ya expirado sobre provider_b (held_until <= now())
--   active_hold_by_b       — UUID de un hold vigente creado por user_b_titular sobre provider_b
--
-- Uso:
--   psql "$DSN" -v user_a="'...'" -v user_b_titular="'...'" \
--        -v user_b_colega="'...'" -v provider_b="'...'" -v center_b="'...'" \
--        -v expired_hold_b="'...'" -v active_hold_by_b="'...'" \
--        -f appointments_hold_scope_ab.sql
--
-- Cada test corre en una subtransacción con ROLLBACK. Nunca escribe datos reales.
-- Un FAIL aborta el script.

\set ON_ERROR_STOP on
\echo '=== P2 · Motor de hold/confirm/release — A/B ==='

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-01 — user_a (sin scope) intenta hold sobre provider_b → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-01: hold cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare
    v_err_sqlstate text;
    v_err_msg text;
  begin
    begin
      perform public.hold_appointment_slot(
        :'provider_b'::uuid, :'center_b'::uuid,
        (current_date + interval '7 days')::date,
        '09:00'::time, 30, 'QA Test', null, null, 'ars', null, 900
      );
      raise exception 'FAIL HOLD-01: hold permitido para usuario sin scope';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%No tiene permisos para reservar%' then
        raise exception 'FAIL HOLD-01: 42501 con mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS HOLD-01 — hold cross-org bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-02 — user_a intenta confirmar un hold ajeno → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-02: confirm por tercero bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_msg text;
  begin
    begin
      perform public.confirm_held_appointment(
        :'active_hold_by_b'::uuid, 'Patient Takeover', '000', '000', null, null
      );
      raise exception 'FAIL HOLD-02: confirm permitido para usuario sin scope ni titularidad';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%Solo el titular%' then
        raise exception 'FAIL HOLD-02: 42501 con mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS HOLD-02 — confirm cross-usuario bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-03 — user_b_titular confirma su propio hold → OK
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-03: confirm por titular permitido ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_b_titular, true);
  do $$
  declare
    v_before text;
    v_after text;
  begin
    select status into v_before from public.appointments where id = :'active_hold_by_b'::uuid;
    if v_before <> 'held' then
      raise exception 'SKIP HOLD-03: el hold de prueba no está en estado held (actual: %)', v_before;
    end if;
    perform public.confirm_held_appointment(:'active_hold_by_b'::uuid);
    select status into v_after from public.appointments where id = :'active_hold_by_b'::uuid;
    if v_after <> 'programada' then
      raise exception 'FAIL HOLD-03: status tras confirm = %, esperaba programada', v_after;
    end if;
    raise notice 'PASS HOLD-03 — titular promueve a programada';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-04 — user_b_colega (delegación explícita) confirma hold del titular → OK
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-04: confirm por delegación explícita permitido ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_b_colega, true);
  do $$
  declare
    v_before text;
    v_after text;
    v_can boolean;
  begin
    select status into v_before from public.appointments where id = :'active_hold_by_b'::uuid;
    if v_before <> 'held' then
      raise exception 'SKIP HOLD-04: hold no en held (actual: %)', v_before;
    end if;
    select app.appointment_can_book(:'provider_b'::uuid, :'center_b'::uuid) into v_can;
    if not v_can then
      raise exception 'SKIP HOLD-04: user_b_colega no tiene delegación; corrige fixtures';
    end if;
    perform public.confirm_held_appointment(:'active_hold_by_b'::uuid);
    select status into v_after from public.appointments where id = :'active_hold_by_b'::uuid;
    if v_after <> 'programada' then
      raise exception 'FAIL HOLD-04: status tras confirm = %, esperaba programada', v_after;
    end if;
    raise notice 'PASS HOLD-04 — colega con can_book confirma';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-05 — confirm sobre hold expirado → 22023 (mensaje "El hold expiró")
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-05: confirm sobre hold expirado rechazado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_b_titular, true);
  do $$
  declare v_err_msg text; v_err_state text;
  begin
    begin
      perform public.confirm_held_appointment(:'expired_hold_b'::uuid);
      raise exception 'FAIL HOLD-05: confirm permitido sobre hold expirado';
    exception when others then
      get stacked diagnostics v_err_msg = message_text, v_err_state = returned_sqlstate;
      if v_err_state <> '22023' then
        raise exception 'FAIL HOLD-05: SQLSTATE % con mensaje %, esperaba 22023', v_err_state, v_err_msg;
      end if;
      if v_err_msg not ilike '%hold expiró%' then
        raise exception 'FAIL HOLD-05: mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS HOLD-05 — hold expirado rechazado (22023)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-06 — user_a libera hold ajeno → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-06: release por tercero bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_msg text;
  begin
    begin
      perform public.release_held_slot(:'active_hold_by_b'::uuid);
      raise exception 'FAIL HOLD-06: release permitido para usuario sin scope';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%Solo el titular%' then
        raise exception 'FAIL HOLD-06: 42501 con mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS HOLD-06 — release cross-usuario bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- HOLD-07 — user_b_titular libera su propio hold → OK (fila desaparece)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- HOLD-07: release por titular permitido ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_b_titular, true);
  do $$
  declare v_still int;
  begin
    perform public.release_held_slot(:'active_hold_by_b'::uuid);
    select count(*) into v_still from public.appointments
      where id = :'active_hold_by_b'::uuid and status = 'held';
    if v_still <> 0 then
      raise exception 'FAIL HOLD-07: el hold no fue liberado';
    end if;
    raise notice 'PASS HOLD-07 — titular libera su hold';
  end $$;
rollback;

\echo '=== P2 · Motor de hold/confirm/release — A/B OK ==='
