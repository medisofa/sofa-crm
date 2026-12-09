-- YA APLICADO EN PRODUCCIÓN (2026-12-08, migración `tariff_import_log_clinica_propio_etapa06`).
--
-- Hallazgo C.8 ampliado del audit SOFA-UX-2026 — Etapa 06 Fase A.
--
-- Detectado al refinar la invariante tests/security/clinica_propio_coverage.sql:
-- public.tariff_import_log tiene `provider_id uuid` FK a providers y una policy
-- SELECT PERMISSIVE que expone datos a clientes de la org (`visible_org_ids`),
-- pero sin la policy RESTRICTIVE clinica_propio equivalente. En orgs
-- multi-médico con cliente limitado, un cliente del Dr. Y vería el log de
-- imports de tariffs del Dr. X — qué tariff cambió, de qué ARS, cuándo.
--
-- Patrón idéntico a los demás clinica_propio aplicados hoy.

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
