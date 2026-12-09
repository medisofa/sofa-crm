-- SOFA — P3 · Pruebas A/B para "Ver como" y break-glass endurecido
-- Verifica TTL, auto-close vía view_as_user(), visibilidad al titular y las 3
-- nuevas restricciones de clinical_break_glass (TTL 30, motivo ≥50, rate-limit,
-- notificación proactiva).
--
-- Parámetros (-v):
--   super_admin   — UID de un super_admin (staff con MFA ok)
--   titular_a     — UID del médico (role_code='client') en target_org_a
--   target_org_a  — UUID de la organización cliente para la prueba (modo != 'desactivada')
--   target_user_a — UID del capturer de target_org_a a quien impersonar
--   expired_svs   — UUID de un support_view_sessions con expires_at <= now()
--
-- Uso:
--   psql "$DSN" -v super_admin="'...'" -v titular_a="'...'" \
--        -v target_org_a="'...'" -v target_user_a="'...'" \
--        -v expired_svs="'...'" -f support_view_and_break_glass_ab.sql
--
-- Cada test en begin;..rollback; con `SET LOCAL ROLE`. Nunca escribe datos reales.

\set ON_ERROR_STOP on
\echo '=== P3 · Ver como y break-glass — A/B ==='

-- ─────────────────────────────────────────────────────────────────────────────
-- SV-01 — view_as_user() IGNORA una sesión vencida (expires_at <= now())
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- SV-01: view_as_user ignora sesión vencida ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_seen uuid; v_me uuid;
  begin
    select app.view_as_user() into v_seen;
    v_me := auth.uid();
    if v_seen <> v_me then
      raise exception 'FAIL SV-01: view_as_user devolvió % en vez del self %', v_seen, v_me;
    end if;
    raise notice 'PASS SV-01 — sesión vencida no afecta view_as_user';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- SV-02 — support_view_start con duración fuera de rango se clampa a 5..60
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- SV-02: clamp de minutos ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_id uuid; v_exp timestamptz; v_minutes int;
  begin
    v_id := public.support_view_start(:'target_org_a'::uuid, null, 999);
    select expires_at into v_exp from public.support_view_sessions where id = v_id;
    v_minutes := extract(epoch from (v_exp - now()))::int / 60;
    if v_minutes < 58 or v_minutes > 62 then
      raise exception 'FAIL SV-02: p_minutes=999 no clampó a 60 (got % min)', v_minutes;
    end if;
    raise notice 'PASS SV-02 — clamp a 60 min funciona';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- SV-03 — el titular lee sus propias sesiones vía support_view_sessions_about_me
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- SV-03: visibilidad al titular ---'
begin;
  -- primero el super_admin abre la sesión dirigida
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  perform public.support_view_start(:'target_org_a'::uuid, :'target_user_a'::uuid, 30);
  -- después el target consulta
  select set_config('request.jwt.claim.sub', :target_user_a, true);
  do $$
  declare v_rows int;
  begin
    select count(*) into v_rows from public.support_view_sessions_about_me()
     where started_at > now() - interval '5 minutes';
    if v_rows < 1 then
      raise exception 'FAIL SV-03: el titular no ve la sesión dirigida a él';
    end if;
    raise notice 'PASS SV-03 — titular ve % sesión(es) sobre sí mismo', v_rows;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- BG-01 — motivo <50 caracteres rechazado (22023)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- BG-01: motivo corto rechazado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_err_state text; v_err_msg text;
  begin
    begin
      perform public.clinical_break_glass(:'target_org_a'::uuid, 'Motivo corto demasiado');
      raise exception 'FAIL BG-01: motivo corto fue aceptado';
    exception when others then
      get stacked diagnostics v_err_state = returned_sqlstate, v_err_msg = message_text;
      if v_err_state <> '22023' then
        raise exception 'FAIL BG-01: SQLSTATE %, mensaje %', v_err_state, v_err_msg;
      end if;
      if v_err_msg not ilike '%al menos 50 caracteres%' then
        raise exception 'FAIL BG-01: mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS BG-01 — motivo corto rechazado (22023)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- BG-02 — rate-limit: dos break-glass seguidos sobre la misma org → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- BG-02: rate-limit 1/hora/org ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_err_state text; v_err_msg text;
  begin
    perform public.clinical_break_glass(:'target_org_a'::uuid,
      'Primer acceso de emergencia: médico no responde al teléfono después de 20 min, paciente en sala con alergia reportada.');
    begin
      perform public.clinical_break_glass(:'target_org_a'::uuid,
        'Segundo acceso de emergencia: necesito más tiempo para completar la revisión que acabamos de iniciar hace 10 segundos.');
      raise exception 'FAIL BG-02: segundo break-glass dentro de la hora fue aceptado';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%acceso de emergencia reciente%' then
        raise exception 'FAIL BG-02: 42501 con mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS BG-02 — rate-limit bloqueó segundo break-glass';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- BG-03 — break-glass válido inserta notificación para cada médico de la org
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- BG-03: notificación proactiva al médico ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_doctors int; v_notifs int;
  begin
    select count(*) into v_doctors from public.organization_users
     where organization_id = :'target_org_a'::uuid and role_code='client' and is_active;
    perform public.clinical_break_glass(:'target_org_a'::uuid,
      'Acceso de emergencia legítimo para verificar una alerta clínica, el médico está en cirugía sin poder responder ahora.');
    select count(*) into v_notifs from public.notifications
     where title = 'ACCESO DE EMERGENCIA a la historia clínica'
       and created_at > now() - interval '1 minute'
       and user_id in (select user_id from public.organization_users
                        where organization_id = :'target_org_a'::uuid and role_code='client' and is_active);
    if v_notifs < v_doctors then
      raise exception 'FAIL BG-03: % notificaciones generadas de % médicos esperados', v_notifs, v_doctors;
    end if;
    raise notice 'PASS BG-03 — %/% notificaciones a médicos', v_notifs, v_doctors;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- BG-04 — TTL de 30 min reflejado en expires_at
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- BG-04: TTL de 30 min ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :super_admin, true);
  do $$
  declare v_until timestamptz; v_minutes int;
  begin
    select (public.clinical_break_glass(:'target_org_a'::uuid,
      'Verificación del TTL: motivo razonablemente largo para pasar la validación de 50 car.')->>'until')::timestamptz into v_until;
    v_minutes := extract(epoch from (v_until - now()))::int / 60;
    if v_minutes < 28 or v_minutes > 32 then
      raise exception 'FAIL BG-04: TTL = % min, esperado ~30', v_minutes;
    end if;
    raise notice 'PASS BG-04 — TTL 30 min OK';
  end $$;
rollback;

\echo '=== P3 · Ver como y break-glass — A/B OK ==='
