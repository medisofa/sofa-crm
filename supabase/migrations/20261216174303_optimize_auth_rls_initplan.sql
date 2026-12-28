-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216174303  name: optimize_auth_rls_initplan

-- perf(rls): envolver auth.uid() en (select auth.uid()) en 30 policies — PR #325

alter policy app_diagnostics_log_insert on public.app_diagnostics_log
  with check (user_id = (select auth.uid()));

alter policy assistant_scopes_select on public.assistant_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin','auditor','operations'])
    ))
  );

alter policy capturer_scopes_select on public.capturer_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin','auditor','operations'])
    ))
  );

alter policy client_document_reviews_insert on public.client_document_reviews
  with check (
    app.can(organization_id, array['super_admin','admin','assistant','operations'])
    and (reviewed_by = (select auth.uid()))
  );

alter policy client_document_reviews_update on public.client_document_reviews
  using (
    app.can(organization_id, array['super_admin','admin','assistant','operations'])
  )
  with check (
    app.can(organization_id, array['super_admin','admin','assistant','operations'])
    and (reviewed_by = (select auth.uid()))
  );

alter policy client_contract_documents_insert_capturer on public.documents
  with check (
    app.can(organization_id, array['capturer'])
    and (uploaded_by = (select auth.uid()))
    and (entity_type = 'organization')
    and (entity_id = organization_id)
    and (service_line_id is null)
    and (document_type_code = any (array[
      'contrato_sofa',
      'autorizacion_representacion',
      'carta_clinica',
      'carta_ars',
      'formulario_implementacion'
    ]))
  );

alter policy documents_insert on public.documents
  with check (
    app.can(
      organization_id,
      array['super_admin','admin','billing','glosas','assistant','client']
    )
    and (uploaded_by = (select auth.uid()))
  );

alter policy documents_insert_capturer on public.documents
  with check (
    (uploaded_by = (select auth.uid()))
    and app.capturer_document_ok(service_line_id, entity_type, entity_id, organization_id)
  );

alter policy documents_insert_operations on public.documents
  with check (
    (uploaded_by = (select auth.uid()))
    and app.can(organization_id, array['operations'])
  );

alter policy glosa_cause_catalog_read on public.glosa_cause_catalog
  using (
    app.is_staff()
    or exists (
      select 1
      from public.organization_users ou
      where ou.user_id = (select auth.uid())
        and ou.is_active
        and ou.role_code = any (array['super_admin','admin','client'])
    )
  );

alter policy hospital_report_log_insert on public.hospital_report_log
  with check ((select auth.uid()) = author_id);

alter policy hospital_report_log_select on public.hospital_report_log
  using (
    ((select auth.uid()) = author_id)
    or app.is_staff()
    or (
      (shared_with_admin = true)
      and exists (
        select 1
        from public.organization_users ou
        where ou.user_id = (select auth.uid())
          and ou.organization_id = hospital_report_log.organization_id
          and ou.is_active
          and ou.role_code = any (array['super_admin','admin','client'])
      )
    )
  );

alter policy intel_entity_notes_delete on public.intel_entity_notes
  using (
    app.can_operator(operator_id, array['super_admin','admin'])
    or (created_by = (select auth.uid()))
  );

alter policy intel_entity_notes_insert on public.intel_entity_notes
  with check (
    app.can_operator(operator_id, array['super_admin','admin','assistant'])
    and (created_by = (select auth.uid()))
  );

alter policy lead_users_select on public.lead_users
  using (
    (user_id = (select auth.uid()))
    or (select app.is_staff(array['super_admin','admin','assistant']))
  );

alter policy notifications_select on public.notifications
  using (user_id = (select auth.uid()));

alter policy notifications_update on public.notifications
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

alter policy organization_users_select on public.organization_users
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin'])
    ))
  );

alter policy profiles_select on public.profiles
  using (
    (id = (select auth.uid()))
    or (select app.is_staff())
    or exists (
      select 1
      from public.organization_users a
      join public.organization_users b on b.organization_id = a.organization_id
      where a.user_id = (select auth.uid())
        and b.user_id = profiles.id
    )
  );

alter policy profiles_update_own on public.profiles
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

alter policy reception_scopes_select on public.reception_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin'])
    ))
  );

alter policy rpc_idempotency_read on public.rpc_idempotency
  using (
    (staff_user = (select auth.uid()))
    or ((organization_id is not null) and (app.role_for_org(organization_id) is not null))
    or app.is_staff(array['super_admin','admin'])
  );

alter policy staff_client_access_select on public.staff_client_access
  using (
    (user_id = (select auth.uid()))
    or (select app.is_staff(array['super_admin','admin']))
  );

alter policy support_view_sessions_all on public.support_view_sessions
  using (app.is_staff(array['super_admin']))
  with check (
    app.is_staff(array['super_admin'])
    and (actor_id = (select auth.uid()))
  );

alter policy support_view_sessions_target_read on public.support_view_sessions
  using (target_user_id = (select auth.uid()));

alter policy td_select_own on public.trusted_devices
  using (
    (user_id = (select auth.uid()))
    or exists (
      select 1
      from public.organization_users ou
      where ou.user_id = (select auth.uid())
        and ou.is_active
        and ou.role_code = any (array['super_admin','admin'])
    )
  );

alter policy user_onboarding_self_sel on public.user_onboarding
  using (user_id = (select auth.uid()));

alter policy training_self_insert on public.user_training_progress
  with check (user_id = (select auth.uid()));

alter policy training_self_read on public.user_training_progress
  using (user_id = (select auth.uid()));

alter policy training_self_update on public.user_training_progress
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
