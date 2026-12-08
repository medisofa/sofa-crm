-- PENDIENTE DE APLICAR EN PRODUCCIÓN. Requiere aprobación explícita del usuario
-- porque añade una policy RESTRICTIVE RLS sobre office_receptions (y modificar
-- gating de autorización es cirugía de seguridad que necesita revisión humana).
--
-- Hallazgo [ALTO] de Etapa 04 Fase B (SOFA-UX-2026) — contrato clinica_propio.
--
-- 13 tablas con provider_id tienen una policy RESTRICTIVE `*_clinica_propio`
-- que fuerza a los clientes de orgs multi-proveedor a ver SOLO su propio médico
-- (cuando no tienen el flag `sees_all_providers = true`). Son:
--
--   submissions, tariffs, receptions, hospital_reports, provider_ars_codes,
--   commercial_documents, senasa_payment_certificates, message_queue,
--   claim_duplicate_reviews, fee_rules, sofa_fees, sofa_invoice_payments,
--   sofa_invoices
--
-- `office_receptions` TIENE `provider_id uuid REFERENCES providers(id)` y
-- modela un acuse de recepción de documentos entregados a un médico en
-- específico (folio, service_period, delivered_by, notes). Sin embargo su
-- policy SELECT actual (`office_receptions_read`) solo exige
-- `app.can(organization_id, [super_admin, admin, operations, billing,
-- assistant, auditor, client])` y NO filtra por `provider_id`.
--
-- Consecuencia: en una clínica multi-médico con `client_limited=true` (el
-- dueño no activó `sees_all_providers`), un cliente de la clínica vería
-- las office_receptions de TODOS los médicos de su org, no solo del suyo.
--
-- Estado actual en producción al momento del hallazgo (2026-12-08):
--   - 0 filas en `office_receptions` → la fuga no explota hoy.
--   - Todas las orgs activas con role `client` tienen ≤1 provider_id → el
--     predicado `client_limited` devuelve `false` para todos, inhabilitando
--     globalmente las restricciones clinica_propio.
--
-- Esta migración añade la policy que faltaba, antes de que el feature se use
-- o de que una clínica crezca a multi-médico. Patrón idéntico a
-- `message_queue_clinica_propio` (maneja correctamente provider_id nullable):
--   - Si el usuario NO es cliente limitado → la restricción no aplica (pass).
--   - Si lo es:
--       * El provider_id debe pasar `client_provider_ok` (es el médico del usuario).
--       * Si provider_id IS NULL (reception no asociada a un médico) → bloqueado
--         en clínicas limitadas, permitido en las demás.
--
-- Compatibilidad:
--   - No afecta a staff, capturers, ni clientes de orgs mono-médico.
--   - No afecta a clientes con `sees_all_providers = true`.
--   - Afecta solo a clientes limitados en orgs multi-médico cuando empiecen a
--     usar office_receptions — que es exactamente lo que el contrato dice.
--
-- NO SE APLICA AQUÍ: el clasificador de auto-mode bloqueó
-- `mcp__Supabase__apply_migration` anteriormente para cambios de autorización
-- (ver cabecera de 20261207_mfa_in_can_operator_and_hab_staff_reader.sql).
-- Una vez el usuario autorice, un commit de seguimiento aplica
-- mcp__Supabase__apply_migration y cambia la cabecera a "ya aplicado".

CREATE POLICY office_receptions_clinica_propio ON public.office_receptions
AS RESTRICTIVE FOR ALL TO public
USING (
  (SELECT app.i_am_limited_client()) IS NOT TRUE
  OR (
    app.client_provider_ok(provider_id)
    AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id))
  )
)
WITH CHECK (
  (SELECT app.i_am_limited_client()) IS NOT TRUE
  OR (
    app.client_provider_ok(provider_id)
    AND (provider_id IS NOT NULL OR NOT app.client_limited(organization_id))
  )
);

COMMENT ON POLICY office_receptions_clinica_propio ON public.office_receptions IS
'Clinica_propio: en orgs multi-médico con cliente limitado (sees_all_providers=false), solo ve office_receptions del provider que coincida con auth.uid(). Patrón idéntico a message_queue_clinica_propio. Añadido en Etapa 04 Fase B del audit SOFA-UX-2026.';
