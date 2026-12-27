-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261114165056  name: bi_aggregation_rpcs


-- 1. Financial events grouped by month + kind
CREATE OR REPLACE FUNCTION bi_events_by_month_kind(
  p_from date, p_to date,
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(month text, kind text, total numeric, cnt bigint)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT to_char(event_date, 'YYYY-MM'), kind, sum(amount), count(*)
  FROM v_financial_events
  WHERE event_date BETWEEN p_from AND p_to
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1, 2 ORDER BY 1, 2;
$$;

-- 2. Financial events grouped by ARS + kind
CREATE OR REPLACE FUNCTION bi_events_by_ars_kind(
  p_from date, p_to date,
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(ars_id uuid, kind text, total numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT ars_id, kind, sum(amount)
  FROM v_financial_events
  WHERE event_date BETWEEN p_from AND p_to
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_financial_events.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1, 2 ORDER BY 1, 2;
$$;

-- 3. Collection days aggregated by ARS (sum_days + cnt for weighted avg)
CREATE OR REPLACE FUNCTION bi_collection_days_by_ars(
  p_from date, p_to date,
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(ars_id uuid, sum_days numeric, cnt bigint)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT ars_id, sum(days)::numeric, count(*)
  FROM v_collection_days
  WHERE fully_paid = true
    AND last_paid_on BETWEEN p_from AND p_to
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_collection_days.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1;
$$;

-- 4. Open balance aggregated by ARS
CREATE OR REPLACE FUNCTION bi_open_balance_by_ars(
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(ars_id uuid, ars_name text, total_balance numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT ars_id, ars_name, sum(balance)
  FROM v_submissions
  WHERE submitted_on IS NOT NULL AND balance > 0
    AND status NOT IN ('cerrada', 'rechazada')
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_submissions.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1, 2 ORDER BY 3 DESC;
$$;

-- 5. Open balance aggregated by client (cartera report)
CREATE OR REPLACE FUNCTION bi_open_balance_by_client(
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(cliente text, radicaciones bigint, radicado numeric, pagado numeric, disputa numeric, saldo numeric, vencido numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT client_name, count(*),
         sum(claimed), sum(paid), sum(glosa_in_dispute), sum(balance),
         sum(CASE WHEN age_days > 90 THEN balance ELSE 0 END)
  FROM v_submissions
  WHERE submitted_on IS NOT NULL AND balance > 0
    AND status NOT IN ('cerrada', 'rechazada')
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_submissions.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1 ORDER BY 6 DESC;
$$;

-- 6. Service mix aggregated by procedure code
CREATE OR REPLACE FUNCTION bi_service_mix_agg(
  p_from date, p_to date,
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(internal_code text, description text, total_lines bigint, total_quantity numeric, total_amount numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT internal_code, min(description), sum(lines), sum(quantity), sum(amount)
  FROM v_service_mix
  WHERE period BETWEEN p_from AND p_to
    AND (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_service_mix.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1 ORDER BY 5 DESC;
$$;

-- 7. Glosa pareto aggregated by reason
CREATE OR REPLACE FUNCTION bi_glosa_pareto_agg(
  p_org_id uuid DEFAULT NULL, p_ars_id uuid DEFAULT NULL,
  p_real_only boolean DEFAULT false
) RETURNS TABLE(reason_name text, category text, servicios bigint, glosado numeric, aceptado numeric, recuperado numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT reason_name, min(category), sum(items), sum(amount), sum(accepted), sum(recovered)
  FROM v_glosa_pareto
  WHERE (p_org_id IS NULL OR organization_id = p_org_id)
    AND (p_ars_id IS NULL OR v_glosa_pareto.ars_id = p_ars_id)
    AND (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations))
  GROUP BY 1 ORDER BY 4 DESC;
$$;
