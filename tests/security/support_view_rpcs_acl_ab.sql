-- SOFA · tests/security/support_view_rpcs_acl_ab.sql
--
-- A/B test: ACL least-privilege sobre support_view_* (P-SUPPORT).
--
-- Verifica que las 7 RPCs expuestas a traves del rol authenticated NO son invocables
-- por anon ni public. El guardian interno (app.is_staff + auth.uid()) sigue limitando
-- el acceso real a super_admin (start) o al target_user (approve/deny/pending/sessions).
--
-- Como ejecutar:
--   psql $SUPABASE_DB_URL -f tests/security/support_view_rpcs_acl_ab.sql
--
-- Salida esperada: cada test imprime PASS o FAIL.

\set ON_ERROR_STOP off

do $$
declare
  fns text[] := array[
    'public.support_view_start(uuid,uuid,integer,text)',
    'public.support_view_approve(uuid)',
    'public.support_view_deny(uuid,text)',
    'public.support_view_active()',
    'public.support_view_pending_for_me()',
    'public.support_view_sessions_about_me()',
    'public.support_view_end(uuid)'
  ];
  f text;
  anon_can boolean;
  auth_can boolean;
  pub_can boolean;
  failures int := 0;
  idx int := 0;
begin
  foreach f in array fns loop
    idx := idx + 1;
    anon_can := has_function_privilege('anon', f, 'EXECUTE');
    auth_can := has_function_privilege('authenticated', f, 'EXECUTE');
    pub_can  := has_function_privilege('public', f, 'EXECUTE');
    if anon_can = false and auth_can = true and pub_can = false then
      raise notice 'PASS PS-%: % - anon=F auth=T public=F', idx, f;
    else
      failures := failures + 1;
      raise notice 'FAIL PS-%: % - anon=% auth=% public=%', idx, f, anon_can, auth_can, pub_can;
    end if;
  end loop;
  if failures = 0 then
    raise notice 'PASS: las 7 support_view_* siguen el patron least-privilege';
  else
    raise exception '% funciones con ACL incorrecta', failures;
  end if;
end $$;
