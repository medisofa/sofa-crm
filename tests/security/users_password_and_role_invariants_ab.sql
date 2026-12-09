-- SOFA — P5 · Pruebas A/B de invariantes para gestión de usuarios y contraseñas
-- Verifica el patrón "guardián interno O revocado del rol authenticated" para los
-- RPCs sensibles del módulo de usuarios. Si alguna futura migración quita un REVOKE
-- sin añadir guardián, uno de estos tests FAILa.
--
-- Auditoría P5 (2026-12-09):
--   - admin_update_user_profile (migración 20261112 v2) usa app.is_staff(['super_admin']) ✓
--   - admin_repair_user_access delega en app.user_access_repair_context (MFA + super_admin) ✓
--   - mark_password_reset, admin_user_id_by_email, register_new_user,
--     register_prospect_user, complete_user_request: SIN guardián interno pero
--     REVOCADOS de authenticated+anon → solo DEFINER o service_role los llama ✓
--   - confirm_password_changed: verifica stamp real (no acepta todavía-la-temporal) ✓
--   - is_active_user (migración 20261128 helpers_fail_closed): fail-closed con
--     must_change_password + mfa_ok ✓
--
-- Parámetros (-v):
--   user_a       — UID de un usuario authenticated común (NO super_admin, NO staff)
--   user_b       — UID de otra persona (víctima potencial de los RPCs sin guardián)
--
-- Uso:
--   psql "$DSN" -v user_a="'...'" -v user_b="'...'" \
--        -f users_password_and_role_invariants_ab.sql
--
-- Cada test en begin;..rollback; con SET LOCAL ROLE authenticated.

\set ON_ERROR_STOP on
\echo '=== P5 · Gestión de usuarios y contraseñas — A/B ==='

-- ─────────────────────────────────────────────────────────────────────────────
-- U-01 — admin_update_user_profile requiere super_admin
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-01: admin_update_user_profile sin super_admin → 42501 ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_msg text;
  begin
    begin
      perform public.admin_update_user_profile(:'user_b'::uuid, 'Atacante', '000');
      raise exception 'FAIL U-01: admin_update_user_profile permitió a usuario común';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%Super Admin%' then
        raise exception 'FAIL U-01: 42501 con mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS U-01 — admin_update_user_profile bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-02 — admin_repair_user_access requiere super_admin del operador + MFA (aal2)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-02: admin_repair_user_access sin super_admin ni MFA → 42501 ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_msg text;
  begin
    begin
      perform public.admin_repair_user_access(
        :'user_b'::uuid, gen_random_uuid(), 'motivo de prueba de regresión',
        'inexistente@example.com', 'expected-fake', false);
      raise exception 'FAIL U-02: admin_repair_user_access permitió a usuario común';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      raise notice 'PASS U-02 — admin_repair_user_access bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-03 — mark_password_reset NO puede ser llamada por authenticated (REVOKE)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-03: mark_password_reset REVOKEd de authenticated ---'
begin;
  do $$
  declare v_can boolean;
  begin
    select has_function_privilege('authenticated',
      'public.mark_password_reset(uuid, uuid)', 'execute') into v_can;
    if v_can then
      raise exception 'FAIL U-03: mark_password_reset está GRANTed a authenticated — regresión crítica';
    end if;
    raise notice 'PASS U-03 — mark_password_reset REVOKEd de authenticated';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-04 — admin_user_id_by_email NO puede ser llamada por authenticated (anti-enum)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-04: admin_user_id_by_email REVOKEd de authenticated ---'
begin;
  do $$
  declare v_auth boolean; v_anon boolean;
  begin
    select has_function_privilege('authenticated',
      'public.admin_user_id_by_email(text)', 'execute') into v_auth;
    select has_function_privilege('anon',
      'public.admin_user_id_by_email(text)', 'execute') into v_anon;
    if v_auth or v_anon then
      raise exception 'FAIL U-04: admin_user_id_by_email abierto a authenticated/anon (auth=%, anon=%) — vector de enumeración', v_auth, v_anon;
    end if;
    raise notice 'PASS U-04 — admin_user_id_by_email cerrado a authenticated y anon';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-05 — register_new_user NO puede ser llamada por authenticated (anti-escalada)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-05: register_new_user REVOKEd de authenticated (anti-escalada) ---'
begin;
  do $$
  declare v_can boolean;
  begin
    select has_function_privilege('authenticated',
      'public.register_new_user(uuid, uuid, text, uuid[], boolean, boolean, uuid)', 'execute') into v_can;
    if v_can then
      raise exception 'FAIL U-05: register_new_user GRANTed a authenticated — permitiría insertar organization_users con rol arbitrario';
    end if;
    raise notice 'PASS U-05 — register_new_user REVOKEd de authenticated';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-06 — register_prospect_user y complete_user_request también revocados
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-06: register_prospect_user / complete_user_request REVOKEd ---'
begin;
  do $$
  declare v1 boolean; v2 boolean;
  begin
    select has_function_privilege('authenticated',
      'public.register_prospect_user(uuid, uuid, uuid)', 'execute') into v1;
    select has_function_privilege('authenticated',
      'public.complete_user_request(uuid, uuid, uuid)', 'execute') into v2;
    if v1 or v2 then
      raise exception 'FAIL U-06: register_prospect_user=%, complete_user_request=%', v1, v2;
    end if;
    raise notice 'PASS U-06 — ambas REVOKEd de authenticated';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-07 — confirm_password_changed rechaza si la contraseña sigue siendo la temporal
-- ─────────────────────────────────────────────────────────────────────────────
-- Requiere un seed previo que haya corrido register_new_user o mark_password_reset
-- sobre user_a (deja un stamp con la clave actual). Si no hay stamp, el test se salta.
\echo '--- U-07: confirm_password_changed detecta que la clave no cambió ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_has_stamp boolean; v_err_msg text; v_err_state text;
  begin
    select exists (select 1 from app.password_stamps where user_id = :'user_a'::uuid)
      into v_has_stamp;
    if not v_has_stamp then
      raise notice 'SKIP U-07 — no hay stamp para user_a (requiere seed con register_new_user o mark_password_reset)';
      return;
    end if;
    begin
      perform public.confirm_password_changed();
      raise exception 'FAIL U-07: confirm_password_changed aceptó una clave sin cambiar';
    exception when check_violation then
      get stacked diagnostics v_err_msg = message_text;
      if v_err_msg not ilike '%temporal%' then
        raise exception 'FAIL U-07: mensaje inesperado: %', v_err_msg;
      end if;
      raise notice 'PASS U-07 — confirm_password_changed rechaza clave temporal (23514)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- U-08 — is_active_user es fail-closed (usuario con must_change_password = false)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- U-08: is_active_user fail-closed con must_change_password ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_active boolean; v_mcp boolean;
  begin
    select must_change_password into v_mcp from public.profiles where id = :'user_a'::uuid;
    select app.is_active_user() into v_active;
    if v_mcp and v_active then
      raise exception 'FAIL U-08: is_active_user devolvió true con must_change_password=true — regresión de 20261128';
    end if;
    raise notice 'PASS U-08 — is_active_user coherente con must_change_password (mcp=%, active=%)', v_mcp, v_active;
  end $$;
rollback;

\echo '=== P5 · Gestión de usuarios y contraseñas — A/B OK ==='
