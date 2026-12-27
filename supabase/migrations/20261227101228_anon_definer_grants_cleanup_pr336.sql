-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261227101228  name: anon_definer_grants_cleanup_pr336


-- PR #336: revocar EXECUTE anon de 3 funciones SECURITY DEFINER internas y documentar las 10
revoke execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) from anon;
revoke execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) from anon;
revoke execute on function public.release_held_slot(uuid) from anon;

comment on function public.confirm_held_appointment(uuid, text, text, text, text, text) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() + app.appointment_can_book. Portal público NO debe ejecutarla.';
comment on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() + app.appointment_can_book. Portal público NO debe ejecutarla.';
comment on function public.release_held_slot(uuid) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() o service_role. Portal público NO debe ejecutarla.';

comment on function public.portal_view(text) is
  '[anon-ok] Portal público de paciente: valida token (sha256 + expires_at + revoked_at). Debe ser ejecutable por anon.';
comment on function public.portal_appointment_action(text, uuid, text, text) is
  '[anon-ok] Portal público de paciente: acciones sobre cita con token. Validación interna por app.portal_link_by_token.';
comment on function public.service_request_view(text) is
  '[anon-ok] Portal público de intake: ver solicitud por token. Validación interna por app.intake_by_token.';
comment on function public.service_request_doc_register(text, text, text, text, bigint) is
  '[anon-ok] Portal público de intake: registrar documento subido con token. Validación interna por app.intake_by_token + match de operator_id/upload_key.';
comment on function public.service_request_create(jsonb) is
  '[anon-ok] Portal público de intake: crear solicitud nueva. Validación por honeypot (campo website) + datos requeridos.';
comment on function public.client_document_ars_options(uuid) is
  '[anon-ok] Portal público documental: lista ARS visibles para una org. Filtrado interno por app.visible_org_ids() / app.can().';
comment on function public.client_document_portal_context(uuid) is
  '[anon-ok] Portal público documental: contexto de org. Validación interna por app.can() y app.client_limited().';
