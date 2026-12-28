-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119063321  name: claim_progress_avance

-- SOFA · Nivel de avance de la reclamación (100 = pagada). Regla: etapa + cobro proporcional.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-11-19, claim_progress_avance).

create or replace function app.claim_progress(p_status text, p_paid numeric default 0, p_billed numeric default 0)
returns int
language sql
immutable
as $function$
  with r as (
    select case when coalesce(p_billed,0) > 0
                then least(1, greatest(0, coalesce(p_paid,0) / p_billed))
                else 0 end as ratio)
  select case p_status
    when 'pendiente_configuracion' then 5
    when 'capturada'               then 12
    when 'pendiente_retiro'        then 18
    when 'retirada'                then 25
    when 'en_validacion'           then 35
    when 'con_inconsistencia'      then 30
    when 'validada'                then 45
    when 'lista_para_radicar'      then 55
    when 'radicada'                then 68
    when 'en_proceso_ars'          then 78
    when 'devuelta'                then 60
    when 'pago_parcial'            then (80 + round(20 * (select ratio from r)))::int
    when 'glosada'                 then (72 + round(18 * (select ratio from r)))::int
    when 'pagada'                  then 100
    when 'cerrada'                 then case when coalesce(p_billed,0) > 0
                                             then (85 + round(15 * (select ratio from r)))::int
                                             else 100 end
    else 0
  end;
$function$;

grant execute on function app.claim_progress(text, numeric, numeric) to authenticated, service_role;

do $$
declare v_def text;
begin
  select pg_get_viewdef('public.v_claims', true) into v_def;
  if v_def is null then raise exception 'No existe la vista public.v_claims.'; end if;
  if position('AS avance' in v_def) = 0 then
    v_def := regexp_replace(
      v_def,
      'l\.authorization_date(\s*\n\s*FROM\s+service_lines\s+l)',
      'l.authorization_date, app.claim_progress(l.claim_status, app.claim_paid_visible(l.id), l.amount) AS avance\1',
      'i');
    if position('AS avance' in v_def) = 0 then
      raise exception 'No se pudo anclar la columna avance en v_claims; revise la definición.';
    end if;
    execute 'create or replace view public.v_claims with (security_invoker=true) as ' || v_def;
  end if;
end $$;

create or replace function app.qa_run_tests_claim_progress()
returns table(prueba text, resultado text, detalle text)
language plpgsql
set search_path = ''
as $suite$
declare
  r_id text[] := '{}'; r_ok boolean[] := '{}'; r_det text[] := '{}';
  i int; v_fail int := 0; v_n int; v_bad int; v_pag int; v_pagbad int;
begin
  r_id := r_id||'CP-01 captura = 12'::text; r_ok := r_ok||(app.claim_progress('capturada',0,1000)=12); r_det := r_det||''::text;
  r_id := r_id||'CP-02 radicada = 68'::text; r_ok := r_ok||(app.claim_progress('radicada',0,1000)=68); r_det := r_det||''::text;
  r_id := r_id||'CP-03 devuelta retrocede a 60'::text; r_ok := r_ok||(app.claim_progress('devuelta',0,1000)=60); r_det := r_det||''::text;
  r_id := r_id||'CP-04 pago_parcial 0 pagado = 80'::text; r_ok := r_ok||(app.claim_progress('pago_parcial',0,1000)=80); r_det := r_det||''::text;
  r_id := r_id||'CP-05 pago_parcial mitad = 90'::text; r_ok := r_ok||(app.claim_progress('pago_parcial',500,1000)=90); r_det := r_det||('->'||app.claim_progress('pago_parcial',500,1000));
  r_id := r_id||'CP-06 pago_parcial todo = 100'::text; r_ok := r_ok||(app.claim_progress('pago_parcial',1000,1000)=100); r_det := r_det||''::text;
  r_id := r_id||'CP-07 pagada = 100'::text; r_ok := r_ok||(app.claim_progress('pagada',1000,1000)=100); r_det := r_det||''::text;
  r_id := r_id||'CP-08 glosada a medias sube con lo pagado'::text; r_ok := r_ok||(app.claim_progress('glosada',500,1000)=81); r_det := r_det||('->'||app.claim_progress('glosada',500,1000));
  r_id := r_id||'CP-09 cerrada sin pago no llega a 100'::text; r_ok := r_ok||(app.claim_progress('cerrada',0,1000)=85); r_det := r_det||('->'||app.claim_progress('cerrada',0,1000));
  r_id := r_id||'CP-10 cerrada saldada = 100'::text; r_ok := r_ok||(app.claim_progress('cerrada',1000,1000)=100); r_det := r_det||''::text;
  r_id := r_id||'CP-11 monotonía captura<radicada<100'::text;
    r_ok := r_ok||(app.claim_progress('capturada',0,1000) < app.claim_progress('radicada',0,1000) and app.claim_progress('radicada',0,1000) < 100); r_det := r_det||''::text;

  select count(*), count(*) filter (where avance is null or avance < 0 or avance > 100),
         count(*) filter (where claim_status='pagada'), count(*) filter (where claim_status='pagada' and avance<>100)
    into v_n, v_bad, v_pag, v_pagbad
  from public.v_claims;
  r_id := r_id||'CP-12 v_claims.avance siempre 0..100'::text; r_ok := r_ok||(v_bad=0); r_det := r_det||('fuera_rango='||v_bad||' de '||v_n);
  r_id := r_id||'CP-13 toda reclamación pagada muestra 100'::text; r_ok := r_ok||(v_pagbad=0); r_det := r_det||('pagadas='||v_pag||' con_avance<>100='||v_pagbad);

  for i in 1..cardinality(r_id) loop if not r_ok[i] then v_fail := v_fail + 1; end if; end loop;
  prueba := case when v_fail=0 then 'TODO OK · '||cardinality(r_id)||' de '||cardinality(r_id)
                 else 'FALLARON '||v_fail||' de '||cardinality(r_id) end;
  resultado := case when v_fail=0 then 'APROBADA' else 'FALLIDA' end; detalle := ''; return next;
  for i in 1..cardinality(r_id) loop
    prueba := r_id[i]; resultado := case when r_ok[i] then 'APROBADA' else 'FALLIDA' end; detalle := r_det[i]; return next;
  end loop;
end
$suite$;

revoke all on function app.qa_run_tests_claim_progress() from public, anon, authenticated;

do $$
declare v_mal text;
begin
  select string_agg(prueba||coalesce(' ['||nullif(detalle,'')||']',''), E'\n') into v_mal
    from app.qa_run_tests_claim_progress() where resultado <> 'APROBADA';
  if v_mal is not null then raise exception E'La suite no pasó; no se aplicó nada:\n%', v_mal; end if;
end $$;
