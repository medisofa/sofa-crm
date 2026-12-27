-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261211232452  name: mfa_fresh_strict_gate_fees_destructive


-- Grupo 3: Honorarios destructivos.

create or replace function public.honorarios_reset(p_reason text, p_confirm text, p_include_rules boolean default false, p_reset_folios boolean default false)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare r jsonb; n int := 0;
begin
  perform app.require_mfa_fresh('honorarios_reset');
  if not app.is_staff(array['super_admin']) then raise exception 'Solo el Super Admin pone los honorarios en cero' using errcode = '42501'; end if;
  if coalesce(p_confirm, '') <> 'PONER EN CERO' then raise exception 'Para confirmar escriba exactamente: PONER EN CERO' using errcode = '22023'; end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Indique el motivo (mínimo 10 caracteres)' using errcode = '22023'; end if;
  r := public.data_reset(array['honorarios'], 'Honorarios en cero: ' || trim(p_reason), 'REINICIAR DATOS', coalesce(p_reset_folios, false));
  if p_include_rules then
    delete from public.fee_rules where true; get diagnostics n = row_count;
    update public.data_resets set counts = counts || jsonb_build_object('esquemas_de_honorarios', n)
     where id = (select id from public.data_resets order by executed_at desc limit 1);
  end if;
  return jsonb_build_object('counts', (r->'counts') || jsonb_build_object('esquemas_de_honorarios', n));
end $function$;

create or replace function public.ledger_cleanup(p_org uuid, p_from date, p_to date, p_mode text, p_reason text, p_confirm text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare m0 date := date_trunc('month', p_from)::date; m1 date := date_trunc('month', p_to)::date; o public.organizations; i record;
  v_void int := 0; v_del_inv int := 0; v_del_pay int := 0; v_kept int := 0; v_del_fees int := 0; v_rec jsonb;
begin
  perform app.require_mfa_fresh('ledger_cleanup');
  if not app.is_staff(array['super_admin']) then raise exception 'Solo el Super Admin limpia el libro de honorarios' using errcode = '42501'; end if;
  select * into o from public.organizations where id = p_org;
  if not found then raise exception 'Cliente no encontrado' using errcode = 'P0002'; end if;
  if p_mode not in ('recalcular','purgar') then raise exception 'Modo inválido: recalcular o purgar' using errcode = '22023'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Rango de meses inválido' using errcode = '22023'; end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Indique el motivo de la limpieza (mínimo 10 caracteres)' using errcode = '22023'; end if;
  if lower(trim(coalesce(p_confirm, ''))) <> lower(trim(o.legal_name)) then raise exception 'Para confirmar, escriba exactamente el nombre del cliente: %', o.legal_name using errcode = '22023'; end if;
  for i in select * from public.sofa_invoices where organization_id = p_org and period between m0 and m1 and status <> 'anulada' for update loop
    if p_mode = 'recalcular' then
      if i.status in ('pagada','pagada_parcial') then v_kept := v_kept + 1; continue; end if;
      update public.sofa_fees set sofa_invoice_id = null where sofa_invoice_id = i.id;
      update public.sofa_invoices set status = 'anulada', notes = trim(coalesce(notes || ' · ', '') || 'Anulada en limpieza del libro: ' || trim(p_reason)) where id = i.id;
      v_void := v_void + 1;
    else
      delete from public.sofa_invoice_payments where sofa_invoice_id = i.id; get diagnostics v_del_fees = row_count; v_del_pay := v_del_pay + v_del_fees;
      update public.sofa_fees set sofa_invoice_id = null where sofa_invoice_id = i.id;
      if i.ncf is null then delete from public.sofa_invoices where id = i.id; v_del_inv := v_del_inv + 1;
      else update public.sofa_invoices set status = 'anulada', notes = trim(coalesce(notes || ' · ', '') || 'Anulada en purga (tiene NCF del sistema fiscal: anúlelo allí con nota de crédito): ' || trim(p_reason)) where id = i.id; v_void := v_void + 1; end if;
    end if;
  end loop;
  if p_mode = 'purgar' then
    delete from public.sofa_invoices x where x.organization_id = p_org and x.period between m0 and m1 and x.status = 'anulada' and x.ncf is null
      and not exists (select 1 from public.sofa_fees f where f.sofa_invoice_id = x.id);
    get diagnostics v_del_fees = row_count; v_del_inv := v_del_inv + v_del_fees;
    delete from public.sofa_fees where organization_id = p_org and sofa_invoice_id is null and source_type = 'manual' and period between m0 and m1;
  end if;
  v_rec := app.recompute_org_fees(p_org, m0, m1);
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  values (o.operator_id, p_org, 'organization', p_org, 'sistema', 'Limpieza del libro de honorarios (' || p_mode || ') ' || to_char(m0, 'MM/YYYY') || '–' || to_char(m1, 'MM/YYYY') || ': ' || trim(p_reason));
  return jsonb_build_object('modo', p_mode, 'facturas_anuladas', v_void, 'facturas_eliminadas', v_del_inv, 'cobros_eliminados', v_del_pay, 'facturas_conservadas_con_cobros', v_kept, 'recalculo', v_rec);
end $function$;

create or replace function public.set_fee_scheme(p_org uuid, p_mode text, p_fixed numeric, p_rate numeric, p_from date)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare r public.fee_rules; v_month date := date_trunc('month', p_from)::date; v_res jsonb;
begin
  perform app.require_mfa_fresh('set_fee_scheme');
  if not app.can(p_org, array['super_admin','admin']) then raise exception 'Solo Admin o Super Admin cambian los honorarios' using errcode = '42501'; end if;
  if p_mode not in ('fijo','porcentaje','mixto') then raise exception 'Esquema inválido: fijo, porcentaje o mixto' using errcode = '22023'; end if;
  if p_from is null then raise exception 'Indique desde cuándo rige' using errcode = '22023'; end if;
  if p_mode in ('fijo','mixto') and coalesce(p_fixed, 0) <= 0 then raise exception 'Indique el monto fijo mensual (mayor que cero)' using errcode = '22023'; end if;
  if p_mode in ('porcentaje','mixto') and (coalesce(p_rate, 0) <= 0 or p_rate > 100) then raise exception 'Indique el porcentaje de lo cobrado (mayor que 0 y hasta 100)' using errcode = '22023'; end if;
  if exists (select 1 from public.sofa_fees f where f.organization_id = p_org and f.sofa_invoice_id is not null and f.source_type in ('cuota','pago') and f.period >= v_month) then
    raise exception 'Ya hay honorarios facturados desde %: elija una fecha posterior o anule esas facturas', to_char(v_month, 'MM/YYYY') using errcode = '23514';
  end if;
  for r in select * from public.fee_rules where organization_id = p_org and basis in ('cuota_mensual','pct_cobrado') and (upper_inf(valid_during) or upper(valid_during) > p_from) for update loop
    if lower(r.valid_during) >= p_from then
      delete from public.sofa_fees where fee_rule_id = r.id and sofa_invoice_id is null;
      delete from public.fee_rules where id = r.id;
    else
      update public.fee_rules set valid_during = daterange(lower(valid_during), p_from) where id = r.id;
    end if;
  end loop;
  if p_mode in ('fijo','mixto') then insert into public.fee_rules (organization_id, basis, fixed_amount, valid_during, notes) values (p_org, 'cuota_mensual', p_fixed, daterange(p_from, null), 'Esquema ' || p_mode); end if;
  if p_mode in ('porcentaje','mixto') then insert into public.fee_rules (organization_id, basis, rate, valid_during, notes) values (p_org, 'pct_cobrado', p_rate, daterange(p_from, null), 'Esquema ' || p_mode); end if;
  v_res := app.recompute_org_fees(p_org, p_from, greatest(current_date, p_from));
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  select o.operator_id, p_org, 'organization', p_org, 'sistema', 'Esquema de honorarios: ' || p_mode
         || case when p_mode <> 'porcentaje' then ' · fijo RD$' || to_char(p_fixed, 'FM999,999,990.00') else '' end
         || case when p_mode <> 'fijo' then ' · ' || p_rate || '% de lo cobrado' else '' end || ' · desde ' || to_char(p_from, 'DD/MM/YYYY')
    from public.organizations o where o.id = p_org;
  return v_res;
end $function$;
