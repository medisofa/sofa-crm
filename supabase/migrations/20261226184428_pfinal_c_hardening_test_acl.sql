-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261226184428  name: pfinal_c_hardening_test_acl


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
