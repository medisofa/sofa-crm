-- ya aplicado en producción (2026-12-21)
--
-- Agrega el cron 'email-drain-tick' que invoca cada 5 minutos el Edge Function
-- enviar-correos vía net.http_post, para que la cola de correos se drene sola
-- sin depender de que un operador abra la pantalla Cola de Correos.
--
-- Diseño:
--   • app.email_drain_tick() lee el secreto compartido (CORREOS_SECRETO) desde
--     Vault — sofa_correos_secret — y dispara un net.http_post asíncrono
--     (fire-and-forget) al Edge Function enviar-correos con los headers
--     Authorization (anon JWT, público) y x-sofa-secreto.
--   • El gate email_drain_enabled() del propio Edge Function decide si procesa
--     la cola: si el admin apagó el toggle «Avisos encendidos» en Config, el
--     Edge Function devuelve 503 y el tick termina como no-op, sin tocar
--     public.email_queue.
--   • La función es SECURITY DEFINER y queda REVOCA ALL a authenticated/anon;
--     solo postgres (el usuario del cron) la ejecuta.
--   • Idempotencia: la migración desprograma primero cualquier job previo con
--     el mismo nombre antes de programarlo de nuevo.
--
-- Trazo de cada ejecución en net._http_response (status_code, content,
-- error_msg); para auditoría manual rápida:
--
--   SELECT id, status_code, content, created
--   FROM net._http_response
--   ORDER BY id DESC LIMIT 20;

CREATE OR REPLACE FUNCTION app.email_drain_tick()
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_secret     text;
  v_request_id bigint;
BEGIN
  SELECT decrypted_secret
    INTO v_secret
    FROM vault.decrypted_secrets
   WHERE name = 'sofa_correos_secret'
   LIMIT 1;

  IF v_secret IS NULL OR length(v_secret) = 0 THEN
    RAISE WARNING 'email_drain_tick: sofa_correos_secret ausente o vacio; tick omitido';
    RETURN NULL;
  END IF;

  SELECT net.http_post(
    url := 'https://bpwjhgpzhzhiocoxrvzq.supabase.co/functions/v1/enviar-correos',
    headers := jsonb_build_object(
      'Content-Type',   'application/json',
      'Authorization',  'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJwd2poZ3B6aHpoaW9jb3hydnpxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA0NTY2MTcsImV4cCI6MjEwNjAzMjYxN30.ArNU1eDzVj4c3XtV4ZBS1HVsEOVRQpq7IT8hYcENVaA',
      'x-sofa-secreto', v_secret
    ),
    body := jsonb_build_object('limite', 50),
    timeout_milliseconds := 30000
  )
    INTO v_request_id;

  RETURN v_request_id;
END;
$$;

COMMENT ON FUNCTION app.email_drain_tick() IS
  'Cron tick de cola de correos. Lee sofa_correos_secret de Vault, dispara '
  'net.http_post (fire-and-forget) al Edge Function enviar-correos. El gate '
  'email_drain_enabled() del propio Edge Function decide si procesa la cola; '
  'si esta apagado, 503 no-op sin tocar public.email_queue.';

-- Solo postgres (dueno del cron) ejecuta este tick. Ningun rol de usuario lo invoca.
REVOKE ALL ON FUNCTION app.email_drain_tick() FROM PUBLIC;
REVOKE ALL ON FUNCTION app.email_drain_tick() FROM authenticated, anon;

-- Idempotencia: si por alguna razon el job ya existe, lo desprogramamos primero.
DO $$
DECLARE
  v_jobid bigint;
BEGIN
  SELECT jobid INTO v_jobid FROM cron.job WHERE jobname = 'email-drain-tick';
  IF v_jobid IS NOT NULL THEN
    PERFORM cron.unschedule(v_jobid);
  END IF;
END
$$;

-- Programar: cada 5 minutos
SELECT cron.schedule(
  'email-drain-tick',
  '*/5 * * * *',
  $CRON$SELECT app.email_drain_tick();$CRON$
);
