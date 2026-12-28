-- -----------------------------------------------------------------------------
-- ETAPA 03 PR 2 - Migrar 28 policies TO PUBLIC a TO authenticated
-- -----------------------------------------------------------------------------
-- aplicada-primero: PENDIENTE DE APROBACION PARA PRODUCCION.
--
-- Objetivo: defensa en profundidad sobre RLS. El guard interno
-- (auth.uid()=NULL en anon via visible_org_ids/is_staff/can_orgs) sigue
-- siendo efectivo; este cambio corta el acceso a anon una capa antes del
-- guard, de modo que un futuro refactor de las funciones guard no abra
-- un vector por accidente.
--
-- Postgres NO soporta ALTER POLICY ... TO rol (solo USING/CHECK/RENAME).
-- Patron obligado: DROP POLICY IF EXISTS + CREATE POLICY, envuelto en
-- una sola transaccion para que RLS nunca quede desprotegido entre
-- operaciones. Idempotente: re-aplicar es no-op seguro.
--
-- Expresiones USING/WITH CHECK transcritas byte-a-byte desde prod via
-- pg_get_expr(polqual, oid) / pg_get_expr(polwithcheck, oid).
--
-- 28 policies afectadas en 19 tablas.
-- Rollback disponible en: 20270204000001_etapa03_policies_rollback.sql
-- -----------------------------------------------------------------------------

BEGIN;

-- 1. appointments.appointments_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS appointments_select ON public.appointments;
CREATE POLICY appointments_select ON public.appointments
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (app.appointment_access(provider_id, center_id, false));

-- 2. assistant_scopes.assistant_scopes_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS assistant_scopes_select ON public.assistant_scopes;
CREATE POLICY assistant_scopes_select ON public.assistant_scopes
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'operations'::text]) AS can_orgs))));

-- 3. contacts.contacts_clinica_propio (ALL, RESTRICTIVE)
DROP POLICY IF EXISTS contacts_clinica_propio ON public.contacts;
CREATE POLICY contacts_clinica_propio ON public.contacts
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 4. glosa_cause_catalog.glosa_cause_catalog_read (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS glosa_cause_catalog_read ON public.glosa_cause_catalog;
CREATE POLICY glosa_cause_catalog_read ON public.glosa_cause_catalog
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((app.is_staff() OR (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text])))))));

-- 5. hospital_report_log.hospital_report_log_insert (INSERT, PERMISSIVE)
DROP POLICY IF EXISTS hospital_report_log_insert ON public.hospital_report_log;
CREATE POLICY hospital_report_log_insert ON public.hospital_report_log
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((( SELECT auth.uid() AS uid) = author_id));

-- 6. hospital_report_log.hospital_report_log_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS hospital_report_log_select ON public.hospital_report_log;
CREATE POLICY hospital_report_log_select ON public.hospital_report_log
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((( SELECT auth.uid() AS uid) = author_id) OR app.is_staff() OR ((shared_with_admin = true) AND (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND (ou.organization_id = hospital_report_log.organization_id) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text]))))))));

-- 7. marketing_activities.marketing_activities_rw (ALL, PERMISSIVE)
DROP POLICY IF EXISTS marketing_activities_rw ON public.marketing_activities;
CREATE POLICY marketing_activities_rw ON public.marketing_activities
  AS PERMISSIVE FOR ALL TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));

-- 8. marketing_materials.marketing_materials_rw (ALL, PERMISSIVE)
DROP POLICY IF EXISTS marketing_materials_rw ON public.marketing_materials;
CREATE POLICY marketing_materials_rw ON public.marketing_materials
  AS PERMISSIVE FOR ALL TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));

-- 9. message_queue.message_queue_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS message_queue_select ON public.message_queue;
CREATE POLICY message_queue_select ON public.message_queue
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((((kind = ANY (ARRAY['recordatorio_cita'::text, 'seguimiento_cita'::text, 'control_pendiente'::text, 'reprogramar_cita'::text, 'cobro_pendiente'::text, 'agenda_medico'::text])) AND app.consultorio_access(provider_id, false) AND app.capturer_can(provider_id, 'whatsapp'::text)) OR ((kind = 'resumen_semanal'::text) AND (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'client'::text, 'assistant'::text, 'operations'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)))));

-- 10. office_receptions.office_receptions_clinica_propio (ALL, RESTRICTIVE)
DROP POLICY IF EXISTS office_receptions_clinica_propio ON public.office_receptions;
CREATE POLICY office_receptions_clinica_propio ON public.office_receptions
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 11. patients.patients_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS patients_select ON public.patients;
CREATE POLICY patients_select ON public.patients
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (app.patient_row_access(id, organization_id, created_by));

-- 12. provider_blocks.provider_blocks_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS provider_blocks_select ON public.provider_blocks;
CREATE POLICY provider_blocks_select ON public.provider_blocks
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (app.consultorio_access(provider_id, false));

-- 13. provider_schedules.provider_schedules_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS provider_schedules_select ON public.provider_schedules;
CREATE POLICY provider_schedules_select ON public.provider_schedules
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((app.consultorio_access(provider_id, false) OR (center_id IN ( SELECT app.reception_centers() AS reception_centers))));

-- 14. reception_scopes.reception_scopes_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS reception_scopes_select ON public.reception_scopes;
CREATE POLICY reception_scopes_select ON public.reception_scopes
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text]) AS can_orgs))));

-- 15. rpc_idempotency.rpc_idempotency_no_delete (DELETE, PERMISSIVE, deny-all)
DROP POLICY IF EXISTS rpc_idempotency_no_delete ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_delete ON public.rpc_idempotency
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (false);

-- 16. rpc_idempotency.rpc_idempotency_no_insert (INSERT, PERMISSIVE, deny-all)
DROP POLICY IF EXISTS rpc_idempotency_no_insert ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_insert ON public.rpc_idempotency
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (false);

-- 17. rpc_idempotency.rpc_idempotency_no_update (UPDATE, PERMISSIVE, deny-all)
DROP POLICY IF EXISTS rpc_idempotency_no_update ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_update ON public.rpc_idempotency
  AS PERMISSIVE FOR UPDATE TO authenticated
  USING (false)
  WITH CHECK (false);

-- 18. rpc_idempotency.rpc_idempotency_read (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS rpc_idempotency_read ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_read ON public.rpc_idempotency
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((staff_user = ( SELECT auth.uid() AS uid)) OR ((organization_id IS NOT NULL) AND (app.role_for_org(organization_id) IS NOT NULL)) OR app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));

-- 19. simon_requests.simon_requests_clinica_propio (ALL, RESTRICTIVE)
DROP POLICY IF EXISTS simon_requests_clinica_propio ON public.simon_requests;
CREATE POLICY simon_requests_clinica_propio ON public.simon_requests
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 20. simon_requests.simon_requests_insert (INSERT, PERMISSIVE)
DROP POLICY IF EXISTS simon_requests_insert ON public.simon_requests;
CREATE POLICY simon_requests_insert ON public.simon_requests
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'medico'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));

-- 21. simon_requests.simon_requests_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS simon_requests_select ON public.simon_requests;
CREATE POLICY simon_requests_select ON public.simon_requests
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

-- 22. simon_requests.simon_requests_update (UPDATE, PERMISSIVE)
DROP POLICY IF EXISTS simon_requests_update ON public.simon_requests;
CREATE POLICY simon_requests_update ON public.simon_requests
  AS PERMISSIVE FOR UPDATE TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])))
  WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));

-- 23. support_view_sessions.support_view_sessions_delete (DELETE, PERMISSIVE)
DROP POLICY IF EXISTS support_view_sessions_delete ON public.support_view_sessions;
CREATE POLICY support_view_sessions_delete ON public.support_view_sessions
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text]));

-- 24. support_view_sessions.support_view_sessions_insert (INSERT, PERMISSIVE)
DROP POLICY IF EXISTS support_view_sessions_insert ON public.support_view_sessions;
CREATE POLICY support_view_sessions_insert ON public.support_view_sessions
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK ((app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = ( SELECT auth.uid() AS uid))));

-- 25. support_view_sessions.support_view_sessions_select (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS support_view_sessions_select ON public.support_view_sessions;
CREATE POLICY support_view_sessions_select ON public.support_view_sessions
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((app.is_staff(ARRAY['super_admin'::text]) OR (target_user_id = ( SELECT auth.uid() AS uid))));

-- 26. support_view_sessions.support_view_sessions_update (UPDATE, PERMISSIVE)
DROP POLICY IF EXISTS support_view_sessions_update ON public.support_view_sessions;
CREATE POLICY support_view_sessions_update ON public.support_view_sessions
  AS PERMISSIVE FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text]))
  WITH CHECK ((app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = ( SELECT auth.uid() AS uid))));

-- 27. tariff_import_log.tariff_import_log_clinica_propio (ALL, RESTRICTIVE)
DROP POLICY IF EXISTS tariff_import_log_clinica_propio ON public.tariff_import_log;
CREATE POLICY tariff_import_log_clinica_propio ON public.tariff_import_log
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 28. trusted_devices.td_select_own (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS td_select_own ON public.trusted_devices;
CREATE POLICY td_select_own ON public.trusted_devices
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text])))))));

-- 29. user_onboarding.user_onboarding_self_sel (SELECT, PERMISSIVE)
DROP POLICY IF EXISTS user_onboarding_self_sel ON public.user_onboarding;
CREATE POLICY user_onboarding_self_sel ON public.user_onboarding
  AS PERMISSIVE FOR SELECT TO authenticated
  USING ((user_id = ( SELECT auth.uid() AS uid)));

COMMIT;

-- Verificacion post-apply (ejecutar manualmente, debe retornar 0 filas):
-- SELECT c.relname, p.polname
-- FROM pg_policy p
-- JOIN pg_class c ON c.oid=p.polrelid
-- JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
-- WHERE p.polroles = ARRAY[0::oid];
