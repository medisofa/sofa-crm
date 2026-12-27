-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261217100825  name: fuse_multiple_permissive_policies

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- 1. documents · INSERT  (4 → 1)
drop policy if exists client_contract_documents_insert_capturer on public.documents;
drop policy if exists documents_insert on public.documents;
drop policy if exists documents_insert_capturer on public.documents;
drop policy if exists documents_insert_operations on public.documents;

create policy documents_insert on public.documents
  for insert to authenticated
  with check (
    uploaded_by = (select auth.uid())
    and (
      app.can(organization_id, array['super_admin','admin','billing','glosas','assistant','client'])
      or app.capturer_document_ok(service_line_id, entity_type, entity_id, organization_id)
      or app.can(organization_id, array['operations'])
      or (
        app.can(organization_id, array['capturer'])
        and entity_type = 'organization'
        and entity_id = organization_id
        and service_line_id is null
        and document_type_code = any (array[
          'contrato_sofa','autorizacion_representacion','carta_clinica',
          'carta_ars','formulario_implementacion'
        ])
      )
    )
  );

-- 2. documents · DELETE  (2 → 1)
drop policy if exists documents_delete on public.documents;
drop policy if exists documents_delete_capturer on public.documents;

create policy documents_delete on public.documents
  for delete to authenticated
  using (
    app.can(organization_id, array['super_admin','admin'])
    or app.capturer_document_delete_ok(id)
  );

-- 3. line_document_checks · INSERT  (2 → 1)
drop policy if exists line_document_checks_insert on public.line_document_checks;
drop policy if exists line_document_checks_insert_capturer on public.line_document_checks;

create policy line_document_checks_insert on public.line_document_checks
  for insert to authenticated
  with check (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_line_ok(service_line_id)
  );

-- 4. line_document_checks · SELECT  (2 → 1)
drop policy if exists line_document_checks_select on public.line_document_checks;
drop policy if exists line_document_checks_select_capturer on public.line_document_checks;

create policy line_document_checks_select on public.line_document_checks
  for select to authenticated
  using (
    organization_id in (select app.visible_org_ids())
    or ((select app.capturer_any()) and app.capturer_line_ok(service_line_id))
  );

-- 5. line_document_checks · UPDATE  (2 → 1)
drop policy if exists line_document_checks_update on public.line_document_checks;
drop policy if exists line_document_checks_update_capturer on public.line_document_checks;

create policy line_document_checks_update on public.line_document_checks
  for update to authenticated
  using (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_line_ok(service_line_id)
  )
  with check (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_line_ok(service_line_id)
  );

-- 6. user_training_progress · SELECT  (2 → 1)
drop policy if exists training_self_read on public.user_training_progress;
drop policy if exists training_staff_read on public.user_training_progress;

create policy user_training_progress_select on public.user_training_progress
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or app.rbac_admin_ok(array['super_admin','admin','auditor'])
  );

commit;
