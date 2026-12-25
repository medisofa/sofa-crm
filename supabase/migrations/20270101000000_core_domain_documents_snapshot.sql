-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde producción. Las 5 tablas ya están aplicadas allí;
--                   este archivo las versiona por primera vez. Comparte el
--                   guard de aborto con los snapshots previos. Parte de
--                   ETAPA 02 (#360), PR 10.3a — documentos.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 10.3a DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270101000000_core_domain_documents_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 10.3a — 5 tablas de documentos)
--
-- QUÉ ES ESTO
-- -----------
-- 5 tablas del dominio de documentos adjuntos (reclamaciones, contratos,
-- habilitación, intake, SOFA invoices):
--
--   1. public.document_types         (3 cols,  0 checks, 0 FKs, 4 policies)
--   2. public.document_requirements  (3 cols,  0 checks, 2 FKs, 4 policies)
--   3. public.document_templates     (7 cols,  1 check,  1 FK,  2 policies)
--   4. public.document_rules         (14 cols, 2 checks, 6 FKs, 4 policies)
--   5. public.documents              (18 cols, 8 checks, 3 FKs, 4 policies)
--
-- Total: 45 cols, 11 CHECK, 12 FKs, 18 policies, 22 indexes.
--
-- documents es la tabla más compleja capturada hasta ahora: 18 cols,
-- 8 CHECKs, 4 policies con doble capa, y el CHECK SEG más crítico:
-- `split_part(storage_path, '/', 1) = organization_id::text`.
--
-- CAMBIO DE ALCANCE RESPECTO AL ROADMAP
-- -------------------------------------
-- El roadmap decía PR 10.3 = "documentos + recepciones = ~2 tablas". El
-- inventario real tiene 11 tablas (5 documentos + 6 recepciones), con
-- documents siendo especialmente compleja. Divido:
--
--   PR 10.3a (este) — 5 tablas de documentos
--   PR 10.3b (próximo) — 6 tablas de recepciones
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔴 CRÍTICO: documents_check previene cross-tenant en Storage
--
--      CHECK (split_part(storage_path, '/', 1) = organization_id::text)
--
--    El primer segmento de la ruta de Storage DEBE ser el UUID de la
--    organización. Imposibilita subir un archivo de orgA con storage_path
--    que empiece con el UUID de orgB. Primera línea de defensa contra
--    cross-tenant en Storage (la segunda está en las policies de Storage
--    de Supabase, no versionadas aquí).
--
--    PATRÓN DEL CORE: si alguna otra tabla referencia storage_path,
--    replicar este CHECK. Candidatas a auditar.
--
-- B. 🔑 documents_clinica_propio: doble policy de protección en profundidad
--
--    Igual que tariffs, provider_ars_codes, tariff_discrepancies: una
--    policy ALL con `client_document_ok` + 3 CRUD. Las PERMISSIVE se AND.
--
--    `app.client_document_ok(service_line_id, entity_type, entity_id)`
--    debe validar que el cliente limitado tiene acceso al documento según:
--    - su service_line (si entity_type='service_line')
--    - su entity (si entity_type IN ('submission', 'glosa', ...))
--    - su organización (si entity_type='organization')
--
-- C. 🔑 9 entity_types soportados en documents
--
--      CHECK entity_type IN (
--        'submission', 'service_line', 'glosa', 'payment',
--        'contract', 'habilitation', 'organization',
--        'sofa_invoice', 'service_request'
--      )
--
--    Polimorfismo dirigido por string + entity_id (no FK). Permite
--    adjuntar documentos a varios tipos de entidad sin crear tabla
--    puente por cada uno. Trade-off: no se puede hacer FK a entity_id
--    (requiere validación en app o trigger).
--
--    Revisión futura: buscar función `app.validate_document_entity()`
--    o trigger que valide entity_id existe en la tabla correcta.
--
-- D. 🔑 4 buckets Storage soportados
--
--      CHECK bucket IN ('claim-documents', 'contracts', 'intake',
--                        'habilitation-documents')
--
--    Cada bucket tiene políticas de Storage propias (en Supabase Storage,
--    no versionadas aquí). Cambios en este CHECK requieren alinear las
--    policies de Storage. Documentar.
--
-- E. 🔑 MIME types restringidos (whitelist)
--
--      CHECK mime_type IN (
--        'application/pdf', 'image/jpeg', 'image/png', 'image/webp'
--      )
--
--    Whitelist en lugar de blacklist: solo esos 4 son aceptables. Si la
--    app sube otro tipo, falla en INSERT. Patrón defensivo sobre ataques
--    de MIME confusion.
--
-- F. 🔑 Tamaño máximo 10 MiB
--
--      CHECK size_bytes > 0 AND size_bytes <= 10485760  -- = 10 * 1024 * 1024
--
--    10 MB por documento. Si se necesita más, se debe fraccionar en
--    múltiples adjuntos.
--
-- G. 🔑 documents.sha256 regex de integridad
--
--      CHECK sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'
--
--    sha256 en hex, igual que provider_calendar_feeds.token_hash. Patrón
--    SEG replicado. UNIQUE index condicional
--    `documents_org_entity_sha256_uidx (organization_id, entity_id, sha256)
--     WHERE sha256 IS NOT NULL` previene duplicados dentro de la misma
--    entidad.
--
-- H. 🔑 documents.capture_origin para auditoría UX
--
--      CHECK capture_origin IN ('archivo', 'camara', 'escaner')
--      CHECK capture_pages IS NULL OR (capture_pages >= 1 AND <= 200)
--
--    Rastrea si el documento se adjuntó desde archivo local (drop zone),
--    cámara del móvil, o escáner (SODA del PDF multipage). capture_pages
--    es la cantidad cuando se capturó por cámara/escáner.
--
--    Observabilidad para A/B testing de UX de captura.
--
-- I. 🔑 documents.ocr_data jsonb + ocr_confirmed flag
--
--    OCR del documento (si aplica). `ocr_confirmed` es false hasta que
--    un humano valida los campos extraídos. Patrón "pending human review"
--    acoplado a estado explícito.
--
-- J. 🔑 FK novel: ON DELETE SET NULL (service_line_id)
--
--      FOREIGN KEY (service_line_id, organization_id)
--        REFERENCES service_lines(id, organization_id)
--        ON DELETE SET NULL (service_line_id)
--
--    Notación de PostgreSQL 15+: al borrar la fila referenciada, se pone
--    NULL en UNA columna específica (service_line_id), dejando
--    organization_id intacta. Preserva el vínculo con la organización
--    aunque se borre la service_line.
--
-- K. 🔑 documents_insert: policy larga con 4 ramas OR
--
--    El WITH CHECK es la policy más compleja capturada:
--
--      uploaded_by = auth.uid()
--      AND (
--        can(org, 'super_admin','admin','billing','glosas','assistant','client')
--        OR capturer_document_ok(service_line_id, entity_type, entity_id, org)
--        OR can(org, 'operations')
--        OR (can(org, 'capturer')
--            AND entity_type = 'organization'
--            AND entity_id = organization_id
--            AND service_line_id IS NULL
--            AND document_type_code IN (
--              'contrato_sofa', 'autorizacion_representacion',
--              'carta_clinica', 'carta_ars', 'formulario_implementacion'
--            ))
--      )
--
--    Semántica por rama:
--    1. uploader coherente (uploaded_by = quien hace el insert)
--    2. staff de la org con rol apropiado
--    3. capturer que opera sobre una línea/entidad válida
--    4. operations de la org
--    5. capturer que sube SOLO ciertos documentos de la organización
--       (contrato SOFA, autorización, cartas, formulario implementación)
--
--    La rama 5 es un carve-out para que capturers puedan subir los
--    documentos administrativos de onboarding de la clínica (que no
--    pertenecen a una línea específica).
--
-- L. 🔑 document_rules_scope_uq: UNIQUE con 4 COALESCE
--
--      UNIQUE (
--        COALESCE(service_type_code, '*'),
--        COALESCE(procedure_id, '00000000-...'),
--        COALESCE(ars_id, '00000000-...'),
--        COALESCE(care_mode, '*'),
--        document_type_code
--      )
--
--    Scope de la regla puede ser por (procedure, ars, service_type,
--    care_mode) en cualquier combinación. NULL = wildcard. Una sola
--    regla por combinación específica + tipo de documento.
--
--    Patrón "scope wildcard": el '*' sintético (para TEXT) y UUID
--    '00000000-...' (para UUID) hacen coalesce explícito.
--
-- M. 🔑 document_rules.requirement con 3 valores
--
--      CHECK requirement IN ('obligatorio', 'opcional', 'no_requerido')
--
--    3 estados: obligatorio (bloquea radicación si falta), opcional
--    (no bloquea pero sugerido), no_requerido (ni se muestra). Patrón
--    "triple-state boolean" expresivo.
--
-- N. 🔑 document_rules.care_mode con 3 modalidades
--
--      CHECK care_mode IS NULL OR care_mode IN (
--        'ambulatorio', 'emergencia', 'internamiento'
--      )
--
--    Modalidad de atención. NULL = aplica a todas. Reglas pueden ser
--    específicas de emergencia, por ejemplo "epicrisis obligatoria en
--    internamiento".
--
-- O. 🔑 document_templates workflow A/B/C/D/E + legal_reviewed
--
--      CHECK code IN ('A', 'B', 'C', 'D', 'E')
--
--    5 templates numerados para documentos legales (contratos, cartas).
--    legal_reviewed=false permite editar; true bloquea. Patrón "frozen
--    once reviewed".
--
--    Dos policies: SELECT para is_staff() (TODO staff, no solo admin),
--    UPDATE solo super_admin/admin. Sin INSERT ni DELETE policies — los
--    5 códigos son fijos.
--
-- P. 🔑 document_requirements es junction PK compuesta
--
--      PRIMARY KEY (service_type_code, document_type_code)
--
--    No tiene id propio. Un service_type requiere N tipos de documento;
--    is_mandatory=true/false dice si bloquea radicación.
--
-- Q. ⚠ FKs hacia tablas no versionadas acumuladas
--
--    Este PR suma 1 más a la lista:
--    - document_rules.service_type_code → service_types (ya sumada en 10.2)
--    - document_requirements.service_type_code → service_types
--
--    Lista pendiente consolidada:
--    clinic_departments, specialties, service_types, sofa_services.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 10.3a de #360) — no ejecutable '
    'en limpio todavía. documents es la tabla más compleja capturada: '
    'revisar hallazgos A (storage_path cross-tenant guard) y K (policy '
    'insert con 5 ramas).';
end $$;


-- ============================================================================
-- 1. public.document_types — catálogo de tipos de documento
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.document_types (
  code       text NOT NULL,
  name       text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 0,
  CONSTRAINT document_types_pkey PRIMARY KEY (code)
);

ALTER TABLE public.document_types ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_types_select ON public.document_types FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY document_types_insert ON public.document_types FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_types_update ON public.document_types FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_types_delete ON public.document_types FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 2. public.document_requirements — junction service_type × document_type
--    PK compuesto, sin id propio. is_mandatory indica si bloquea radicación.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.document_requirements (
  service_type_code  text NOT NULL,
  document_type_code text NOT NULL,
  is_mandatory       boolean NOT NULL DEFAULT true,
  CONSTRAINT document_requirements_pkey PRIMARY KEY (service_type_code, document_type_code),
  CONSTRAINT document_requirements_document_type_code_fkey
    FOREIGN KEY (document_type_code) REFERENCES public.document_types(code) ON DELETE CASCADE,
  CONSTRAINT document_requirements_service_type_code_fkey
    FOREIGN KEY (service_type_code) REFERENCES public.service_types(code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS document_requirements_document_type_code_fk_idx
  ON public.document_requirements (document_type_code);

ALTER TABLE public.document_requirements ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_requirements_select ON public.document_requirements FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY document_requirements_insert ON public.document_requirements FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_requirements_update ON public.document_requirements FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_requirements_delete ON public.document_requirements FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 3. public.document_templates — templates legales A/B/C/D/E
--    "Frozen once reviewed" via legal_reviewed flag. Sin INSERT/DELETE.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.document_templates (
  code            text NOT NULL,
  name            text NOT NULL,
  body            text NOT NULL,
  version         integer NOT NULL DEFAULT 1,
  legal_reviewed  boolean NOT NULL DEFAULT false,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  updated_by      uuid,
  CONSTRAINT document_templates_pkey PRIMARY KEY (code),
  CONSTRAINT document_templates_code_check CHECK (code = ANY (ARRAY['A'::text, 'B'::text, 'C'::text, 'D'::text, 'E'::text])),
  CONSTRAINT document_templates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id)
);

CREATE INDEX IF NOT EXISTS document_templates_updated_by_idx ON public.document_templates (updated_by);

ALTER TABLE public.document_templates ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_templates_select ON public.document_templates FOR SELECT TO authenticated
  USING ((SELECT app.is_staff()));
CREATE POLICY document_templates_update ON public.document_templates FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 4. public.document_rules — reglas de exigencia por scope
--    UNIQUE "scope wildcard" con COALESCE de 4 campos nullables.
--    3 valores de requirement: obligatorio/opcional/no_requerido.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.document_rules (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  service_type_code  text,
  procedure_id       uuid,
  ars_id             uuid,
  care_mode          text,
  document_type_code text NOT NULL,
  requirement        text NOT NULL DEFAULT 'obligatorio'::text,
  notes              text,
  is_active          boolean NOT NULL DEFAULT true,
  source             text NOT NULL DEFAULT 'manual'::text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  created_by         uuid DEFAULT auth.uid(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  updated_by         uuid,
  CONSTRAINT document_rules_pkey PRIMARY KEY (id),
  CONSTRAINT document_rules_care_mode_check CHECK (
    care_mode IS NULL OR care_mode = ANY (ARRAY['ambulatorio'::text, 'emergencia'::text, 'internamiento'::text])
  ),
  CONSTRAINT document_rules_requirement_check CHECK (
    requirement = ANY (ARRAY['obligatorio'::text, 'opcional'::text, 'no_requerido'::text])
  ),
  CONSTRAINT document_rules_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT document_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT document_rules_document_type_code_fkey FOREIGN KEY (document_type_code) REFERENCES public.document_types(code),
  CONSTRAINT document_rules_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE CASCADE,
  CONSTRAINT document_rules_service_type_code_fkey FOREIGN KEY (service_type_code) REFERENCES public.service_types(code),
  CONSTRAINT document_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id)
);

CREATE INDEX IF NOT EXISTS document_rules_ars_idx ON public.document_rules (ars_id) WHERE (ars_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS document_rules_created_by_idx ON public.document_rules (created_by);
CREATE INDEX IF NOT EXISTS document_rules_procedure_idx ON public.document_rules (procedure_id) WHERE (procedure_id IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS document_rules_scope_uq ON public.document_rules (
  COALESCE(service_type_code, '*'::text),
  COALESCE(procedure_id, '00000000-0000-0000-0000-000000000000'::uuid),
  COALESCE(ars_id, '00000000-0000-0000-0000-000000000000'::uuid),
  COALESCE(care_mode, '*'::text),
  document_type_code
);
CREATE INDEX IF NOT EXISTS document_rules_service_type_idx ON public.document_rules (service_type_code) WHERE (service_type_code IS NOT NULL);
CREATE INDEX IF NOT EXISTS document_rules_type_idx ON public.document_rules (document_type_code);
CREATE INDEX IF NOT EXISTS document_rules_updated_by_idx ON public.document_rules (updated_by);

ALTER TABLE public.document_rules ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_rules_select ON public.document_rules FOR SELECT TO authenticated
  USING ((SELECT app.is_active_user()));
CREATE POLICY document_rules_insert ON public.document_rules FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_rules_update ON public.document_rules FOR UPDATE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY document_rules_delete ON public.document_rules FOR DELETE TO authenticated
  USING ((SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text])));


-- ============================================================================
-- 5. public.documents — adjuntos polimórficos con múltiples defensas SEG
--
--    CHECK CRÍTICO: storage_path debe empezar con organization_id (cross-
--    tenant guard). Ver hallazgo A.
--
--    Policy insert con 5 ramas OR (hallazgo K) es la más compleja
--    capturada en el CORE.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.documents (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id    uuid NOT NULL,
  entity_type        text NOT NULL,
  entity_id          uuid NOT NULL,
  service_line_id    uuid,
  document_type_code text,
  bucket             text NOT NULL DEFAULT 'claim-documents'::text,
  storage_path       text NOT NULL,
  file_name          text NOT NULL,
  mime_type          text NOT NULL,
  size_bytes         bigint NOT NULL,
  uploaded_by        uuid DEFAULT auth.uid(),
  uploaded_at        timestamptz NOT NULL DEFAULT now(),
  capture_origin     text NOT NULL DEFAULT 'archivo'::text,
  sha256             text,
  ocr_data           jsonb,
  ocr_confirmed      boolean NOT NULL DEFAULT false,
  capture_pages      integer,
  CONSTRAINT documents_pkey PRIMARY KEY (id),
  CONSTRAINT documents_storage_path_key UNIQUE (storage_path),
  CONSTRAINT documents_bucket_check CHECK (bucket = ANY (ARRAY[
    'claim-documents'::text, 'contracts'::text, 'intake'::text, 'habilitation-documents'::text])),
  CONSTRAINT documents_capture_origin_check CHECK (capture_origin = ANY (ARRAY[
    'archivo'::text, 'camara'::text, 'escaner'::text])),
  CONSTRAINT documents_capture_pages_check CHECK (
    capture_pages IS NULL OR (capture_pages >= 1 AND capture_pages <= 200)
  ),
  -- Cross-tenant guard: ver hallazgo A
  CONSTRAINT documents_check CHECK (split_part(storage_path, '/'::text, 1) = (organization_id)::text),
  CONSTRAINT documents_entity_type_check CHECK (entity_type = ANY (ARRAY[
    'submission'::text, 'service_line'::text, 'glosa'::text, 'payment'::text,
    'contract'::text, 'habilitation'::text, 'organization'::text,
    'sofa_invoice'::text, 'service_request'::text])),
  CONSTRAINT documents_mime_type_check CHECK (mime_type = ANY (ARRAY[
    'application/pdf'::text, 'image/jpeg'::text, 'image/png'::text, 'image/webp'::text])),
  CONSTRAINT documents_sha256_check CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'::text),
  CONSTRAINT documents_size_bytes_check CHECK (size_bytes > 0 AND size_bytes <= 10485760),
  CONSTRAINT documents_document_type_code_fkey FOREIGN KEY (document_type_code) REFERENCES public.document_types(code),
  CONSTRAINT documents_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT documents_service_line_id_organization_id_fkey
    FOREIGN KEY (service_line_id, organization_id)
    REFERENCES public.service_lines(id, organization_id)
    ON DELETE SET NULL (service_line_id)
);

CREATE INDEX IF NOT EXISTS documents_document_type_code_fk_idx ON public.documents (document_type_code);
CREATE INDEX IF NOT EXISTS documents_entity_idx ON public.documents (entity_type, entity_id);
CREATE INDEX IF NOT EXISTS documents_line_idx ON public.documents (service_line_id) WHERE (service_line_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS documents_line_type_idx ON public.documents (service_line_id, document_type_code) WHERE (service_line_id IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS documents_org_entity_sha256_uidx ON public.documents (organization_id, entity_id, sha256) WHERE (sha256 IS NOT NULL);
CREATE INDEX IF NOT EXISTS documents_org_idx ON public.documents (organization_id);
CREATE INDEX IF NOT EXISTS documents_org_sha256_ix ON public.documents (organization_id, sha256) WHERE (sha256 IS NOT NULL);
CREATE INDEX IF NOT EXISTS documents_org_uploaded_ix ON public.documents (organization_id, uploaded_at);
CREATE INDEX IF NOT EXISTS idx_documents_service_line_id_organization_id ON public.documents (service_line_id, organization_id);

ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;

-- Doble policy (clínica propia + CRUD). Patrón replicado de tariffs.
CREATE POLICY documents_clinica_propio ON public.documents FOR ALL TO authenticated
  USING (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_document_ok(service_line_id, entity_type, entity_id))
  WITH CHECK (((SELECT app.i_am_limited_client()) IS NOT TRUE) OR app.client_document_ok(service_line_id, entity_type, entity_id));

CREATE POLICY documents_select ON public.documents FOR SELECT TO authenticated
  USING (
    (organization_id IN (SELECT app.visible_org_ids()))
    OR ((SELECT app.capturer_any()) AND service_line_id IS NOT NULL AND app.capturer_line_ok(service_line_id))
    OR (app.can(organization_id, ARRAY['capturer'::text])
        AND entity_type = 'organization'::text
        AND entity_id = organization_id
        AND document_type_code = ANY (ARRAY[
          'contrato_sofa'::text, 'autorizacion_representacion'::text,
          'carta_clinica'::text, 'carta_ars'::text, 'formulario_implementacion'::text]))
  );

-- Policy INSERT con 5 ramas. Ver hallazgo K.
CREATE POLICY documents_insert ON public.documents FOR INSERT TO authenticated
  WITH CHECK (
    uploaded_by = (SELECT auth.uid())
    AND (
      app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'client'::text])
      OR app.capturer_document_ok(service_line_id, entity_type, entity_id, organization_id)
      OR app.can(organization_id, ARRAY['operations'::text])
      OR (
        app.can(organization_id, ARRAY['capturer'::text])
        AND entity_type = 'organization'::text
        AND entity_id = organization_id
        AND service_line_id IS NULL
        AND document_type_code = ANY (ARRAY[
          'contrato_sofa'::text, 'autorizacion_representacion'::text,
          'carta_clinica'::text, 'carta_ars'::text, 'formulario_implementacion'::text])
      )
    )
  );

CREATE POLICY documents_delete ON public.documents FOR DELETE TO authenticated
  USING (
    app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text])
    OR app.capturer_document_delete_ok(id)
  );


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 10.3a DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 93 objetos versionados (88 anteriores
-- + 5 tablas de este PR).
--
-- FKs hacia tablas aún no versionadas (lista consolidada para Pfinal):
--   clinic_departments, specialties, service_types, sofa_services.
--
-- Siguiente: PR 10.3b — 6 tablas de recepciones (receptions, _items,
-- _scopes, office_receptions, _claims, _lines).
