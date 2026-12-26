-- ya aplicado en producción (2026-12-20)
--
-- Limpieza de permisos EXECUTE residuales a anon en funciones SECURITY DEFINER
-- internas del esquema public, y documentación de las que legítimamente son
-- ejecutables por anon (portal público con validación interna por token).
--
-- CONTEXTO
-- El advisor `anon_security_definer_function_executable` listaba 10 funciones
-- del esquema `public` marcadas como SECURITY DEFINER y con GRANT EXECUTE a
-- `anon`. Tras revisión caso-por-caso:
--
-- Legítimas (7): cada una valida internamente un token firmado o un honeypot
-- antes de operar; necesitan ser ejecutables por anon porque sirven al portal
-- público de paciente / intake / documental (sin login).
--   portal_view(text)
--   portal_appointment_action(text, uuid, text, text)
--   service_request_view(text)
--   service_request_doc_register(text, text, text, text, bigint)
--   service_request_create(jsonb)
--   client_document_ars_options(uuid)
--   client_document_portal_context(uuid)
--
-- Internas (3): ya exigen auth.uid() (o service_role) en su cuerpo y lanzan
-- 42501 si no hay sesión. El GRANT a `anon` era residuo de un copy-paste
-- histórico; las llamadas anon siempre habrían fallado igualmente.
--   confirm_held_appointment(uuid, text, text, text, text, text)
--   hold_appointment_slot(uuid, uuid, date, time, integer, text, text, text,
--                         text, uuid, integer)
--   release_held_slot(uuid)
--
-- EFECTO
-- - Advisor `anon_security_definer_function_executable`: 10 → 7.
-- - Comportamiento sin cambios para authenticated y service_role.
-- - Prevención de regresión: COMMENT ON FUNCTION en las 10 documentando el
--   motivo (mismo patrón que PR #335 usó para las 107 tablas DEFINER-only).

-- 1. REVOKE EXECUTE a anon de 3 funciones internas que exigen sesión
revoke execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) from anon;
revoke execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) from anon;
revoke execute on function public.release_held_slot(uuid) from anon;

-- 2. Documentar las 3 revocadas (prevenir regresión por copy-paste futuro)
comment on function public.confirm_held_appointment(uuid, text, text, text, text, text) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() + app.appointment_can_book. Portal público NO debe ejecutarla.';
comment on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() + app.appointment_can_book. Portal público NO debe ejecutarla.';
comment on function public.release_held_slot(uuid) is
  '[anon-revoked 2026-12-20] Interna: requiere auth.uid() o service_role. Portal público NO debe ejecutarla.';

-- 3. Documentar las 7 legítimamente ejecutables por anon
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
