-- aplicada-primero: PENDIENTE DE APROBACION PARA PRODUCCION.
--                   Pfinal-C de ETAPA 02 (#360). Hardening de ACL para
--                   funciones _test_* y qa_* expuestas a authenticated/anon.
--
-- ============================================================================
-- HARDENING DE ACL - FUNCIONES DE TEST EXPUESTAS INDEBIDAMENTE
-- ============================================================================
-- Diagnostico 2026-12-26 contra produccion (proyecto bpwjhgpzhzhiocoxrvzq):
-- 4 funciones del esquema app tienen EXECUTE accesible a 'authenticated'
-- y 'anon'. Las 3 _test_* son SECURITY DEFINER, lo que las hace criticas:
-- un anon puede ejecutarlas y potencialmente escalar vision.
--
--   app._test_branch2()               DEFINER  auth=true anon=true
--   app._test_uid()                   DEFINER  auth=true anon=true
--   app._test_visible_org_ids_sql()   DEFINER  auth=true anon=true
--   app.qa_run_tests_hospital_progress() INVOKER auth=true anon=true
--
-- Las otras ~110 funciones qa_* ya tienen auth=false anon=false (correcto).
-- Esta migracion corrige las 4 asi:
--   - REVOKE EXECUTE FROM public, anon, authenticated
--   - GRANT EXECUTE TO service_role (ya lo tiene, idempotente)
-- Solo postgres/service_role puede ejecutarlas, consistente con el resto.
--
-- Nota: la migracion se versiona AHORA pero NO se aplica a prod todavia.
-- Requiere aprobacion explicita del usuario para apply (override de ETAPA 02).
-- En reset limpio ejecuta normalmente despues de los snapshots originales
-- que definen estas funciones.
-- ============================================================================

-- Las 3 funciones _test_* son herramientas internas de debug/QA.
-- Ninguna debe ser accesible a roles cliente/anon.

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
             WHERE n.nspname='app' AND p.proname='_test_branch2') THEN
    REVOKE EXECUTE ON FUNCTION app._test_branch2() FROM public;
    REVOKE EXECUTE ON FUNCTION app._test_branch2() FROM anon;
    REVOKE EXECUTE ON FUNCTION app._test_branch2() FROM authenticated;
  END IF;

  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
             WHERE n.nspname='app' AND p.proname='_test_uid') THEN
    REVOKE EXECUTE ON FUNCTION app._test_uid() FROM public;
    REVOKE EXECUTE ON FUNCTION app._test_uid() FROM anon;
    REVOKE EXECUTE ON FUNCTION app._test_uid() FROM authenticated;
  END IF;

  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
             WHERE n.nspname='app' AND p.proname='_test_visible_org_ids_sql') THEN
    REVOKE EXECUTE ON FUNCTION app._test_visible_org_ids_sql() FROM public;
    REVOKE EXECUTE ON FUNCTION app._test_visible_org_ids_sql() FROM anon;
    REVOKE EXECUTE ON FUNCTION app._test_visible_org_ids_sql() FROM authenticated;
  END IF;

  IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
             WHERE n.nspname='app' AND p.proname='qa_run_tests_hospital_progress') THEN
    REVOKE EXECUTE ON FUNCTION app.qa_run_tests_hospital_progress() FROM public;
    REVOKE EXECUTE ON FUNCTION app.qa_run_tests_hospital_progress() FROM anon;
    REVOKE EXECUTE ON FUNCTION app.qa_run_tests_hospital_progress() FROM authenticated;
  END IF;
END
$$;

-- Verificacion post-REVOKE: todas las _test_/qa_ expuestas deben leer false.
-- (Ejecutar manualmente en prod despues del apply:)
--   SELECT p.proname,
--          has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth,
--          has_function_privilege('anon', p.oid, 'EXECUTE') AS anon
--   FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--   WHERE n.nspname='app' AND p.proname IN (
--     '_test_branch2','_test_uid','_test_visible_org_ids_sql',
--     'qa_run_tests_hospital_progress'
--   );
--   -- Esperado: todas con auth=false anon=false
