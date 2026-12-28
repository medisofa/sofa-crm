-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261126094821  name: 273_suite_corrige_ct04

do $fix$
declare v text;
  viejo constant text := 'coalesce(v_d = (v_m0 + interval ''1 month'')::date - 1, false),''d'',v_d::text';
  nuevo constant text := 'coalesce(v_d = v_exp, false),''d'',v_d::text';
begin
  select pg_get_functiondef('app.qa_run_tests_plazos_unidas()'::regprocedure) into v;
  if position(viejo in v) = 0 then raise exception '273: no se encontró el texto de CT-04'; end if;
  execute replace(v, viejo, nuevo);
end $fix$;
