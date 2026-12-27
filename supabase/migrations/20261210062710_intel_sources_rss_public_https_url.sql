-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261210062710  name: intel_sources_rss_public_https_url

alter table public.intel_sources
  add constraint intel_sources_rss_public_https_url
  check (
    kind <> 'rss'
    or (
      query ~ '^https://'
      and query !~ '[[:space:][:cntrl:]]'
      and query !~ '^https://[^/]*@'
      and query !~ '^https://[0-9]'
      and query !~ '^https://\['
      and query !~* '^https://(localhost|127\.|0\.0\.0\.0)'
      and query !~ '^https://(10\.|192\.168\.|169\.254\.)'
      and query !~ '^https://172\.(1[6-9]|2[0-9]|3[0-1])\.'
    )
  )
  not valid;

alter table public.intel_sources
  validate constraint intel_sources_rss_public_https_url;

comment on constraint intel_sources_rss_public_https_url on public.intel_sources is
  'SSRF mitigation (P-SSRF, 2026-12-10): fuentes kind=rss deben ser HTTPS a hostname DNS publico. Ver market-intel Edge Function assertPublicRssFeedUrl().';
