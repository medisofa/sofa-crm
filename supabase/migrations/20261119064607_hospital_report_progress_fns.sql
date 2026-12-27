-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119064607  name: hospital_report_progress_fns

-- 240 (parte 1) · Avance del reporte de hospitalización. Ya aplicado en producción (2026-11-19).
-- Piso por etapa del reporte cuando ninguna línea está ligada a una reclamación todavía.
create or replace function app.hospital_report_stage_floor(p_status text)
returns integer language sql immutable as $$
  select case p_status
    when 'borrador' then 8
    when 'enviado'  then 25
    when 'cerrado'  then 45
    else 0
  end;
$$;

-- Avance del reporte (0..100, 100 = cobrado):
--   · Si alguna línea ya está ligada a una reclamación (service_line_id), el avance es el
--     promedio de app.claim_progress ponderado por el monto facturado de esas líneas.
--   · Si ninguna línea está ligada aún, usa el piso por etapa del reporte.
-- STABLE y sin SECURITY DEFINER: se invoca dentro de las funciones de payload (que ya
-- corren como owner) y respeta RLS si un cliente la llamara directo.
create or replace function app.hospital_report_progress(p_report uuid)
returns integer language sql stable as $$
  with l as (
    select hrl.amount as billed,
           case when hrl.service_line_id is not null
                then app.claim_progress(sl.claim_status, app.claim_paid_visible(sl.id), sl.amount)
                else null end as av
      from public.hospital_report_lines hrl
      left join public.service_lines sl on sl.id = hrl.service_line_id
     where hrl.report_id = p_report
  ),
  w as (
    select sum(billed) filter (where av is not null and billed > 0)        as wb,
           sum(billed * av) filter (where av is not null and billed > 0)   as ws,
           count(*) filter (where av is not null)                          as n_av
      from l
  )
  select case
    when coalesce((select n_av from w), 0) > 0 and coalesce((select wb from w), 0) > 0
      then greatest(0, least(100, round((select ws from w) / (select wb from w))::int))
    else app.hospital_report_stage_floor((select status from public.hospital_reports where id = p_report))
  end;
$$;

grant execute on function app.hospital_report_stage_floor(text) to authenticated, service_role;
grant execute on function app.hospital_report_progress(uuid) to authenticated, service_role;

-- Suite 240 (solo lectura).
create or replace function app.qa_run_tests_hospital_progress()
returns table(prueba text, resultado text, detalle text)
language plpgsql set search_path to '' as $function$
declare
  r_id text[] := '{}'; r_ok boolean[] := '{}'; r_det text[] := '{}';
  i int; v_fail int := 0; v_n int; v_bad int; v_rid uuid;
begin
  r_id := r_id||'HP-01 piso borrador = 8'::text;  r_ok := r_ok||(app.hospital_report_stage_floor('borrador')=8); r_det := r_det||''::text;
  r_id := r_id||'HP-02 piso enviado = 25'::text;   r_ok := r_ok||(app.hospital_report_stage_floor('enviado')=25); r_det := r_det||''::text;
  r_id := r_id||'HP-03 piso cerrado = 45'::text;   r_ok := r_ok||(app.hospital_report_stage_floor('cerrado')=45); r_det := r_det||''::text;
  r_id := r_id||'HP-04 piso desconocido = 0'::text; r_ok := r_ok||(app.hospital_report_stage_floor('zzz')=0); r_det := r_det||''::text;

  -- Un reporte sin líneas ligadas devuelve exactamente su piso por etapa.
  select r.id into v_rid from public.hospital_reports r
    where not exists(select 1 from public.hospital_report_lines l where l.report_id=r.id and l.service_line_id is not null)
    order by r.created_at limit 1;
  r_id := r_id||'HP-05 reporte sin reclamaciones ligadas = piso'::text;
  if v_rid is null then
    r_ok := r_ok||true; r_det := r_det||'(no hay reporte de prueba; invariante omitida)';
  else
    r_ok := r_ok||(app.hospital_report_progress(v_rid) = app.hospital_report_stage_floor((select status from public.hospital_reports where id=v_rid)));
    r_det := r_det||('rid='||v_rid);
  end if;

  -- Invariante global: ningún reporte produce un avance fuera de 0..100.
  select count(*), count(*) filter (where app.hospital_report_progress(id) < 0 or app.hospital_report_progress(id) > 100)
    into v_n, v_bad from public.hospital_reports;
  r_id := r_id||'HP-06 avance de reporte siempre 0..100'::text; r_ok := r_ok||(v_bad=0); r_det := r_det||('fuera_rango='||v_bad||' de '||v_n);

  for i in 1..cardinality(r_id) loop if not r_ok[i] then v_fail := v_fail + 1; end if; end loop;
  prueba := case when v_fail=0 then 'TODO OK · '||cardinality(r_id)||' de '||cardinality(r_id)
                 else 'FALLARON '||v_fail||' de '||cardinality(r_id) end;
  resultado := case when v_fail=0 then 'APROBADA' else 'FALLIDA' end; detalle := ''; return next;
  for i in 1..cardinality(r_id) loop
    prueba := r_id[i]; resultado := case when r_ok[i] then 'APROBADA' else 'FALLIDA' end; detalle := r_det[i]; return next;
  end loop;
end $function$;

grant execute on function app.qa_run_tests_hospital_progress() to authenticated, service_role;
