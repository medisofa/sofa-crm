-- -----------------------------------------------------------------------------
-- ETAPA 04 PR 2 - Snapshot versionado de Storage
-- -----------------------------------------------------------------------------
-- aplicada-primero: no aplica (snapshot, prod ya tiene estos objetos).
--
-- Contenido:
--   - 7 buckets de storage.buckets
--   - 34 policies de storage.objects
--
-- Transcrito byte-a-byte desde produccion (bpwjhgpzhzhiocoxrvzq) el
-- 2026-12-26 via storage.buckets y pg_get_expr(polqual/polwithcheck, oid).
--
-- Idempotente:
--   - INSERT INTO storage.buckets con ON CONFLICT (id) DO NOTHING
--   - DROP POLICY IF EXISTS + CREATE POLICY para cada policy
--
-- Todas las policies llevan TO authenticated (o TO authenticated, anon
-- en el caso de intake_anon_insert). Ninguna TO PUBLIC tras ETAPA 03.
-- -----------------------------------------------------------------------------

BEGIN;

-- ===== BUCKETS =============================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('avatars','avatars',false,1048576,ARRAY['image/jpeg','image/png','image/webp']),
  ('claim-documents','claim-documents',false,10485760,ARRAY['application/pdf','image/jpeg','image/png','image/webp']),
  ('clinical-records','clinical-records',false,20971520,ARRAY['application/pdf','image/jpeg','image/png']),
  ('contracts','contracts',false,10485760,ARRAY['application/pdf','image/jpeg','image/png']),
  ('habilitation-documents','habilitation-documents',false,10485760,ARRAY['application/pdf','image/jpeg','image/png','image/webp']),
  ('intake','intake',false,10485760,ARRAY['application/pdf','image/jpeg','image/png','image/webp']),
  ('office-receptions','office-receptions',false,10485760,ARRAY['application/pdf','image/jpeg','image/png','image/webp'])
ON CONFLICT (id) DO NOTHING;

-- ===== POLICIES storage.objects ============================================

-- 1. client_hab_docs_insert
DROP POLICY IF EXISTS client_hab_docs_insert ON storage.objects;
CREATE POLICY client_hab_docs_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'habilitation-documents'::text) AND (split_part(name, '/'::text, 1) = 'clients'::text) AND (app.role_for_org(app.try_uuid(split_part(name, '/'::text, 2))) = 'client'::text)));

-- 2. client_hab_docs_select
DROP POLICY IF EXISTS client_hab_docs_select ON storage.objects;
CREATE POLICY client_hab_docs_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'habilitation-documents'::text) AND (split_part(name, '/'::text, 1) = 'clients'::text) AND (app.role_for_org(app.try_uuid(split_part(name, '/'::text, 2))) = 'client'::text)));

-- 3. intake_anon_insert (anon + authenticated)
DROP POLICY IF EXISTS intake_anon_insert ON storage.objects;
CREATE POLICY intake_anon_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated, anon
  WITH CHECK (((bucket_id = 'intake'::text) AND app.intake_puede_subir(name)));

-- 4. intake_staff_read
DROP POLICY IF EXISTS intake_staff_read ON storage.objects;
CREATE POLICY intake_staff_read ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'intake'::text) AND app.can_operator(app.try_uuid((storage.foldername(name))[1]))));

-- 5. office_reception_files_insert
DROP POLICY IF EXISTS office_reception_files_insert ON storage.objects;
CREATE POLICY office_reception_files_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'office-receptions'::text) AND app.office_reception_file_ok(name, true)));

-- 6. office_reception_files_read
DROP POLICY IF EXISTS office_reception_files_read ON storage.objects;
CREATE POLICY office_reception_files_read ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'office-receptions'::text) AND app.office_reception_file_ok(name, false)));

-- 7. prospect_hab_docs_insert
DROP POLICY IF EXISTS prospect_hab_docs_insert ON storage.objects;
CREATE POLICY prospect_hab_docs_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'habilitation-documents'::text) AND (split_part(name, '/'::text, 1) = 'prospects'::text) AND app.hab_prospect_doc_ok(name)));

-- 8. prospect_hab_docs_select
DROP POLICY IF EXISTS prospect_hab_docs_select ON storage.objects;
CREATE POLICY prospect_hab_docs_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'habilitation-documents'::text) AND (split_part(name, '/'::text, 1) = 'prospects'::text) AND app.hab_prospect_doc_ok(name)));

-- 9. sofa_avatars_delete
DROP POLICY IF EXISTS sofa_avatars_delete ON storage.objects;
CREATE POLICY sofa_avatars_delete ON storage.objects
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));

-- 10. sofa_avatars_insert
DROP POLICY IF EXISTS sofa_avatars_insert ON storage.objects;
CREATE POLICY sofa_avatars_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));

-- 11. sofa_avatars_select
DROP POLICY IF EXISTS sofa_avatars_select ON storage.objects;
CREATE POLICY sofa_avatars_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));

-- 12. sofa_avatars_update
DROP POLICY IF EXISTS sofa_avatars_update ON storage.objects;
CREATE POLICY sofa_avatars_update ON storage.objects
  AS PERMISSIVE FOR UPDATE TO authenticated
  USING (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)))
  WITH CHECK (((bucket_id = 'avatars'::text) AND ((storage.foldername(name))[1] = (auth.uid())::text)));

-- 13. sofa_claim_docs_clinica_subir (RESTRICTIVE)
DROP POLICY IF EXISTS sofa_claim_docs_clinica_subir ON storage.objects;
CREATE POLICY sofa_claim_docs_clinica_subir ON storage.objects
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id <> 'claim-documents'::text) OR (( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR COALESCE(app.claim_file_lot_ok(name), true)));

-- 14. sofa_claim_docs_clinica_ver (RESTRICTIVE)
DROP POLICY IF EXISTS sofa_claim_docs_clinica_ver ON storage.objects;
CREATE POLICY sofa_claim_docs_clinica_ver ON storage.objects
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING (((bucket_id <> 'claim-documents'::text) OR (( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (owner = auth.uid()) OR COALESCE(app.claim_file_lot_ok(name), (EXISTS ( SELECT 1
   FROM documents d
  WHERE (d.storage_path = objects.name))))));

-- 15. sofa_claim_docs_delete
DROP POLICY IF EXISTS sofa_claim_docs_delete ON storage.objects;
CREATE POLICY sofa_claim_docs_delete ON storage.objects
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (((bucket_id = 'claim-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text])));

-- 16. sofa_claim_docs_delete_capturer
DROP POLICY IF EXISTS sofa_claim_docs_delete_capturer ON storage.objects;
CREATE POLICY sofa_claim_docs_delete_capturer ON storage.objects
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (((bucket_id = 'claim-documents'::text) AND (owner = auth.uid()) AND app.capturer_storage_delete_ok(name)));

-- 17. sofa_claim_docs_insert
DROP POLICY IF EXISTS sofa_claim_docs_insert ON storage.objects;
CREATE POLICY sofa_claim_docs_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'claim-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'client'::text])));

-- 18. sofa_claim_docs_insert_capturer
DROP POLICY IF EXISTS sofa_claim_docs_insert_capturer ON storage.objects;
CREATE POLICY sofa_claim_docs_insert_capturer ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'claim-documents'::text) AND app.capturer_storage_ok(name)));

-- 19. sofa_claim_docs_insert_operations
DROP POLICY IF EXISTS sofa_claim_docs_insert_operations ON storage.objects;
CREATE POLICY sofa_claim_docs_insert_operations ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'claim-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['operations'::text])));

-- 20. sofa_claim_docs_select
DROP POLICY IF EXISTS sofa_claim_docs_select ON storage.objects;
CREATE POLICY sofa_claim_docs_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'claim-documents'::text) AND (app.try_uuid((storage.foldername(name))[1]) IN ( SELECT app.visible_org_ids() AS visible_org_ids))));

-- 21. sofa_claim_docs_select_capturer
DROP POLICY IF EXISTS sofa_claim_docs_select_capturer ON storage.objects;
CREATE POLICY sofa_claim_docs_select_capturer ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'claim-documents'::text) AND app.capturer_storage_ok(name)));

-- 22. sofa_clinical_files_insert
DROP POLICY IF EXISTS sofa_clinical_files_insert ON storage.objects;
CREATE POLICY sofa_clinical_files_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'clinical-records'::text) AND (app.clinical_role(app.try_uuid((storage.foldername(name))[1])) = 'medico'::text) AND app.clinical_mfa_ok(app.try_uuid((storage.foldername(name))[1])) AND app.clinical_patient_ok(app.try_uuid((storage.foldername(name))[1]), app.try_uuid((storage.foldername(name))[2])) AND (EXISTS ( SELECT 1
   FROM patients p
  WHERE ((p.id = app.try_uuid((storage.foldername(objects.name))[2])) AND (p.organization_id = app.try_uuid((storage.foldername(objects.name))[1])))))));

-- 23. sofa_clinical_files_select
DROP POLICY IF EXISTS sofa_clinical_files_select ON storage.objects;
CREATE POLICY sofa_clinical_files_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'clinical-records'::text) AND (app.clinical_role(app.try_uuid((storage.foldername(name))[1])) IS NOT NULL) AND app.clinical_mfa_ok(app.try_uuid((storage.foldername(name))[1])) AND app.clinical_patient_ok(app.try_uuid((storage.foldername(name))[1]), app.try_uuid((storage.foldername(name))[2]))));

-- 24. sofa_contracts_delete
DROP POLICY IF EXISTS sofa_contracts_delete ON storage.objects;
CREATE POLICY sofa_contracts_delete ON storage.objects
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text])));

-- 25. sofa_contracts_insert
DROP POLICY IF EXISTS sofa_contracts_insert ON storage.objects;
CREATE POLICY sofa_contracts_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text])));

-- 26. sofa_contracts_insert_capturer
DROP POLICY IF EXISTS sofa_contracts_insert_capturer ON storage.objects;
CREATE POLICY sofa_contracts_insert_capturer ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['capturer'::text])));

-- 27. sofa_contracts_insert_client
DROP POLICY IF EXISTS sofa_contracts_insert_client ON storage.objects;
CREATE POLICY sofa_contracts_insert_client ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['client'::text])));

-- 28. sofa_contracts_insert_comercial
DROP POLICY IF EXISTS sofa_contracts_insert_comercial ON storage.objects;
CREATE POLICY sofa_contracts_insert_comercial ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['assistant'::text, 'operations'::text])));

-- 29. sofa_contracts_select
DROP POLICY IF EXISTS sofa_contracts_select ON storage.objects;
CREATE POLICY sofa_contracts_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'contracts'::text) AND (app.try_uuid((storage.foldername(name))[1]) IN ( SELECT app.visible_org_ids() AS visible_org_ids))));

-- 30. sofa_contracts_select_capturer
DROP POLICY IF EXISTS sofa_contracts_select_capturer ON storage.objects;
CREATE POLICY sofa_contracts_select_capturer ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'contracts'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['capturer'::text])));

-- 31. sofa_hab_client_docs_select
DROP POLICY IF EXISTS sofa_hab_client_docs_select ON storage.objects;
CREATE POLICY sofa_hab_client_docs_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'habilitation-documents'::text) AND (split_part(name, '/'::text, 1) = 'clients'::text) AND app.hab_staff_reader()));

-- 32. sofa_hab_docs_delete
DROP POLICY IF EXISTS sofa_hab_docs_delete ON storage.objects;
CREATE POLICY sofa_hab_docs_delete ON storage.objects
  AS PERMISSIVE FOR DELETE TO authenticated
  USING (((bucket_id = 'habilitation-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text])));

-- 33. sofa_hab_docs_insert
DROP POLICY IF EXISTS sofa_hab_docs_insert ON storage.objects;
CREATE POLICY sofa_hab_docs_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (((bucket_id = 'habilitation-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])));

-- 34. sofa_hab_docs_select
DROP POLICY IF EXISTS sofa_hab_docs_select ON storage.objects;
CREATE POLICY sofa_hab_docs_select ON storage.objects
  AS PERMISSIVE FOR SELECT TO authenticated
  USING (((bucket_id = 'habilitation-documents'::text) AND app.can(app.try_uuid((storage.foldername(name))[1]), ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text, 'billing'::text, 'auditor'::text, 'client'::text])));

COMMIT;
