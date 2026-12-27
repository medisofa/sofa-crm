-- ya aplicado en producción (2026-12-21)
--
-- Fusión de 20 `multiple_permissive_policies` en 7 tablas del schema `public`.
--
-- CONTEXTO
-- El advisor marcó 20 duplicaciones permissive sobre 7 tablas, con un patrón
-- común: una policy `*_manage` / `*_all` / `*_write_operations` (FOR ALL)
-- solapaba con una `*_read` / `*_select` (FOR SELECT) — y en algunos casos
-- con las específicas INSERT/UPDATE/DELETE. Esto obliga al planner a OR-ear
-- dos policies permissive por cada fila, degradando el short-circuit.
--
-- PR #334 ya atacó un lote de estas (documents, line_document_checks I/U/S,
-- user_training_progress), pero quedaron 20 duplicaciones más en 7 tablas
-- distintas — este cambio cierra ese residual.
--
-- ESTRATEGIA
-- 1. Las policies FOR ALL que solapaban se trocean en INSERT/UPDATE/DELETE
--    explícitos (deja a la `_read` / `_select` única cobertura de SELECT).
-- 2. Las SELECT redundantes (una para `authenticated` + una para `public`
--    con otro predicado) se fusionan en una sola para `authenticated` con
--    `OR` entre predicados.
-- 3. En `line_document_checks`, en vez de trocear `_write_operations`, se
--    añade `'operations'` al array de roles de las 3 específicas (más
--    económico semánticamente).
--
-- EFECTO
-- - Advisor `multiple_permissive_policies`: 20 → 0 (verificado tras apply).
-- - Semántica preservada: cada rol que antes podía operar sigue pudiendo
--   (verificado policy por policy en la revisión previa).

-- ============================================================================
-- 1. claim_duplicate_reviews: _manage (ALL) + _read (SELECT) → trocear _manage
-- ============================================================================
drop policy if exists claim_dup_reviews_manage on public.claim_duplicate_reviews;

create policy claim_dup_reviews_insert on public.claim_duplicate_reviews
  for insert to authenticated
  with check (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));

create policy claim_dup_reviews_update on public.claim_duplicate_reviews
  for update to authenticated
  using (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]))
  with check (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));

create policy claim_dup_reviews_delete on public.claim_duplicate_reviews
  for delete to authenticated
  using (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'operations'::text, 'billing'::text]));

-- ============================================================================
-- 2. line_document_checks: eliminar _write_operations y añadir 'operations' a
--    las 3 específicas (SELECT ya cubría vía visible_org_ids).
-- ============================================================================
drop policy if exists line_document_checks_write_operations on public.line_document_checks;

drop policy if exists line_document_checks_insert on public.line_document_checks;
create policy line_document_checks_insert on public.line_document_checks
  for insert to authenticated
  with check (
    app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text])
    OR app.can(organization_id, ARRAY['client'::text])
    OR app.capturer_line_ok(service_line_id)
  );

drop policy if exists line_document_checks_update on public.line_document_checks;
create policy line_document_checks_update on public.line_document_checks
  for update to authenticated
  using (
    app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text])
    OR app.can(organization_id, ARRAY['client'::text])
    OR app.capturer_line_ok(service_line_id)
  )
  with check (
    app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'operations'::text])
    OR app.can(organization_id, ARRAY['client'::text])
    OR app.capturer_line_ok(service_line_id)
  );

drop policy if exists line_document_checks_delete on public.line_document_checks;
create policy line_document_checks_delete on public.line_document_checks
  for delete to authenticated
  using (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'assistant'::text, 'client'::text, 'operations'::text]));

-- ============================================================================
-- 3. organizations: fusionar _select (authenticated) + _select_asistente (public)
-- ============================================================================
drop policy if exists organizations_select_asistente on public.organizations;
drop policy if exists organizations_select on public.organizations;

create policy organizations_select on public.organizations
  for select to authenticated
  using (
    (id IN ( SELECT app.visible_org_ids() AS visible_org_ids))
    OR (id IN ( SELECT app.my_operator_ids() AS my_operator_ids))
    OR (id IN ( SELECT app.capturer_org_ids() AS capturer_org_ids))
    OR (id IN ( SELECT app.assistant_org_ids() AS assistant_org_ids))
  );

-- ============================================================================
-- 4. providers: fusionar _select (authenticated) + _select_asistente (public)
-- ============================================================================
drop policy if exists providers_select_asistente on public.providers;
drop policy if exists providers_select on public.providers;

create policy providers_select on public.providers
  for select to authenticated
  using (
    (organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids))
    OR (id IN ( SELECT app.capturer_providers() AS capturer_providers))
    OR (id IN ( SELECT app.assistant_providers() AS assistant_providers))
  );

-- ============================================================================
-- 5. rpc_idempotency: trocear _block_writes (ALL, qual=false)
-- ============================================================================
drop policy if exists rpc_idempotency_block_writes on public.rpc_idempotency;

create policy rpc_idempotency_no_insert on public.rpc_idempotency
  for insert to public with check (false);

create policy rpc_idempotency_no_update on public.rpc_idempotency
  for update to public using (false) with check (false);

create policy rpc_idempotency_no_delete on public.rpc_idempotency
  for delete to public using (false);

-- ============================================================================
-- 6. senasa_payment_certificates: trocear _manage
-- ============================================================================
drop policy if exists senasa_cert_manage on public.senasa_payment_certificates;

create policy senasa_cert_insert on public.senasa_payment_certificates
  for insert to authenticated
  with check (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

create policy senasa_cert_update on public.senasa_payment_certificates
  for update to authenticated
  using (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]))
  with check (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

create policy senasa_cert_delete on public.senasa_payment_certificates
  for delete to authenticated
  using (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));

-- ============================================================================
-- 7. support_view_sessions: trocear _all y fusionar SELECT con _target_read
-- ============================================================================
drop policy if exists support_view_sessions_all on public.support_view_sessions;
drop policy if exists support_view_sessions_target_read on public.support_view_sessions;

create policy support_view_sessions_select on public.support_view_sessions
  for select to public
  using (
    app.is_staff(ARRAY['super_admin'::text])
    OR (target_user_id = (SELECT auth.uid()))
  );

create policy support_view_sessions_insert on public.support_view_sessions
  for insert to public
  with check (
    app.is_staff(ARRAY['super_admin'::text])
    AND (actor_id = (SELECT auth.uid()))
  );

create policy support_view_sessions_update on public.support_view_sessions
  for update to public
  using (app.is_staff(ARRAY['super_admin'::text]))
  with check (
    app.is_staff(ARRAY['super_admin'::text])
    AND (actor_id = (SELECT auth.uid()))
  );

create policy support_view_sessions_delete on public.support_view_sessions
  for delete to public
  using (app.is_staff(ARRAY['super_admin'::text]));
