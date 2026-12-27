-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261120200431  name: encf_generico_resto_254

do $$
declare f text; d text; d0 text;
begin
  foreach f in array array['app.guard_ecf_submission()', 'app.preaudit_lot(uuid)', 'app.ecf_blocked_lots(uuid)', 'app.preaudit_rules()', 'app.ecf_followup()', 'app.ecf_steps()']
  loop
    if to_regprocedure(f) is null then
      select p.oid::regprocedure::text into f from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'app' and p.proname = split_part(split_part(f, '.', 2), '(', 1) limit 1;
      if f is null then raise exception 'No se encontró la función'; end if;
    end if;
    d0 := pg_get_functiondef(f::regprocedure);
    d := d0;
    d := replace(d, 'E31\d{10}', 'E\d{12}');
    d := replace(d, 'e-NCF E31', 'e-NCF');
    d := replace(d, 'e-CF E31 aceptado', 'e-NCF aceptado');
    d := replace(d, 'Primer e-CF E31 emitido', 'Primer e-CF emitido');
    d := replace(d, 'sin E31 aceptado', 'sin e-NCF aceptado');
    if d <> d0 then execute d; end if;
  end loop;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public','app') and p.proname not like 'qa\_%' and p.prosrc like '%E31\\d{10}%') then
    raise exception 'Todavía queda una función con el patrón E31';
  end if;
end $$;
