-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028181629  name: v_habilitation_cases_add_subkind
-- security_invoker: no aplica, snapshot historico pull desde prod (una migracion posterior restaura security_invoker=on)

create or replace view public.v_habilitation_cases as
 SELECT c.id,
    c.operator_id,
    c.organization_id,
    o.legal_name AS client_name,
    c.lead_id,
    l.company AS lead_company,
    c.folio,
    c.establishment_name,
    c.establishment_type,
    c.case_kind,
    c.fee_amount,
    c.stage,
    app.hab_stage_label(c.stage) AS stage_name,
    c.opened_on,
    c.closed_on,
    c.target_date,
    c.target_date - CURRENT_DATE AS days_to_target,
    c.dgha_file_number,
    c.submitted_on,
    c.inspection_on,
    c.license_number,
    c.license_valid_until,
    c.license_valid_until - CURRENT_DATE AS license_days_left,
    c.pss_code,
    c.owner_id,
    pr.full_name AS owner_name,
    c.notes,
    c.stage_changed_at,
    c.created_at,
    c.updated_at,
    COALESCE(k.total, 0::bigint) AS items_total,
    COALESCE(k.applicable, 0::bigint) AS items_applicable,
    COALESCE(k.verde, 0::bigint) AS verde,
    COALESCE(k.amarillo, 0::bigint) AS amarillo,
    COALESCE(k.rojo, 0::bigint) AS rojo,
    COALESCE(k.pendiente, 0::bigint) AS pendiente,
    COALESCE(k.no_aplica, 0::bigint) AS no_aplica,
    COALESCE(k.critical_open, 0::bigint) AS critical_open,
        CASE
            WHEN COALESCE(k.applicable, 0::bigint) = 0 THEN 0::numeric
            ELSE round(100.0 * k.verde::numeric / k.applicable::numeric)
        END::integer AS ready_pct,
    c.case_subkind
   FROM habilitation_cases c
     LEFT JOIN organizations o ON o.id = c.organization_id
     LEFT JOIN leads l ON l.id = c.lead_id
     LEFT JOIN profiles pr ON pr.id = c.owner_id
     LEFT JOIN LATERAL ( SELECT count(*) AS total,
            count(*) FILTER (WHERE i.status <> 'no_aplica'::text) AS applicable,
            count(*) FILTER (WHERE i.status = 'verde'::text) AS verde,
            count(*) FILTER (WHERE i.status = 'amarillo'::text) AS amarillo,
            count(*) FILTER (WHERE i.status = 'rojo'::text) AS rojo,
            count(*) FILTER (WHERE i.status = 'pendiente'::text) AS pendiente,
            count(*) FILTER (WHERE i.status = 'no_aplica'::text) AS no_aplica,
            count(*) FILTER (WHERE i.is_critical AND (i.status = ANY (ARRAY['pendiente'::text, 'amarillo'::text, 'rojo'::text]))) AS critical_open
           FROM habilitation_items i
          WHERE i.case_id = c.id) k ON true;
