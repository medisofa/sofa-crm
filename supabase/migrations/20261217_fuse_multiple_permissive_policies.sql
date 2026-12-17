-- ============================================================================
-- perf(rls): fusionar 6 pares/grupos PERMISSIVE policies en 1 por (tabla,cmd)
-- aplicada-primero: ya aplicado en producción (2026-12-17) vía mcp__Supabase__apply_migration
-- ============================================================================
--
-- Advisor `multiple_permissive_policies` (perf) detecta cuando un mismo
-- (tabla, cmd, rol) tiene >1 policy PERMISSIVE: el planner evalúa TODAS las
-- expresiones en cada fila (combinadas con OR). Semánticamente es idéntico a
-- una policy única con `expr_1 OR expr_2 OR ... OR expr_n`, pero un solo
-- evaluación corta por el primer OR verdadero y evita invocar funciones de
-- RLS innecesarias.
--
-- CASOS CUBIERTOS (6 drops por tabla+cmd → 6 fused policies)
-- ------------------------------------------------------------------
--   1. documents · INSERT  (4 policies → 1): client_contract_documents_insert_capturer
--      + documents_insert + documents_insert_capturer + documents_insert_operations
--   2. documents · DELETE  (2 → 1): documents_delete + documents_delete_capturer
--   3. line_document_checks · INSERT (2 → 1)
--   4. line_document_checks · SELECT (2 → 1)
--   5. line_document_checks · UPDATE (2 → 1)
--   6. user_training_progress · SELECT (2 → 1): training_self_read + training_staff_read
--
-- SEMÁNTICA PRESERVADA
-- --------------------
-- Cada fused policy es la unión exacta (con OR) de las expresiones originales,
-- sin cambios de helper ni de ámbito. Se mantiene WITH CHECK separado de USING
-- en las UPDATE con ambas cláusulas. No se tocan policies RESTRICTIVE.
--
-- IMPACTO FUNCIONAL
-- ------------------
-- Cero. Lo que antes requería "N expresiones evaluadas en cada fila" ahora
-- usa 1 expresión con OR corto-circuito. Mismos accesos, menos CPU por fila.
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-17).
-- Verificación post-apply: 0 duplicaciones remanentes (advisor cerrado).
-- ============================================================================

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- ------------------------------------------------------------------
-- 1. documents · INSERT  (4 → 1)
-- ------------------------------------------------------------------
drop policy if exists client_contract_documents_insert_capturer on public.documents;
drop policy if exists documents_insert on public.documents;
drop policy if exists documents_insert_capturer on public.documents;
drop policy if exists documents_insert_operations on public.documents;

create policy documents_insert on public.documents
  for insert to authenticated
  with check (
    uploaded_by = (select auth.uid())
    and (
      -- super_admin/admin/billing/glosas/assistant/client
      app.can(organization_id, array['super_admin','admin','billing','glosas','assistant','client'])
      -- capturer general (service_lines)
      or app.capturer_document_ok(service_line_id, entity_type, entity_id, organization_id)
      -- operations
      or app.can(organization_id, array['operations'])
      -- capturer: contratos clinica/ars/sofa a nivel organización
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

-- ------------------------------------------------------------------
-- 2. documents · DELETE  (2 → 1)
-- ------------------------------------------------------------------
drop policy if exists documents_delete on public.documents;
drop policy if exists documents_delete_capturer on public.documents;

create policy documents_delete on public.documents
  for delete to authenticated
  using (
    app.can(organization_id, array['super_admin','admin'])
    or app.capturer_document_delete_ok(id)
  );

-- ------------------------------------------------------------------
-- 3. line_document_checks · INSERT  (2 → 1)
-- ------------------------------------------------------------------
drop policy if exists line_document_checks_insert on public.line_document_checks;
drop policy if exists line_document_checks_insert_capturer on public.line_document_checks;

create policy line_document_checks_insert on public.line_document_checks
  for insert to authenticated
  with check (
    app.can(organization_id, array['super_admin','admin','billing','assistant'])
    or app.can(organization_id, array['client'])
    or app.capturer_line_ok(service_line_id)
  );

-- ------------------------------------------------------------------
-- 4. line_document_checks · SELECT  (2 → 1)
-- ------------------------------------------------------------------
drop policy if exists line_document_checks_select on public.line_document_checks;
drop policy if exists line_document_checks_select_capturer on public.line_document_checks;

create policy line_document_checks_select on public.line_document_checks
  for select to authenticated
  using (
    organization_id in (select app.visible_org_ids())
    or ((select app.capturer_any()) and app.capturer_line_ok(service_line_id))
  );

-- ------------------------------------------------------------------
-- 5. line_document_checks · UPDATE  (2 → 1)
-- ------------------------------------------------------------------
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

-- ------------------------------------------------------------------
-- 6. user_training_progress · SELECT  (2 → 1)
-- ------------------------------------------------------------------
drop policy if exists training_self_read on public.user_training_progress;
drop policy if exists training_staff_read on public.user_training_progress;

create policy user_training_progress_select on public.user_training_progress
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or app.rbac_admin_ok(array['super_admin','admin','auditor'])
  );

commit;
