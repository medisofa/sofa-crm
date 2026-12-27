-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208094233  name: tariff_import_log_clinica_propio_etapa06

create policy tariff_import_log_clinica_propio on public.tariff_import_log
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

comment on policy tariff_import_log_clinica_propio on public.tariff_import_log is
'Clinica_propio: cliente limitado solo ve log de imports con provider_id = su médico. Añadido en Etapa 06 Fase A del audit SOFA-UX-2026.';
