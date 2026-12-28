-- ============================================================================
-- seg(rbac): restringir lectura directa de role_capabilities a admin+
-- ya aplicado en producción (2026-12-17) — mcp__Supabase__apply_migration
--
-- Verificación post-apply (`pg_policies WHERE tablename='role_capabilities'`):
--   SELECT role_capabilities_read  qual = app.rbac_admin_ok(super_admin,admin) ✅
--   INSERT role_capabilities_insert with_check = app.rbac_admin_ok(...)         ✅
--   UPDATE role_capabilities_update qual + with_check = app.rbac_admin_ok(...)  ✅
--   DELETE role_capabilities_delete qual = app.rbac_admin_ok(...)               ✅
-- ============================================================================
--
-- CONTEXTO
-- --------
-- `role_capabilities` tiene 4 policies PERMISSIVE para authenticated:
--
--   | cmd    | qual                              | with_check                        |
--   |--------|-----------------------------------|-----------------------------------|
--   | SELECT | true                              | —                                 |
--   | INSERT | —                                 | rbac_admin_ok(super_admin, admin) |
--   | UPDATE | rbac_admin_ok(super_admin, admin) | rbac_admin_ok(super_admin, admin) |
--   | DELETE | rbac_admin_ok(super_admin, admin) | —                                 |
--
-- SELECT con `USING(true)` permite a CUALQUIER rol autenticado enumerar
-- la matriz completa de capacidades: 40 filas × 10 roles × {can_view,
-- can_create, can_edit, can_approve, requires_mfa, risk_level,
-- training_required}. Es información útil para escalación lateral:
-- un prospect o un client limitado comprometido puede ver qué funciones
-- requieren MFA, qué roles aprueban qué, y cuáles son de high risk.
--
-- CONSUMIDORES DIRECTOS DE LA TABLA (auditado)
-- --------------------------------------------
--   * `public.my_role_capabilities()` — SECURITY DEFINER, anon sin
--     EXECUTE, authenticated con EXECUTE. Filtra internamente por
--     auth.uid() + organization_users + profiles.is_active. Como es
--     DEFINER, bypasea RLS; no necesita la policy de SELECT.
--   * 0 funciones adicionales (grep sobre pg_proc.prosrc)
--   * 0 vistas o materializadas dependen de la tabla
--   * 1 archivo frontend: `js/modules/autoentrenamiento.js`, que llama
--     SOLO a la RPC `my_role_capabilities` (no hace `.from()` directo).
--
-- CAMBIO
-- ------
-- SELECT pasa de `USING(true)` a `USING(app.rbac_admin_ok(super_admin,
-- admin))`. Coincide con el patrón de las otras 3 policies de esta
-- tabla (INSERT/UPDATE/DELETE).
--
-- QUIÉN SE VE AFECTADO
-- --------------------
--   * Admin / super_admin: siguen leyendo todo. Sin cambio.
--   * Resto de roles autenticados: ya no pueden hacer `select * from
--     role_capabilities` directamente. Siguen pudiendo llamar a la RPC
--     `my_role_capabilities()` para ver SUS propias capacidades (es la
--     ruta normal del frontend).
--   * Anon: ya no podía porque la policy aplicaba `TO authenticated`.
--     Sin cambio.
--
-- RIESGO: bajo. El frontend de autoentrenamiento consume la RPC, no la
-- tabla. La RPC sigue funcionando para cualquier user autenticado.
-- ============================================================================

begin;
set local lock_timeout = '15s';
set local statement_timeout = '30s';

alter policy role_capabilities_read on public.role_capabilities
  using (app.rbac_admin_ok(array['super_admin','admin']));

commit;
