-- YA APLICADO EN PRODUCCIÓN (2026-12-08, migración `contacts_simon_requests_clinica_propio_etapa06`).
--
-- Hallazgo C.8 del audit SOFA-UX-2026 — Etapa 06 Fase A y Etapa 07 (CRM + Intel).
--
-- public.contacts y public.simon_requests tienen cada uno `provider_id uuid`
-- nullable con FK a providers. Semánticamente apuntan a "el médico asociado
-- a este contacto / solicitud SIMON". Pero sus policies SELECT actuales solo
-- filtran por `organization_id IN visible_org_ids()` o `can_operator(...)` —
-- no filtran por provider.
--
-- Consecuencia: en una clínica multi-médico con cliente limitado
-- (sees_all_providers = false), un cliente del Dr. Y vería contactos y
-- solicitudes SIMON asociadas al Dr. X. Hoy no explota (en producción contacts
-- tiene 3 filas con provider_id NULL y simon_requests tiene 0 filas), pero el
-- contrato clinica_propio debe estar antes de que las tablas se pueblen con
-- datos reales en orgs multi-médico limitadas.
--
-- Patrón idéntico a:
--   - message_queue_clinica_propio (ya existente)
--   - office_receptions_clinica_propio (añadido en PR #271)
--
-- Reglas (para cada policy):
--   - No soy cliente limitado → pasa.
--   - Soy cliente limitado:
--       * provider_id debe pasar client_provider_ok (es mi médico).
--       * Si provider_id IS NULL → se permite solo si la org no es limitada
--         (una fila "sin médico" en una clínica mono-médico pasa; en una
--         multi-médico limitada se oculta por defensa).
--
-- Compatibilidad:
--   - Staff medisofa (can_operator) no se ve afectado — no es cliente limitado.
--   - Clientes de orgs mono-médico no se ven afectados.
--   - Clientes con sees_all_providers = true no se ven afectados.
--   - Solo afecta a clientes limitados en orgs multi-médico — que es
--     exactamente lo que el contrato clinica_propio dice.

create policy contacts_clinica_propio on public.contacts
as restrictive for all to public
using (
  (select app.i_am_limited_client()) is not true
  or (
    app.client_provider_ok(provider_id)
    and (provider_id is not null or not app.client_limited(organization_id))
  )
)
with check (
  (select app.i_am_limited_client()) is not true
  or (
    app.client_provider_ok(provider_id)
    and (provider_id is not null or not app.client_limited(organization_id))
  )
);

comment on policy contacts_clinica_propio on public.contacts is
'Clinica_propio: cliente limitado solo ve contactos con provider_id = su médico (o sin médico si la org no es limitada). Añadido en Etapa 06 Fase A del audit SOFA-UX-2026.';

create policy simon_requests_clinica_propio on public.simon_requests
as restrictive for all to public
using (
  (select app.i_am_limited_client()) is not true
  or (
    app.client_provider_ok(provider_id)
    and (provider_id is not null or not app.client_limited(organization_id))
  )
)
with check (
  (select app.i_am_limited_client()) is not true
  or (
    app.client_provider_ok(provider_id)
    and (provider_id is not null or not app.client_limited(organization_id))
  )
);

comment on policy simon_requests_clinica_propio on public.simon_requests is
'Clinica_propio: cliente limitado solo ve simon_requests con provider_id = su médico. Añadido en Etapa 06 Fase A del audit SOFA-UX-2026.';
