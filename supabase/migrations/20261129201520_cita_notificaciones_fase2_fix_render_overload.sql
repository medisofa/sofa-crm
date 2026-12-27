-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129201520  name: cita_notificaciones_fase2_fix_render_overload


-- Fix: eliminar la sobrecarga vieja de app.email_render (4 args) que quedó huérfana
-- al añadir p_footer_override en el PR #224. La nueva (5 args) es superset y
-- es compatible hacia atrás porque p_footer_override tiene default null.
drop function if exists app.email_render(text, jsonb, integer, uuid);
