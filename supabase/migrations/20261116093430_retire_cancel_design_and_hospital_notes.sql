-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261116093430  name: retire_cancel_design_and_hospital_notes

-- SOFA · Base de datos: retiro del diseño anterior de duplicados y de la bitácora de hospitalización duplicada.
-- 1) Duplicados: retira cancel_duplicate_line, v_canceled_duplicates, la suite vieja y el estado
--    'anulada_duplicado'. Los reemplaza public.execute_claim_duplicate_exclusion (5.41.0).
-- 2) Hospitalización: retira hospital_report_notes y hospital_note_*. Duplicaban hospital_report_log
--    (5.35.1), que es la bitácora con pantalla. La tabla estaba vacía; la migración se detiene si no lo está.
-- La transacción solo se confirma si las dos suites pasan completas; ninguna deja datos.
drop view if exists public.v_canceled_duplicates;
drop function if exists public.cancel_duplicate_line(uuid, uuid);
drop function if exists app.qa_run_tests_anulacion_blindaje();
do $$
begin
  if exists (select 1 from public.service_lines where claim_status = 'anulada_duplicado') then
    raise exception 'Hay reclamaciones en estado anulada_duplicado. Revíselas antes de retirar el estado.';
  end if;
  delete from public.claim_statuses where code = 'anulada_duplicado';
end $$;

do $$
declare f regprocedure;
begin
  if to_regclass('public.hospital_report_notes') is not null then
    if exists (select 1 from public.hospital_report_notes) then
      raise exception 'hospital_report_notes tiene notas. Páselas a hospital_report_log antes de retirar la tabla.';
    end if;
  end if;
  for f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
            where (n.nspname = 'public' and p.proname in ('hospital_note_list','hospital_note_add','hospital_note_edit','hospital_note_delete'))
               or (n.nspname = 'app' and p.proname = 'hospital_note_access') loop
    execute 'drop function ' || f;
  end loop;
end $$;
drop table if exists public.hospital_report_notes;
drop function if exists app.qa_run_tests_notas_ars();

-- Compuerta: si alguna prueba falla, la migración entera se deshace.
do $$
declare v_mal text;
begin
  select string_agg(x, E'\n') into v_mal from (
    select 'duplicados · '||prueba||coalesce(' ['||nullif(detalle,'')||']','') x from app.qa_run_tests_exclusion_duplicados() where resultado <> 'APROBADA'
    union all
    select 'contactos · '||prueba||coalesce(' ['||detalle||']','') from app.qa_run_tests_contactos_ars() where resultado not in ('OK','TODO OK')
  ) q;
  if v_mal is not null then
    raise exception E'Las suites no pasaron; no se aplicó nada:\n%', v_mal;
  end if;
end $$;
