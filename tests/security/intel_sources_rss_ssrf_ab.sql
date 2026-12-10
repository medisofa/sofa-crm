-- SOFA · tests/security/intel_sources_rss_ssrf_ab.sql
--
-- A/B test: intel_sources_rss_public_https_url (P-SSRF)
--
-- Contexto: public.intel_sources.query se usa como URL de fetch directamente cuando
-- kind='rss' (ver supabase/functions/market-intel/index.ts:feedUrl). Sin este CHECK,
-- un admin podía apuntar la Edge Function a hosts internos (169.254.169.254 metadata,
-- 127.0.0.1:8080, 10.0.0.x, etc) y leer su respuesta parcial vía last_error leak.
--
-- Defensa en profundidad:
--   - BD: CHECK intel_sources_rss_public_https_url (aplicado 2026-12-10 en prod)
--   - Edge Function: assertPublicRssFeedUrl() en v6
--
-- Cómo ejecutar:
--   psql $SUPABASE_DB_URL -f tests/security/intel_sources_rss_ssrf_ab.sql
--
-- Salida esperada: cada test imprime "PASS" o "FAIL".

\set ON_ERROR_STOP off

begin;

-- =========================================================================
-- Test PS-01: la restricción existe y está validada
-- =========================================================================
do $$
declare
  v boolean;
begin
  select c.convalidated into v
  from pg_constraint c
  join pg_class rel on rel.oid = c.conrelid
  where rel.relname = 'intel_sources'
    and rel.relnamespace = 'public'::regnamespace
    and c.conname = 'intel_sources_rss_public_https_url';
  if v is true then raise notice 'PASS PS-01 constraint exists and validated';
  else raise notice 'FAIL PS-01 constraint missing or not validated (v=%)', v;
  end if;
end $$;

-- =========================================================================
-- Test PS-02: kind='google_news' permite cualquier query (texto de búsqueda)
-- =========================================================================
do $$
begin
  begin
    insert into public.intel_sources (name, kind, query, lang, topic, weight, is_active)
    values ('_test_gn_', 'google_news', 'sisalril OR habilitacion', 'es', 'regulacion', 2, false);
    raise notice 'PASS PS-02 google_news kind accepts search text';
    delete from public.intel_sources where name = '_test_gn_';
  exception when others then
    raise notice 'FAIL PS-02 google_news rejected: %', sqlerrm;
  end;
end $$;

-- =========================================================================
-- Test PS-03..PS-09: kind='rss' rechaza vectores SSRF
-- =========================================================================
do $$
declare
  bad_urls text[] := array[
    'https://169.254.169.254/latest/meta-data',
    'https://127.0.0.1/feed',
    'https://10.0.0.1/',
    'https://192.168.1.1/',
    'https://172.16.0.1/',
    'https://172.20.1.1/',
    'https://172.31.255.254/',
    'https://localhost:8080/feed',
    'https://user:pass@evil.com/feed',
    'http://news.google.com/rss',
    'ftp://ftp.example.com/feed',
    'https://evil.com/feed with space',
    'https://[::1]/feed',
    'https://[fe80::1]/feed'
  ];
  u text;
  blocked int := 0;
  leaked int := 0;
begin
  foreach u in array bad_urls loop
    begin
      insert into public.intel_sources (name, kind, query, lang, topic, weight, is_active)
      values ('_test_ssrf_' || md5(u), 'rss', u, 'es', 'regulacion', 2, false);
      leaked := leaked + 1;
      raise notice 'FAIL PS-SSRF URL SE ACEPTÓ (debía ser rechazada): %', u;
      delete from public.intel_sources where name = '_test_ssrf_' || md5(u);
    exception
      when check_violation then
        blocked := blocked + 1;
    end;
  end loop;
  if leaked = 0 then
    raise notice 'PASS PS-03..PS-09 CHECK rechazó % URLs SSRF (todas)', blocked;
  else
    raise notice 'FAIL PS-SSRF % URLs se aceptaron de %', leaked, array_length(bad_urls, 1);
  end if;
end $$;

-- =========================================================================
-- Test PS-10: kind='rss' con URL HTTPS pública legítima pasa
-- =========================================================================
do $$
begin
  begin
    insert into public.intel_sources (name, kind, query, lang, topic, weight, is_active)
    values ('_test_rss_ok_', 'rss', 'https://www.diariosalud.do/feed/', 'es', 'ars', 2, false);
    raise notice 'PASS PS-10 rss con URL HTTPS pública aceptada';
    delete from public.intel_sources where name = '_test_rss_ok_';
  exception when others then
    raise notice 'FAIL PS-10 URL HTTPS válida rechazada: %', sqlerrm;
  end;
end $$;

rollback;
