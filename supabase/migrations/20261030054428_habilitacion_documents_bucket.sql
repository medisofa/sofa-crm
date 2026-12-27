-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030054428  name: habilitacion_documents_bucket

-- Bucket dedicado para evidencia de habilitación, separado de claim-documents (que comparte
-- regla de acceso con documentos de cobro). Mismo patrón de clinical-records: rol explícito,
-- enlace firmado corto. Los documentos ya subidos quedan donde están (bucket='claim-documents'
-- en cada fila de "documents"); solo las nuevas subidas usan el bucket nuevo.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('habilitation-documents', 'habilitation-documents', false, 10485760, array['application/pdf','image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy sofa_hab_docs_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'habilitation-documents' and app.can(app.try_uuid((storage.foldername(name))[1]), array['super_admin','admin','assistant']));

create policy sofa_hab_docs_select on storage.objects for select to authenticated
  using (bucket_id = 'habilitation-documents' and app.can(app.try_uuid((storage.foldername(name))[1]), array['super_admin','admin','assistant','billing','auditor','client']));

create policy sofa_hab_docs_delete on storage.objects for delete to authenticated
  using (bucket_id = 'habilitation-documents' and app.can(app.try_uuid((storage.foldername(name))[1]), array['super_admin','admin']));
