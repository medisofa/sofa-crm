-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208093524  name: contacts_simon_requests_clinica_propio_etapa06

-- C.8 del audit SOFA-UX-2026: contacts.provider_id y simon_requests.provider_id
-- tienen semántica de "contacto/solicitud asociada a un médico específico" pero
-- las policies SELECT no filtran por provider para clientes limitados. En orgs
-- multi-médico con cliente limitado, un cliente del Dr. Y vería contactos y
-- solicitudes SIMON asociadas al Dr. X. Hoy no explota (contacts tiene 3 filas
-- con provider_id NULL, simon_requests tiene 0 filas), pero el contrato
-- clinica_propio debe estar antes de que se use.
--
-- Patrón idéntico a message_queue_clinica_propio y office_receptions_clinica_propio:
--   - Si no soy cliente limitado → pasa.
--   - Si lo soy:
--       * provider_id debe pasar client_provider_ok (es mi médico).
--       * provider_id IS NULL se permite solo si la org NO es limitada.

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
