-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109223342  name: market_cron_http_response_timeout

do $patch$ declare d text;begin select pg_get_functiondef('app.call_market_intel()'::regprocedure) into d;if position('timeout_milliseconds' in d)=0 then if d !~ 'net\.http_post\s*\(\s*[a-z_]+\s*(=>|:=)' then raise exception 'Unexpected refresh function structure';end if;d:=regexp_replace(d,'net\.http_post\s*\(','net.http_post(timeout_milliseconds := 90000,','i');execute d;end if;end $patch$;
