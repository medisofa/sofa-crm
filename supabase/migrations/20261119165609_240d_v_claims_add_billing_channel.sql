-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119165609  name: 240d_v_claims_add_billing_channel


create or replace view public.v_claims with (security_invoker = true) as
SELECT l.id,
    l.claim_folio AS folio,
    l.organization_id,
    o.legal_name AS client_name,
    s.provider_id,
    pr.full_name AS provider_name,
    s.ars_id,
    a.name AS ars_name,
    l.submission_id,
    s.folio AS submission_folio,
    s.status AS submission_status,
    s.period,
    l.service_date,
    l.patient_name,
    l.patient_doc,
    l.member_number,
    l.authorization_number,
    l.care_mode,
    l.clinic_name,
    l.procedure_id,
    COALESCE(l.service_name_snapshot, p.description) AS service_name,
    p.internal_code,
    l.simon_code_snapshot AS simon,
    l.cups_code_snapshot AS cups,
    l.quantity,
    l.unit_amount,
    l.tariff_amount,
    l.amount AS claimed,
    l.contracted,
    l.amount_ok,
    l.contract_ref_snapshot AS contract_ref,
    l.tariff_valid_from,
    l.tariff_valid_to,
    l.contract_override_reason,
    l.claim_status,
    cs.name AS status_name,
    cs.stage,
    l.status_changed_at,
    l.location_code,
    loc.name AS location_name,
    l.custodian_id,
    COALESCE(l.custodian_label, cp.full_name) AS custodian_name,
    -- pos 43: discrepancy_status (sin cambiar)
    ( SELECT d.status
           FROM tariff_discrepancies d
          WHERE d.service_line_id = l.id
          ORDER BY d.created_at DESC
         LIMIT 1) AS discrepancy_status,
    app.claim_paid_visible(l.id) AS paid,
    COALESCE(( SELECT sum(gi.amount) AS sum
           FROM glosa_items gi
          WHERE gi.service_line_id = l.id), 0::numeric) AS glosado,
    COALESCE(( SELECT sum(gi.accepted_amount) AS sum
           FROM glosa_items gi
          WHERE gi.service_line_id = l.id), 0::numeric) AS glosa_accepted,
    COALESCE(( SELECT sum(gi.recovered_amount) AS sum
           FROM glosa_items gi
          WHERE gi.service_line_id = l.id), 0::numeric) AS recovered,
    l.amount - COALESCE(( SELECT sum(gi.accepted_amount) AS sum
           FROM glosa_items gi
          WHERE gi.service_line_id = l.id), 0::numeric) AS recognized,
    l.amount - app.claim_paid_visible(l.id) - COALESCE(( SELECT sum(gi.accepted_amount) AS sum
           FROM glosa_items gi
          WHERE gi.service_line_id = l.id), 0::numeric) AS balance,
    ( SELECT gr.name
           FROM glosa_items gi
             JOIN glosa_reasons gr ON gr.code = gi.reason_code
          WHERE gi.service_line_id = l.id
          ORDER BY gi.created_at DESC
         LIMIT 1) AS glosa_reason,
    ( SELECT max(py.paid_on) AS max
           FROM payment_line_allocations pla
             JOIN payments py ON py.id = pla.payment_id
          WHERE pla.service_line_id = l.id AND pla.superseded_at IS NULL AND pla.amount > 0::numeric) AS last_paid_on,
    ( SELECT string_agg(DISTINCT py.reference, ', '::text) AS string_agg
           FROM payment_line_allocations pla
             JOIN payments py ON py.id = pla.payment_id
          WHERE pla.service_line_id = l.id AND pla.superseded_at IS NULL AND pla.amount > 0::numeric) AS payment_refs,
    ( SELECT h.comment
           FROM claim_status_history h
          WHERE h.service_line_id = l.id
          ORDER BY h.changed_at DESC, h.id DESC
         LIMIT 1) AS last_action,
    ( SELECT h.changed_at
           FROM claim_status_history h
          WHERE h.service_line_id = l.id
          ORDER BY h.changed_at DESC, h.id DESC
         LIMIT 1) AS last_action_at,
        CASE l.claim_status
            WHEN 'pendiente_configuracion' THEN 'Configurar el tarifario contractual del médico o autorizar la excepción'
            WHEN 'capturada' THEN 'Completar documentos y programar el retiro'
            WHEN 'pendiente_retiro' THEN 'Retirar en el consultorio'
            WHEN 'retirada' THEN 'Entregar a auditoría para validar'
            WHEN 'en_validacion' THEN 'Auditar el expediente'
            WHEN 'con_inconsistencia' THEN 'Corregir lo señalado por auditoría'
            WHEN 'validada' THEN 'Incluir en el lote y pasar a Lista para radicar'
            WHEN 'lista_para_radicar' THEN 'Registrar la factura fiscal y radicar ante la ARS'
            WHEN 'radicada' THEN 'Dar seguimiento a la ARS'
            WHEN 'en_proceso_ars' THEN 'Esperar pago o glosa; registrar la respuesta'
            WHEN 'devuelta' THEN 'Corregir y volver a validar'
            WHEN 'pago_parcial' THEN 'Conciliar la diferencia o gestionar la glosa'
            WHEN 'glosada' THEN 'Responder la glosa dentro del plazo'
            WHEN 'pagada' THEN 'Conciliar y cerrar'
            WHEN 'pendiente_cobro_clinica' THEN 'Dar seguimiento al cobro de la clínica y registrar el pago cuando se reciba'
            ELSE '—'
        END AS next_step,
    l.created_at,
    l.created_by,
    cb.full_name AS created_by_name,
    l.updated_at,
    l.updated_by,
    app.claim_dossier_ok(l.id) AS dossier_ok,
    cardinality(app.claim_missing_docs(l.id)) AS dossier_missing,
    l.authorization_date,
    app.claim_progress(l.claim_status, app.claim_paid_visible(l.id), l.amount) AS avance,
    -- NUEVA columna al final (pos 65)
    l.billing_channel
   FROM service_lines l
     JOIN submissions s ON s.id = l.submission_id
     LEFT JOIN organizations o ON o.id = l.organization_id
     LEFT JOIN providers pr ON pr.id = s.provider_id
     LEFT JOIN ars a ON a.id = s.ars_id
     LEFT JOIN procedures p ON p.id = l.procedure_id
     LEFT JOIN claim_statuses cs ON cs.code = l.claim_status
     LEFT JOIN claim_locations loc ON loc.code = l.location_code
     LEFT JOIN profiles cp ON cp.id = l.custodian_id
     LEFT JOIN profiles cb ON cb.id = l.created_by;
