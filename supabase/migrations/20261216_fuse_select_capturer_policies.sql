-- ============================================================================
-- perf(rls): fusionar pares <tabla>_select + <tabla>_select_capturer (OR)
-- ============================================================================
--
-- CONTEXTO
-- --------
-- 11 tablas tienen dos (o tres) policies PERMISSIVE de SELECT:
--   - `<tabla>_select`           → filtro por `visible_org_ids()` / staff
--   - `<tabla>_select_capturer`  → filtro por `app.capturer_*()` helpers
--   - `documents` adicional: `client_contract_documents_select_capturer`
--     para docs de tipo contrato subidos por capturer.
--
-- PostgreSQL evalúa todas las PERMISSIVE aplicables y hace OR implícito.
-- Al unirlas en una sola policy con OR explícito queda un único scan de
-- policies por fila. Cambio semántico: NINGUNO (OR permissive == OR en qual).
--
-- Mismo patrón aplicado al par UPDATE:
--   service_lines_update + service_lines_update_capturer
--
-- EXCLUIDAS DEL PR
-- ----------------
--   `user_training_progress` (training_self_read + training_staff_read):
--     training_self_read usa `auth.uid()` directo y PR #325 la envuelve
--     en `(select auth.uid())`. El orden de apply importa, así que esos
--     dos pares se fusionarán en un PR separado una vez #325 esté aplicado.
--
--   Tablas con policy `_clinica_propio` adicional (6: claim_dossier_exceptions,
--     claim_resubmissions, documents, service_lines, submissions, tariffs):
--     la `_clinica_propio` es PERMISSIVE con lógica "restrictiva" (IS NOT TRUE
--     OR check). Al fusionar solo los pares `_select`+`_select_capturer`,
--     el warning `multiple_permissive_policies` se reduce pero no se cierra
--     del todo en esas 6 tablas: pasa de 2-3 policies evaluadas a 2. Resolver
--     completamente requiere refactor de `_clinica_propio` (decisión aparte).
--
--   `organizations_select_asistente` y `providers_select_asistente`
--     (role=public) también siguen como policies separadas. Cubren el caso
--     asistente y no entran en los pares `_select`+`_select_capturer`.
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-16).
--
-- Verificación post-apply:
--   A) 12 policies viejas dropeadas sobreviven     → 0  ✅
--   B) 11 policies fusionadas creadas              → 11 ✅ (10 SELECT + 1 UPDATE, PERMISSIVE)
--   C) total policies _capturer restantes          → 6  (no-fusionables aquí)
--   D) smoke SELECT: OR entre visible_org_ids|my_operator_ids|is_active_user
--      y capturer                                   → 10/10 ✅
--   E) smoke UPDATE service_lines: OR entre app.can() y
--      capturer_submission_ok() en USING y WITH CHECK → ✅
--
-- Reintentos: 1er apply ERROR 40P01 (deadlock por AccessShareLock concurrente);
-- 2do apply timeout MCP a 230s pero BD intacta (tx atómica). 3er apply exitoso
-- con `set local lock_timeout = '15s'` + `statement_timeout = '180s'` dentro
-- del begin (fallar rápido ante contención en vez de deadlockar).
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
-- 1. claim_dossier_exceptions
-- ---------------------------------------------------------------------------
drop policy if exists claim_dossier_exceptions_select on public.claim_dossier_exceptions;
drop policy if exists claim_dossier_exceptions_select_capturer on public.claim_dossier_exceptions;

create policy claim_dossier_exceptions_select on public.claim_dossier_exceptions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (
      (select app.capturer_any())
      and app.capturer_line_ok(service_line_id)
    )
  );

-- ---------------------------------------------------------------------------
-- 2. claim_resubmissions
-- ---------------------------------------------------------------------------
drop policy if exists claim_resubmissions_select on public.claim_resubmissions;
drop policy if exists claim_resubmissions_select_capturer on public.claim_resubmissions;

create policy claim_resubmissions_select on public.claim_resubmissions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (
      (select app.capturer_any())
      and app.capturer_line_ok(service_line_id)
    )
  );

-- ---------------------------------------------------------------------------
-- 3. client_document_ars
-- ---------------------------------------------------------------------------
drop policy if exists client_document_ars_select on public.client_document_ars;
drop policy if exists client_document_ars_select_capturer on public.client_document_ars;

create policy client_document_ars_select on public.client_document_ars
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or app.can(organization_id, array['capturer'])
  );

-- ---------------------------------------------------------------------------
-- 4. client_document_reviews
-- ---------------------------------------------------------------------------
drop policy if exists client_document_reviews_select on public.client_document_reviews;
drop policy if exists client_document_reviews_select_capturer on public.client_document_reviews;

create policy client_document_reviews_select on public.client_document_reviews
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or app.can(organization_id, array['capturer'])
  );

-- ---------------------------------------------------------------------------
-- 5. documents (fusiona 3 policies -> 1)
-- ---------------------------------------------------------------------------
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
        'contrato_sofa',
        'autorizacion_representacion',
        'carta_clinica',
        'carta_ars',
        'formulario_implementacion'
      ]))
    )
  );

-- ---------------------------------------------------------------------------
-- 6. organizations
-- ---------------------------------------------------------------------------
drop policy if exists organizations_select on public.organizations;
drop policy if exists organizations_select_capturer on public.organizations;

create policy organizations_select on public.organizations
  for select to authenticated
  using (
    (id in (select app.visible_org_ids()))
    or (id in (select app.my_operator_ids()))
    or (id in (select app.capturer_org_ids()))
  );

-- ---------------------------------------------------------------------------
-- 7. providers
-- ---------------------------------------------------------------------------
drop policy if exists providers_select on public.providers;
drop policy if exists providers_select_capturer on public.providers;

create policy providers_select on public.providers
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (id in (select app.capturer_providers()))
  );

-- ---------------------------------------------------------------------------
-- 8. service_lines (SELECT)
-- ---------------------------------------------------------------------------
drop policy if exists service_lines_select on public.service_lines;
drop policy if exists service_lines_select_capturer on public.service_lines;

create policy service_lines_select on public.service_lines
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (
      (select app.capturer_any())
      and app.capturer_submission_ok(submission_id)
    )
  );

-- ---------------------------------------------------------------------------
-- 9. service_lines (UPDATE) — fusiona qual y with_check
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 10. submissions
-- ---------------------------------------------------------------------------
drop policy if exists submissions_select on public.submissions;
drop policy if exists submissions_select_capturer on public.submissions;

create policy submissions_select on public.submissions
  for select to authenticated
  using (
    (organization_id in (select app.visible_org_ids()))
    or (provider_id in (select app.capturer_providers()))
  );

-- ---------------------------------------------------------------------------
-- 11. tariffs
-- ---------------------------------------------------------------------------
drop policy if exists tariffs_select on public.tariffs;
drop policy if exists tariffs_select_capturer on public.tariffs;

create policy tariffs_select on public.tariffs
  for select to authenticated
  using (
    (
      (organization_id is null)
      and (select app.is_active_user())
    )
    or (organization_id in (select app.visible_org_ids()))
    or (provider_id in (select app.capturer_providers()))
  );

commit;
