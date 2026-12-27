-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261203183041  name: submissions_legal_retention_v2
-- security_invoker: no aplica, snapshot historico pull desde prod (una migracion posterior restaura security_invoker=on)

-- Añadir columnas si no existen
alter table public.submissions
  add column if not exists legal_retention_amount numeric(14,2) not null default 0
    check (legal_retention_amount >= 0),
  add column if not exists legal_retention_notes text;

-- No puedo CREATE OR REPLACE VIEW cambiando nombres/orden. Drop + recreate.
drop view public.v_submission_balance cascade;

create view public.v_submission_balance as
 WITH lines AS (
         SELECT service_lines.submission_id,
            count(*) AS lines,
            sum(service_lines.amount) AS claimed
           FROM service_lines
          GROUP BY service_lines.submission_id
        ), pays AS (
         SELECT payment_allocations.submission_id,
            sum(payment_allocations.amount) AS paid
           FROM payment_allocations
          GROUP BY payment_allocations.submission_id
        ), gl AS (
         SELECT g.submission_id,
            sum(gi.amount) AS glosado,
            sum(gi.accepted_amount) AS accepted,
            sum(gi.recovered_amount) AS recovered,
            sum(
                CASE
                    WHEN (g.status = ANY (ARRAY['pendiente'::text, 'analizada'::text, 'apelada'::text, 'en_revision'::text])) THEN ((gi.amount - gi.accepted_amount) - gi.recovered_amount)
                    ELSE (0)::numeric
                END) AS in_dispute
           FROM (glosas g
             JOIN glosa_items gi ON ((gi.glosa_id = g.id)))
          GROUP BY g.submission_id
        )
 SELECT s.id,
    s.organization_id,
    s.provider_id,
    s.ars_id,
    s.period,
    s.folio,
    s.status,
    s.submitted_on,
    s.ncf,
    COALESCE(l.lines, (0)::bigint) AS lines,
    (COALESCE(l.claimed, (0)::numeric))::numeric(14,2) AS claimed,
    (COALESCE(p.paid, (0)::numeric))::numeric(14,2) AS paid,
    (COALESCE(gl.glosado, (0)::numeric))::numeric(14,2) AS glosado,
    (COALESCE(gl.accepted, (0)::numeric))::numeric(14,2) AS glosa_accepted,
    (COALESCE(gl.recovered, (0)::numeric))::numeric(14,2) AS glosa_recovered,
    (COALESCE(gl.in_dispute, (0)::numeric))::numeric(14,2) AS glosa_in_dispute,
    (
        CASE
            WHEN (s.submitted_on IS NULL) THEN (0)::numeric
            ELSE GREATEST((0)::numeric, (((COALESCE(l.claimed, (0)::numeric) - COALESCE(p.paid, (0)::numeric)) - COALESCE(gl.accepted, (0)::numeric)) - s.legal_retention_amount))
        END)::numeric(14,2) AS balance,
        CASE
            WHEN (app.is_editable_status(s.status) OR (s.status = ANY (ARRAY['lista_para_radicar'::text, 'rechazada'::text, 'cerrada'::text]))) THEN s.status
            WHEN ((COALESCE(l.claimed, (0)::numeric) > (0)::numeric) AND ((((COALESCE(l.claimed, (0)::numeric) - COALESCE(p.paid, (0)::numeric)) - COALESCE(gl.accepted, (0)::numeric)) - s.legal_retention_amount) <= 0.005)) THEN 'pagada'::text
            WHEN (COALESCE(gl.in_dispute, (0)::numeric) > (0)::numeric) THEN 'glosada'::text
            WHEN ((COALESCE(p.paid, (0)::numeric) + s.legal_retention_amount) > (0)::numeric) THEN 'pagada_parcial'::text
            ELSE s.status
        END AS display_status,
    (s.submitted_on + COALESCE((st.payment_term_days)::integer, 90)) AS payment_deadline,
        CASE
            WHEN (s.submitted_on IS NULL) THEN NULL::integer
            ELSE (CURRENT_DATE - s.submitted_on)
        END AS age_days,
        CASE
            WHEN (s.submitted_on IS NULL) THEN NULL::text
            WHEN ((CURRENT_DATE - s.submitted_on) <= 30) THEN '0-30'::text
            WHEN ((CURRENT_DATE - s.submitted_on) <= 60) THEN '31-60'::text
            WHEN ((CURRENT_DATE - s.submitted_on) <= 90) THEN '61-90'::text
            WHEN ((CURRENT_DATE - s.submitted_on) <= 120) THEN '91-120'::text
            ELSE '120+'::text
        END AS aging_bucket,
    s.legal_retention_amount::numeric(14,2) AS legal_retention,
    s.legal_retention_notes
   FROM (((((submissions s
     LEFT JOIN lines l ON ((l.submission_id = s.id)))
     LEFT JOIN pays p ON ((p.submission_id = s.id)))
     LEFT JOIN gl ON ((gl.submission_id = s.id)))
     LEFT JOIN organizations o ON ((o.id = s.organization_id)))
     LEFT JOIN app_settings st ON ((st.operator_id = o.operator_id)));

create or replace function public.set_submission_legal_retention(
  p_submission uuid, p_amount numeric, p_notes text default null
) returns numeric
language plpgsql security invoker set search_path to '' as $$
declare s public.submissions; v_claimed numeric; v_paid numeric; v_accepted numeric; v_role text;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'Monto de retención inválido' using errcode='22023'; end if;
  select * into s from public.submissions where id = p_submission for update;
  if not found then raise exception 'Radicación no encontrada' using errcode='P0002'; end if;
  v_role := app.role_for_org(s.organization_id);
  if coalesce(v_role,'') not in ('super_admin','admin','billing') then
    raise exception 'Solo la Administración o Facturación de SOFA registran la retención de ley' using errcode='42501';
  end if;
  select claimed, paid, glosa_accepted into v_claimed, v_paid, v_accepted from public.v_submission_balance where id = p_submission;
  if p_amount > coalesce(v_claimed,0) - coalesce(v_paid,0) - coalesce(v_accepted,0) + 0.01 then
    raise exception 'La retención (RD$ %) no puede superar el saldo pendiente (RD$ %)', p_amount, coalesce(v_claimed,0) - coalesce(v_paid,0) - coalesce(v_accepted,0) using errcode='23514';
  end if;
  update public.submissions
     set legal_retention_amount = p_amount,
         legal_retention_notes  = nullif(trim(coalesce(p_notes,'')), '')
   where id = p_submission;
  return p_amount;
end $$;
grant execute on function public.set_submission_legal_retention(uuid, numeric, text) to authenticated;
