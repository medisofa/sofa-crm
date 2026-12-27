-- ============================================================================
-- perf(rls): descomponer policies "_write" (cmd=ALL) en INSERT/UPDATE/DELETE
-- ============================================================================
--
-- CONTEXTO
-- --------
-- El advisor marca `multiple_permissive_policies` cuando dos o más policies
-- permissive cubren la misma acción (tabla, rol, cmd). PostgreSQL evalúa
-- TODAS las policies permissive aplicables y hace OR implícito. Cada policy
-- extra cuesta planner + overhead de ejecución.
--
-- El patrón más común en SOFA: una policy `<tabla>_select` (cmd=SELECT, lectura
-- amplia a authenticated activos) y una policy `<tabla>_write` (cmd=ALL, solo
-- staff admin). Como ALL incluye SELECT, cada SELECT contra la tabla evalúa
-- las dos policies.
--
-- FIX
-- ----
-- Para cada tabla afectada: eliminar la policy `_write` (cmd=ALL) y crearla
-- descompuesta en tres policies separadas:
--   <tabla>_insert  (cmd=INSERT, with_check=<same>)
--   <tabla>_update  (cmd=UPDATE, using=<same>, with_check=<same>)
--   <tabla>_delete  (cmd=DELETE, using=<same>)
-- La policy `_select` existente sigue cubriendo SELECT sin competencia.
--
-- Semánticamente idéntico: `USING X` sobre cmd=ALL aplica a SELECT+UPDATE+DELETE,
-- y `WITH CHECK Y` a INSERT+UPDATE. Al descomponer en 3 policies con el mismo
-- predicado, cada operación DML recibe el mismo filtro.
--
-- TABLAS EXCLUIDAS (requieren revisión separada por tener ≥3 policies)
--   - claim_duplicate_reviews (coexiste con claim_duplicate_reviews_clinica_propio)
--   - senasa_payment_certificates (coexiste con senasa_payment_certificates_clinica_propio)
--
-- 27 tablas tocadas en este PR. Resuelve ~27 warnings
-- `multiple_permissive_policies` (una por tabla × SELECT × rol).
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-16, sesión claude).
-- Verificación post-apply:
--   27/27 policies _write (cmd=ALL) eliminadas
--   81/81 policies nuevas creadas con cmd correcto (INSERT/UPDATE/DELETE)
--   claim_duplicate_reviews y senasa_payment_certificates intactas (excluidas por diseño)
--   24 _select existentes preservados sin cambio
-- Semántica preservada: el predicado único de ALL se replicó a las 3 operaciones.
-- Este archivo queda en el repo como registro del cambio aplicado.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
-- 1. app_settings (write cmd=ALL -> insert/update/delete)
-- ---------------------------------------------------------------------------
drop policy if exists app_settings_write on public.app_settings;

create policy app_settings_insert on public.app_settings
  for insert to authenticated
  with check (app.can_operator(operator_id, array['super_admin']));

create policy app_settings_update on public.app_settings
  for update to authenticated
  using (app.can_operator(operator_id, array['super_admin']))
  with check (app.can_operator(operator_id, array['super_admin']));

create policy app_settings_delete on public.app_settings
  for delete to authenticated
  using (app.can_operator(operator_id, array['super_admin']));

-- ---------------------------------------------------------------------------
-- 2. ars
-- ---------------------------------------------------------------------------
drop policy if exists ars_write on public.ars;

create policy ars_insert on public.ars
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_update on public.ars
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_delete on public.ars
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 3. ars_plans
-- ---------------------------------------------------------------------------
drop policy if exists ars_plans_write on public.ars_plans;

create policy ars_plans_insert on public.ars_plans
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_plans_update on public.ars_plans
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_plans_delete on public.ars_plans
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 4. ars_submission_windows
-- ---------------------------------------------------------------------------
drop policy if exists ars_submission_windows_write on public.ars_submission_windows;

create policy ars_submission_windows_insert on public.ars_submission_windows
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_submission_windows_update on public.ars_submission_windows
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy ars_submission_windows_delete on public.ars_submission_windows
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 5. claim_locations
-- ---------------------------------------------------------------------------
drop policy if exists claim_locations_write on public.claim_locations;

create policy claim_locations_insert on public.claim_locations
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy claim_locations_update on public.claim_locations
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy claim_locations_delete on public.claim_locations
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 6. claim_statuses
-- ---------------------------------------------------------------------------
drop policy if exists claim_statuses_write on public.claim_statuses;

create policy claim_statuses_insert on public.claim_statuses
  for insert to authenticated
  with check (app.is_staff(array['super_admin']));

create policy claim_statuses_update on public.claim_statuses
  for update to authenticated
  using ((select app.is_staff(array['super_admin'])))
  with check (app.is_staff(array['super_admin']));

create policy claim_statuses_delete on public.claim_statuses
  for delete to authenticated
  using ((select app.is_staff(array['super_admin'])));

-- ---------------------------------------------------------------------------
-- 7. claim_transitions
-- ---------------------------------------------------------------------------
drop policy if exists claim_transitions_write on public.claim_transitions;

create policy claim_transitions_insert on public.claim_transitions
  for insert to authenticated
  with check (app.is_staff(array['super_admin']));

create policy claim_transitions_update on public.claim_transitions
  for update to authenticated
  using ((select app.is_staff(array['super_admin'])))
  with check (app.is_staff(array['super_admin']));

create policy claim_transitions_delete on public.claim_transitions
  for delete to authenticated
  using ((select app.is_staff(array['super_admin'])));

-- ---------------------------------------------------------------------------
-- 8. document_requirements
-- ---------------------------------------------------------------------------
drop policy if exists document_requirements_write on public.document_requirements;

create policy document_requirements_insert on public.document_requirements
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy document_requirements_update on public.document_requirements
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy document_requirements_delete on public.document_requirements
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 9. document_rules
-- ---------------------------------------------------------------------------
drop policy if exists document_rules_write on public.document_rules;

create policy document_rules_insert on public.document_rules
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy document_rules_update on public.document_rules
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy document_rules_delete on public.document_rules
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 10. document_types
-- ---------------------------------------------------------------------------
drop policy if exists document_types_write on public.document_types;

create policy document_types_insert on public.document_types
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy document_types_update on public.document_types
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy document_types_delete on public.document_types
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 11. glosa_cause_catalog  (roles=public, role staff cubre admin/glosas)
-- ---------------------------------------------------------------------------
drop policy if exists glosa_cause_catalog_write on public.glosa_cause_catalog;

create policy glosa_cause_catalog_insert on public.glosa_cause_catalog
  for insert to public
  with check (app.is_staff(array['super_admin','admin','glosas']));

create policy glosa_cause_catalog_update on public.glosa_cause_catalog
  for update to public
  using (app.is_staff(array['super_admin','admin','glosas']))
  with check (app.is_staff(array['super_admin','admin','glosas']));

create policy glosa_cause_catalog_delete on public.glosa_cause_catalog
  for delete to public
  using (app.is_staff(array['super_admin','admin','glosas']));

-- ---------------------------------------------------------------------------
-- 12. glosa_reasons
-- ---------------------------------------------------------------------------
drop policy if exists glosa_reasons_write on public.glosa_reasons;

create policy glosa_reasons_insert on public.glosa_reasons
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy glosa_reasons_update on public.glosa_reasons
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy glosa_reasons_delete on public.glosa_reasons
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 13. habilitation_requirements
-- ---------------------------------------------------------------------------
drop policy if exists habilitation_requirements_write on public.habilitation_requirements;

create policy habilitation_requirements_insert on public.habilitation_requirements
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy habilitation_requirements_update on public.habilitation_requirements
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy habilitation_requirements_delete on public.habilitation_requirements
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 14. habilitation_inspection_forms (prefijo p_if_)
-- ---------------------------------------------------------------------------
drop policy if exists p_if_write on public.habilitation_inspection_forms;

create policy p_if_insert on public.habilitation_inspection_forms
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy p_if_update on public.habilitation_inspection_forms
  for update to authenticated
  using (app.is_staff(array['super_admin','admin']))
  with check (app.is_staff(array['super_admin','admin']));

create policy p_if_delete on public.habilitation_inspection_forms
  for delete to authenticated
  using (app.is_staff(array['super_admin','admin']));

-- ---------------------------------------------------------------------------
-- 15. habilitation_inspection_form_services (p_ifs_)
-- ---------------------------------------------------------------------------
drop policy if exists p_ifs_write on public.habilitation_inspection_form_services;

create policy p_ifs_insert on public.habilitation_inspection_form_services
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy p_ifs_update on public.habilitation_inspection_form_services
  for update to authenticated
  using (app.is_staff(array['super_admin','admin']))
  with check (app.is_staff(array['super_admin','admin']));

create policy p_ifs_delete on public.habilitation_inspection_form_services
  for delete to authenticated
  using (app.is_staff(array['super_admin','admin']));

-- ---------------------------------------------------------------------------
-- 16. habilitation_service_families (p_sf_)
-- ---------------------------------------------------------------------------
drop policy if exists p_sf_write on public.habilitation_service_families;

create policy p_sf_insert on public.habilitation_service_families
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy p_sf_update on public.habilitation_service_families
  for update to authenticated
  using (app.is_staff(array['super_admin','admin']))
  with check (app.is_staff(array['super_admin','admin']));

create policy p_sf_delete on public.habilitation_service_families
  for delete to authenticated
  using (app.is_staff(array['super_admin','admin']));

-- ---------------------------------------------------------------------------
-- 17. habilitation_services_catalog (p_sc_)
-- ---------------------------------------------------------------------------
drop policy if exists p_sc_write on public.habilitation_services_catalog;

create policy p_sc_insert on public.habilitation_services_catalog
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy p_sc_update on public.habilitation_services_catalog
  for update to authenticated
  using (app.is_staff(array['super_admin','admin']))
  with check (app.is_staff(array['super_admin','admin']));

create policy p_sc_delete on public.habilitation_services_catalog
  for delete to authenticated
  using (app.is_staff(array['super_admin','admin']));

-- ---------------------------------------------------------------------------
-- 18. organization_users (qual != with_check; mantener)
-- ---------------------------------------------------------------------------
drop policy if exists organization_users_write on public.organization_users;

create policy organization_users_insert on public.organization_users
  for insert to authenticated
  with check (app.can(organization_id, array['super_admin']));

create policy organization_users_update on public.organization_users
  for update to authenticated
  using ((organization_id in (select app.can_orgs(array['super_admin']))))
  with check (app.can(organization_id, array['super_admin']));

create policy organization_users_delete on public.organization_users
  for delete to authenticated
  using ((organization_id in (select app.can_orgs(array['super_admin']))));

-- ---------------------------------------------------------------------------
-- 19. procedure_codes
-- ---------------------------------------------------------------------------
drop policy if exists procedure_codes_write on public.procedure_codes;

create policy procedure_codes_insert on public.procedure_codes
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin','billing']));

create policy procedure_codes_update on public.procedure_codes
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin','billing'])))
  with check (app.is_staff(array['super_admin','admin','billing']));

create policy procedure_codes_delete on public.procedure_codes
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin','billing'])));

-- ---------------------------------------------------------------------------
-- 20. procedures
-- ---------------------------------------------------------------------------
drop policy if exists procedures_write on public.procedures;

create policy procedures_insert on public.procedures
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin','billing']));

create policy procedures_update on public.procedures
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin','billing'])))
  with check (app.is_staff(array['super_admin','admin','billing']));

create policy procedures_delete on public.procedures
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin','billing'])));

-- ---------------------------------------------------------------------------
-- 21. role_capabilities (manage -> insert/update/delete; _read sigue USING(true))
-- ---------------------------------------------------------------------------
drop policy if exists role_capabilities_manage on public.role_capabilities;

create policy role_capabilities_insert on public.role_capabilities
  for insert to authenticated
  with check (app.rbac_admin_ok(array['super_admin','admin']));

create policy role_capabilities_update on public.role_capabilities
  for update to authenticated
  using (app.rbac_admin_ok(array['super_admin','admin']))
  with check (app.rbac_admin_ok(array['super_admin','admin']));

create policy role_capabilities_delete on public.role_capabilities
  for delete to authenticated
  using (app.rbac_admin_ok(array['super_admin','admin']));

-- ---------------------------------------------------------------------------
-- 22. roles
-- ---------------------------------------------------------------------------
drop policy if exists roles_write on public.roles;

create policy roles_insert on public.roles
  for insert to authenticated
  with check (app.is_staff(array['super_admin']));

create policy roles_update on public.roles
  for update to authenticated
  using ((select app.is_staff(array['super_admin'])))
  with check (app.is_staff(array['super_admin']));

create policy roles_delete on public.roles
  for delete to authenticated
  using ((select app.is_staff(array['super_admin'])));

-- ---------------------------------------------------------------------------
-- 23. service_types
-- ---------------------------------------------------------------------------
drop policy if exists service_types_write on public.service_types;

create policy service_types_insert on public.service_types
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy service_types_update on public.service_types
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy service_types_delete on public.service_types
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 24. sofa_services
-- ---------------------------------------------------------------------------
drop policy if exists sofa_services_write on public.sofa_services;

create policy sofa_services_insert on public.sofa_services
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy sofa_services_update on public.sofa_services
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy sofa_services_delete on public.sofa_services
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 25. staff_client_access
-- ---------------------------------------------------------------------------
drop policy if exists staff_client_access_write on public.staff_client_access;

create policy staff_client_access_insert on public.staff_client_access
  for insert to authenticated
  with check (app.is_staff(array['super_admin']));

create policy staff_client_access_update on public.staff_client_access
  for update to authenticated
  using ((select app.is_staff(array['super_admin'])))
  with check (app.is_staff(array['super_admin']));

create policy staff_client_access_delete on public.staff_client_access
  for delete to authenticated
  using ((select app.is_staff(array['super_admin'])));

-- ---------------------------------------------------------------------------
-- 26. submission_statuses
-- ---------------------------------------------------------------------------
drop policy if exists submission_statuses_write on public.submission_statuses;

create policy submission_statuses_insert on public.submission_statuses
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy submission_statuses_update on public.submission_statuses
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy submission_statuses_delete on public.submission_statuses
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

-- ---------------------------------------------------------------------------
-- 27. submission_transitions
-- ---------------------------------------------------------------------------
drop policy if exists submission_transitions_write on public.submission_transitions;

create policy submission_transitions_insert on public.submission_transitions
  for insert to authenticated
  with check (app.is_staff(array['super_admin','admin']));

create policy submission_transitions_update on public.submission_transitions
  for update to authenticated
  using ((select app.is_staff(array['super_admin','admin'])))
  with check (app.is_staff(array['super_admin','admin']));

create policy submission_transitions_delete on public.submission_transitions
  for delete to authenticated
  using ((select app.is_staff(array['super_admin','admin'])));

commit;
