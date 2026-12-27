-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216184842  name: hardening_sensitive_definer_functions

-- seg(hardening): fijar search_path en set_submission_ecf + revocar anon en 5 RPC sensibles — PR #322

ALTER FUNCTION public.set_submission_ecf(uuid, text, text, date, text)
  SET search_path = '';

REVOKE EXECUTE ON FUNCTION public.annul_submission(uuid, text, boolean) FROM anon;
REVOKE EXECUTE ON FUNCTION public.append_to_signed_encounter(uuid, jsonb, text, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.sign_encounter(uuid, jsonb) FROM anon;
REVOKE EXECUTE ON FUNCTION public.sign_encounter_and_queue(uuid, jsonb, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.ncf_duplicates(uuid, text) FROM anon;
