-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261020104202  name: exclude_demo_from_financial_consolidation_and_outbound

create or replace view public.sofa_real_financial_summary with (security_invoker=true) as
select o.operator_id,
 count(distinct o.id) filter (where o.kind='client') as clients,
 coalesce((select sum(l.amount) from public.service_lines l join public.organizations r on r.id=l.organization_id where r.operator_id=o.operator_id and r.kind='client' and r.is_demo=false),0) as claimed_amount,
 coalesce((select sum(p.amount) from public.payments p join public.organizations r on r.id=p.organization_id where r.operator_id=o.operator_id and r.kind='client' and r.is_demo=false),0) as paid_amount,
 (select count(*) from public.service_lines l join public.organizations r on r.id=l.organization_id where r.operator_id=o.operator_id and r.kind='client' and r.is_demo=false) as service_count
from public.organizations o where o.kind='client' and o.is_demo=false group by o.operator_id;
revoke all on public.sofa_real_financial_summary from anon;
grant select on public.sofa_real_financial_summary to authenticated;
create or replace function public.sofa_prevent_demo_outbound() returns trigger language plpgsql set search_path='' as $$
begin
 if new.organization_id is not null and exists(select 1 from public.organizations o where o.id=new.organization_id and o.is_demo) then
   raise exception 'SOFA DEMO: envíos externos deshabilitados para esta organización' using errcode='23514';
 end if;
 return new;
end $$;
drop trigger if exists sofa_demo_email_queue_guard on public.email_queue;
create trigger sofa_demo_email_queue_guard before insert or update on public.email_queue for each row execute function public.sofa_prevent_demo_outbound();
drop trigger if exists sofa_demo_message_queue_guard on public.message_queue;
create trigger sofa_demo_message_queue_guard before insert or update on public.message_queue for each row execute function public.sofa_prevent_demo_outbound();
CREATE OR REPLACE FUNCTION public.refresh_alerts()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_n integer;
begin
  if auth.uid() is not null and not app.is_staff(array['super_admin','admin']) then
    raise exception 'Solo Super Admin o Administrador SOFA' using errcode = '42501';
  end if;
  create temp table if not exists _alerts (operator_id uuid, organization_id uuid, rule_code text, severity text, entity_type text, entity_id uuid, title text, due_on date) on commit drop;
  truncate _alerts;
  -- Cobros vencidos y por vencer (plazo de pago desde la radicación)
  insert into _alerts
  select o.operator_id, b.organization_id,
         case when b.age_days > coalesce(st.payment_term_days,90) then 'cobro_vencido' else 'cobro_por_vencer' end,
         case when b.age_days > coalesce(st.payment_term_days,90) then 'critica' else 'alta' end,
         'submission', b.id,
         format('%s · %s: saldo RD$ %s, %s días desde la radicación', b.folio, a.name, to_char(b.balance,'FM999,999,990'), b.age_days),
         b.payment_deadline
    from public.v_submission_balance b join public.organizations o on o.id = b.organization_id
    join public.ars a on a.id = b.ars_id left join public.app_settings st on st.operator_id = o.operator_id
   where b.balance > 0 and b.status in ('radicada','en_auditoria_ars')
     and b.age_days > coalesce(st.payment_term_days,90) - coalesce(st.alert_days,15);
  -- Cobros atrasados frente al historial de la ARS (18-B): solo cuando hay historial y aún no aplican las reglas contractuales
  insert into _alerts
  select o.operator_id, e.organization_id, 'cobro_atrasado_historial', 'media', 'submission', e.submission_id,
         format('%s · %s: se esperaba el pago el %s según el historial; faltan RD$ %s', b.folio, a.name, to_char(e.expected_on,'DD/MM/YYYY'), to_char(b.balance,'FM999,999,990')),
         e.expected_on
    from app.expected_collections() e
    join public.v_submission_balance b on b.id = e.submission_id
    join public.organizations o on o.id = e.organization_id
    join public.ars a on a.id = e.ars_id
    left join public.app_settings st on st.operator_id = o.operator_id
   where e.basis <> 'plazo_contractual' and e.expected_on < current_date
     and b.age_days <= coalesce(st.payment_term_days,90) - coalesce(st.alert_days,15);
  -- Glosas cuyo plazo de respuesta vence en 7 días o menos
  insert into _alerts
  select o.operator_id, g.organization_id, 'glosa_por_vencer', 'critica', 'glosa', g.id,
         format('Glosa de %s vence el %s', s.folio, to_char(g.appeal_deadline,'DD/MM/YYYY')), g.appeal_deadline
    from public.glosas g join public.submissions s on s.id = g.submission_id join public.organizations o on o.id = g.organization_id
   where g.status in ('pendiente','analizada','apelada') and g.appeal_deadline <= current_date + 7;
  -- Radicaciones que se acercan al fin de la ventana interna de radicación
  insert into _alerts
  select o.operator_id, s.organization_id, 'ventana_radicacion', 'media', 'submission', s.id,
         format('%s aún no se radica; la ventana cierra el %s', s.folio, to_char((s.period + interval '1 month')::date - 1 + coalesce(st.submission_window_days,30),'DD/MM/YYYY')),
         (s.period + interval '1 month')::date - 1 + coalesce(st.submission_window_days,30)
    from public.submissions s join public.organizations o on o.id = s.organization_id left join public.app_settings st on st.operator_id = o.operator_id
   where s.submitted_on is null and s.status not in ('rechazada','cerrada')
     and current_date >= (s.period + interval '1 month')::date - 1 + coalesce(st.submission_window_days,30) - 7;
  -- Seguimientos comerciales atrasados
  insert into _alerts
  select op.operator_id, op.organization_id, 'seguimiento_comercial', 'info', 'opportunity', op.id,
         format('Seguimiento pendiente: %s', coalesce(op.next_action,'sin acción definida')), op.next_action_date
    from public.opportunities op where op.stage not in ('cliente','perdido') and op.next_action_date < current_date;
  -- Facturas de SOFA vencidas
  insert into _alerts
  select o.operator_id, i.organization_id, 'factura_sofa_vencida', 'alta', 'sofa_invoice', i.id,
         format('Factura SOFA %s vencida el %s', i.folio, to_char(i.due_on,'DD/MM/YYYY')), i.due_on
    from public.sofa_invoices i join public.organizations o on o.id = i.organization_id
   where i.status in ('emitida','pagada_parcial') and i.due_on < current_date;

  -- SOFA DEMO: impedir alertas comerciales, financieras o de facturación simuladas.
  delete from _alerts x where exists (
    select 1 from public.organizations o where o.id=x.organization_id and o.is_demo=true
  );
  insert into public.alerts (operator_id, organization_id, rule_code, severity, entity_type, entity_id, title, due_on)
  select operator_id, organization_id, rule_code, severity, entity_type, entity_id, title, due_on from _alerts
  on conflict (rule_code, entity_id) where status <> 'completada' do update set title = excluded.title, severity = excluded.severity, due_on = excluded.due_on;
  get diagnostics v_n = row_count;
  -- Cierra alertas cuya condición ya no existe
  update public.alerts a set status = 'completada', resolved_at = now()
   where a.status <> 'completada'
     and a.rule_code in ('cobro_vencido','cobro_por_vencer','cobro_atrasado_historial','glosa_por_vencer','ventana_radicacion','seguimiento_comercial','factura_sofa_vencida')
     and not exists (select 1 from _alerts x where x.rule_code = a.rule_code and x.entity_id = a.entity_id);
  -- Reabre las pospuestas cuyo plazo terminó
  update public.alerts set status = 'abierta', snoozed_until = null where status = 'pospuesta' and snoozed_until <= current_date;
  return v_n;
end $function$
;
