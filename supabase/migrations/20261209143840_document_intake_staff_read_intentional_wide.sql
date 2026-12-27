-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209143840  name: document_intake_staff_read_intentional_wide


-- H-N5 · Decisión de producto 2026-12-09.
-- La policy `intake_staff_read` sobre storage.objects es intencionalmente amplia
-- (sin filtro por organización) porque el bucket `intake` guarda documentos
-- subidos por anónimos y clientes potenciales que aún no están ruteados a una
-- organización destinataria. El personal SOFA con fresh MFA necesita SELECT
-- cross-cliente para triage, routing y rechazo manual antes de que un documento
-- se asocie a su cliente final.
--
-- Esta decisión queda explícita como COMMENT ON POLICY. Si en el futuro se
-- endurece (p. ej. patrón de claim-documents con prefijo de ruta = organization_id),
-- la migración correspondiente debe:
--   1) remover este COMMENT con "COMMENT ON POLICY ... IS NULL;"
--   2) reemplazar el using-expr con el filtro por org visible
--   3) actualizar docs/AUDITORIA_RLS_AISLAMIENTO_CLIENTES.md (caso RLS-15 / H-N5)
--   4) actualizar tests/security/rls_isolation_ab.sql RLS-15 para que aborte en lugar de solo documentar.

comment on policy "intake_staff_read" on storage.objects is
'Intencional (decisión de producto 2026-12-09, H-N5): el bucket intake contiene documentos no-ruteados subidos por anónimos y clientes potenciales; el personal SOFA con fresh MFA (app.is_staff()) requiere SELECT amplio cross-cliente para triage y routing antes de asociar cada documento a su cliente final. Ver docs/AUDITORIA_RLS_AISLAMIENTO_CLIENTES.md caso RLS-15. Si se endurece el acceso, remover este comentario y actualizar la matriz de la auditoría.';
