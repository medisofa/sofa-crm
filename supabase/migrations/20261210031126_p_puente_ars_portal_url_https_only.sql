-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261210031126  name: p_puente_ars_portal_url_https_only

alter table public.ars
  add constraint ars_portal_url_https_only
  check (portal_url is null or portal_url ~ '^https://[^[:space:]]+$')
  not valid;

alter table public.ars validate constraint ars_portal_url_https_only;

comment on constraint ars_portal_url_https_only on public.ars is
  'P-PUENTE · Defensa en profundidad para js/services/ars-bridge.js:launchARSPortal. Rechaza portal_url que no sea https:// (bloquea javascript:, data:, http://, y URLs con whitespace que podrían hacer splitting bypass entre window.open y la validación cliente). Ver js/services/ars-bridge.js:resolvePortalUrl para la capa cliente equivalente.';
