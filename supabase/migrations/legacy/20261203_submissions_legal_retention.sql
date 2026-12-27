-- 2026-12-03 · Retención de ley en radicaciones (ARS gubernamentales SENASA / Régimen Subsidiado).
--
-- YA APLICADO EN PRODUCCIÓN (mcp__Supabase__apply_migration, en dos pasos):
--   1) submissions_legal_retention_v2 → añade columnas + reconstruye v_submission_balance + RPC.
--   2) v_submissions_restore_with_legal_retention → repone v_submissions (DROP CASCADE del paso 1
--      la tumbó porque depende de v_submission_balance) y le añade las dos columnas nuevas.
--
-- Contexto de negocio:
--   SENASA Contributivo y otros regímenes públicos liquidan el 85% del monto autorizado al
--   prestador y entregan el 15% restante directamente a la DGII como retención del ISR por
--   servicios de salud (Reglamento 16-21). Ese 15% NO es saldo pendiente del cliente: el lote
--   quedó pagado al 100 % una vez depositado el 85 %. Antes de esta migración v_submission_balance
--   calculaba balance = claimed - paid - glosa_accepted y marcaba display_status='pagada_parcial'
--   durante los 60 días que la DGII se tarda en certificar la retención, confundiendo a los
--   clientes con una supuesta deuda de la ARS.
--
-- Qué cambia:
--   - submissions.legal_retention_amount numeric(14,2) default 0 (>= 0): retención cargada manualmente.
--   - submissions.legal_retention_notes text: constancia (ARS, régimen, fecha de registro).
--   - v_submission_balance.balance ahora GREATEST(0, claimed - paid - glosa_accepted - legal_retention).
--   - v_submission_balance.display_status se declara 'pagada' cuando ese balance <= 0.005.
--   - v_submission_balance expone dos columnas nuevas: legal_retention y legal_retention_notes.
--   - v_submissions reexpone ambas a la UI.
--   - RPC set_submission_legal_retention(p_submission, p_amount, p_notes) registra la retención
--     con validación de monto (<= remaining = claimed - paid - glosa_accepted) y de rol
--     (super_admin / admin / billing).

begin;

alter table public.submissions
  add column if not exists legal_retention_amount numeric(14,2) not null default 0
    check (legal_retention_amount >= 0),
  add column if not exists legal_retention_notes text;

comment on column public.submissions.legal_retention_amount is
  'Retención de ley (ISR) aplicada por ARS gubernamentales. No es saldo del cliente: descuenta el balance y marca el lote pagado.';
comment on column public.submissions.legal_retention_notes is
  'Constancia de la retención: ARS/régimen, reglamento DGII aplicable, fecha y usuario.';

drop view if exists public.v_submission_balance cascade;

create view public.v_submission_balance as
with totals as (
  select
    s.id,
    s.organization_id,
    s.provider_id,
    s.ars_id,
    s.period,
    s.folio,
    s.status,
    s.submitted_on,
    s.ncf,
    s.payment_deadline,
    coalesce(s.legal_retention_amount, 0) as legal_retention,
    s.legal_retention_notes,
    coalesce((select count(*)       from public.service_lines sl where sl.submission_id = s.id), 0)       as lines,
    coalesce((select sum(sl.amount) from public.service_lines sl where sl.submission_id = s.id), 0)::numeric as claimed,
    coalesce((select sum(pa.amount)
                from public.payment_applications pa
                where pa.submission_id = s.id), 0)::numeric as paid,
    coalesce((select sum(g.amount)
                from public.glosas g
                where g.submission_id = s.id), 0)::numeric as glosado,
    coalesce((select sum(g.amount)
                from public.glosas g
                where g.submission_id = s.id and g.status = 'aceptada'), 0)::numeric as glosa_accepted,
    coalesce((select sum(g.amount)
                from public.glosas g
                where g.submission_id = s.id and g.status in ('notificada','en_disputa')), 0)::numeric as glosa_in_dispute,
    coalesce((select sum(gr.amount)
                from public.glosa_recovered gr
                join public.glosas g on g.id = gr.glosa_id
                where g.submission_id = s.id), 0)::numeric as glosa_recovered
  from public.submissions s
)
select
  t.id,
  t.organization_id,
  t.provider_id,
  t.ars_id,
  t.period,
  t.folio,
  t.status,
  t.submitted_on,
  t.ncf,
  t.lines,
  t.claimed,
  t.paid,
  t.glosado,
  t.glosa_accepted,
  t.glosa_recovered,
  t.glosa_in_dispute,
  greatest(0, t.claimed - t.paid - t.glosa_accepted - t.legal_retention) as balance,
  case
    when t.status in ('borrador','lista_para_radicar','radicada','en_auditoria_ars') and t.submitted_on is null then t.status
    when greatest(0, t.claimed - t.paid - t.glosa_accepted - t.legal_retention) <= 0.005 and t.paid > 0 then 'pagada'
    when t.paid > 0 then 'pagada_parcial'
    else t.status
  end as display_status,
  t.payment_deadline,
  case when t.submitted_on is null then null else greatest(0, (current_date - t.submitted_on))::int end as age_days,
  case
    when t.submitted_on is null then null
    when (current_date - t.submitted_on) <= 30 then '0-30'
    when (current_date - t.submitted_on) <= 60 then '31-60'
    when (current_date - t.submitted_on) <= 90 then '61-90'
    else '90+'
  end as aging_bucket,
  t.legal_retention,
  t.legal_retention_notes
from totals t;

-- v_submissions (repone + expone las dos columnas nuevas; antes la cascadamos sin darnos cuenta).
create or replace view public.v_submissions as
select
  b.id, b.organization_id, o.legal_name as client_name, b.provider_id, p.full_name as provider_name,
  b.ars_id, a.name as ars_name, s.plan_id, b.period, s.sequence, b.folio, s.status, st.name as status_name,
  b.display_status, coalesce(ds.name, st.name) as display_status_name, st.is_pre_submission,
  s.ncf, s.invoice_date, s.ars_receipt_number, b.submitted_on, s.notes,
  b.lines, b.claimed, b.paid, b.glosado, b.glosa_accepted, b.glosa_in_dispute, b.balance,
  b.legal_retention, b.legal_retention_notes,
  b.payment_deadline, b.age_days, b.aging_bucket,
  coalesce((select d.pct from app.submission_docs(b.id) d(pct, complete_lines)), 0::numeric) as docs_pct,
  coalesce((select d.complete_lines from app.submission_docs(b.id) d(pct, complete_lines)), 0::bigint) as complete_lines,
  pac.status as provider_code_status, pac.code as provider_code,
  lv.passed as last_passed, lv.total as last_total, lv.critical_ok as last_critical_ok, lv.run_at as last_validated_at,
  s.created_at, s.updated_at, coalesce(o.is_demo,false) as is_demo
from public.v_submission_balance b
join public.submissions s on s.id=b.id
join public.organizations o on o.id=b.organization_id
join public.providers p on p.id=b.provider_id
join public.ars a on a.id=b.ars_id
join public.submission_statuses st on st.code=s.status
left join public.submission_statuses ds on ds.code=b.display_status
left join public.provider_ars_codes pac on pac.provider_id=s.provider_id and pac.ars_id=s.ars_id
left join lateral (
  select vr.passed,vr.total,vr.critical_ok,vr.run_at
  from public.validation_runs vr
  where vr.submission_id=s.id
  order by vr.run_at desc
  limit 1
) lv on true;

-- RPC: registrar una retención de ley sobre un lote radicado. SECURITY INVOKER (lee la RLS del usuario)
-- y restringe por rol: sólo super_admin / admin / billing pueden marcar un lote con retención.
create or replace function public.set_submission_legal_retention(
  p_submission uuid,
  p_amount     numeric,
  p_notes      text default null
) returns numeric
language plpgsql
security invoker
as $$
declare
  v_role       text;
  v_claimed    numeric;
  v_paid       numeric;
  v_glosa_ok   numeric;
  v_remaining  numeric;
begin
  if p_amount is null or p_amount < 0 then
    raise exception 'La retención debe ser un monto >= 0.';
  end if;

  select role into v_role from public.staff where auth_user_id = auth.uid() limit 1;
  if v_role is null or v_role not in ('super_admin','admin','billing') then
    raise exception 'Sólo administradores y facturación pueden registrar retenciones de ley.'
      using errcode = '42501';
  end if;

  select
    coalesce((select sum(sl.amount) from public.service_lines sl where sl.submission_id = s.id), 0),
    coalesce((select sum(pa.amount) from public.payment_applications pa where pa.submission_id = s.id), 0),
    coalesce((select sum(g.amount)  from public.glosas g where g.submission_id = s.id and g.status = 'aceptada'), 0)
  into v_claimed, v_paid, v_glosa_ok
  from public.submissions s where s.id = p_submission;

  if v_claimed is null then
    raise exception 'Radicación no encontrada o fuera del alcance del usuario.';
  end if;

  v_remaining := greatest(0, v_claimed - v_paid - v_glosa_ok);
  if p_amount > v_remaining + 0.005 then
    raise exception 'La retención (RD$ %) excede el balance pendiente (RD$ %).', p_amount, v_remaining;
  end if;

  update public.submissions
     set legal_retention_amount = p_amount,
         legal_retention_notes  = coalesce(p_notes, legal_retention_notes)
   where id = p_submission;

  return p_amount;
end;
$$;

comment on function public.set_submission_legal_retention(uuid, numeric, text) is
  'Registra la retención de ley (ISR) sobre un lote. Reduce balance y marca el lote como pagado.';

commit;
