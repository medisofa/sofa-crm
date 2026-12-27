-- ya aplicado en producción (2026-12-21)
-- =========================================================================
-- Fix de inconsistencia en la configuración de correos.
--
-- Problema detectado durante la verificación de la cola de SOL-2026-0004:
-- `email_settings` tenía `enabled=false` y `provider='simulado'`, pero el
-- Edge Function `enviar-correos` llamaba a Resend en vivo (HTTP 401 en
-- `email_log` el 19-dic). La causa: el Edge Function lee `CORREO_PROVEEDOR`
-- (secreto de la función), no la tabla. Y `enabled` no se consultaba en
-- ningún gate: solo lo pintaba la UI. El toggle era decorativo.
--
-- Esta migración:
--   1) Crea `email_drain_enabled()` — gate SECURITY DEFINER que el Edge
--      Function consulta antes de `email_claim_batch`. Solo service_role.
--   2) `UPDATE email_settings SET enabled=true` para preservar el
--      comportamiento efectivo actual (el drain venía corriendo pese a
--      enabled=false; añadir el gate sin esto habría parado el drain).
--   3) `DROP COLUMN provider` — fosilizada: no se leía, no se podía
--      escribir desde la app (email_settings_set no la expone). El
--      proveedor real es CORREO_PROVEEDOR del secreto del Edge Function.
--   4) `email_settings_get()` sin `provider` ni `nota_proveedor` engañosa.
-- =========================================================================

CREATE OR REPLACE FUNCTION public.email_drain_enabled()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT coalesce(bool_or(enabled), false) FROM public.email_settings
$$;

REVOKE EXECUTE ON FUNCTION public.email_drain_enabled() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.email_drain_enabled() FROM anon;
REVOKE EXECUTE ON FUNCTION public.email_drain_enabled() FROM authenticated;
GRANT  EXECUTE ON FUNCTION public.email_drain_enabled() TO service_role;
COMMENT ON FUNCTION public.email_drain_enabled() IS
  'Gate del drain de correos. Solo invocado por el Edge Function enviar-correos (service_role). Devuelve coalesce(bool_or(enabled), false) para que el toggle de la UI apague el drain. [authenticated-revoked 2026-12-21]';

UPDATE public.email_settings SET enabled = true WHERE enabled IS DISTINCT FROM true;

ALTER TABLE public.email_settings DROP COLUMN IF EXISTS provider;

CREATE OR REPLACE FUNCTION public.email_settings_get()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_op uuid := app.email_admin_op();
  s    public.email_settings;
BEGIN
  SELECT * INTO s FROM public.email_settings x WHERE x.operator_id = v_op;
  RETURN jsonb_build_object(
    'enabled',          coalesce(s.enabled, false),
    'track_opens',      coalesce(s.track_opens, false),
    'max_attempts',     coalesce(s.max_attempts, 3),
    'backoff_minutes',  coalesce(s.backoff_minutes, 15),
    'glosa_days_ahead', coalesce(s.glosa_days_ahead, 3)
  );
END $$;

COMMENT ON FUNCTION public.email_settings_get() IS
  'Lee la configuración de correos del operador actual. El proveedor y credenciales se gestionan como secretos del Edge Function enviar-correos; no se exponen aquí.';
