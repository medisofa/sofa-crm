-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261203114725  name: documents_bucket_check_add_habilitation

alter table public.documents drop constraint if exists documents_bucket_check;
alter table public.documents add constraint documents_bucket_check
  check (bucket = any (array['claim-documents','contracts','intake','habilitation-documents']));
