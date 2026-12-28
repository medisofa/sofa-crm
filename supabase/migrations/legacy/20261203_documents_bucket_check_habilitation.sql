-- SOFA · 5.60.2 · Fix: subir evidencia desde Habilitación fallaba con
-- "documents_bucket_check" por CHECK desactualizada.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (documents_bucket_check_add_habilitation).
--
-- Síntoma: al subir un archivo como evidencia en un ítem de
-- habilitación (HAB-REN-08, HAB-REN-09, ...) el toast mostraba:
--
--   new row for relation "documents" violates check constraint
--   "documents_bucket_check"
--
-- Causa: el bucket 'habilitation-documents' fue creado en Storage el
-- 2026-10-30 y los módulos js/modules/habilitation-case.js,
-- js/modules/mi-habilitacion.js, js/modules/mi-incorporacion.js lo
-- usan con uploadDocument({ bucket: 'habilitation-documents' }).
-- Pero la CHECK constraint documents_bucket_check nunca fue
-- actualizada y seguía aceptando solo 'claim-documents', 'contracts',
-- 'intake'. Cualquier INSERT en public.documents con
-- bucket = 'habilitation-documents' era rechazado al final del upload,
-- después de que Storage ya había recibido el archivo.
--
-- Fix: añadir 'habilitation-documents' a la lista permitida.
--
-- Verificación post-fix: el constraint ahora acepta los 4 buckets, y
-- el flujo completo (upload a Storage + INSERT en documents) funciona
-- desde Habilitación → ítem → botón Evidencia.

alter table public.documents drop constraint if exists documents_bucket_check;
alter table public.documents add constraint documents_bucket_check
  check (bucket = any (array['claim-documents','contracts','intake','habilitation-documents']));
