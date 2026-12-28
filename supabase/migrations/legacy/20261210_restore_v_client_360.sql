-- Ya aplicada en producción el 2026-12-11 vía mcp__Supabase__apply_migration
-- (nombre: restore_v_client_360). Idempotente: CREATE OR REPLACE VIEW.
--
-- INCIDENTE 2026-12-11
-- ====================
-- La pantalla "Clientes (ficha)" (super_admin) falla en producción con
--   PGRST205 Could not find the table 'public.v_client_360' in the schema cache
--
-- CAUSA RAÍZ — reconstruida desde supabase_migrations.schema_migrations y
-- pg_depend (ver docs/AUDITORIA_RLS_AISLAMIENTO_CLIENTES.md §"Post-mortem
-- v_client_360").
--
-- 2026-10-31 · Migración `20261031_v_client_360_doctores.sql` crea
--             public.v_client_360 con security_invoker=true. Depende de
--             public.v_submission_balance (entre otros).
--
-- 2026-12-03 · Migración `20261203183041_submissions_legal_retention_v2`
--             agrega columnas legal_retention_* a submissions. Como el
--             cambio altera la firma de v_submission_balance (no sólo
--             agrega una columna al final), el autor opta por:
--
--               drop view public.v_submission_balance cascade;
--
--             El CASCADE tumba TODA la cadena de dependientes:
--               - v_submissions
--               - v_encounter_feed
--               - v_encounter_family
--               - v_collection_days (vía v_submissions)
--               - v_client_360       ← ESTA se olvidó recrear
--
-- 2026-12-03 · Mismo PR recrea v_submission_balance pero sólo recrea algunos
--             dependientes. v_submissions se restaura en una migración
--             hermana (`20261203183408_v_submissions_restore_...`).
--
-- 2026-12-07 · Dos migraciones correctivas rescatan 5 de las 6 vistas
--             caídas:
--               - `20261207_restore_security_invoker_on_leaking_views`
--               - `20261207_restore_v_collection_days`
--             v_client_360 queda ausente porque ningún RPC la consume
--             (sólo el listado de clientes para super_admin), así que el
--             regreso silencioso no dispara error en reportes de ARS.
--
-- 2026-12-11 · Un super_admin abre "Clientes" → PostgREST reporta 404 en
--             v_client_360. Esta migración la restaura con la misma
--             definición del archivo original y preserva security_invoker.
--
-- PREVENCIÓN FUTURA: antes de `drop ... cascade` en una vista base,
-- listar primero sus dependientes con `pg_depend` y enumerar en el PR
-- cuáles se recrean y con qué definición. Ver auditoría para la plantilla.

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
  'Restored 2026-12-11 after disappearance from catalog (collateral damage of drop ... cascade on v_submission_balance in migration 20261203183041). security_invoker=true preserves RLS of base tables.';
