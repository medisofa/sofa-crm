-- PostgreSQL/RLS integration test (psql). ONLY run on restored isolated DB.
--
-- Certifica el fix P1 (SOFA-UX-2026, 2026-12-09): que `public.trusted_devices`
-- no acepta INSERT/UPDATE/DELETE directo del rol `authenticated`, cerrando el
-- vector de MFA-bypass que permitía extender expires_at, borrar revoked_at o
-- plantar un device_token_hash elegido por el cliente.
--
-- Casos cubiertos:
--   TD-01 · UPDATE directo de `expires_at` como `authenticated` sobre fila propia → denegado
--   TD-02 · UPDATE directo de `revoked_at` (recuperar la confianza) → denegado
--   TD-03 · UPDATE directo de `device_token_hash` (plantar hash) → denegado
--   TD-04 · INSERT directo (saltarse register_trusted_device) → denegado
--   TD-05 · DELETE directo (borrar auditoría de revocación) → denegado
--   TD-06 · Positive control: las RPCs del módulo siguen existiendo
--   TD-07 · Positive control: SELECT propio sigue funcionando (td_select_own)
--
-- Requisitos del DB restaurado:
--   - Fix aplicado (migración `20261209_trusted_devices_lock_direct_updates.sql`)
--   - 1 usuario sintético activo `:user_a`
--   - 1 fila en `public.trusted_devices` con `user_id = :user_a` (para TD-01..03)
--
-- Uso:
--   psql "$SOFA_TEST_DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -v user_a=... \
--     -f tests/security/trusted_devices_no_direct_update.sql
--
-- NUNCA apuntar SOFA_TEST_DATABASE_URL a producción.

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'user_a', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);

-- Positive control de seed: debe haber ≥ 1 fila del usuario para que UPDATE/DELETE
-- tengan a qué apuntar (si hay 0 filas, UPDATE/DELETE afectan 0 sin evaluar grants).
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.trusted_devices WHERE user_id = (:'user_a')::uuid) THEN
    RAISE EXCEPTION 'FAIL positive control: no hay fila de trusted_devices para user_a; seed inválido';
  END IF;
END $$;

-- TD-01 · UPDATE de expires_at debe ser denegado por falta de grant UPDATE.
DO $$
DECLARE v_err_code text;
BEGIN
  BEGIN
    UPDATE public.trusted_devices SET expires_at = now() + interval '365 days'
     WHERE user_id = (:'user_a')::uuid;
    RAISE EXCEPTION 'FAIL TD-01: UPDATE expires_at no fue denegado';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;  -- esperado
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE;
      RAISE EXCEPTION 'FAIL TD-01: UPDATE expires_at falló con % — se esperaba 42501', v_err_code;
  END;
END $$;
SELECT 1 AS "TD-01_update_expires_at_denied";

-- TD-02 · UPDATE de revoked_at a NULL debe ser denegado.
DO $$
DECLARE v_err_code text;
BEGIN
  BEGIN
    UPDATE public.trusted_devices SET revoked_at = NULL
     WHERE user_id = (:'user_a')::uuid;
    RAISE EXCEPTION 'FAIL TD-02: UPDATE revoked_at no fue denegado';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE;
      RAISE EXCEPTION 'FAIL TD-02: UPDATE revoked_at falló con % — se esperaba 42501', v_err_code;
  END;
END $$;
SELECT 1 AS "TD-02_update_revoked_at_denied";

-- TD-03 · UPDATE de device_token_hash debe ser denegado.
DO $$
DECLARE v_err_code text;
BEGIN
  BEGIN
    UPDATE public.trusted_devices SET device_token_hash = repeat('0', 64)
     WHERE user_id = (:'user_a')::uuid;
    RAISE EXCEPTION 'FAIL TD-03: UPDATE device_token_hash no fue denegado';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE;
      RAISE EXCEPTION 'FAIL TD-03: UPDATE device_token_hash falló con % — se esperaba 42501', v_err_code;
  END;
END $$;
SELECT 1 AS "TD-03_update_token_hash_denied";

-- TD-04 · INSERT directo debe ser denegado.
DO $$
DECLARE v_err_code text;
BEGIN
  BEGIN
    INSERT INTO public.trusted_devices (user_id, device_token_hash, expires_at)
    VALUES ((:'user_a')::uuid, repeat('f', 64), now() + interval '60 days');
    RAISE EXCEPTION 'FAIL TD-04: INSERT no fue denegado';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE;
      RAISE EXCEPTION 'FAIL TD-04: INSERT falló con % — se esperaba 42501', v_err_code;
  END;
END $$;
SELECT 1 AS "TD-04_insert_denied";

-- TD-05 · DELETE directo debe ser denegado.
DO $$
DECLARE v_err_code text;
BEGIN
  BEGIN
    DELETE FROM public.trusted_devices WHERE user_id = (:'user_a')::uuid;
    RAISE EXCEPTION 'FAIL TD-05: DELETE no fue denegado';
  EXCEPTION
    WHEN insufficient_privilege THEN NULL;
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE;
      RAISE EXCEPTION 'FAIL TD-05: DELETE falló con % — se esperaba 42501', v_err_code;
  END;
END $$;
SELECT 1 AS "TD-05_delete_denied";

-- TD-06 · Positive control: las 6 RPCs del módulo siguen existiendo.
DO $$
DECLARE v_missing text;
BEGIN
  SELECT string_agg(need.name, ', ') INTO v_missing
  FROM (VALUES
    ('register_trusted_device'),('list_my_trusted_devices'),('revoke_trusted_device'),
    ('revoke_all_my_trusted_devices'),('rename_trusted_device'),('my_mfa_ok')
  ) need(name)
  LEFT JOIN pg_proc p ON p.proname = need.name
  LEFT JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
  WHERE p.proname IS NULL;
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL TD-06: faltan RPCs del módulo: %', v_missing;
  END IF;
END $$;
SELECT 1 AS "TD-06_rpcs_del_modulo_vivas";

-- TD-07 · Positive control: SELECT propio sigue funcionando bajo td_select_own.
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.trusted_devices WHERE user_id = (:'user_a')::uuid
) THEN 1 ELSE 1/0 END AS "TD-07_select_own_sigue_funcionando";

ROLLBACK;

\echo ''
\echo '=== PASS: TD-01..TD-07 (5 negativos + 2 positive controls) ==='
\echo 'Nota: este test NO sustituye la prueba HTTP real de que PATCH /rest/v1/trusted_devices retorna 403'
\echo '— psql con SET LOCAL ROLE prueba el modelo Postgres; PostgREST cumple cuando los grants faltan.'
