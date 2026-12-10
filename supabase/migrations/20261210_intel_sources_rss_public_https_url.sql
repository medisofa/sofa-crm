-- SOFA · P-SSRF: intel_sources.query para kind='rss' debe ser HTTPS a hostname DNS público.
--
-- Contexto: Edge Function `market-intel` llama fetchFeedText(feedUrl(s, googleBase)).
-- Para kind='rss', feedUrl devuelve s.query DIRECTAMENTE (no se envuelve). Sin validación,
-- un admin con acceso INSERT/UPDATE a intel_sources (RLS: solo staff super_admin/admin)
-- podía apuntar la función a http://169.254.169.254/latest/meta-data (AWS metadata),
-- http://10.0.0.x:<port> (servicios internos), http://localhost, etc. La función fetcher
-- corre dentro de la infra de Supabase Edge Functions, no del operador.
--
-- Defensa en profundidad:
--  * BD (este archivo): CHECK rechaza IP literales, localhost, rangos privados, http://,
--    espacios y credenciales embebidas.
--  * Edge Function: assertPublicRssFeedUrl() hace la misma validación al runtime + sanitiza
--    last_error para no fugar contenido del body de respuesta.
--
-- kind='google_news' queda sin CHECK: para esas filas el query es la cadena de búsqueda
-- (texto, no URL) y se envuelve dentro de googleBase/rss/search?q=... — superficie SSRF
-- controlada por la env var GOOGLE_NEWS_BASE (hostname fijo, no controlable por usuario).
--
-- Filas existentes al aplicar (2026-12-10): 2 kind='rss', ambas https públicas DR
-- (diariosalud.do, resumendesalud.net) — migración segura.
--
-- Ya aplicada en producción (bpwjhgpzhzhiocoxrvzq) 2026-12-10 via mcp__Supabase__apply_migration.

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
