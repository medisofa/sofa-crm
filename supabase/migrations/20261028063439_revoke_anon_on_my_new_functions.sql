-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028063439  name: revoke_anon_on_my_new_functions

-- SOFA · El proyecto revocó EXECUTE de PUBLIC/anon por defecto en todas las
-- funciones (ver migración 20261027000200_revoke_anon_default_execute.sql),
-- dejando solo un puñado de entradas públicas verificadas. Las funciones que
-- agregué esta sesión se crearon con CREATE OR REPLACE sin ese REVOKE
-- explícito, así que Postgres las dejó con el EXECUTE por defecto a PUBLIC
-- (incluye anon). Se rechazan igual por sus propias validaciones internas
-- (is_staff, auth.uid(), role_for_org), pero no deben quedar expuestas.

REVOKE ALL ON FUNCTION public.support_view_start(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.support_view_start(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.support_view_end(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.support_view_end(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.clinical_access_request(uuid, int, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clinical_access_request(uuid, int, text) TO authenticated;

REVOKE ALL ON FUNCTION public.clinical_access_pending(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clinical_access_pending(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.clinical_access_respond(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clinical_access_respond(uuid, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.clinical_access_active(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clinical_access_active(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.clinical_access_revoke(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clinical_access_revoke(uuid) TO authenticated;

REVOKE ALL ON FUNCTION app.view_as_user() FROM PUBLIC, anon, authenticated;
-- view_as_user() no se llama directo desde el cliente: solo la usan otras
-- funciones SECURITY DEFINER (capturer_providers, capturer_org_ids,
-- capturer_can, patient_access), que corren con el dueño de la función y no
-- necesitan permiso explícito de "authenticated" para invocarla internamente.;
