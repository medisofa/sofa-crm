-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261120200445  name: encf_generico_resto_254b

do $$ declare f text; d text; d0 text; begin
  foreach f in array array['ecf_followup', 'preaudit_rules'] loop
    select pg_get_functiondef(p.oid) into d0 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = f limit 1;
    d := replace(replace(d0, 'necesitan e-CF (E31) aceptado', 'necesitan e-NCF aceptado'), 'no se podrá radicar sin E31.', 'no se podrá radicar sin e-NCF aceptado.');
    if d <> d0 then execute d; end if;
  end loop;
end $$;
