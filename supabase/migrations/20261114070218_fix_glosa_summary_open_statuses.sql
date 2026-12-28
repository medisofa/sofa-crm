-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261114070218  name: fix_glosa_summary_open_statuses


CREATE OR REPLACE FUNCTION glosa_summary_kpis(p_real_only boolean DEFAULT false)
RETURNS TABLE(
  total_amount numeric, total_in_dispute numeric, total_recovered numeric, total_accepted numeric,
  total_count bigint, soon_count bigint, sla15_count bigint, sla15_amount numeric
)
LANGUAGE sql STABLE SECURITY INVOKER
AS $$
  SELECT
    coalesce(sum(amount), 0) AS total_amount,
    coalesce(sum(in_dispute), 0) AS total_in_dispute,
    coalesce(sum(recovered), 0) AS total_recovered,
    coalesce(sum(accepted), 0) AS total_accepted,
    count(*) AS total_count,
    count(*) FILTER (WHERE status IN ('pendiente','analizada','apelada','en_revision','en_conciliacion','en_arbitraje') AND days_left <= 7) AS soon_count,
    count(*) FILTER (WHERE status IN ('pendiente','analizada','apelada','en_revision','en_conciliacion','en_arbitraje') AND days_left >= 0 AND days_left <= 15) AS sla15_count,
    coalesce(sum(amount) FILTER (WHERE status IN ('pendiente','analizada','apelada','en_revision','en_conciliacion','en_arbitraje') AND days_left >= 0 AND days_left <= 15), 0) AS sla15_amount
  FROM v_glosas
  WHERE (NOT p_real_only OR organization_id IN (SELECT id FROM sofa_real_client_organizations));
$$;
