-- Ya aplicado en producción vía mcp__Supabase__apply_migration
--
-- Restablece v_collection_days como vista SECURITY INVOKER.
-- La función public.bi_collection_days_by_ars (desde la migración 20261114_bi_aggregation_rpcs)
-- lee de esta vista y explotaba con 42P01 "relation does not exist" al abrirse el reporte
-- "Desempeño por ARS" (reports.js → services/bi.js → collectionDaysByArs).
--
-- Reproducción antes del fix:
--   SELECT * FROM public.bi_collection_days_by_ars(
--     (current_date - interval '365 days')::date, current_date::date, NULL, NULL, false
--   );
--   ERROR: 42P01: relation "v_collection_days" does not exist
--
-- Columnas requeridas por el RPC: ars_id, days, fully_paid, last_paid_on, organization_id.
-- Derivada de v_submissions (ya SECURITY INVOKER tras Fase A) y payments/payment_allocations
-- (ambas con RLS correcta: policies por organization_id y role).
-- Una radicación cuenta como fully_paid cuando balance <= 0 y tiene fecha de radicación.
-- days = días entre la radicación y el último pago aplicado.

CREATE OR REPLACE VIEW public.v_collection_days
WITH (security_invoker = true) AS
SELECT
  s.id                                            AS submission_id,
  s.organization_id,
  s.ars_id,
  s.submitted_on,
  MAX(p.paid_on)                                  AS last_paid_on,
  (s.balance <= 0 AND s.submitted_on IS NOT NULL) AS fully_paid,
  (MAX(p.paid_on) - s.submitted_on)               AS days,
  s.is_demo
FROM public.v_submissions s
LEFT JOIN public.payment_allocations pa ON pa.submission_id = s.id
LEFT JOIN public.payments p             ON p.id = pa.payment_id
WHERE s.submitted_on IS NOT NULL
GROUP BY s.id, s.organization_id, s.ars_id, s.submitted_on, s.balance, s.is_demo;

COMMENT ON VIEW public.v_collection_days IS
'Días entre radicación y último pago aplicado por submission. Usada por bi_collection_days_by_ars. SECURITY INVOKER: respeta la RLS de payments y v_submissions, ya ambas verificadas en Fase A.';
