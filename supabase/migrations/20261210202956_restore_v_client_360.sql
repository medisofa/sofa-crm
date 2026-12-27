-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261210202956  name: restore_v_client_360

-- INCIDENT 2026-12-11: public.v_client_360 desaparecio del catalogo entre
-- 2026-10-31 (aplicacion original de 20261031_v_client_360_doctores.sql)
-- y hoy. Rompe pantalla "Clientes (ficha)" para super_admin. Esta migracion
-- re-crea la vista con el mismo SQL del archivo original. CREATE OR REPLACE
-- es idempotente. No incluye el UPDATE one-time de organizations (ya aplicado).

create or replace view public.v_client_360 as
WITH b AS (
  SELECT v_submission_balance.id, v_submission_balance.organization_id, v_submission_balance.provider_id,
    v_submission_balance.ars_id, v_submission_balance.period, v_submission_balance.folio,
    v_submission_balance.status, v_submission_balance.submitted_on, v_submission_balance.ncf,
    v_submission_balance.lines, v_submission_balance.claimed, v_submission_balance.paid,
    v_submission_balance.glosado, v_submission_balance.glosa_accepted, v_submission_balance.glosa_recovered,
    v_submission_balance.glosa_in_dispute, v_submission_balance.balance, v_submission_balance.display_status,
    v_submission_balance.payment_deadline, v_submission_balance.age_days, v_submission_balance.aging_bucket
  FROM v_submission_balance
), lastpay AS (
  SELECT pa.submission_id, max(p.paid_on) AS last_paid
  FROM (payment_allocations pa JOIN payments p ON ((p.id = pa.payment_id)))
  GROUP BY pa.submission_id
), docs AS (
  SELECT ou.organization_id, string_agg(DISTINCT pr.full_name, ', ' ORDER BY pr.full_name) AS doctors
  FROM organization_users ou
  JOIN profiles pr ON pr.id = ou.user_id
  WHERE ou.role_code = 'client' AND ou.is_active
  GROUP BY ou.organization_id
)
SELECT o.id AS organization_id, o.legal_name, o.status, o.started_on,
  count(b.id) AS submissions,
  count(b.id) FILTER (WHERE (b.submitted_on IS NOT NULL)) AS submitted,
  COALESCE(sum(b.claimed) FILTER (WHERE (b.submitted_on IS NOT NULL)), (0)::numeric) AS radicado,
  COALESCE(sum(b.paid), (0)::numeric) AS pagado,
  COALESCE(sum(b.glosado), (0)::numeric) AS glosado,
  COALESCE(sum(b.balance), (0)::numeric) AS saldo,
  round((((100)::numeric * COALESCE(sum(b.paid), (0)::numeric)) / NULLIF(sum(b.claimed) FILTER (WHERE (b.submitted_on IS NOT NULL)), (0)::numeric)), 1) AS tasa_pago,
  round((((100)::numeric * COALESCE(sum(b.glosado), (0)::numeric)) / NULLIF(sum(b.claimed) FILTER (WHERE (b.submitted_on IS NOT NULL)), (0)::numeric)), 1) AS tasa_glosa,
  round(avg((lp.last_paid - b.submitted_on)) FILTER (WHERE (b.display_status = 'pagada'::text))) AS dias_promedio_cobro,
  count(b.id) FILTER (WHERE ((b.age_days > COALESCE((st.payment_term_days)::integer, 90)) AND (b.balance > (0)::numeric))) AS vencidas,
  ( SELECT count(*) AS count FROM provider_ars_codes c WHERE ((c.organization_id = o.id) AND (c.status <> 'codificado'::text))) AS codigos_pendientes,
  d.doctors
FROM (((( organizations o
  LEFT JOIN b ON ((b.organization_id = o.id)))
  LEFT JOIN lastpay lp ON ((lp.submission_id = b.id)))
  LEFT JOIN app_settings st ON ((st.operator_id = o.operator_id)))
  LEFT JOIN docs d ON (d.organization_id = o.id))
WHERE (o.kind = 'client'::text)
GROUP BY o.id, o.legal_name, o.status, o.started_on, st.payment_term_days, d.doctors;

alter view public.v_client_360 set (security_invoker = true);

comment on view public.v_client_360 is
  'Restored 2026-12-11 after disappearance from catalog (original migration 20261031). security_invoker=true preserves RLS of base tables.';
