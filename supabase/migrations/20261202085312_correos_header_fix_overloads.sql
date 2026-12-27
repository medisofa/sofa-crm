-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261202085312  name: correos_header_fix_overloads


-- Drop sobrecargas huérfanas. Las nuevas son superset con defaults null.
drop function if exists app.email_render(text, jsonb, integer, uuid, text);
drop function if exists app.email_enqueue_external(text, text, text, jsonb, text, uuid, timestamptz);
