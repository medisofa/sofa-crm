# RPCs y tablas invocadas desde el frontend

> Corte histórico. Consultar el [estado consolidado](../../../PROJECT_STATE.md) antes de usar estos recuentos o decidir una integración.

Generado: 2026-12-23
Base: `origin/main` @ 0e53359e17f69dc6d45b8bcd844209b09ea69196

## Convenciones

- **RPC**: función invocada vía `supabase.rpc('name', args)`.
- **Tabla**: accedida vía `.from('name')`.
- `archivo:línea` siempre relativo a la raíz del repo.
- Una entrada por combinación única `(rpc_o_tabla, archivo, línea)`.
- Los módulos son importadores directos del archivo o el propio punto de llamada. La búsqueda literal incluye Storage y omite nombres dinámicos o con dígitos.
- La comparación usa nombres sin esquema en el historial SQL. Incluye funciones internas y retiradas. No acredita exposición ni ausencia en producción.

## RPCs (164 únicas, 167 llamadas)

| RPC | Archivo | Línea | Módulo que lo usa |
|-----|---------|-------|-------------------|
| `activate_client` | `js/services/crm.js` | 73 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `add_inspection_form_to_case` | `js/services/habilitation.js` | 86 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `adjust_payment_distribution` | `js/services/claims.js` | 208 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `admin_set_claim_authorization` | `js/services/claim-authorization.js` | 4 | `js/modules/claim-authorization.js` |
| `admin_update_user_profile` | `js/services/admin.js` | 64 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `admin_user_repair_preview` | `js/modules/users.js` | 343 | `js/modules/users.js` |
| `annul_submission` | `js/services/claims.js` | 254 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `app_settings_public` | `js/services/admin.js` | 31 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `app_settings_staff` | `js/services/admin.js` | 24 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `appeal_glosa` | `js/services/finance.js` | 52 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `archive_duplicate_claim` | `js/services/claims.js` | 287 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `audit_claims` | `js/services/claims.js` | 108 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `authorize_dossier_exception` | `js/services/dossier.js` | 40 | `js/modules/capture.js`, `js/modules/dossier-card.js`, `js/modules/prerad.js`, `js/modules/requirements.js`, `js/modules/submission.js` |
| `authorize_fiscal_difference` | `js/services/claims.js` | 200 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `bank_workspace_claims` | `js/services/reconciliation-workspace.js` | 4 | `js/modules/conciliacion.js` |
| `bi_collection_days_by_ars` | `js/services/bi.js` | 39 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_events_by_ars_kind` | `js/services/bi.js` | 35 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_events_by_month_kind` | `js/services/bi.js` | 31 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_glosa_pareto_agg` | `js/services/bi.js` | 55 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_open_balance_by_ars` | `js/services/bi.js` | 43 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_open_balance_by_client` | `js/services/bi.js` | 47 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `bi_service_mix_agg` | `js/services/bi.js` | 51 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |
| `cancel_pickup` | `js/services/claims.js` | 147 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `cancel_service_contract` | `js/services/finance.js` | 129 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `capture_claim` | `js/services/claims.js` | 51 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `capture_claim_dx` | `js/services/calidad-dato.js` | 34 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `change_claim_status` | `js/services/claims.js` | 105 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `change_glosa_status` | `js/services/finance.js` | 51 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `change_submission_status` | `js/services/submissions.js` | 73 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `check_duplicate_line` | `js/services/submissions.js` | 119 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `claim_authorization_history` | `js/services/claim-authorization.js` | 13 | `js/modules/claim-authorization.js` |
| `claim_authorization_review` | `js/services/claims.js` | 291 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `claim_checks` | `js/services/claims.js` | 101 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `claim_dossier` | `js/services/dossier.js` | 13 | `js/modules/capture.js`, `js/modules/dossier-card.js`, `js/modules/prerad.js`, `js/modules/requirements.js`, `js/modules/submission.js` |
| `claim_duplicate_candidates` | `js/services/claims.js` | 296 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `claim_duplicate_resolution_request_statuses` | `js/services/claims.js` | 299 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `claim_status_counts` | `js/services/claims.js` | 87 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `claim_timeline` | `js/services/claims.js` | 221 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `client_document_ars_options` | `js/services/documents.js` | 140 | `js/modules/client-commercial.js`, `js/modules/documents.js`, `js/modules/dossier-card.js`, `js/modules/expediente.js`, `js/modules/habilitation-case.js`, `js/modules/mi-habilitacion.js`, `js/modules/mi-incorporacion.js`, `js/modules/submission.js`, `js/services/camera.js`, `js/services/expediente.js`, `js/services/office-receptions.js` |
| `client_document_portal_context` | `js/modules/documentos-consultorio.js` | 35 | `js/modules/documentos-consultorio.js` |
| `clients_open_balance` | `js/services/finance.js` | 70 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `confirm_document_ocr` | `js/services/camera.js` | 129 | `js/modules/captura-camara.js`, `js/modules/expediente.js`, `js/services/expediente.js` |
| `confirm_pickup` | `js/services/claims.js` | 145 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `contracted_services` | `js/services/claims.js` | 32 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `convert_opportunity` | `js/services/crm.js` | 34 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `create_client` | `js/services/clients.js` | 39 | `js/modules/client.js`, `js/modules/clients.js`, `js/modules/crm-dialogs.js` |
| `create_contract_tariff` | `js/services/claims.js` | 171 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `create_habilitation_case` | `js/services/habilitation.js` | 41 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `create_pickup` | `js/services/claims.js` | 143 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `create_service_contract` | `js/services/finance.js` | 126 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `create_sofa_invoice` | `js/services/finance.js` | 131 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `create_tariff` | `js/services/tariffs.js` | 26 | `js/modules/client.js`, `js/modules/coding-concept.js`, `js/modules/coding.js`, `js/modules/tariff-dialogs.js` |
| `crm_find_duplicates` | `js/services/crm.js` | 31 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `crm_new_prospect` | `js/services/crm.js` | 24 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `data_reset` | `js/services/admin.js` | 90 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `data_reset_preview` | `js/services/admin.js` | 88 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `decide_discrepancy` | `js/services/claims.js` | 110 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `dq_check_claim` | `js/services/calidad-dato.js` | 27 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_check_set` | `js/services/calidad-dato.js` | 66 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_error_reason_set` | `js/services/calidad-dato.js` | 71 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_nss_format_delete` | `js/services/calidad-dato.js` | 70 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_nss_format_save` | `js/services/calidad-dato.js` | 67 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_overview` | `js/services/calidad-dato.js` | 60 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_rule_delete` | `js/services/calidad-dato.js` | 65 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_rule_save` | `js/services/calidad-dato.js` | 61 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_secretary_quality` | `js/services/calidad-dato.js` | 74 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_set_enforce` | `js/services/calidad-dato.js` | 72 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `dq_set_target` | `js/services/calidad-dato.js` | 73 | `js/modules/calidad-captura.js`, `js/modules/capture.js`, `js/modules/google-intake.js`, `js/modules/puesta-al-dia.js` |
| `execute_claim_duplicate_exclusion` | `js/services/claims.js` | 283 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `fee_scheme` | `js/services/finance.js` | 118 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `fiscal_check` | `js/services/claims.js` | 193 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `generate_commercial_document` | `js/services/crm.js` | 80 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `generate_monthly_fees` | `js/services/finance.js` | 97 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `generate_sofa_invoices` | `js/services/finance.js` | 98 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `global_patient_lookup` | `js/modules/capture.js` | 386 | `js/modules/capture.js` |
| `glosa_ai_analyze` | `js/services/finance.js` | 152 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `glosa_cause_save` | `js/services/finance.js` | 158 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `glosa_summary_kpis` | `js/services/finance.js` | 31 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `habilitation_cases_for_lead` | `js/services/habilitation.js` | 43 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `habilitation_item_reset_client` | `js/services/habilitation.js` | 57 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `honorarios_reset` | `js/services/finance.js` | 172 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `import_contract_tariffs` | `js/services/claims.js` | 181 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `import_service_lines` | `js/services/submissions.js` | 122 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `import_tariffs` | `js/services/tariffs.js` | 29 | `js/modules/client.js`, `js/modules/coding-concept.js`, `js/modules/coding.js`, `js/modules/tariff-dialogs.js` |
| `ledger_cleanup` | `js/services/finance.js` | 138 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `ledger_cleanup_preview` | `js/services/finance.js` | 136 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `link_client_document_ars` | `js/services/documents.js` | 149 | `js/modules/client-commercial.js`, `js/modules/documents.js`, `js/modules/dossier-card.js`, `js/modules/expediente.js`, `js/modules/habilitation-case.js`, `js/modules/mi-habilitacion.js`, `js/modules/mi-incorporacion.js`, `js/modules/submission.js`, `js/services/camera.js`, `js/services/expediente.js`, `js/services/office-receptions.js` |
| `list_claim_duplicate_resolution_requests` | `js/services/claims.js` | 315 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `list_my_trusted_devices` | `js/services/auth-devices.js` | 25 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `log_export` | `js/services/iter18.js` | 102 | `js/modules/agenda.js`, `js/modules/analitica-glosas.js`, `js/modules/aplicar-pago.js`, `js/modules/ars-codes.js`, `js/modules/ars.js`, `js/modules/atender-cita.js`, `js/modules/auditoria-expedientes.js`, `js/modules/autoentrenamiento.js`, `js/modules/avisos-pacientes.js`, `js/modules/brechas-tarifa.js`, `js/modules/calidad-captura.js`, `js/modules/cambio-clave.js`, `js/modules/capture-identifiers.js`, `js/modules/capture.js`, `js/modules/cartera.js`, `js/modules/casos-comun.js`, `js/modules/causas-glosa.js`, `js/modules/centros.js`, `js/modules/client-tabs.js`, `js/modules/clinica.js`, `js/modules/clinical-dashboard.js`, `js/modules/codigos-ars.js`, `js/modules/cola-correos.js`, `js/modules/collections-calendar.js`, `js/modules/conciliacion.js`, `js/modules/dashboard-rol.js`, `js/modules/direccion.js`, `js/modules/ecf-comun.js`, `js/modules/ecf-preparacion.js`, `js/modules/entrada-mfa.js`, `js/modules/expediente.js`, `js/modules/go-live.js`, `js/modules/google-intake.js`, `js/modules/hc-control.js`, `js/modules/hc-importar.js`, `js/modules/hc-ordenes.js`, `js/modules/hc-vista-previa.js`, `js/modules/health-center-directory.js`, `js/modules/historia-clinica.js`, `js/modules/historial-acciones.js`, `js/modules/horas-usuarios.js`, `js/modules/hosp-episodio.js`, `js/modules/hospitalizacion.js`, `js/modules/indicadores-agenda.js`, `js/modules/informe-trimestral.js`, `js/modules/insumos.js`, `js/modules/leads.js`, `js/modules/mi-bandeja.js`, `js/modules/mi-cuenta-sofa.js`, `js/modules/mi-dinero.js`, `js/modules/mi-habilitacion.js`, `js/modules/mi-incorporacion.js`, `js/modules/mi-panel.js`, `js/modules/mi-plan.js`, `js/modules/mi-productividad.js`, `js/modules/mis-asistentes.js`, `js/modules/mis-avisos.js`, `js/modules/mis-glosas.js`, `js/modules/mis-horas.js`, `js/modules/mis-secretarias.js`, `js/modules/novedades.js`, `js/modules/onboarding-30.js`, `js/modules/opening-history.js`, `js/modules/pacientes.js`, `js/modules/pagos-privados.js`, `js/modules/pending-digest.js`, `js/modules/permisos.js`, `js/modules/physician-reminders.js`, `js/modules/planes-admin.js`, `js/modules/preauditoria.js`, `js/modules/profitability.js`, `js/modules/propuestas.js`, `js/modules/reconsideracion.js`, `js/modules/referidos.js`, `js/modules/rendimiento.js`, `js/modules/reporte-contador.js`, `js/modules/revision.js`, `js/modules/saldos-pacientes.js`, `js/modules/salud-clientes.js`, `js/modules/salud-sistema.js`, `js/modules/seguimiento.js`, `js/modules/seguridad.js`, `js/modules/senasa-certificados.js`, `js/modules/servicios-sofa.js`, `js/modules/solicitudes.js`, `js/modules/statement.js`, `js/modules/suscripcion.js`, `js/modules/suscripciones-admin.js`, `js/modules/tarifario-import.js`, `js/modules/tarifas-versiones.js`, `js/modules/tariff-code-exceptions.js`, `js/modules/tariff-correction.js`, `js/modules/tariff-price-editor.js`, `js/modules/user-access-revoke.js`, `js/modules/users.js`, `js/modules/usuarios.js`, `js/modules/vencimientos.js`, `js/modules/verificacion.js`, `js/modules/weekly.js`, `js/services/expediente.js`, `js/services/mercadeo.js`, `js/services/pending-digest.js`, `js/services/perf.js`, `js/services/usage.js`, `js/utils/password-mfa.js` |
| `log_export` | `js/utils/filters.js` | 14 | `js/modules/aging.js`, `js/modules/claims.js`, `js/modules/coding.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/delivery-report.js`, `js/modules/habilitation-case.js`, `js/modules/payments.js`, `js/modules/pickups.js`, `js/modules/reports.js`, `js/modules/submission.js`, `js/modules/users.js` |
| `lookup_tariff` | `js/services/submissions.js` | 115 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `mark_submission_sent` | `js/services/dossier.js` | 84 | `js/modules/capture.js`, `js/modules/dossier-card.js`, `js/modules/prerad.js`, `js/modules/requirements.js`, `js/modules/submission.js` |
| `merge_submissions` | `js/services/submissions.js` | 54 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `move_habilitation_case` | `js/services/habilitation.js` | 45 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `my_context` | `js/auth.js` | 19 | `js/app.js`, `js/modules/profile.js` |
| `my_mfa_fresh` | `js/services/auth-devices.js` | 59 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `my_mfa_ok` | `js/services/auth-devices.js` | 49 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `my_profile_changes_acknowledge` | `js/services/admin.js` | 59 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `my_recent_profile_changes` | `js/services/admin.js` | 57 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `ncf_duplicates` | `js/services/claims.js` | 260 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `new_submission` | `js/services/submissions.js` | 57 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `office_reception_assign` | `js/services/office-receptions.js` | 23 | `js/modules/office-receptions.js` |
| `office_reception_cancel` | `js/services/office-receptions.js` | 24 | `js/modules/office-receptions.js` |
| `office_reception_create` | `js/services/office-receptions.js` | 22 | `js/modules/office-receptions.js` |
| `onboarding_status` | `js/services/crm.js` | 71 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `operator_profile` | `js/services/finance.js` | 110 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `patient_lookup` | `js/services/claims.js` | 43 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `portal_appointment_action` | `js/portal.js` | 64 | `js/portal.js` |
| `portal_view` | `js/portal.js` | 24 | `js/portal.js` |
| `recheck_claim_contract` | `js/services/claims.js` | 111 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `register_captured_document` | `js/services/camera.js` | 119 | `js/modules/captura-camara.js`, `js/modules/expediente.js`, `js/services/expediente.js` |
| `register_captured_document` | `js/services/expediente.js` | 80 | `js/modules/expediente.js` |
| `register_conciliation_act` | `js/services/finance.js` | 146 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `register_glosa` | `js/services/finance.js` | 49 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `register_payment` | `js/services/finance.js` | 74 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `register_trusted_device` | `js/services/auth-devices.js` | 14 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `remove_case_inspection_form` | `js/services/habilitation.js` | 92 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `rename_trusted_device` | `js/services/auth-devices.js` | 41 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `request_claim_duplicate_exclusion` | `js/services/claims.js` | 309 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `required_docs_preview` | `js/services/dossier.js` | 9 | `js/modules/capture.js`, `js/modules/dossier-card.js`, `js/modules/prerad.js`, `js/modules/requirements.js`, `js/modules/submission.js` |
| `resolve_glosa` | `js/services/finance.js` | 53 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `resubmit_claims` | `js/services/claims.js` | 223 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `revert_billing_channel_to_directo` | `js/services/claims.js` | 323 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `review_claim_duplicate` | `js/services/claims.js` | 304 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `review_client_document` | `js/services/documents.js` | 130 | `js/modules/client-commercial.js`, `js/modules/documents.js`, `js/modules/dossier-card.js`, `js/modules/expediente.js`, `js/modules/habilitation-case.js`, `js/modules/mi-habilitacion.js`, `js/modules/mi-incorporacion.js`, `js/modules/submission.js`, `js/services/camera.js`, `js/services/expediente.js`, `js/services/office-receptions.js` |
| `revoke_all_my_trusted_devices` | `js/services/auth-devices.js` | 36 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `revoke_dossier_exception` | `js/services/dossier.js` | 43 | `js/modules/capture.js`, `js/modules/dossier-card.js`, `js/modules/prerad.js`, `js/modules/requirements.js`, `js/modules/submission.js` |
| `revoke_trusted_device` | `js/services/auth-devices.js` | 30 | `js/modules/entrada-mfa.js`, `js/modules/profile.js`, `js/modules/seguridad.js`, `js/utils/trusted-nudge.js` |
| `role_menu_get` | `js/app.js` | 325 | `js/modules/client.js`, `js/modules/users.js` |
| `save_glosa_template` | `js/services/finance.js` | 167 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `set_assistant_scope` | `js/services/claims.js` | 216 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `set_billing_channel_via_clinica` | `js/services/claims.js` | 319 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `set_capturer_scope` | `js/services/claims.js` | 214 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `set_case_form_status` | `js/services/habilitation.js` | 89 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `set_case_services` | `js/services/habilitation.js` | 77 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `set_client_ecf` | `js/services/claims.js` | 263 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `set_clinic_director` | `js/services/admin.js` | 16 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `set_commercial_document_status` | `js/services/crm.js` | 83 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `set_fee_scheme` | `js/services/finance.js` | 119 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `set_fee_scheme` | `js/utils/mfa-stepup.js` | 21 | `js/supabase.js`, `js/utils/mfa-stepup.js` |
| `set_fiscal_system` | `js/services/finance.js` | 140 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `set_glosa_auditor` | `js/services/finance.js` | 143 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `set_onboarding_step` | `js/services/crm.js` | 72 | `js/modules/client-commercial.js`, `js/modules/client.js`, `js/modules/contacts.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/leads.js`, `js/modules/opportunity.js`, `js/modules/partners.js`, `js/modules/pipeline.js`, `js/modules/provider360.js` |
| `set_sofa_invoice_ncf` | `js/services/finance.js` | 103 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `set_submission_ecf` | `js/services/claims.js` | 243 | `js/modules/agenda-semana.js`, `js/modules/agenda.js`, `js/modules/capture.js`, `js/modules/claim-dialogs.js`, `js/modules/claim.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/contracts.js`, `js/modules/dashboard.js`, `js/modules/duplicate-resolution.js`, `js/modules/flujo-pacientes.js`, `js/modules/google-intake.js`, `js/modules/office-receptions.js`, `js/modules/pickups.js`, `js/modules/practice.js`, `js/modules/prerad.js`, `js/modules/private-tariffs.js`, `js/modules/puesta-al-dia.js`, `js/modules/requirements.js`, `js/modules/simon-prestadores.js`, `js/modules/simon.js`, `js/modules/submission.js`, `js/modules/users.js`, `js/services/claim-agent-runner.js`, `js/services/delivery-report.js`, `js/services/expediente.js` |
| `set_submission_legal_retention` | `js/services/submissions.js` | 68 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `set_user_active` | `js/services/admin.js` | 19 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `sofa_invoice_document` | `js/services/finance.js` | 108 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `start_arbitration` | `js/services/finance.js` | 148 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `start_conciliation` | `js/services/finance.js` | 144 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `submission_summary_kpis` | `js/services/submissions.js` | 48 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `suggest_inspection_forms_for_case` | `js/services/habilitation.js` | 80 | `js/modules/client.js`, `js/modules/habilitation-case.js`, `js/modules/habilitation-dialogs.js`, `js/modules/habilitation.js`, `js/modules/opportunity.js` |
| `support_view_active` | `js/services/admin.js` | 146 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_approve` | `js/services/admin.js` | 117 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_deny` | `js/services/admin.js` | 119 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_end` | `js/services/admin.js` | 115 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_pending_for_me` | `js/services/admin.js` | 121 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_sessions_about_me` | `js/services/admin.js` | 123 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `support_view_start` | `js/services/admin.js` | 113 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `task_bucket_counts` | `js/services/tasks.js` | 23 | `js/modules/client.js`, `js/modules/crm-dialogs.js`, `js/modules/home.js`, `js/modules/opportunity.js`, `js/modules/tasks.js`, `js/modules/today.js` |
| `update_operator_profile` | `js/services/finance.js` | 112 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `users_overview` | `js/services/admin.js` | 54 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `users_roles_report` | `js/services/admin.js` | 105 | `js/app.js`, `js/modules/fees.js`, `js/modules/glosas.js`, `js/modules/home.js`, `js/modules/profile.js`, `js/modules/settings.js`, `js/modules/soporte-acceso.js`, `js/modules/users.js`, `js/services/bi.js` |
| `validate_submission` | `js/services/submissions.js` | 76 | `js/modules/claim.js`, `js/modules/claims-import.js`, `js/modules/claims.js`, `js/modules/client.js`, `js/modules/documents.js`, `js/modules/glosas.js`, `js/modules/habilitation-case.js`, `js/modules/market.js`, `js/modules/payments.js`, `js/modules/simon-prestadores.js`, `js/modules/submission-dialogs.js`, `js/modules/submission.js`, `js/modules/submissions.js`, `js/modules/tariff-dialogs.js`, `js/services/delivery-report.js` |
| `void_sofa_invoice` | `js/services/finance.js` | 105 | `js/modules/fee-invoice.js`, `js/modules/fees-admin.js`, `js/modules/fees.js`, `js/modules/finance-dialogs.js`, `js/modules/glosas.js`, `js/modules/payments.js`, `js/modules/settings.js`, `js/modules/submission.js` |
| `work_queue` | `js/services/bi.js` | 94 | `js/modules/aging.js`, `js/modules/dashboard.js`, `js/modules/fees-admin.js`, `js/modules/habilitation-dialogs.js`, `js/modules/reports.js`, `js/modules/today.js`, `js/modules/users.js`, `js/utils/filters.js` |

## Tablas accedidas directamente (114 únicas, 275 accesos)

| Tabla | Archivo | Línea | Operación (select/insert/update/delete) |
|-------|---------|-------|-------------------------------------------|
| `activities` | `js/services/crm.js` | 60 | select |
| `activities` | `js/services/crm.js` | 65 | insert |
| `activities` | `js/services/habilitation.js` | 48 | select |
| `app_diagnostics_log` | `js/modules/diagnostics.js` | 26 | select |
| `app_diagnostics_log` | `js/utils/diag-log.js` | 20 | insert |
| `app_settings` | `js/modules/entrada-mfa.js` | 134 | select |
| `app_settings` | `js/services/admin.js` | 26 | select |
| `app_settings` | `js/services/admin.js` | 33 | select |
| `app_settings` | `js/services/admin.js` | 37 | update |
| `appointments` | `js/services/clinical-dashboard.js` | 37 | select |
| `appointments` | `js/services/clinical-dashboard.js` | 39 | select |
| `appointments` | `js/services/clinical-dashboard.js` | 42 | select |
| `appointments` | `js/services/consultorio.js` | 9 | select |
| `appointments` | `js/services/consultorio.js` | 14 | select |
| `appointments` | `js/services/consultorio.js` | 16 | select |
| `appointments` | `js/services/consultorio.js` | 230 | select |
| `ars` | `js/modules/senasa-certificados.js` | 57 | select |
| `ars` | `js/services/calidad-dato.js` | 75 | select |
| `ars` | `js/services/catalog.js` | 9 | select |
| `ars` | `js/services/claims.js` | 29 | select |
| `ars` | `js/services/expediente.js` | 52 | select |
| `ars_plans` | `js/services/tariffs.js` | 43 | select |
| `assistant_scopes` | `js/services/claims.js` | 215 | select |
| `audit_log` | `js/modules/diagnostics.js` | 67 | insert |
| `audit_log` | `js/modules/historial-acciones.js` | 86 | select |
| `capturer_scopes` | `js/services/claims.js` | 212 | select |
| `claim_audits` | `js/services/claims.js` | 95 | select |
| `claim_locations` | `js/services/claims.js` | 102 | select |
| `claim_resubmissions` | `js/services/claims.js` | 226 | select |
| `claim_status_history` | `js/services/claims.js` | 91 | select |
| `claim_transitions` | `js/services/claims.js` | 103 | select |
| `client_document_ars` | `js/services/documents.js` | 143 | select |
| `client_document_reviews` | `js/services/documents.js` | 124 | select |
| `commercial_documents` | `js/services/crm.js` | 75 | select |
| `commercial_documents` | `js/services/crm.js` | 78 | select |
| `contacts` | `js/services/crm.js` | 89 | select |
| `contacts` | `js/services/crm.js` | 99 | update |
| `contacts` | `js/services/crm.js` | 100 | insert |
| `contacts` | `js/services/crm.js` | 102 | delete |
| `document_requirements` | `js/services/submissions.js` | 127 | select |
| `document_rules` | `js/services/dossier.js` | 54 | select |
| `document_rules` | `js/services/dossier.js` | 67 | update |
| `document_rules` | `js/services/dossier.js` | 68 | insert |
| `document_types` | `js/services/dossier.js` | 48 | select |
| `document_types` | `js/services/submissions.js` | 129 | select |
| `documents` | `js/services/documents.js` | 48 | insert |
| `documents` | `js/services/documents.js` | 65 | select |
| `documents` | `js/services/documents.js` | 111 | delete |
| `documents` | `js/services/dossier.js` | 26 | select |
| `glosa_appeals` | `js/services/finance.js` | 40 | select |
| `glosa_conciliation_acts` | `js/services/finance.js` | 149 | select |
| `glosa_items` | `js/services/claims.js` | 116 | select |
| `glosa_items` | `js/services/finance.js` | 38 | select |
| `glosa_items` | `js/services/finance.js` | 45 | select |
| `glosa_reasons` | `js/services/finance.js` | 42 | select |
| `glosa_reasons` | `js/services/finance.js` | 155 | select |
| `glosa_status_history` | `js/services/finance.js` | 41 | select |
| `growth_targets` | `js/services/bi.js` | 103 | select |
| `habilitation_cases` | `js/services/habilitation.js` | 39 | update |
| `habilitation_inspection_forms` | `js/modules/habilitation-case.js` | 775 | select |
| `habilitation_items` | `js/services/habilitation.js` | 36 | select |
| `habilitation_items` | `js/services/habilitation.js` | 38 | update |
| `habilitation_requirements` | `js/services/habilitation.js` | 50 | select |
| `habilitation_requirements` | `js/services/habilitation.js` | 52 | update |
| `habilitation_requirements` | `js/services/habilitation.js` | 53 | insert |
| `health_centers` | `js/modules/centros.js` | 22 | select |
| `health_centers` | `js/modules/recepcion.js` | 38 | select |
| `intake` | `js/modules/solicitudes.js` | 198 | createSignedUrl |
| `intel_entities` | `js/services/intel.js` | 44 | update |
| `intel_entities` | `js/services/intel.js` | 45 | insert |
| `intel_entities` | `js/services/intel.js` | 47 | delete |
| `intel_entity_notes` | `js/services/intel.js` | 42 | select |
| `intel_entity_notes` | `js/services/intel.js` | 49 | insert |
| `intel_guides` | `js/services/intel.js` | 93 | select |
| `intel_guides` | `js/services/intel.js` | 94 | select |
| `intel_guides` | `js/services/intel.js` | 96 | update |
| `intel_guides` | `js/services/intel.js` | 97 | insert |
| `intel_ideas` | `js/services/intel.js` | 54 | select |
| `intel_ideas` | `js/services/intel.js` | 59 | update |
| `intel_ideas` | `js/services/intel.js` | 60 | insert |
| `intel_items` | `js/services/intel.js` | 26 | select |
| `intel_items` | `js/services/intel.js` | 30 | update |
| `intel_runs` | `js/services/intel.js` | 70 | select |
| `intel_sources` | `js/services/intel.js` | 64 | select |
| `intel_sources` | `js/services/intel.js` | 66 | update |
| `intel_sources` | `js/services/intel.js` | 67 | insert |
| `intel_sources` | `js/services/intel.js` | 69 | delete |
| `leads` | `js/services/crm.js` | 40 | select |
| `leads` | `js/services/crm.js` | 45 | update |
| `leads` | `js/services/habilitation.js` | 55 | select |
| `leads` | `js/services/habilitation.js` | 56 | select |
| `leak_diagnostics` | `js/services/crm.js` | 49 | select |
| `leak_diagnostics` | `js/services/crm.js` | 54 | insert |
| `line_document_checks` | `js/services/dossier.js` | 32 | upsert |
| `line_document_checks` | `js/services/dossier.js` | 35 | delete |
| `line_document_checks` | `js/services/submissions.js` | 132 | select |
| `line_document_checks` | `js/services/submissions.js` | 136 | upsert |
| `line_document_checks` | `js/services/submissions.js` | 138 | delete |
| `message_queue` | `js/services/iter18.js` | 38 | select |
| `message_queue` | `js/services/iter18.js` | 39 | select |
| `message_queue` | `js/services/iter18.js` | 43 | select |
| `message_queue` | `js/services/iter18.js` | 47 | select |
| `office_reception_claims` | `js/services/office-receptions.js` | 19 | select |
| `office_receptions` | `js/services/office-receptions.js` | 11 | select |
| `office_receptions` | `js/services/office-receptions.js` | 17 | select |
| `opportunities` | `js/services/crm.js` | 18 | update |
| `opportunities` | `js/services/crm.js` | 20 | insert |
| `organization_users` | `js/modules/usuarios.js` | 203 | select |
| `organization_users` | `js/services/admin.js` | 6 | select |
| `organization_users` | `js/services/admin.js` | 12 | select |
| `organization_users` | `js/services/clients.js` | 10 | select |
| `organizations` | `js/modules/usuarios.js` | 95 | select |
| `organizations` | `js/services/calidad-dato.js` | 77 | select |
| `organizations` | `js/services/claim-agent-runner.js` | 12 | select |
| `organizations` | `js/services/clients.js` | 31 | select |
| `organizations` | `js/services/clients.js` | 49 | update |
| `organizations` | `js/services/delivery-report.js` | 10 | select |
| `organizations` | `js/services/iter18.js` | 30 | select |
| `organizations` | `js/services/submissions.js` | 159 | select |
| `patients` | `js/services/iter18.js` | 34 | select |
| `payment_allocations` | `js/services/finance.js` | 78 | select |
| `payment_line_allocations` | `js/services/claims.js` | 113 | select |
| `payment_line_allocations` | `js/services/claims.js` | 204 | select |
| `payments` | `js/services/finance.js` | 76 | delete |
| `plan_milestones` | `js/services/admin.js` | 47 | select |
| `plan_milestones` | `js/services/admin.js` | 50 | update |
| `private_charges` | `js/services/consultorio.js` | 54 | select |
| `private_charges` | `js/services/consultorio.js` | 57 | select |
| `private_tariffs` | `js/services/consultorio.js` | 71 | select |
| `private_tariffs` | `js/services/consultorio.js` | 79 | select |
| `procedure_codes` | `js/services/catalog.js` | 16 | select |
| `procedure_codes` | `js/services/catalog.js` | 24 | select |
| `procedure_codes` | `js/services/catalog.js` | 42 | select |
| `procedure_codes` | `js/services/tariffs.js` | 39 | insert |
| `procedure_codes` | `js/services/tariffs.js` | 41 | delete |
| `procedures` | `js/modules/insumos.js` | 96 | select |
| `procedures` | `js/services/calidad-dato.js` | 76 | select |
| `procedures` | `js/services/catalog.js` | 27 | select |
| `procedures` | `js/services/submissions.js` | 153 | select |
| `procedures` | `js/services/tariffs.js` | 32 | select |
| `procedures` | `js/services/tariffs.js` | 35 | insert |
| `procedures` | `js/services/tariffs.js` | 37 | update |
| `procedures` | `js/services/tariffs.js` | 45 | select |
| `profiles` | `js/modules/historial-acciones.js` | 53 | select |
| `profiles` | `js/services/admin.js` | 41 | select |
| `profiles` | `js/services/admin.js` | 44 | update |
| `profiles` | `js/services/submissions.js` | 85 | select |
| `provider_ars_codes` | `js/services/clients.js` | 62 | select |
| `provider_ars_codes` | `js/services/clients.js` | 66 | update |
| `provider_ars_codes` | `js/services/clients.js` | 67 | insert |
| `provider_ars_codes` | `js/services/consultorio.js` | 253 | select |
| `provider_ars_codes` | `js/services/providersSimon.js` | 22 | select |
| `provider_ars_codes` | `js/services/providersSimon.js` | 61 | upsert |
| `provider_ars_codes` | `js/services/providersSimon.js` | 71 | update |
| `provider_ars_codes` | `js/services/submissions.js` | 149 | select |
| `providers` | `js/modules/provider360.js` | 17 | select |
| `providers` | `js/modules/usuarios.js` | 97 | select |
| `providers` | `js/modules/usuarios.js` | 204 | select |
| `providers` | `js/services/claims.js` | 24 | select |
| `providers` | `js/services/claims.js` | 213 | select |
| `providers` | `js/services/clients.js` | 53 | select |
| `providers` | `js/services/clients.js` | 58 | update |
| `providers` | `js/services/clients.js` | 59 | insert |
| `providers` | `js/services/delivery-report.js` | 9 | select |
| `providers` | `js/services/iter18.js` | 32 | select |
| `providers` | `js/services/submissions.js` | 144 | select |
| `reception_items` | `js/services/claims.js` | 132 | select |
| `receptions` | `js/services/claims.js` | 121 | select |
| `receptions` | `js/services/claims.js` | 129 | select |
| `referral_partners` | `js/services/crm.js` | 106 | select |
| `referral_partners` | `js/services/crm.js` | 109 | update |
| `referral_partners` | `js/services/crm.js` | 110 | insert |
| `roles` | `js/modules/usuarios.js` | 96 | select |
| `senasa_payment_certificates` | `js/modules/senasa-certificados.js` | 238 | select |
| `service_lines` | `js/services/claims.js` | 191 | select |
| `service_lines` | `js/services/consultorio.js` | 217 | select |
| `service_lines` | `js/services/submissions.js` | 92 | select |
| `service_lines` | `js/services/submissions.js` | 96 | select |
| `service_lines` | `js/services/submissions.js` | 110 | insert |
| `service_lines` | `js/services/submissions.js` | 112 | update |
| `service_lines` | `js/services/submissions.js` | 113 | delete |
| `service_types` | `js/services/dossier.js` | 51 | select |
| `service_types` | `js/services/tariffs.js` | 42 | select |
| `sofa_fees` | `js/services/bi.js` | 88 | select |
| `sofa_fees` | `js/services/finance.js` | 93 | select |
| `sofa_fees` | `js/services/finance.js` | 134 | select |
| `sofa_invoice_payments` | `js/services/finance.js` | 100 | insert |
| `sofa_invoices` | `js/services/finance.js` | 104 | update |
| `sofa_real_client_organizations` | `js/services/bi.js` | 63 | select |
| `sofa_real_client_organizations` | `js/services/bi.js` | 92 | select |
| `sofa_real_client_organizations` | `js/services/claims.js` | 14 | select |
| `sofa_real_client_organizations` | `js/services/finance.js` | 9 | select |
| `sofa_real_client_organizations` | `js/services/iter18.js` | 31 | select |
| `sofa_real_client_organizations` | `js/services/iter18.js` | 40 | select |
| `sofa_real_client_organizations` | `js/services/office-receptions.js` | 8 | select |
| `sofa_real_client_organizations` | `js/services/tasks.js` | 7 | select |
| `sofa_services` | `js/modules/servicios-sofa.js` | 63 | select |
| `specialties` | `js/services/especialidades.js` | 12 | select |
| `submission_status_history` | `js/services/submissions.js` | 81 | select |
| `submission_transitions` | `js/services/submissions.js` | 78 | select |
| `submissions` | `js/services/claims.js` | 186 | select |
| `submissions` | `js/services/claims.js` | 195 | update |
| `submissions` | `js/services/claims.js` | 233 | select |
| `submissions` | `js/services/claims.js` | 234 | select |
| `submissions` | `js/services/dossier.js` | 81 | select |
| `submissions` | `js/services/expediente.js` | 59 | select |
| `submissions` | `js/services/submissions.js` | 59 | update |
| `submissions` | `js/services/submissions.js` | 70 | delete |
| `support_view_sessions` | `js/services/admin.js` | 126 | select |
| `tariff_discrepancies` | `js/services/claims.js` | 98 | select |
| `tariffs` | `js/modules/capture-identifiers.js` | 29 | select |
| `tariffs` | `js/services/catalog.js` | 12 | select |
| `tariffs` | `js/services/catalog.js` | 46 | select |
| `tariffs` | `js/services/claims.js` | 179 | update |
| `tariffs` | `js/services/submissions.js` | 154 | select |
| `tariffs` | `js/services/tariffs.js` | 17 | select |
| `tasks` | `js/services/tasks.js` | 27 | insert |
| `tasks` | `js/services/tasks.js` | 31 | update |
| `user_training_progress` | `js/modules/autoentrenamiento.js` | 82 | select |
| `user_training_progress` | `js/modules/autoentrenamiento.js` | 184 | upsert |
| `v_ars_reconciliation` | `js/services/finance.js` | 35 | select |
| `v_claim_dossier` | `js/services/dossier.js` | 18 | select |
| `v_claim_dossier` | `js/services/dossier.js` | 23 | select |
| `v_claims` | `js/services/claims.js` | 62 | select |
| `v_claims` | `js/services/claims.js` | 69 | select |
| `v_claims` | `js/services/claims.js` | 89 | select |
| `v_claims` | `js/services/claims.js` | 134 | select |
| `v_claims` | `js/services/claims.js` | 140 | select |
| `v_claims` | `js/services/claims.js` | 239 | select |
| `v_claims` | `js/services/office-receptions.js` | 26 | select |
| `v_claims` | `js/services/puesta-al-dia.js` | 12 | select |
| `v_contract_tariffs` | `js/services/claims.js` | 152 | select |
| `v_contract_tariffs` | `js/services/claims.js` | 165 | select |
| `v_ecf_readiness` | `js/services/claims.js` | 265 | select |
| `v_encounter_family` | `js/services/consultorio.js` | 284 | select |
| `v_encounter_family` | `js/services/consultorio.js` | 286 | select |
| `v_encounter_feed` | `js/services/consultorio.js` | 141 | select |
| `v_fee_summary` | `js/services/bi.js` | 99 | select |
| `v_fee_summary` | `js/services/finance.js` | 82 | select |
| `v_glosa_pareto` | `js/services/finance.js` | 34 | select |
| `v_glosa_template_stats` | `js/services/finance.js` | 150 | select |
| `v_glosas` | `js/services/finance.js` | 21 | select |
| `v_glosas` | `js/services/finance.js` | 36 | select |
| `v_habilitation_case_forms` | `js/services/habilitation.js` | 83 | select |
| `v_habilitation_case_services` | `js/services/habilitation.js` | 74 | select |
| `v_habilitation_cases` | `js/services/habilitation.js` | 25 | select |
| `v_habilitation_cases` | `js/services/habilitation.js` | 33 | select |
| `v_habilitation_cases` | `js/services/habilitation.js` | 34 | select |
| `v_habilitation_services_catalog` | `js/services/habilitation.js` | 71 | select |
| `v_intel_entities` | `js/services/intel.js` | 34 | select |
| `v_intel_entities` | `js/services/intel.js` | 41 | select |
| `v_intel_items` | `js/services/intel.js` | 11 | select |
| `v_intel_items` | `js/services/intel.js` | 21 | select |
| `v_line_checklist` | `js/services/submissions.js` | 99 | select |
| `v_opportunities` | `js/services/crm.js` | 9 | select |
| `v_opportunities` | `js/services/crm.js` | 17 | select |
| `v_payments` | `js/services/finance.js` | 58 | select |
| `v_pipeline_real` | `js/services/bi.js` | 102 | select |
| `v_prerad_batches` | `js/services/dossier.js` | 74 | select |
| `v_referral_stats` | `js/services/crm.js` | 105 | select |
| `v_service_catalog` | `js/services/claims.js` | 37 | select |
| `v_service_contracts` | `js/services/finance.js` | 121 | select |
| `v_sofa_invoices` | `js/services/finance.js` | 85 | select |
| `v_staff` | `js/services/crm.js` | 114 | select |
| `v_submissions` | `js/modules/documents.js` | 23 | select |
| `v_submissions` | `js/services/bi.js` | 78 | select |
| `v_submissions` | `js/services/bi.js` | 83 | select |
| `v_submissions` | `js/services/finance.js` | 66 | select |
| `v_submissions` | `js/services/puesta-al-dia.js` | 23 | select |
| `v_submissions` | `js/services/submissions.js` | 24 | select |
| `v_submissions` | `js/services/submissions.js` | 32 | select |
| `v_submissions` | `js/services/submissions.js` | 51 | select |
| `v_tariff_gaps` | `js/services/tariffs.js` | 21 | select |
| `v_tariffs_current` | `js/services/tariffs.js` | 9 | select |
| `v_tasks` | `js/services/tasks.js` | 15 | select |

## RPCs huérfanas (en backend pero no llamadas por la UI)

El filtro inicial encontró 352 entradas sin coincidencia en las llamadas directas `.rpc(...)`. Se conservan para reproducir el cruce. **No se deben interpretar como 352 funciones en desuso.**

El 2026-12-23 se compararon los nombres de función de `pg_catalog.pg_proc` en `public` y `app` con llamadas a la función local `rpc(...)` en `js/**/*.js`. Por ejemplo, `js/services/consultorio.js` pasa el nombre de la operación a `sb().rpc(fn, args)`. El nombre literal está en el punto de llamada del intermediario.

- Las 128 entradas de `public` incluyen 99 nombres encontrados en llamadas locales, 25 sin llamada detectada y 4 sin coincidencia en el esquema actual.
- De 221 entradas de `app`, 216 existen por nombre y 5 no aparecen en el catálogo. Hay 14 coincidencias con llamadas locales por nombre que no acreditan acceso a ese esquema. Las funciones internas pueden ser dependencias de otras funciones.
- Tres definiciones SQL carecen de esquema explícito. No se les asigna uno por inferencia.
- El comentario indica el primer archivo y línea por orden de ruta cuando coinciden los nombres. La falta de una referencia estática no justifica retirar una función.

| RPC en backend | Visto en | Comentario |
|----------------|----------|------------|
| `app.access_revoke_context` | `supabase/migrations/20261029_revocacion_accesos_seleccionados.sql` | Sin llamada literal detectada |
| `app.agenda_busy` | `supabase/migrations/244_agenda_centros.sql` | Sin llamada literal detectada |
| `app.appointment_access` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.appointment_can_book` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.appointment_default_center` | `supabase/migrations/250_cita_centro_por_defecto.sql` | Sin llamada literal detectada |
| `app.appointment_eligibility_reset` | `supabase/migrations/280_elegibilidad_por_fecha.sql` | Sin llamada literal detectada |
| `app.appointment_overlap_guard` | `supabase/migrations/244_agenda_centros.sql` | Sin llamada literal detectada |
| `app.appointments_block_post_sign` | `supabase/migrations/20261205_etapa1_idempotency_and_sign_immutability.sql` | Sin llamada literal detectada |
| `app.ars_staff_require` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `app.assistant_org_ids` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.assistant_providers` | `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql` | Sin llamada literal detectada |
| `app.block_delete_signed_encounter` | `supabase/migrations/20261203_hce_sign_encounter_groundwork.sql` | Sin llamada literal detectada |
| `app.calendar_feed_can` | `supabase/migrations/260_calendario_medico.sql` | Sin llamada literal detectada |
| `app.calendar_feed_ics` | `supabase/migrations/278_consulta_virtual.sql` | Sin llamada literal detectada |
| `app.can` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.can_operator` | `supabase/migrations/20261207_mfa_in_can_operator_and_hab_staff_reader.sql` | Sin llamada literal detectada |
| `app.can_orgs` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.capturer_can` | `supabase/migrations/20261028000001_view_as_secretaria_y_fail_open_role_for_org.sql` | Sin llamada literal detectada |
| `app.capturer_line_ok` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.capturer_org_ids` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.capturer_providers` | `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql` | Sin llamada literal detectada |
| `app.cita_notify` | `supabase/migrations/20261202_correos_header_centro_al_paciente.sql` | Sin llamada literal detectada |
| `app.cita_recordatorios_hoy` | `supabase/migrations/20261129_cita_notificaciones.sql` | Sin llamada literal detectada |
| `app.claim_file_lot_ok` | `supabase/migrations/274_medico_solo_lo_suyo.sql` | Sin llamada literal detectada |
| `app.client_ars_letters_status` | `supabase/migrations/222_document_d_integrity_onboarding.sql` | Sin llamada literal detectada |
| `app.client_document_ok` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.client_glosa_ok` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.client_limited` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.client_line_ok` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.client_payment_ok` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.client_provider_ok` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.client_submission_ok` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.clinical_mode` | `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql` | Sin llamada literal detectada |
| `app.clinical_require` | `supabase/migrations/20261029_flujo_pacientes_rol_asistente.sql` | Sin llamada literal detectada |
| `app.clinical_role` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.consultorio_access` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.doctor_agenda_text` | `supabase/migrations/258_agenda_diaria_medico.sql` | Sin llamada literal detectada |
| `app.ecf_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.email_drain_tick` | `supabase/migrations/20261221_email_drain_cron_tick.sql` | Sin llamada literal detectada |
| `app.email_enqueue_external` | `supabase/migrations/20261202_correos_header_centro_al_paciente.sql` | Sin llamada literal detectada |
| `app.email_gen_pagos` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.email_queue_operational` | `supabase/migrations/229_demo_isolation_queues.sql` | Sin llamada literal detectada |
| `app.email_render` | `supabase/migrations/20261202_correos_header_centro_al_paciente.sql` | Sin llamada literal detectada |
| `app.email_template_vars` | `supabase/migrations/258_agenda_diaria_medico.sql` | Sin llamada literal detectada |
| `app.email_user_orgs` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.email_vars_cita` | `supabase/migrations/20261130_cita_notificaciones_fase2_medico.sql` | Sin llamada literal detectada |
| `app.email_vars_glosas` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.email_vars_pagos` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.email_vars_resumen` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.encounter_dx_review_state` | `supabase/migrations/20261207_etapa3_fase_b_dx_review_and_simon.sql` | Sin llamada literal detectada |
| `app.enforce_signed_encounter_immutability` | `supabase/migrations/20261203_hce_sign_encounter_groundwork.sql` | Sin llamada literal detectada |
| `app.ensure_idempotent` | `supabase/migrations/20261205_etapa1_idempotency_and_sign_immutability.sql` | Sin llamada literal detectada |
| `app.glosa_response_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.golive_auto` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Sin llamada literal detectada |
| `app.guard_period_from` | `supabase/migrations/268_unir_radicaciones.sql` | Sin llamada literal detectada |
| `app.guard_tariff` | `supabase/migrations/266_revertir.sql` | Sin llamada literal detectada |
| `app.hab_access` | `supabase/migrations/20261028_habilitacion_autoservicio_prospecto.sql` | Sin llamada literal detectada |
| `app.hab_prospect_doc_ok` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.hab_staff_reader` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.habilitation_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.hospital_area_ok` | `supabase/migrations/264_hospital_episodios.sql` | Sin llamada literal detectada |
| `app.hospital_episode_can_edit` | `supabase/migrations/264_hospital_episodios.sql` | Sin llamada literal detectada |
| `app.hospital_episode_guard` | `supabase/migrations/264_hospital_episodios.sql` | Sin llamada literal detectada |
| `app.hospital_episode_json` | `supabase/migrations/264_hospital_episodios.sql` | Sin llamada literal detectada |
| `app.hospital_episode_lock` | `supabase/migrations/264_hospital_episodios.sql` | Sin llamada literal detectada |
| `app.hospital_my_provider` | `supabase/migrations/234_hospital_provider_resolution.sql` | Sin llamada literal detectada |
| `app.hospital_note_access` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin coincidencia en el esquema |
| `app.hospital_recalc_projections` | `supabase/migrations/242_hospital_projected_50pct.sql` | Sin llamada literal detectada |
| `app.hospital_report_log_protect` | `supabase/migrations/20261114_hospital_report_log.sql` | Sin llamada literal detectada |
| `app.hospital_report_progress` | `supabase/migrations/240_hospital_report_avance.sql` | Sin llamada literal detectada |
| `app.hospital_report_retotal` | `supabase/migrations/242_hospital_projected_50pct.sql` | Sin llamada literal detectada |
| `app.hospital_report_stage_floor` | `supabase/migrations/240_hospital_report_avance.sql` | Sin llamada literal detectada |
| `app.hospital_staff_context` | `supabase/migrations/240_hospital_report_avance.sql` | Mismo nombre en `js/modules/hospitalizacion.js:365` (sin confirmar destino app) |
| `app.hospital_support_context` | `supabase/migrations/240_hospital_report_avance.sql` | Mismo nombre en `js/modules/hospitalizacion.js:239` (sin confirmar destino app) |
| `app.i_am_limited_client` | `supabase/migrations/252_clinica_reclamaciones_propias.sql` | Sin llamada literal detectada |
| `app.ics_esc` | `supabase/migrations/260_calendario_medico.sql` | Sin llamada literal detectada |
| `app.inbox_tasks` | `supabase/migrations/227_demo_isolation_inbox.sql` | Sin llamada literal detectada |
| `app.inbox_user_sees` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.initials` | `supabase/migrations/260_calendario_medico.sql` | Sin llamada literal detectada |
| `app.intake_upload_allowed` | `supabase/migrations/20261027000300_storage_policies_claim_documents_intake.sql` | Sin coincidencia en el esquema |
| `app.is_active_user` | `supabase/migrations/20261128_helpers_fail_closed.sql` | Sin llamada literal detectada |
| `app.is_staff` | `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql` | Sin llamada literal detectada |
| `app.live_capturer_scopes` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.marketing_touched` | `supabase/migrations/20261114_mercadeo.sql` | Sin llamada literal detectada |
| `app.merged_away` | `supabase/migrations/272_plazos_radicaciones_unidas.sql` | Sin llamada literal detectada |
| `app.mfa_fresh` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.mfa_ok` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.my_operator_ids` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.next_day_reminders` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.onboarding_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.opening_history_access` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Sin llamada literal detectada |
| `app.opening_history_authorize` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:181` (sin confirmar destino app) |
| `app.opening_history_board` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:67` (sin confirmar destino app) |
| `app.opening_history_build` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Sin llamada literal detectada |
| `app.opening_history_commit` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:194` (sin confirmar destino app) |
| `app.opening_history_context` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:55` (sin confirmar destino app) |
| `app.opening_history_has_reviewed` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Sin llamada literal detectada |
| `app.opening_history_item` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:220` (sin confirmar destino app) |
| `app.opening_history_preview` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:142` (sin confirmar destino app) |
| `app.opening_history_recovery_add` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:273` (sin confirmar destino app) |
| `app.opening_history_rectify` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:257` (sin confirmar destino app) |
| `app.opening_history_review` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:242` (sin confirmar destino app) |
| `app.patient_access` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.patient_row_access` | `supabase/migrations/248_clinica_medico_propio.sql` | Sin llamada literal detectada |
| `app.payments_read_ok` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.payments_write_ok` | `supabase/migrations/270_cierre_accesos.sql` | Sin llamada literal detectada |
| `app.prevalidate_ars_booking` | `supabase/migrations/20261207_etapa2_prevalidate_ars_booking.sql` | Mismo nombre en `js/services/consultorio.js:196` (sin confirmar destino app) |
| `app.qa_molde_demo_nuevo` | `supabase/migrations/211_molde_pruebas_null_test.sql` | Sin coincidencia en el esquema |
| `app.qa_molde_demo_viejo` | `supabase/migrations/211_molde_pruebas_null_test.sql` | Sin coincidencia en el esquema |
| `app.qa_patch` | `supabase/migrations/060_estabilizacion.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_agenda_centros` | `supabase/migrations/245_agenda_centros_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_agenda_diaria` | `supabase/migrations/259_agenda_diaria_medico_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_alcance_auditor` | `supabase/migrations/209_alcance_auditor_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_analitica_glosas` | `supabase/migrations/099_analitica_glosas_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_atender_cita` | `supabase/migrations/095_atender_cita_reclamacion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_auditoria_preventiva` | `supabase/migrations/151_auditoria_preventiva_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_avisos` | `supabase/migrations/199_avisos_correo_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_avisos_pacientes` | `supabase/migrations/093_avisos_pacientes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_avisos_portal` | `supabase/migrations/137_avisos_portal_paciente_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_bandeja` | `supabase/migrations/191_bandeja_facturador_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_blindaje_1` | `supabase/migrations/171_blindaje_seguridad_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_blindaje_2` | `supabase/migrations/175_blindaje_seguridad_2_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_blindaje_3` | `supabase/migrations/177_blindaje_3_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_brechas_tarifarias` | `supabase/migrations/149_brechas_tarifarias_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_calendario` | `supabase/migrations/261_calendario_medico_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_calendario_cobros` | `supabase/migrations/067_calendario_cobros_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_calidad_dato` | `supabase/migrations/195_calidad_dato_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_camara` | `supabase/migrations/173_captura_camara_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_cartera_escalonada` | `supabase/migrations/147_cartera_escalonada_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_casos_referidos` | `supabase/migrations/167_casos_exito_referidos_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_centro_modalidad` | `supabase/migrations/077_centro_modalidad_reclamacion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_cierre_accesos` | `supabase/migrations/271_cierre_accesos_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_cierre_fase_a` | `supabase/migrations/203_cierre_fase_a_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_cita_centro` | `supabase/migrations/251_cita_centro_por_defecto_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_clinica_dinero` | `supabase/migrations/257_clinica_dinero_reportes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_clinica_medico_propio` | `supabase/migrations/249_clinica_medico_propio_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_clinica_reclamaciones` | `supabase/migrations/253_clinica_reclamaciones_propias_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_conciliacion_bancaria` | `supabase/migrations/139_cuenta_sofa_servicios_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_conciliacion_motor` | `supabase/migrations/189_conciliacion_motor_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_consulta_virtual` | `supabase/migrations/279_consulta_virtual_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_contactos_ars` | `supabase/migrations/20261116_retire_cancel_design_and_hospital_notes.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_correccion_tarifa` | `supabase/migrations/267_correccion_tarifa_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_correcciones_261` | `supabase/migrations/127_correcciones_ars_planes_renegociacion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_correcciones_261b` | `supabase/migrations/129_correcciones_importar_solicitudes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_cuenta_sofa` | `supabase/migrations/139_cuenta_sofa_servicios_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_dashboard_rol` | `supabase/migrations/089_dashboard_por_rol_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_demo` | `supabase/migrations/231_demo_scenario_refresh.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_deuda_motivos` | `supabase/migrations/079_alerta_deuda_motivos_cita_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_ecf_preparacion` | `supabase/migrations/141_ecf_preparacion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_elegibilidad_fecha` | `supabase/migrations/281_elegibilidad_por_fecha_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_encf_resto` | `supabase/migrations/255_encf_generico_resto_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_envio_oficina` | `supabase/migrations/109_envio_solo_sofa_oficina_test.sql` | Sin coincidencia en el esquema |
| `app.qa_run_tests_escala_blindaje` | `supabase/migrations/159_escala_blindaje_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_estado_cuenta` | `supabase/migrations/065_estado_cuenta_roi_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_exclusion_duplicados` | `supabase/migrations/20261116_duplicate_exclusion_execute.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_expediente` | `supabase/migrations/197_expediente_digital_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_ficha_cliente` | `supabase/migrations/115_ficha_cliente_codigos_ars_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_glosas_causa_raiz` | `supabase/migrations/145_glosas_causa_raiz_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_golive` | `supabase/migrations/183_puesta_en_marcha_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_habilitacion_cliente` | `supabase/migrations/155_habilitacion_semaforo_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_hc_nutricion` | `supabase/migrations/263_hc_nutricion_especialidades_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_historia_clinica` | `supabase/migrations/111_historia_clinica_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_historia_clinica_c` | `supabase/migrations/121_historia_clinica_fase_c_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_horas_usuarios` | `supabase/migrations/277_horas_por_usuario_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_hospital` | `supabase/migrations/207_reporte_hospitalizacion_medico_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_hospital_episodios` | `supabase/migrations/265_hospital_episodios_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_hospital_progress` | `supabase/migrations/240_hospital_report_avance.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_importar_historias` | `supabase/migrations/129_correcciones_importar_solicitudes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_indicadores_agenda` | `supabase/migrations/097_indicadores_agenda_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_informe_trimestral` | `supabase/migrations/165_informe_trimestral_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_insumos` | `supabase/migrations/153_insumos_facturables_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_medico_secretaria` | `supabase/migrations/275_medico_secretaria_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_modo_clinica` | `supabase/migrations/205_modo_clinica_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_modulos` | `supabase/migrations/081_modulos_por_rol_uso_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_molde` | `supabase/migrations/211_molde_pruebas_null_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_nombre_solicitud` | `supabase/migrations/135_corregir_nombre_solicitud_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_onboarding_30` | `supabase/migrations/169_onboarding_30_dias_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_orden_tecnico` | `supabase/migrations/125_orden_tecnico_noticias_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_pacientes` | `supabase/migrations/091_pacientes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_permisos_secretaria` | `supabase/migrations/20261216_drop_habilitation_legacy_overloads.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_planes` | `supabase/migrations/179_planes_bloqueo_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_plazos_unidas` | `supabase/migrations/273_plazos_radicaciones_unidas_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_portal_paciente` | `supabase/migrations/133_portal_paciente_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_preauditoria` | `supabase/migrations/143_preauditoria_lote_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_propuesta_roi` | `supabase/migrations/161_diagnostico_propuesta_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_radicacion_oficina` | `supabase/migrations/083_radicacion_solo_sofa_oficina_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_reconsideracion` | `supabase/migrations/193_reconsideracion_glosas_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_relaciones_pago` | `supabase/migrations/187_relaciones_pago_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_rendimiento` | `supabase/migrations/201_rendimiento_archivo_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_rentabilidad` | `supabase/migrations/071_rentabilidad_reporte_contador_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_resumen_semanal` | `supabase/migrations/069_resumen_semanal_recordatorios_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_saldos_pacientes` | `supabase/migrations/101_saldos_pacientes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_salud_clientes` | `supabase/migrations/107_salud_clientes_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_seguimiento` | `supabase/migrations/087_seguimiento_post_cita_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_seguimiento_codigos` | `supabase/migrations/119_seguimiento_codigos_ars_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_suscripcion` | `supabase/migrations/181_suscripcion_prefactura_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_tablero_direccion` | `supabase/migrations/157_tablero_direccion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_tarifario_excel` | `supabase/migrations/127_correcciones_ars_planes_renegociacion_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_tarifas_versiones` | `supabase/migrations/185_tarifas_versiones_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_unir_radicaciones` | `supabase/migrations/269_unir_radicaciones_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_usuarios_centros` | `supabase/migrations/075_usuarios_centros_modalidad_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_usuarios_prospectos` | `supabase/migrations/113_usuarios_prospectos_clave_test.sql` | Sin llamada literal detectada |
| `app.qa_run_tests_verificacion_manana` | `supabase/migrations/163_verificacion_dia_siguiente_test.sql` | Sin llamada literal detectada |
| `app.rate_limit_prune` | `supabase/migrations/20261210_rate_limit_check_implementation.sql` | Sin llamada literal detectada |
| `app.reception_centers` | `supabase/migrations/244_agenda_centros.sql` | Sin llamada literal detectada |
| `app.refresh_demo_scenario` | `supabase/migrations/231_demo_scenario_refresh.sql` | Sin llamada literal detectada |
| `app.release_expired_holds` | `supabase/migrations/20261203_appointments_hold_motor.sql` | Sin llamada literal detectada |
| `app.require_mfa_fresh` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.role_for_org` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `app.sub_advance_core` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.sub_generate_due` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `app.tariff_apply_code_authorizations` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Sin llamada literal detectada |
| `app.tariff_code_exception_authorize` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Mismo nombre en `js/modules/tariff-code-exceptions.js:39` (sin confirmar destino app) |
| `app.tariff_code_exception_prepare` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Mismo nombre en `js/modules/tariff-code-exceptions.js:30` (sin confirmar destino app) |
| `app.tariff_correct_core` | `supabase/migrations/266_correccion_tarifa.sql` | Sin llamada literal detectada |
| `app.tariff_correction_check` | `supabase/migrations/266_correccion_tarifa.sql` | Sin llamada literal detectada |
| `app.tariff_correction_lines` | `supabase/migrations/266_correccion_tarifa.sql` | Sin llamada literal detectada |
| `app.tariff_correction_preview_core` | `supabase/migrations/266_correccion_tarifa.sql` | Sin llamada literal detectada |
| `app.tariff_resolve_code` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Sin llamada literal detectada |
| `app.view_as_user` | `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql` | Sin llamada literal detectada |
| `app.visible_org_ids` | `supabase/migrations/20261223_core_app_functions_snapshot.sql` | Sin llamada literal detectada |
| `ars_reconciliation_agg` | `supabase/migrations/20261114_server_side_remaining_rpcs.sql` | Sin esquema confirmado |
| `glosa_pareto_by_ars` | `supabase/migrations/20261114_server_side_remaining_rpcs.sql` | Sin esquema confirmado |
| `glosa_pareto_by_reason` | `supabase/migrations/20261114_server_side_remaining_rpcs.sql` | Sin esquema confirmado |
| `public.admin_access_revoke_apply` | `supabase/migrations/20261029_revocacion_accesos_seleccionados.sql` | Sin llamada literal detectada |
| `public.admin_access_revoke_preview` | `supabase/migrations/20261029_revocacion_accesos_seleccionados.sql` | Sin llamada literal detectada |
| `public.admin_assign_role` | `supabase/migrations/20261029_flujo_pacientes_rol_asistente.sql` | Sin llamada literal detectada |
| `public.agenda_week` | `supabase/migrations/278_consulta_virtual.sql` | Mismo nombre en `js/services/consultorio.js:30` |
| `public.append_to_signed_encounter` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:176` |
| `public.ars_catalog` | `supabase/migrations/240_ars_contacts_ui_health_center_directory.sql` | Mismo nombre en `js/modules/aplicar-pago.js:113` |
| `public.ars_codes_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Mismo nombre en `js/modules/codigos-ars.js:16` |
| `public.ars_contact_list` | `supabase/migrations/240_ars_contacts_ui_health_center_directory.sql` | Sin llamada literal detectada |
| `public.ars_contact_log_add` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_contact_log_close` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_contact_log_delete` | `supabase/migrations/20261208_ars_contact_log_soft_delete.sql` | Sin llamada literal detectada |
| `public.ars_contact_log_list` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_contact_save` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_contact_set_active` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_contacts_overview` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin llamada literal detectada |
| `public.ars_save` | `supabase/migrations/240_ars_contacts_ui_health_center_directory.sql` | Mismo nombre en `js/modules/ars.js:79` |
| `public.calendar_feed_create` | `supabase/migrations/260_calendario_medico.sql` | Mismo nombre en `js/services/consultorio.js:45` |
| `public.calendar_feed_ics` | `supabase/migrations/260_calendario_medico.sql` | Sin llamada literal detectada |
| `public.calendar_feed_revoke` | `supabase/migrations/260_calendario_medico.sql` | Mismo nombre en `js/services/consultorio.js:46` |
| `public.calendar_feed_status` | `supabase/migrations/260_calendario_medico.sql` | Mismo nombre en `js/services/consultorio.js:43` |
| `public.call_appointment_in` | `supabase/migrations/20261029_flujo_pacientes_rol_asistente.sql` | Mismo nombre en `js/services/consultorio.js:48` |
| `public.client_account_detail` | `supabase/migrations/20261112_client_account_detail.sql` | Mismo nombre en `js/modules/mi-cuenta-sofa.js:48` |
| `public.client_habilitation` | `supabase/migrations/20261107_hab_reset_nota.sql` | Mismo nombre en `js/modules/mi-habilitacion.js:115` |
| `public.clinical_access_pending` | `supabase/migrations/20261028_gestion_usuarios_viewas_hc_temporal.sql` | Mismo nombre en `js/modules/hc-control.js:78` |
| `public.clinical_access_request` | `supabase/migrations/20261028_gestion_usuarios_viewas_hc_temporal.sql` | Mismo nombre en `js/modules/hc-control.js:93` |
| `public.clinical_access_respond` | `supabase/migrations/20261028_gestion_usuarios_viewas_hc_temporal.sql` | Mismo nombre en `js/modules/historia-clinica.js:164` |
| `public.clinical_break_glass` | `supabase/migrations/20261209_support_view_ttl_and_break_glass_hardening.sql` | Mismo nombre en `js/modules/historia-clinica.js:123` |
| `public.clinical_default_template` | `supabase/migrations/262_hc_nutricion_especialidades.sql` | Mismo nombre en `js/modules/historia-clinica.js:359` |
| `public.clinical_set_mode` | `supabase/migrations/20261216_clinical_set_mode_require_at_least_one_linked_provider.sql` | Mismo nombre en `js/modules/hc-control.js:48` |
| `public.clinical_templates_list` | `supabase/migrations/262_hc_nutricion_especialidades.sql` | Mismo nombre en `js/modules/historia-clinica.js:44` |
| `public.collection_board` | `supabase/migrations/235_collection_board_real_only.sql` | Mismo nombre en `js/modules/cartera.js:27` |
| `public.confirm_held_appointment` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:122` |
| `public.delete_submission` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Sin llamada literal detectada |
| `public.direction_operations_overview` | `supabase/migrations/20261114_direction_operations_overview.sql` | Mismo nombre en `js/modules/direccion.js:26` |
| `public.ecf_client_step_set` | `supabase/migrations/20261120132254_encf_generic_validation.sql` | Mismo nombre en `js/modules/ecf-comun.js:17` |
| `public.email_drain_enabled` | `supabase/migrations/20261221_email_drain_enabled_gate_and_cleanup.sql` | Sin llamada literal detectada |
| `public.email_open_rate` | `supabase/migrations/229_demo_isolation_queues.sql` | Mismo nombre en `js/modules/cola-correos.js:27` |
| `public.email_queue_list` | `supabase/migrations/229_demo_isolation_queues.sql` | Mismo nombre en `js/modules/cola-correos.js:80` |
| `public.email_queue_stats` | `supabase/migrations/229_demo_isolation_queues.sql` | Mismo nombre en `js/modules/cola-correos.js:27` |
| `public.email_settings_get` | `supabase/migrations/20261221_email_drain_enabled_gate_and_cleanup.sql` | Mismo nombre en `js/modules/cola-correos.js:27` |
| `public.flow_board` | `supabase/migrations/248_clinica_medico_propio.sql` | Mismo nombre en `js/services/consultorio.js:49` |
| `public.generate_appointment_reminders` | `supabase/migrations/228_demo_isolation_automations.sql` | Mismo nombre en `js/modules/weekly.js:54` |
| `public.generate_balance_reminders` | `supabase/migrations/228_demo_isolation_automations.sql` | Sin llamada literal detectada |
| `public.generate_doctor_agendas` | `supabase/migrations/258_agenda_diaria_medico.sql` | Sin llamada literal detectada |
| `public.generate_followups` | `supabase/migrations/228_demo_isolation_automations.sql` | Sin llamada literal detectada |
| `public.generate_patient_notices` | `supabase/migrations/228_demo_isolation_automations.sql` | Mismo nombre en `js/modules/avisos-pacientes.js:92` |
| `public.generate_weekly_summaries` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Mismo nombre en `js/modules/weekly.js:55` |
| `public.habilitation_item_submit` | `supabase/migrations/20261107_prospect_habilitation_docs.sql` | Mismo nombre en `js/modules/mi-habilitacion.js:329` |
| `public.health_center_directory` | `supabase/migrations/240_ars_contacts_ui_health_center_directory.sql` | Mismo nombre en `js/modules/health-center-directory.js:29` |
| `public.hold_appointment_slot` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:109` |
| `public.hospital_episode_discharge` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:65` |
| `public.hospital_episode_get` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:30` |
| `public.hospital_episode_notify` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:53` |
| `public.hospital_episode_set_auth` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:80` |
| `public.hospital_episode_transfer` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:61` |
| `public.hospital_episodes_open` | `supabase/migrations/264_hospital_episodios.sql` | Mismo nombre en `js/modules/hosp-episodio.js:94` |
| `public.hospital_log_add` | `supabase/migrations/20261114_hospital_report_log.sql` | Mismo nombre en `js/modules/hospitalizacion.js:825` |
| `public.hospital_log_list` | `supabase/migrations/20261114_hospital_report_log.sql` | Mismo nombre en `js/modules/hospitalizacion.js:791` |
| `public.hospital_note_add` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin coincidencia en el esquema |
| `public.hospital_note_delete` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin coincidencia en el esquema |
| `public.hospital_note_edit` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin coincidencia en el esquema |
| `public.hospital_note_list` | `supabase/migrations/20261113_ars_contacts_hospital_notes.sql` | Sin coincidencia en el esquema |
| `public.hospital_report_get` | `supabase/migrations/242_hospital_projected_50pct.sql` | Mismo nombre en `js/modules/hospitalizacion.js:134` |
| `public.hospital_report_list` | `supabase/migrations/240_hospital_report_avance.sql` | Mismo nombre en `js/modules/hospitalizacion.js:89` |
| `public.import_contract_tariffs_v2` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Mismo nombre en `js/modules/tarifario-import.js:126` |
| `public.inbox_assignment_save` | `supabase/migrations/227_demo_isolation_inbox.sql` | Mismo nombre en `js/modules/mi-bandeja.js:189` |
| `public.inbox_assignments_list` | `supabase/migrations/227_demo_isolation_inbox.sql` | Mismo nombre en `js/modules/mi-bandeja.js:176` |
| `public.inbox_overdue_report` | `supabase/migrations/227_demo_isolation_inbox.sql` | Mismo nombre en `js/modules/mi-bandeja.js:253` |
| `public.legal_audit_sample` | `supabase/migrations/228_demo_isolation_automations.sql` | Mismo nombre en `js/modules/auditoria-expedientes.js:27` |
| `public.link_patients` | `supabase/migrations/228_demo_isolation_automations.sql` | Mismo nombre en `js/modules/pacientes.js:113` |
| `public.list_assistants` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/modules/mis-secretarias.js:36` |
| `public.list_consult_assistants` | `supabase/migrations/20261029_flujo_pacientes_rol_asistente.sql` | Mismo nombre en `js/modules/mis-asistentes.js:26` |
| `public.marketing_activity_save` | `supabase/migrations/20261216_marketing_activities_operator_id_ownership.sql` | Mismo nombre en `js/services/mercadeo.js:8` |
| `public.marketing_material_save` | `supabase/migrations/20261114_mercadeo.sql` | Mismo nombre en `js/services/mercadeo.js:21` |
| `public.marketing_overview` | `supabase/migrations/20261114_mercadeo.sql` | Mismo nombre en `js/services/mercadeo.js:5` |
| `public.my_agenda_scopes` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:33` |
| `public.my_dashboard` | `supabase/migrations/233_dashboard_real_only.sql` | Mismo nombre en `js/modules/dashboard-rol.js:346` |
| `public.my_dashboard_view` | `supabase/migrations/236_dashboard_views.sql` | Mismo nombre en `js/modules/dashboard-rol.js:357` |
| `public.opening_history_authorize` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:181` |
| `public.opening_history_board` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:67` |
| `public.opening_history_commit` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:194` |
| `public.opening_history_context` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:55` |
| `public.opening_history_item` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:220` |
| `public.opening_history_preview` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:142` |
| `public.opening_history_recovery_add` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:273` |
| `public.opening_history_rectify` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:257` |
| `public.opening_history_review` | `supabase/migrations/20261103073607_opening_claims_payment_audit.sql` | Mismo nombre en `js/modules/opening-history.js:242` |
| `public.patient_payment_add` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/pagos-privados.js:40` |
| `public.patient_payment_void` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Mismo nombre en `js/modules/pagos-privados.js:92` |
| `public.patient_payments_board` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/pagos-privados.js:24` |
| `public.portal_enrich_messages` | `supabase/migrations/228_demo_isolation_automations.sql` | Sin llamada literal detectada |
| `public.portal_requests_list` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Mismo nombre en `js/modules/weekly.js:74` |
| `public.prevalidate_ars_booking` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:196` |
| `public.prospect_habilitation` | `supabase/migrations/20261107_prospect_habilitation_docs.sql` | Mismo nombre en `js/modules/mi-incorporacion.js:125` |
| `public.provider_block_set` | `supabase/migrations/244_agenda_centros.sql` | Sin llamada literal detectada |
| `public.provider_schedule_set` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:35` |
| `public.rate_limit_check` | `supabase/migrations/20261210_rate_limit_check_implementation.sql` | Sin llamada literal detectada |
| `public.reception_day` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:32` |
| `public.reception_scope_set` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:37` |
| `public.reception_staff` | `supabase/migrations/246_reception_staff.sql` | Mismo nombre en `js/services/consultorio.js:38` |
| `public.recon_cancel` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Mismo nombre en `js/modules/reconsideracion.js:142` |
| `public.release_held_slot` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:131` |
| `public.remittance_annul` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Sin llamada literal detectada |
| `public.remittance_reopen` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Mismo nombre en `js/modules/aplicar-pago.js:403` |
| `public.remove_service_line` | `supabase/migrations/060_estabilizacion.sql` | Sin llamada literal detectada |
| `public.save_appointment` | `supabase/migrations/244_agenda_centros.sql` | Sin llamada literal detectada |
| `public.save_appointment_modality` | `supabase/migrations/278_consulta_virtual.sql` | Mismo nombre en `js/services/consultorio.js:19` |
| `public.save_health_center` | `supabase/migrations/240_ars_contacts_ui_health_center_directory.sql` | Mismo nombre en `js/modules/centros.js:48` |
| `public.set_appointment_status` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:47` |
| `public.set_assistant_center` | `supabase/migrations/244_agenda_centros.sql` | Mismo nombre en `js/services/consultorio.js:36` |
| `public.set_assistant_permissions` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/mis-secretarias.js:21` |
| `public.set_consult_assistant_permissions` | `supabase/migrations/20261029_flujo_pacientes_rol_asistente.sql` | Mismo nombre en `js/modules/mis-asistentes.js:21` |
| `public.set_my_dashboard_view` | `supabase/migrations/236_dashboard_views.sql` | Mismo nombre en `js/modules/dashboard-rol.js:376` |
| `public.sign_encounter` | `supabase/migrations/20261214_agenda_critical_fixes.sql` | Mismo nombre en `js/services/consultorio.js:151` |
| `public.sign_encounter_and_queue` | `supabase/migrations/20261208_etapa3_fase_b1_rectificar_simon.sql` | Mismo nombre en `js/services/consultorio.js:165` |
| `public.simon_requests_touch` | `supabase/migrations/20261207_etapa3_fase_b_dx_review_and_simon.sql` | Sin llamada literal detectada |
| `public.supply_catalog` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/insumos.js:33` |
| `public.supply_movement_add` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/insumos.js:111` |
| `public.supply_save` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/insumos.js:100` |
| `public.supply_usage_add` | `supabase/migrations/20261030_pagos_privados_e_insumos.sql` | Mismo nombre en `js/modules/insumos.js:48` |
| `public.tariff_code_exception_authorize` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Mismo nombre en `js/modules/tariff-code-exceptions.js:39` |
| `public.tariff_code_exception_prepare` | `supabase/migrations/20261103063451_ars_exclusive_code_authorizations.sql` | Mismo nombre en `js/modules/tariff-code-exceptions.js:30` |
| `public.tariff_correct` | `supabase/migrations/266_correccion_tarifa.sql` | Mismo nombre en `js/modules/tariff-correction.js:89` |
| `public.tariff_correction_preview` | `supabase/migrations/266_correccion_tarifa.sql` | Mismo nombre en `js/modules/tariff-correction.js:57` |
| `public.tariff_renewal_followup` | `supabase/migrations/230_demo_isolation_global_actions.sql` | Sin llamada literal detectada |
| `public.usage_hours_report` | `supabase/migrations/276_horas_por_usuario.sql` | Mismo nombre en `js/services/usage.js:7` |
| `public.usage_ping` | `supabase/migrations/276_horas_por_usuario.sql` | Mismo nombre en `js/services/usage.js:5` |
| `public.void_private_charge` | `supabase/migrations/20261217_mfa_fresh_destructive_rpcs.sql` | Mismo nombre en `js/services/consultorio.js:64` |

## RPCs colgantes (llamadas por la UI pero no documentadas en backend)

Los 110 nombres sin definición localizada en el conjunto de migraciones analizado **sí aparecen en el catálogo de funciones de public**. El pendiente corresponde a la documentación y reproducibilidad del esquema.

El catálogo contiene los 164 nombres de las llamadas directas y los 415 nombres del patrón adicional de llamadas locales. Cuatro se repiten en ambos grupos, para un total de 575 nombres distintos. La comparación no valida firmas, permisos, sobrecargas ni ejecución. No se invocó ninguna función de la aplicación.

| RPC llamada | Archivo | Línea |
|-------------|---------|-------|
| `activate_client` | `js/services/crm.js` | 73 |
| `adjust_payment_distribution` | `js/services/claims.js` | 208 |
| `admin_set_claim_authorization` | `js/services/claim-authorization.js` | 4 |
| `admin_user_repair_preview` | `js/modules/users.js` | 343 |
| `app_settings_public` | `js/services/admin.js` | 31 |
| `app_settings_staff` | `js/services/admin.js` | 24 |
| `appeal_glosa` | `js/services/finance.js` | 52 |
| `archive_duplicate_claim` | `js/services/claims.js` | 287 |
| `audit_claims` | `js/services/claims.js` | 108 |
| `authorize_dossier_exception` | `js/services/dossier.js` | 40 |
| `authorize_fiscal_difference` | `js/services/claims.js` | 200 |
| `bank_workspace_claims` | `js/services/reconciliation-workspace.js` | 4 |
| `bi_collection_days_by_ars` | `js/services/bi.js` | 39 |
| `bi_events_by_ars_kind` | `js/services/bi.js` | 35 |
| `bi_events_by_month_kind` | `js/services/bi.js` | 31 |
| `bi_glosa_pareto_agg` | `js/services/bi.js` | 55 |
| `bi_open_balance_by_ars` | `js/services/bi.js` | 43 |
| `bi_open_balance_by_client` | `js/services/bi.js` | 47 |
| `bi_service_mix_agg` | `js/services/bi.js` | 51 |
| `cancel_pickup` | `js/services/claims.js` | 147 |
| `cancel_service_contract` | `js/services/finance.js` | 129 |
| `capture_claim` | `js/services/claims.js` | 51 |
| `capture_claim_dx` | `js/services/calidad-dato.js` | 34 |
| `change_claim_status` | `js/services/claims.js` | 105 |
| `change_glosa_status` | `js/services/finance.js` | 51 |
| `change_submission_status` | `js/services/submissions.js` | 73 |
| `check_duplicate_line` | `js/services/submissions.js` | 119 |
| `claim_authorization_history` | `js/services/claim-authorization.js` | 13 |
| `claim_authorization_review` | `js/services/claims.js` | 291 |
| `claim_checks` | `js/services/claims.js` | 101 |
| `claim_dossier` | `js/services/dossier.js` | 13 |
| `claim_duplicate_candidates` | `js/services/claims.js` | 296 |
| `claim_duplicate_resolution_request_statuses` | `js/services/claims.js` | 299 |
| `claim_timeline` | `js/services/claims.js` | 221 |
| `confirm_document_ocr` | `js/services/camera.js` | 129 |
| `confirm_pickup` | `js/services/claims.js` | 145 |
| `contracted_services` | `js/services/claims.js` | 32 |
| `create_client` | `js/services/clients.js` | 39 |
| `create_contract_tariff` | `js/services/claims.js` | 171 |
| `create_pickup` | `js/services/claims.js` | 143 |
| `create_service_contract` | `js/services/finance.js` | 126 |
| `create_sofa_invoice` | `js/services/finance.js` | 131 |
| `create_tariff` | `js/services/tariffs.js` | 26 |
| `crm_find_duplicates` | `js/services/crm.js` | 31 |
| `crm_new_prospect` | `js/services/crm.js` | 24 |
| `data_reset` | `js/services/admin.js` | 90 |
| `data_reset_preview` | `js/services/admin.js` | 88 |
| `decide_discrepancy` | `js/services/claims.js` | 110 |
| `dq_check_claim` | `js/services/calidad-dato.js` | 27 |
| `dq_check_set` | `js/services/calidad-dato.js` | 66 |
| `dq_error_reason_set` | `js/services/calidad-dato.js` | 71 |
| `dq_nss_format_delete` | `js/services/calidad-dato.js` | 70 |
| `dq_nss_format_save` | `js/services/calidad-dato.js` | 67 |
| `dq_overview` | `js/services/calidad-dato.js` | 60 |
| `dq_rule_delete` | `js/services/calidad-dato.js` | 65 |
| `dq_rule_save` | `js/services/calidad-dato.js` | 61 |
| `dq_secretary_quality` | `js/services/calidad-dato.js` | 74 |
| `dq_set_enforce` | `js/services/calidad-dato.js` | 72 |
| `dq_set_target` | `js/services/calidad-dato.js` | 73 |
| `fee_scheme` | `js/services/finance.js` | 118 |
| `fiscal_check` | `js/services/claims.js` | 193 |
| `generate_commercial_document` | `js/services/crm.js` | 80 |
| `global_patient_lookup` | `js/modules/capture.js` | 386 |
| `honorarios_reset` | `js/services/finance.js` | 172 |
| `import_service_lines` | `js/services/submissions.js` | 122 |
| `import_tariffs` | `js/services/tariffs.js` | 29 |
| `ledger_cleanup` | `js/services/finance.js` | 138 |
| `ledger_cleanup_preview` | `js/services/finance.js` | 136 |
| `list_claim_duplicate_resolution_requests` | `js/services/claims.js` | 315 |
| `log_export` | `js/services/iter18.js` | 102 |
| `log_export` | `js/utils/filters.js` | 14 |
| `lookup_tariff` | `js/services/submissions.js` | 115 |
| `mark_submission_sent` | `js/services/dossier.js` | 84 |
| `move_habilitation_case` | `js/services/habilitation.js` | 45 |
| `my_context` | `js/auth.js` | 19 |
| `new_submission` | `js/services/submissions.js` | 57 |
| `office_reception_assign` | `js/services/office-receptions.js` | 23 |
| `office_reception_cancel` | `js/services/office-receptions.js` | 24 |
| `office_reception_create` | `js/services/office-receptions.js` | 22 |
| `operator_profile` | `js/services/finance.js` | 110 |
| `patient_lookup` | `js/services/claims.js` | 43 |
| `portal_appointment_action` | `js/portal.js` | 64 |
| `recheck_claim_contract` | `js/services/claims.js` | 111 |
| `register_captured_document` | `js/services/camera.js` | 119 |
| `register_captured_document` | `js/services/expediente.js` | 80 |
| `register_conciliation_act` | `js/services/finance.js` | 146 |
| `register_glosa` | `js/services/finance.js` | 49 |
| `register_payment` | `js/services/finance.js` | 74 |
| `request_claim_duplicate_exclusion` | `js/services/claims.js` | 309 |
| `required_docs_preview` | `js/services/dossier.js` | 9 |
| `resolve_glosa` | `js/services/finance.js` | 53 |
| `resubmit_claims` | `js/services/claims.js` | 223 |
| `review_claim_duplicate` | `js/services/claims.js` | 304 |
| `revoke_dossier_exception` | `js/services/dossier.js` | 43 |
| `role_menu_get` | `js/app.js` | 325 |
| `save_glosa_template` | `js/services/finance.js` | 167 |
| `set_capturer_scope` | `js/services/claims.js` | 214 |
| `set_client_ecf` | `js/services/claims.js` | 263 |
| `set_commercial_document_status` | `js/services/crm.js` | 83 |
| `set_fee_scheme` | `js/services/finance.js` | 119 |
| `set_fee_scheme` | `js/utils/mfa-stepup.js` | 21 |
| `set_fiscal_system` | `js/services/finance.js` | 140 |
| `set_glosa_auditor` | `js/services/finance.js` | 143 |
| `set_onboarding_step` | `js/services/crm.js` | 72 |
| `set_user_active` | `js/services/admin.js` | 19 |
| `sofa_invoice_document` | `js/services/finance.js` | 108 |
| `start_arbitration` | `js/services/finance.js` | 148 |
| `start_conciliation` | `js/services/finance.js` | 144 |
| `users_overview` | `js/services/admin.js` | 54 |
| `users_roles_report` | `js/services/admin.js` | 105 |
| `validate_submission` | `js/services/submissions.js` | 76 |
| `void_sofa_invoice` | `js/services/finance.js` | 105 |
| `work_queue` | `js/services/bi.js` | 94 |


### Comprobación adicional de Agenda

En `js/services/consultorio.js:7-10`, `listAppointments` usa `appointments` directamente y filtra por `provider_id` y `appointment_date`. El catálogo del 2026-12-23 confirma que la tabla tiene `appointment_date` (date), `appointment_time` (time sin zona horaria) y `authorization_number` (text). No contiene `starts_at`, `duration_minutes`, `arrived_at` ni `authorization_code`.

Las funciones `list_appointments_day`, `list_appointments_week` y `list_waiting_room` no figuran en `public`. Tratar las respuestas de §10 de AGENDA_CONTRACT.md como decisiones de diseño pendientes de implementación. Antes de sustituir la lectura actual, acordar la zona horaria del centro, la regla para citas sin hora y la correspondencia de los campos de autorización. El contexto de navegación está en `js/utils/agenda-context.js`.
