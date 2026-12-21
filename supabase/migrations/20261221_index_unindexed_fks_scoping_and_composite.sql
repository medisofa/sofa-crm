-- ya aplicado en producción (2026-12-21)
--
-- Indexa 137 foreign keys sin índice para cerrar la mayor parte del advisor
-- `unindexed_foreign_keys`. Son 113 índices single-column sobre FKs de
-- scoping (org/provider/ARS/patient/submission/service_line/payment/glosa/…)
-- y 24 índices composite `(entity_id, organization_id)` sobre FKs
-- multi-tenant (glosa_items, payment_remittance_lines, service_lines,
-- submissions, documents, etc.).
--
-- Scope: cierra el advisor de 232 → 70 (−162). Los 70 restantes son
-- intencionales:
--   · 68 FKs `*_by` de auditoría (created_by, updated_by, signed_by,
--     revoked_by, done_by, completed_by, started_by, …): bajo valor a
--     indexar; se consultan rara vez y generan overhead en escritura.
--   · 2 FKs `topic` (email_queue.topic, email_preferences.topic) hacia
--     catálogos minúsculos con menos de ~20 filas.
--
-- Todos los índices se crean con `IF NOT EXISTS`, así que la migración es
-- idempotente. Tamaño actual de las tablas: máximo 2,160 filas
-- (perf_metrics), la mayoría a 0 (pre-producción), por lo que la creación
-- es instantánea y sin bloqueos sensibles.

begin;

create index if not exists idx_app_diagnostics_log_user_id on public.app_diagnostics_log (user_id);
create index if not exists idx_ars_contact_log_contact_id on public.ars_contact_log (contact_id);
create index if not exists idx_assistant_scopes_organization_id on public.assistant_scopes (organization_id);
create index if not exists idx_assistant_scopes_provider_id on public.assistant_scopes (provider_id);
create index if not exists idx_bank_movements_ars_guess on public.bank_movements (ars_guess);
create index if not exists idx_bank_movements_statement_id on public.bank_movements (statement_id);
create index if not exists idx_bank_statements_organization_id on public.bank_statements (organization_id);
create index if not exists idx_capturer_scopes_center_id on public.capturer_scopes (center_id);
create index if not exists idx_claim_audits_service_line_id_organization_id on public.claim_audits (service_line_id, organization_id);
create index if not exists idx_claim_diagnoses_note_id on public.claim_diagnoses (note_id);
create index if not exists idx_claim_diagnoses_organization_id on public.claim_diagnoses (organization_id);
create index if not exists idx_claim_dossier_snapshots_ars_id on public.claim_dossier_snapshots (ars_id);
create index if not exists idx_claim_duplicate_reviews_line_b on public.claim_duplicate_reviews (line_b);
create index if not exists idx_claim_duplicate_reviews_organization_id on public.claim_duplicate_reviews (organization_id);
create index if not exists idx_client_document_ars_ars_id on public.client_document_ars (ars_id);
create index if not exists idx_clinical_access_requests_organization_id on public.clinical_access_requests (organization_id);
create index if not exists idx_clinical_addenda_organization_id on public.clinical_addenda (organization_id);
create index if not exists idx_clinical_attachments_organization_id on public.clinical_attachments (organization_id);
create index if not exists idx_clinical_consents_organization_id on public.clinical_consents (organization_id);
create index if not exists idx_clinical_emergency_access_organization_id on public.clinical_emergency_access (organization_id);
create index if not exists idx_clinical_import_batches_organization_id on public.clinical_import_batches (organization_id);
create index if not exists idx_clinical_notes_appointment_id on public.clinical_notes (appointment_id);
create index if not exists idx_clinical_notes_author_id on public.clinical_notes (author_id);
create index if not exists idx_clinical_notes_import_batch_id on public.clinical_notes (import_batch_id);
create index if not exists idx_clinical_notes_provider_id on public.clinical_notes (provider_id);
create index if not exists idx_clinical_notes_template_code on public.clinical_notes (template_code);
create index if not exists idx_clinical_orders_note_id on public.clinical_orders (note_id);
create index if not exists idx_clinical_orders_organization_id on public.clinical_orders (organization_id);
create index if not exists idx_clinical_summaries_organization_id on public.clinical_summaries (organization_id);
create index if not exists idx_collection_actions_ars_id on public.collection_actions (ars_id);
create index if not exists idx_documents_service_line_id_organization_id on public.documents (service_line_id, organization_id);
create index if not exists idx_dq_nss_formats_ars_id on public.dq_nss_formats (ars_id);
create index if not exists idx_dq_rules_ars_id on public.dq_rules (ars_id);
create index if not exists idx_dq_rules_procedure_id on public.dq_rules (procedure_id);
create index if not exists idx_email_queue_organization_id on public.email_queue (organization_id);
create index if not exists idx_global_patients_ars_id on public.global_patients (ars_id);
create index if not exists idx_glosa_appeals_glosa_id_organization_id on public.glosa_appeals (glosa_id, organization_id);
create index if not exists idx_glosa_items_glosa_id_organization_id on public.glosa_items (glosa_id, organization_id);
create index if not exists idx_glosa_items_service_line_id_organization_id on public.glosa_items (service_line_id, organization_id);
create index if not exists idx_glosa_letter_templates_ars_id on public.glosa_letter_templates (ars_id);
create index if not exists idx_glosa_letter_templates_reason_code on public.glosa_letter_templates (reason_code);
create index if not exists idx_glosa_reconsiderations_appeal_id on public.glosa_reconsiderations (appeal_id);
create index if not exists idx_glosa_reconsiderations_glosa_id_organization_id on public.glosa_reconsiderations (glosa_id, organization_id);
create index if not exists idx_glosa_reconsiderations_reason_code on public.glosa_reconsiderations (reason_code);
create index if not exists idx_glosa_reconsiderations_template_id on public.glosa_reconsiderations (template_id);
create index if not exists idx_glosa_root_actions_ars_id on public.glosa_root_actions (ars_id);
create index if not exists idx_glosa_root_actions_organization_id on public.glosa_root_actions (organization_id);
create index if not exists idx_glosa_root_actions_owner_id on public.glosa_root_actions (owner_id);
create index if not exists idx_glosa_root_actions_provider_id on public.glosa_root_actions (provider_id);
create index if not exists idx_glosa_root_actions_reason_code on public.glosa_root_actions (reason_code);
create index if not exists idx_glosa_status_history_glosa_id_organization_id on public.glosa_status_history (glosa_id, organization_id);
create index if not exists idx_glosa_support_requirements_document_type_code on public.glosa_support_requirements (document_type_code);
create index if not exists idx_glosa_support_requirements_reason_code on public.glosa_support_requirements (reason_code);
create index if not exists idx_glosas_submission_id_organization_id on public.glosas (submission_id, organization_id);
create index if not exists idx_golive_load_batches_provider_id on public.golive_load_batches (provider_id);
create index if not exists idx_golive_steps_step_code on public.golive_steps (step_code);
create index if not exists idx_habilitation_case_inspection_forms_document_id on public.habilitation_case_inspection_forms (document_id);
create index if not exists idx_habilitation_case_inspection_forms_form_id on public.habilitation_case_inspection_forms (form_id);
create index if not exists idx_habilitation_case_services_service_id on public.habilitation_case_services (service_id);
create index if not exists idx_hospital_report_lines_procedure_id on public.hospital_report_lines (procedure_id);
create index if not exists idx_hospital_reports_ars_id on public.hospital_reports (ars_id);
create index if not exists idx_inbox_daily_close_operator_id on public.inbox_daily_close (operator_id);
create index if not exists idx_inbox_daily_close_organization_id on public.inbox_daily_close (organization_id);
create index if not exists idx_intake_service_defs_opportunity_service on public.intake_service_defs (opportunity_service);
create index if not exists idx_leads_referred_by_org on public.leads (referred_by_org);
create index if not exists idx_leak_proposals_diagnostic_id on public.leak_proposals (diagnostic_id);
create index if not exists idx_leak_proposals_lead_id on public.leak_proposals (lead_id);
create index if not exists idx_legal_audit_reviews_provider_id on public.legal_audit_reviews (provider_id);
create index if not exists idx_line_document_checks_service_line_id_organization_id on public.line_document_checks (service_line_id, organization_id);
create index if not exists idx_module_usage_module_code on public.module_usage (module_code);
create index if not exists idx_onboarding_reviews_organization_id on public.onboarding_reviews (organization_id);
create index if not exists idx_organization_plans_plan_code on public.organization_plans (plan_code);
create index if not exists idx_patient_global_links_organization_id on public.patient_global_links (organization_id);
create index if not exists idx_patient_identity_changes_global_patient_id on public.patient_identity_changes (global_patient_id);
create index if not exists idx_patient_identity_changes_organization_id on public.patient_identity_changes (organization_id);
create index if not exists idx_patient_identity_changes_patient_id on public.patient_identity_changes (patient_id);
create index if not exists idx_patient_portal_links_organization_id on public.patient_portal_links (organization_id);
create index if not exists idx_patient_portal_requests_appointment_id on public.patient_portal_requests (appointment_id);
create index if not exists idx_patient_portal_requests_link_id on public.patient_portal_requests (link_id);
create index if not exists idx_patient_portal_requests_patient_id on public.patient_portal_requests (patient_id);
create index if not exists idx_payment_allocations_payment_id_organization_id on public.payment_allocations (payment_id, organization_id);
create index if not exists idx_payment_allocations_submission_id_organization_id on public.payment_allocations (submission_id, organization_id);
create index if not exists idx_payment_import_formats_ars_id on public.payment_import_formats (ars_id);
create index if not exists idx_payment_line_allocations_service_line_id_organization_id on public.payment_line_allocations (service_line_id, organization_id);
create index if not exists idx_payment_remittance_applications_organization_id on public.payment_remittance_applications (organization_id);
create index if not exists idx_payment_remittance_applications_payment_id on public.payment_remittance_applications (payment_id);
create index if not exists idx_payment_remittance_applications_remittance_id_organization_id on public.payment_remittance_applications (remittance_id, organization_id);
create index if not exists idx_payment_remittance_lines_ars_id on public.payment_remittance_lines (ars_id);
create index if not exists idx_payment_remittance_lines_glosa_id on public.payment_remittance_lines (glosa_id);
create index if not exists idx_payment_remittance_lines_payment_id on public.payment_remittance_lines (payment_id);
create index if not exists idx_payment_remittance_lines_remittance_id_organization_id on public.payment_remittance_lines (remittance_id, organization_id);
create index if not exists idx_payment_remittance_lines_submission_id on public.payment_remittance_lines (submission_id);
create index if not exists idx_payment_remittances_ars_id on public.payment_remittances (ars_id);
create index if not exists idx_payment_remittances_format_id on public.payment_remittances (format_id);
create index if not exists idx_perf_metrics_operator_id on public.perf_metrics (operator_id);
create index if not exists idx_plan_features_feature_code on public.plan_features (feature_code);
create index if not exists idx_plan_limits_limit_code on public.plan_limits (limit_code);
create index if not exists idx_provider_ars_code_events_organization_id on public.provider_ars_code_events (organization_id);
create index if not exists idx_provider_ars_codes_provider_id_organization_id on public.provider_ars_codes (provider_id, organization_id);
create index if not exists idx_provider_blocks_organization_id on public.provider_blocks (organization_id);
create index if not exists idx_provider_calendar_feeds_organization_id on public.provider_calendar_feeds (organization_id);
create index if not exists idx_provider_schedules_center_id on public.provider_schedules (center_id);
create index if not exists idx_provider_schedules_organization_id on public.provider_schedules (organization_id);
create index if not exists idx_providers_department_id on public.providers (department_id);
create index if not exists idx_providers_specialty_code on public.providers (specialty_code);
create index if not exists idx_providers_user_id on public.providers (user_id);
create index if not exists idx_reception_items_service_line_id_organization_id on public.reception_items (service_line_id, organization_id);
create index if not exists idx_reception_scopes_center_id on public.reception_scopes (center_id);
create index if not exists idx_reception_scopes_organization_id on public.reception_scopes (organization_id);
create index if not exists idx_role_menu_role_code on public.role_menu (role_code);
create index if not exists idx_role_menu_versions_role_code on public.role_menu_versions (role_code);
create index if not exists idx_role_modules_module_code on public.role_modules (module_code);
create index if not exists idx_senasa_certificate_authorizations_service_line_id on public.senasa_certificate_authorizations (service_line_id);
create index if not exists idx_senasa_certificate_invoices_certificate_id on public.senasa_certificate_invoices (certificate_id);
create index if not exists idx_senasa_payment_certificates_ars_id on public.senasa_payment_certificates (ars_id);
create index if not exists idx_senasa_payment_certificates_provider_id on public.senasa_payment_certificates (provider_id);
create index if not exists idx_service_lines_submission_id_organization_id on public.service_lines (submission_id, organization_id);
create index if not exists idx_service_request_ars_ars_id on public.service_request_ars (ars_id);
create index if not exists idx_service_request_services_code on public.service_request_services (code);
create index if not exists idx_service_requests_operator_id on public.service_requests (operator_id);
create index if not exists idx_simon_requests_ars_id on public.simon_requests (ars_id);
create index if not exists idx_simon_requests_patient_id on public.simon_requests (patient_id);
create index if not exists idx_simon_requests_procedure_id on public.simon_requests (procedure_id);
create index if not exists idx_simon_requests_provider_id on public.simon_requests (provider_id);
create index if not exists idx_simon_requests_service_line_id on public.simon_requests (service_line_id);
create index if not exists idx_sofa_fees_sofa_invoice_id_organization_id on public.sofa_fees (sofa_invoice_id, organization_id);
create index if not exists idx_sofa_invoice_payments_sofa_invoice_id_organization_id on public.sofa_invoice_payments (sofa_invoice_id, organization_id);
create index if not exists idx_sofa_service_cases_ars_id on public.sofa_service_cases (ars_id);
create index if not exists idx_sofa_service_cases_owner_id on public.sofa_service_cases (owner_id);
create index if not exists idx_sofa_service_cases_plan_id on public.sofa_service_cases (plan_id);
create index if not exists idx_sofa_service_cases_provider_id on public.sofa_service_cases (provider_id);
create index if not exists idx_sofa_service_cases_service_code on public.sofa_service_cases (service_code);
create index if not exists idx_specialties_template_code on public.specialties (template_code);
create index if not exists idx_specialty_care_modes_care_mode on public.specialty_care_modes (care_mode);
create index if not exists idx_staff_time_entries_user_id on public.staff_time_entries (user_id);
create index if not exists idx_submission_status_history_submission_id_organization_id on public.submission_status_history (submission_id, organization_id);
create index if not exists idx_submissions_provider_id_organization_id on public.submissions (provider_id, organization_id);
create index if not exists idx_submissions_reception_id_organization_id on public.submissions (reception_id, organization_id);
create index if not exists idx_subscription_events_subscription_id on public.subscription_events (subscription_id);
create index if not exists idx_subscription_payments_organization_id on public.subscription_payments (organization_id);
create index if not exists idx_subscriptions_pending_plan_code on public.subscriptions (pending_plan_code);
create index if not exists idx_success_cases_organization_id on public.success_cases (organization_id);
create index if not exists idx_supplies_procedure_id on public.supplies (procedure_id);
create index if not exists idx_supply_dispatches_supply_id on public.supply_dispatches (supply_id);
create index if not exists idx_supply_usage_provider_id on public.supply_usage (provider_id);
create index if not exists idx_supply_usage_service_line_id on public.supply_usage (service_line_id);
create index if not exists idx_supply_usage_supply_id on public.supply_usage (supply_id);
create index if not exists idx_support_view_sessions_actor_id on public.support_view_sessions (actor_id);
create index if not exists idx_support_view_sessions_target_org_id on public.support_view_sessions (target_org_id);
create index if not exists idx_support_view_sessions_target_user_id on public.support_view_sessions (target_user_id);
create index if not exists idx_tariff_discrepancies_service_line_id_organization_id on public.tariff_discrepancies (service_line_id, organization_id);
create index if not exists idx_tariff_import_log_ars_id on public.tariff_import_log (ars_id);
create index if not exists idx_tariff_import_log_plan_id on public.tariff_import_log (plan_id);
create index if not exists idx_tariff_import_log_provider_id on public.tariff_import_log (provider_id);
create index if not exists idx_tariff_renewal_reminders_ars_id on public.tariff_renewal_reminders (ars_id);
create index if not exists idx_tariff_renewal_reminders_provider_id on public.tariff_renewal_reminders (provider_id);
create index if not exists idx_tariff_versions_organization_id on public.tariff_versions (organization_id);
create index if not exists idx_tariff_versions_plan_id on public.tariff_versions (plan_id);
create index if not exists idx_tariff_versions_provider_id on public.tariff_versions (provider_id);
create index if not exists idx_user_requests_role_code on public.user_requests (role_code);
create index if not exists idx_user_training_progress_role_code on public.user_training_progress (role_code);
create index if not exists idx_validation_runs_submission_id_organization_id on public.validation_runs (submission_id, organization_id);

commit;
