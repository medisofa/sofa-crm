-- Ya aplicado en producción (Supabase apply_migration 2026-12-28).
-- Conservar firma, propietario, permisos, MFA y vigencia. Abortar si cambió el cuerpo.
DO $fix$
DECLARE
  fn regprocedure := 'public.register_trusted_device(text,text)'::regprocedure;
  ddl text;
BEGIN
  IF (SELECT md5(prosrc) FROM pg_catalog.pg_proc WHERE oid = fn)
      IS DISTINCT FROM '49b6e1939cbc455b83be765bb13e7ee3' THEN
    RAISE EXCEPTION 'Definición inesperada de register_trusted_device';
  END IF;
  ddl := pg_catalog.pg_get_functiondef(fn);
  ddl := replace(ddl, 'and expires_at > now()', 'and trusted_devices.expires_at > now()');
  ddl := replace(ddl, 'returning id into v_id;', 'returning trusted_devices.id into v_id;');
  EXECUTE ddl;
  IF (SELECT md5(prosrc) FROM pg_catalog.pg_proc WHERE oid = fn)
      IS DISTINCT FROM 'd308cf0f9ef586e95c48f2b7917edc4c' THEN
    RAISE EXCEPTION 'El cambio no coincide con las dos referencias previstas';
  END IF;
END
$fix$;
