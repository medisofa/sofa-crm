-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216192214  name: fuse_select_capturer_policies_retry

-- perf(rls): fusionar pares <tabla>_select + <tabla>_select_capturer (OR)
-- Reintento con lock_timeout=15s. Falla rápido si hay contención en vez de deadlockar.

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- 1. claim_dossier_exceptions
drop policy if exists claim_dossier_exceptions_select on public.claim_dossier_exceptions;
drop policy if exists claim_dossier_exceptions_select_capturer on public.claim_dossier_exceptions;
create policy claim_dossier_exceptions_select on public.claim_dossier_exceptions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or ((select app.capturer_any()) and app.capturer_line_ok(service_line_id))
  );

-- 2. claim_resubmissions
drop policy if exists claim_resubmissions_select on public.claim_resubmissions;
drop policy if exists claim_resubmissions_select_capturer on public.claim_resubmissions;
create policy claim_resubmissions_select on public.claim_resubmissions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or ((select app.capturer_any()) and app.capturer_line_ok(service_line_id))
  );

-- 3. client_document_ars
drop policy if exists client_document_ars_select on public.client_document_ars;
drop policy if exists client_document_ars_select_capturer on public.client_document_ars;
create policy client_document_ars_select on public.client_document_ars
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or app.can(organization_id, array['capturer'])
  );

-- 4. client_document_reviews
drop policy if exists client_document_reviews_select on public.client_document_reviews;
drop policy if exists client_document_reviews_select_capturer on public.client_document_reviews;
create policy client_document_reviews_select on public.client_document_reviews
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or app.can(organization_id, array['capturer'])
  );

-- 5. documents (fusiona 3 -> 1)
drop policy if exists documents_select on public.documents;
drop policy if exists documents_select_capturer on public.documents;
drop policy if exists client_contract_documents_select_capturer on public.documents;
create policy documents_select on public.documents
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (
      (select app.capturer_any())
      and (service_line_id is not null)
      and app.capturer_line_ok(service_line_id)
    )
    or (
      app.can(organization_id, array['capturer'])
      and (entity_type = 'organization')
      and (entity_id = organization_id)
      and (document_type_code = any (array[
        'contrato_sofa','autorizacion_representacion','carta_clinica',
        'carta_ars','formulario_implementacion'
      ]))
    )
  );

-- 6. organizations
drop policy if exists organizations_select on public.organizations;
drop policy if exists organizations_select_capturer on public.organizations;
create policy organizations_select on public.organizations
  for select to authenticated
  using (
    (id in (select app.visible_org_ids()))
    or (id in (select app.my_operator_ids()))
    or (id in (select app.capturer_org_ids()))
  );

-- 7. providers
drop policy if exists providers_select on public.providers;
drop policy if exists providers_select_capturer on public.providers;
create policy providers_select on public.providers
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (id in (select app.capturer_providers()))
  );

-- 8. service_lines (SELECT)
drop policy if exists service_lines_select on public.service_lines;
drop policy if exists service_lines_select_capturer on public.service_lines;
create policy service_lines_select on public.service_lines
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or ((select app.capturer_any()) and app.capturer_submission_ok(submission_id))
  );

-- 9. service_lines (UPDATE) — fusiona qual y with_check
drop policy if exists service_lines_update on public.service_lines;
drop policy if exists service_lines_update_capturer on public.service_lines;
create policy service_lines_update on public.service_lines
  for update to authenticated
  using (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_submission_ok(submission_id)
  )
  with check (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_submission_ok(submission_id)
  );

-- 10. submissions
drop policy if exists submissions_select on public.submissions;
drop policy if exists submissions_select_capturer on public.submissions;
create policy submissions_select on public.submissions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (provider_id in (select app.capturer_providers()))
  );

-- 11. tariffs
drop policy if exists tariffs_select on public.tariffs;
drop policy if exists tariffs_select_capturer on public.tariffs;
create policy tariffs_select on public.tariffs
  for select to authenticated
  using (
    ((organization_id is null) and (select app.is_active_user()))
    or (organization_id in (select app.visible_org_ids()))
    or (provider_id in (select app.capturer_providers()))
  );

commit;
