-- ============================================================================
-- perf(rls): envolver auth.uid() en (select auth.uid()) en 30 policies
-- ============================================================================
--
-- CONTEXTO
-- --------
-- El advisor de performance de Supabase marca `auth_rls_initplan` cuando una
-- RLS policy llama `auth.uid()` directo en el predicado. PostgreSQL vuelve a
-- evaluar `auth.uid()` POR CADA FILA del scan. Al envolverlo en un subquery
-- escalar `(select auth.uid())`, el planner lo evalúa una sola vez por query
-- (initplan) y reusa el resultado.
--
-- Cambio semántico: NINGUNO. `auth.uid()` es STABLE y devuelve el mismo valor
-- durante la transacción. El wrap solo le dice al planner que puede cachearlo.
--
-- 30 policies tocadas, organizadas por tabla:
--   app_diagnostics_log     1
--   assistant_scopes        1
--   capturer_scopes         1
--   client_document_reviews 2
--   documents               4
--   glosa_cause_catalog     1
--   hospital_report_log     2
--   intel_entity_notes      2
--   lead_users              1
--   notifications           2
--   organization_users      1
--   profiles                2
--   reception_scopes        1
--   rpc_idempotency         1
--   staff_client_access     1
--   support_view_sessions   2
--   trusted_devices         1
--   user_onboarding         1
--   user_training_progress  3
--
-- Las expresiones restantes (app.can(...), app.is_staff(...), app.can_orgs(...),
-- app.can_operator(...), app.role_for_org(...), app.capturer_document_ok(...))
-- se mantienen intactas. Solo se reemplaza el literal `auth.uid()` directo.
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-16, sesión claude).
-- Verificación post-aplicación: 30 policies, 30 con `( SELECT auth.uid() AS uid)`,
-- 0 con bare `auth.uid()`, 0 faltantes. Semántica preservada (auth.uid() es STABLE).
-- Este archivo queda en el repo como registro del cambio aplicado.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- public.app_diagnostics_log
-- ---------------------------------------------------------------------------
alter policy app_diagnostics_log_insert on public.app_diagnostics_log
  with check (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- public.assistant_scopes
-- ---------------------------------------------------------------------------
alter policy assistant_scopes_select on public.assistant_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin','auditor','operations'])
    ))
  );

-- ---------------------------------------------------------------------------
-- public.capturer_scopes
-- ---------------------------------------------------------------------------
alter policy capturer_scopes_select on public.capturer_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin','auditor','operations'])
    ))
  );

-- ---------------------------------------------------------------------------
-- public.client_document_reviews
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.documents
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.glosa_cause_catalog
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.hospital_report_log
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.intel_entity_notes
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.lead_users
-- ---------------------------------------------------------------------------
alter policy lead_users_select on public.lead_users
  using (
    (user_id = (select auth.uid()))
    or (select app.is_staff(array['super_admin','admin','assistant']))
  );

-- ---------------------------------------------------------------------------
-- public.notifications
-- ---------------------------------------------------------------------------
alter policy notifications_select on public.notifications
  using (user_id = (select auth.uid()));

alter policy notifications_update on public.notifications
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- public.organization_users
-- ---------------------------------------------------------------------------
alter policy organization_users_select on public.organization_users
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin'])
    ))
  );

-- ---------------------------------------------------------------------------
-- public.profiles
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.reception_scopes
-- ---------------------------------------------------------------------------
alter policy reception_scopes_select on public.reception_scopes
  using (
    (user_id = (select auth.uid()))
    or (organization_id in (
      select app.can_orgs(array['super_admin','admin'])
    ))
  );

-- ---------------------------------------------------------------------------
-- public.rpc_idempotency
-- ---------------------------------------------------------------------------
alter policy rpc_idempotency_read on public.rpc_idempotency
  using (
    (staff_user = (select auth.uid()))
    or ((organization_id is not null) and (app.role_for_org(organization_id) is not null))
    or app.is_staff(array['super_admin','admin'])
  );

-- ---------------------------------------------------------------------------
-- public.staff_client_access
-- ---------------------------------------------------------------------------
alter policy staff_client_access_select on public.staff_client_access
  using (
    (user_id = (select auth.uid()))
    or (select app.is_staff(array['super_admin','admin']))
  );

-- ---------------------------------------------------------------------------
-- public.support_view_sessions
-- ---------------------------------------------------------------------------
alter policy support_view_sessions_all on public.support_view_sessions
  using (app.is_staff(array['super_admin']))
  with check (
    app.is_staff(array['super_admin'])
    and (actor_id = (select auth.uid()))
  );

alter policy support_view_sessions_target_read on public.support_view_sessions
  using (target_user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- public.trusted_devices
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- public.user_onboarding
-- ---------------------------------------------------------------------------
alter policy user_onboarding_self_sel on public.user_onboarding
  using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- public.user_training_progress
-- ---------------------------------------------------------------------------
alter policy training_self_insert on public.user_training_progress
  with check (user_id = (select auth.uid()));

alter policy training_self_read on public.user_training_progress
  using (user_id = (select auth.uid()));

alter policy training_self_update on public.user_training_progress
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
