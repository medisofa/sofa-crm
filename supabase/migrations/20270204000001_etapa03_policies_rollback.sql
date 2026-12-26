-- -----------------------------------------------------------------------------
-- ETAPA 03 PR 2 - ROLLBACK de 20270204000000
-- -----------------------------------------------------------------------------
-- aplicada-primero: no aplica (rollback bajo demanda, solo si prod se vuelve).
--
-- Revierte las 28 policies de 'TO authenticated' de vuelta a 'TO PUBLIC'
-- byte-a-byte respecto al estado pre-PR 2 en produccion (2026-12-26).
-- Mismo patron DROP+CREATE idempotente envuelto en una sola transaccion.
--
-- Uso: ejecutar MANUALMENTE solo si el apply de 20270204000000 produjo
-- un bug de acceso en runtime y hay que revertir rapido. No se espera
-- usar esta migracion en el flujo normal. La version de ETAPA 03 PR 1
-- (snapshots) tambien habria que revertirla como paso aparte.
--
-- Expresiones transcritas byte-a-byte desde el estado prod pre-apply.
-- -----------------------------------------------------------------------------

BEGIN;

-- 1. appointments.appointments_select
DROP POLICY IF EXISTS appointments_select ON public.appointments;
CREATE POLICY appointments_select ON public.appointments
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (app.appointment_access(provider_id, center_id, false));

-- 2. assistant_scopes.assistant_scopes_select
DROP POLICY IF EXISTS assistant_scopes_select ON public.assistant_scopes;
CREATE POLICY assistant_scopes_select ON public.assistant_scopes
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'operations'::text]) AS can_orgs))));

-- 3. contacts.contacts_clinica_propio
DROP POLICY IF EXISTS contacts_clinica_propio ON public.contacts;
CREATE POLICY contacts_clinica_propio ON public.contacts
  AS RESTRICTIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 4. glosa_cause_catalog.glosa_cause_catalog_read
DROP POLICY IF EXISTS glosa_cause_catalog_read ON public.glosa_cause_catalog;
CREATE POLICY glosa_cause_catalog_read ON public.glosa_cause_catalog
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((app.is_staff() OR (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text])))))));

-- 5. hospital_report_log.hospital_report_log_insert
DROP POLICY IF EXISTS hospital_report_log_insert ON public.hospital_report_log;
CREATE POLICY hospital_report_log_insert ON public.hospital_report_log
  AS PERMISSIVE FOR INSERT TO PUBLIC
  WITH CHECK ((( SELECT auth.uid() AS uid) = author_id));

-- 6. hospital_report_log.hospital_report_log_select
DROP POLICY IF EXISTS hospital_report_log_select ON public.hospital_report_log;
CREATE POLICY hospital_report_log_select ON public.hospital_report_log
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((( SELECT auth.uid() AS uid) = author_id) OR app.is_staff() OR ((shared_with_admin = true) AND (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND (ou.organization_id = hospital_report_log.organization_id) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text, 'client'::text]))))))));

-- 7. marketing_activities.marketing_activities_rw
DROP POLICY IF EXISTS marketing_activities_rw ON public.marketing_activities;
CREATE POLICY marketing_activities_rw ON public.marketing_activities
  AS PERMISSIVE FOR ALL TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));

-- 8. marketing_materials.marketing_materials_rw
DROP POLICY IF EXISTS marketing_materials_rw ON public.marketing_materials;
CREATE POLICY marketing_materials_rw ON public.marketing_materials
  AS PERMISSIVE FOR ALL TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));

-- 9. message_queue.message_queue_select
DROP POLICY IF EXISTS message_queue_select ON public.message_queue;
CREATE POLICY message_queue_select ON public.message_queue
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((((kind = ANY (ARRAY['recordatorio_cita'::text, 'seguimiento_cita'::text, 'control_pendiente'::text, 'reprogramar_cita'::text, 'cobro_pendiente'::text, 'agenda_medico'::text])) AND app.consultorio_access(provider_id, false) AND app.capturer_can(provider_id, 'whatsapp'::text)) OR ((kind = 'resumen_semanal'::text) AND (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text, 'client'::text, 'assistant'::text, 'operations'::text, 'glosas'::text, 'auditor'::text]) AS can_orgs)))));

-- 10. office_receptions.office_receptions_clinica_propio
DROP POLICY IF EXISTS office_receptions_clinica_propio ON public.office_receptions;
CREATE POLICY office_receptions_clinica_propio ON public.office_receptions
  AS RESTRICTIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 11. patients.patients_select
DROP POLICY IF EXISTS patients_select ON public.patients;
CREATE POLICY patients_select ON public.patients
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (app.patient_row_access(id, organization_id, created_by));

-- 12. provider_blocks.provider_blocks_select
DROP POLICY IF EXISTS provider_blocks_select ON public.provider_blocks;
CREATE POLICY provider_blocks_select ON public.provider_blocks
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (app.consultorio_access(provider_id, false));

-- 13. provider_schedules.provider_schedules_select
DROP POLICY IF EXISTS provider_schedules_select ON public.provider_schedules;
CREATE POLICY provider_schedules_select ON public.provider_schedules
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((app.consultorio_access(provider_id, false) OR (center_id IN ( SELECT app.reception_centers() AS reception_centers))));

-- 14. reception_scopes.reception_scopes_select
DROP POLICY IF EXISTS reception_scopes_select ON public.reception_scopes;
CREATE POLICY reception_scopes_select ON public.reception_scopes
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (organization_id IN ( SELECT app.can_orgs(ARRAY['super_admin'::text, 'admin'::text]) AS can_orgs))));

-- 15-18. rpc_idempotency (4 policies)
DROP POLICY IF EXISTS rpc_idempotency_no_delete ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_delete ON public.rpc_idempotency
  AS PERMISSIVE FOR DELETE TO PUBLIC USING (false);

DROP POLICY IF EXISTS rpc_idempotency_no_insert ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_insert ON public.rpc_idempotency
  AS PERMISSIVE FOR INSERT TO PUBLIC WITH CHECK (false);

DROP POLICY IF EXISTS rpc_idempotency_no_update ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_no_update ON public.rpc_idempotency
  AS PERMISSIVE FOR UPDATE TO PUBLIC USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS rpc_idempotency_read ON public.rpc_idempotency;
CREATE POLICY rpc_idempotency_read ON public.rpc_idempotency
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((staff_user = ( SELECT auth.uid() AS uid)) OR ((organization_id IS NOT NULL) AND (app.role_for_org(organization_id) IS NOT NULL)) OR app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));

-- 19-22. simon_requests (4 policies)
DROP POLICY IF EXISTS simon_requests_clinica_propio ON public.simon_requests;
CREATE POLICY simon_requests_clinica_propio ON public.simon_requests
  AS RESTRICTIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

DROP POLICY IF EXISTS simon_requests_insert ON public.simon_requests;
CREATE POLICY simon_requests_insert ON public.simon_requests
  AS PERMISSIVE FOR INSERT TO PUBLIC
  WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'medico'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));

DROP POLICY IF EXISTS simon_requests_select ON public.simon_requests;
CREATE POLICY simon_requests_select ON public.simon_requests
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));

DROP POLICY IF EXISTS simon_requests_update ON public.simon_requests;
CREATE POLICY simon_requests_update ON public.simon_requests
  AS PERMISSIVE FOR UPDATE TO PUBLIC
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])))
  WITH CHECK (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) AND app.is_staff(ARRAY['owner'::text, 'admin'::text, 'facturacion'::text, 'codificador'::text])));

-- 23-26. support_view_sessions (4 policies)
DROP POLICY IF EXISTS support_view_sessions_delete ON public.support_view_sessions;
CREATE POLICY support_view_sessions_delete ON public.support_view_sessions
  AS PERMISSIVE FOR DELETE TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text]));

DROP POLICY IF EXISTS support_view_sessions_insert ON public.support_view_sessions;
CREATE POLICY support_view_sessions_insert ON public.support_view_sessions
  AS PERMISSIVE FOR INSERT TO PUBLIC
  WITH CHECK ((app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = ( SELECT auth.uid() AS uid))));

DROP POLICY IF EXISTS support_view_sessions_select ON public.support_view_sessions;
CREATE POLICY support_view_sessions_select ON public.support_view_sessions
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((app.is_staff(ARRAY['super_admin'::text]) OR (target_user_id = ( SELECT auth.uid() AS uid))));

DROP POLICY IF EXISTS support_view_sessions_update ON public.support_view_sessions;
CREATE POLICY support_view_sessions_update ON public.support_view_sessions
  AS PERMISSIVE FOR UPDATE TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text]))
  WITH CHECK ((app.is_staff(ARRAY['super_admin'::text]) AND (actor_id = ( SELECT auth.uid() AS uid))));

-- 27. tariff_import_log.tariff_import_log_clinica_propio
DROP POLICY IF EXISTS tariff_import_log_clinica_propio ON public.tariff_import_log;
CREATE POLICY tariff_import_log_clinica_propio ON public.tariff_import_log
  AS RESTRICTIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));

-- 28. trusted_devices.td_select_own
DROP POLICY IF EXISTS td_select_own ON public.trusted_devices;
CREATE POLICY td_select_own ON public.trusted_devices
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM organization_users ou
  WHERE ((ou.user_id = ( SELECT auth.uid() AS uid)) AND ou.is_active AND (ou.role_code = ANY (ARRAY['super_admin'::text, 'admin'::text])))))));

-- 29. user_onboarding.user_onboarding_self_sel
DROP POLICY IF EXISTS user_onboarding_self_sel ON public.user_onboarding;
CREATE POLICY user_onboarding_self_sel ON public.user_onboarding
  AS PERMISSIVE FOR SELECT TO PUBLIC
  USING ((user_id = ( SELECT auth.uid() AS uid)));

COMMIT;
