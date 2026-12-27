-- ya aplicado en produccion (2026-12-27)
--
-- Reemplaza PR #336 cerrado. El PR #336 original hacia solo REVOKE EXECUTE FROM anon
-- pero el ACL de las 3 funciones incluia GRANT a PUBLIC (=X/postgres), del que anon
-- hereda. El REVOKE solo-de-anon no quitaba el acceso heredado, y el advisor seguia
-- listandolas en anon_security_definer_function_executable.
--
-- Esta migracion revoca completamente: FROM public, FROM anon, y documenta las 10
-- funciones (3 revocadas + 7 legitimamente ejecutables por anon).
--
-- Verificacion post-apply:
--   has_function_privilege('anon', oid, 'EXECUTE') = false para las 3 internas
--   proacl = {postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres}

-- 1. REVOKE EXECUTE completo (FROM public + FROM anon por si acaso)
revoke execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) from public;
revoke execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) from anon;

revoke execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) from public;
revoke execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) from anon;

revoke execute on function public.release_held_slot(uuid) from public;
revoke execute on function public.release_held_slot(uuid) from anon;

-- 2. Documentar las 3 revocadas (prevenir regresion futura)
comment on function public.confirm_held_appointment(uuid, text, text, text, text, text) is
  '[anon-revoked 2026-12-27] Interna: requiere auth.uid() + app.appointment_can_book. Portal publico NO debe ejecutarla.';
comment on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) is
  '[anon-revoked 2026-12-27] Interna: requiere auth.uid() + app.appointment_can_book. Portal publico NO debe ejecutarla.';
comment on function public.release_held_slot(uuid) is
  '[anon-revoked 2026-12-27] Interna: requiere auth.uid() o service_role. Portal publico NO debe ejecutarla.';

-- 3. Documentar las 7 legitimamente anon-ejecutables
comment on function public.portal_view(text) is
  '[anon-ok] Portal publico de paciente: valida token (sha256 + expires_at + revoked_at). Debe ser ejecutable por anon.';
comment on function public.portal_appointment_action(text, uuid, text, text) is
  '[anon-ok] Portal publico de paciente: acciones sobre cita con token. Validacion interna por app.portal_link_by_token.';
comment on function public.service_request_view(text) is
  '[anon-ok] Portal publico de intake: ver solicitud por token. Validacion interna por app.intake_by_token.';
comment on function public.service_request_doc_register(text, text, text, text, bigint) is
  '[anon-ok] Portal publico de intake: registrar documento subido con token. Validacion interna por app.intake_by_token + match de operator_id/upload_key.';
comment on function public.service_request_create(jsonb) is
  '[anon-ok] Portal publico de intake: crear solicitud nueva. Validacion por honeypot (campo website) + datos requeridos.';
comment on function public.client_document_ars_options(uuid) is
  '[anon-ok] Portal publico documental: lista ARS visibles para una org. Filtrado interno por app.visible_org_ids() / app.can().';
comment on function public.client_document_portal_context(uuid) is
  '[anon-ok] Portal publico documental: contexto de org. Validacion interna por app.can() y app.client_limited().';
