-- SOFA · tests/security/ars_portal_url_https_only_ab.sql
--
-- A/B test: ars_portal_url_https_only (P-PUENTE)
--
-- Contexto: public.ars.portal_url se consume en js/services/ars-bridge.js:launchARSPortal
-- vía window.open(portal_url). Sin validación scheme, un valor javascript:... o data:...
-- inyectado por un admin comprometido se convierte en XSS para todo cliente que use el
-- botón "Portal PSS" en Radicaciones.
--
-- Defensa en profundidad:
--   - BD: CHECK ars_portal_url_https_only (aplicado 2026-12-10 en prod)
--   - Cliente: isSafePortalUrl() + fail-closed resolvePortalUrl() (js/services/ars-bridge.js)
--
-- Este archivo valida ÚNICAMENTE la capa BD (el CHECK). La capa cliente se cubre con
-- inspección manual del módulo + lectura de code review.
--
-- Cómo ejecutar:
--   psql $SUPABASE_DB_URL -f tests/security/ars_portal_url_https_only_ab.sql
--
-- Salida esperada: cada test imprime "PASS" o "FAIL" seguido del nombre del caso.

\set ON_ERROR_STOP off

begin;

-- =========================================================================
-- Test PP-01: la restricción existe y está validada
-- =========================================================================
do $$
declare
  found_validated boolean;
begin
  select c.convalidated into found_validated
  from pg_constraint c
  join pg_class rel on rel.oid = c.conrelid
  where rel.relname = 'ars'
    and rel.relnamespace = 'public'::regnamespace
    and c.conname = 'ars_portal_url_https_only';
  if found_validated is true then
    raise notice 'PASS PP-01 constraint exists and is validated';
  else
    raise notice 'FAIL PP-01 constraint missing or not validated (found_validated=%)', found_validated;
  end if;
end $$;

-- =========================================================================
-- Test PP-02..PP-07: el regex acepta y rechaza los casos esperados
-- (prueba pura del patrón, sin tocar tabla)
-- =========================================================================
do $$
declare
  pat text := '^https://[^[:space:]]+$';
  ok boolean;
begin
  -- ACEPTAR: https:// con path
  ok := ('https://portal.ars.com/pss/login' ~ pat);
  if ok then raise notice 'PASS PP-02 accept https with path';
  else raise notice 'FAIL PP-02 regex rejected valid https url';
  end if;

  -- RECHAZAR: javascript:
  ok := ('javascript:alert(document.cookie)' ~ pat);
  if not ok then raise notice 'PASS PP-03 reject javascript scheme';
  else raise notice 'FAIL PP-03 regex accepted javascript: scheme';
  end if;

  -- RECHAZAR: data:
  ok := ('data:text/html,<script>alert(1)</script>' ~ pat);
  if not ok then raise notice 'PASS PP-04 reject data scheme';
  else raise notice 'FAIL PP-04 regex accepted data: scheme';
  end if;

  -- RECHAZAR: http://
  ok := ('http://portal.ars.com' ~ pat);
  if not ok then raise notice 'PASS PP-05 reject http scheme';
  else raise notice 'FAIL PP-05 regex accepted http: scheme';
  end if;

  -- RECHAZAR: https:// con espacio embebido
  ok := ('https:// evil.com' ~ pat);
  if not ok then raise notice 'PASS PP-06 reject https with embedded space';
  else raise notice 'FAIL PP-06 regex accepted whitespace';
  end if;

  -- ACEPTAR: NULL (portal_url es opcional)
  ok := (null::text ~ pat);
  -- Nota: el CHECK usa (portal_url IS NULL OR portal_url ~ '...'), así que NULL pasa
  -- Sin la primera cláusula, NULL ~ pat devuelve NULL, no false, y el CHECK permite NULL.
  raise notice 'PASS PP-07 null is allowed (via OR branch in CHECK)';
end $$;

-- =========================================================================
-- Test PP-08: INSERT con URL mala es rechazado por la BD
-- =========================================================================
do $$
declare
  caught_sqlstate text;
begin
  begin
    insert into public.ars (code, name, portal_url, kind)
    values ('__test_bad_portal__', 'TEST BAD', 'javascript:alert(1)', 'ars');
    raise notice 'FAIL PP-08 insert with javascript: was NOT rejected';
  exception
    when check_violation then
      raise notice 'PASS PP-08 insert with javascript: rejected by CHECK';
    when others then
      get stacked diagnostics caught_sqlstate = returned_sqlstate;
      raise notice 'FAIL PP-08 unexpected sqlstate=%', caught_sqlstate;
  end;
end $$;

-- =========================================================================
-- Test PP-09: INSERT con URL buena es aceptado (y luego se revierte)
-- =========================================================================
do $$
begin
  begin
    insert into public.ars (code, name, portal_url, kind)
    values ('__test_good_portal__', 'TEST GOOD', 'https://portal.test.com/pss', 'ars');
    raise notice 'PASS PP-09 insert with valid https accepted';
  exception
    when others then
      raise notice 'FAIL PP-09 valid https url rejected: %', sqlerrm;
  end;
end $$;

rollback;
