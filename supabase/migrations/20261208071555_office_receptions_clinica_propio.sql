-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208071555  name: office_receptions_clinica_propio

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
