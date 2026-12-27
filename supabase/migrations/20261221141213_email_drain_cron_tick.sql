-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261221141213  name: email_drain_cron_tick


-- ============================================================================
-- app.email_drain_tick() + cron 'email-drain-tick' (cada 5 min)
--
-- Invoca el Edge Function enviar-correos de forma asíncrona vía net.http_post.
-- Lee el secreto compartido (CORREOS_SECRETO) desde Vault, nunca lo hardcodea.
-- El gate email_drain_enabled() del propio Edge Function decide si procesa:
-- si el admin apagó el toggle en Config, el Edge Function devuelve 503 y el
-- tick termina como no-op sin tocar public.email_queue.
--
-- La anon JWT está hardcodeada: es una clave pública (ya vive en index.html
-- del cliente) — no es información sensible.
-- ============================================================================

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
