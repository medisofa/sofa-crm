-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208071611  name: client_submission_ok_truly_fail_closed_etapa05

CREATE OR REPLACE FUNCTION app.client_submission_ok(p_submission uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.submissions s
     where s.id = p_submission
       and app.client_provider_ok(s.provider_id)
  );
$function$;

COMMENT ON FUNCTION app.client_submission_ok(uuid) IS
'Clinica_propio helper: truly fail-closed. Devuelve true solo si la submission existe y el provider pasa client_provider_ok. NULL submission_id devuelve false. Hardened en Etapa 05 Fase A del audit SOFA-UX-2026.';
