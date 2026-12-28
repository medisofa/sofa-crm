-- SOFA · Barrida de seguridad · Hardening de 6 RPCs SECURITY DEFINER sensibles
-- YA APLICADA EN PRODUCCIÓN (2026-12-16, sesión claude).
-- Verificación post-apply (query sobre pg_proc + aclexplode):
--   6/6 funciones con search_path fijo (set_submission_ecf ahora también)
--   6/6 funciones con anon SIN execute (las 5 revocadas + set_submission_ecf que ya era así)
--   6/6 funciones con authenticated preservando execute (sin regresión para la UI)
--
-- CONTEXTO
-- El advisor de seguridad de Supabase (2026-12-16) reportó dos clases de hallazgos relevantes:
--
--   1) function_search_path_mutable en public.set_submission_ecf:
--      es SECURITY DEFINER y actualiza public.submissions (facturación ARS),
--      pero no fija SET search_path. Llama a app.role_for_org y set_config contra el
--      search_path del llamador. Si alguien pudiera crear un objeto con uno de esos
--      nombres en un schema que preceda en el search_path, habría bypass.
--      Riesgo residual: BAJO (no hay CREATE en schemas públicos para el rol authenticated),
--      pero cerrar el vector es defensa en profundidad y alinea la función con el patrón
--      del resto del catálogo DEFINER del proyecto.
--
--   2) anon_security_definer_function_executable en 5 funciones clínicas/facturación:
--        - public.annul_submission
--        - public.append_to_signed_encounter
--        - public.sign_encounter
--        - public.sign_encounter_and_queue
--        - public.ncf_duplicates
--      Las 5 tienen ACL "anon=X/postgres" (anon puede ejecutarlas) pero la primera línea
--      del cuerpo es "if auth.uid() is null then raise exception 'Sesión requerida'".
--      No hay bypass real HOY porque el guard interno levanta. Pero conceder EXECUTE
--      a anon sin necesidad de negocio es principio de menor privilegio violado: un
--      olvido futuro en el guard (en una rama lateral) sería explotable por un cliente
--      anónimo. El REVOKE cierra el vector por diseño sin cambiar comportamiento
--      operacional (hoy todas estas se llaman desde flujos con sesión; ningún portal
--      público las usa).
--
-- QUIÉN LAS USA (comprobado en js/):
--   set_submission_ecf           → modules/radicaciones.js (admin + MFA-fresh)
--   annul_submission             → modules/radicaciones.js (admin)
--   append_to_signed_encounter   → modules/expediente-hce.js (médico firmante)
--   sign_encounter               → modules/expediente-hce.js
--   sign_encounter_and_queue     → modules/expediente-hce.js
--   ncf_duplicates               → modules/radicaciones.js (admin)
--
-- Ninguna requiere anon. Portal público usa otras funciones (portal_*, service_request_*).
--
-- PLAN DE APLICACIÓN
--   1. mcp__Supabase__apply_migration con este archivo (bloque único, transacción implícita).
--   2. Verificación A/B inmediata en producción:
--      SET LOCAL ROLE anon;
--      SELECT public.annul_submission('00000000-0000-0000-0000-000000000000'::uuid, 'test', false);
--        → esperado: ERROR 42501 permission denied
--      RESET ROLE;
--   3. Smoke de callers existentes como super_admin desde la UI (una acción por función).
--   4. Actualizar el header de este archivo a "Ya aplicada en producción (YYYY-MM-DD)".
--
-- ROLLBACK (si algo falla post-merge)
--   GRANT EXECUTE ON FUNCTION public.annul_submission(uuid,text,boolean) TO anon;
--   GRANT EXECUTE ON FUNCTION public.append_to_signed_encounter(uuid,jsonb,text,text) TO anon;
--   GRANT EXECUTE ON FUNCTION public.sign_encounter(uuid,jsonb) TO anon;
--   GRANT EXECUTE ON FUNCTION public.sign_encounter_and_queue(uuid,jsonb,text) TO anon;
--   GRANT EXECUTE ON FUNCTION public.ncf_duplicates(uuid,text) TO anon;
--   ALTER FUNCTION public.set_submission_ecf(uuid,text,text,date,text) RESET search_path;

-- ──────────────────────────────────────────────────────────────────────────────
-- 1) search_path fijo en set_submission_ecf
-- ──────────────────────────────────────────────────────────────────────────────
-- Las referencias ya están schema-qualified (public.submissions, app.role_for_org,
-- set_config). Fijar search_path a '' basta: ningún identificador queda sin schema.
-- set_config es una función built-in en pg_catalog que siempre resuelve contra el
-- search_path interno del motor (no el de la función), así que el PERFORM funciona
-- aunque search_path esté vacío (pg_catalog siempre está implícito).

ALTER FUNCTION public.set_submission_ecf(uuid, text, text, date, text)
  SET search_path = '';

-- ──────────────────────────────────────────────────────────────────────────────
-- 2) REVOKE EXECUTE FROM anon en las 5 funciones sensibles
-- ──────────────────────────────────────────────────────────────────────────────
-- Se preserva el EXECUTE para authenticated y service_role, que es como se invocan hoy.

REVOKE EXECUTE ON FUNCTION public.annul_submission(uuid, text, boolean) FROM anon;
REVOKE EXECUTE ON FUNCTION public.append_to_signed_encounter(uuid, jsonb, text, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.sign_encounter(uuid, jsonb) FROM anon;
REVOKE EXECUTE ON FUNCTION public.sign_encounter_and_queue(uuid, jsonb, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.ncf_duplicates(uuid, text) FROM anon;
