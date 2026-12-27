-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028063105  name: drop_old_support_view_start_overload

-- CREATE OR REPLACE con una firma distinta crea una sobrecarga nueva en vez de
-- reemplazar la función; quedaron support_view_start(uuid) y support_view_start(uuid,uuid)
-- a la vez, lo que puede hacer que PostgREST no sepa cuál usar. Se quita la vieja.
DROP FUNCTION IF EXISTS public.support_view_start(uuid);
