# ETAPA 02 · Inventario de relaciones públicas para #360

Catálogo del 2026-12-26 · Migraciones del 2026-12-27 en `42c6378` · [Seguimiento de #360](https://github.com/medisofa/sofa-crm/issues/360)

El catálogo de referencia reúne 257 tablas y 46 vistas de public. Se localizaron las 257 tablas. Solo user_access_revocation_audit se encontró exclusivamente en el historial. Esta comparación estática no restablece la base ni comprueba permisos.

| Evidencia de creación | Tablas |
|---|---:|
| Sin CREATE localizado | 0 |
| CREATE en public | 1 |
| Snapshot CORE | 256 |

## Cambios de los pasos 10 a 16

- [#365](https://github.com/medisofa/sofa-crm/pull/365) incorpora las definiciones de ARS y planes que referencia patients, además de los catálogos de estados y ubicaciones.
- [#366](https://github.com/medisofa/sofa-crm/pull/366) incorpora centros, códigos de procedimiento, procedimientos, prestadores y tarifas.
- [#368](https://github.com/medisofa/sofa-crm/pull/368) incorpora ocho tablas de prestadores. Tres ya tenían definiciones históricas. Se conservan como referencia `244_agenda_centros.sql` para provider_blocks y provider_schedules y `260_calendario_medico.sql` para provider_calendar_feeds.
- [#369](https://github.com/medisofa/sofa-crm/pull/369) añade cuatro tablas de tarifas, [#370](https://github.com/medisofa/sofa-crm/pull/370) cinco de documentos y [#371](https://github.com/medisofa/sofa-crm/pull/371) seis de recepciones.
- [#372](https://github.com/medisofa/sofa-crm/pull/372) registra funciones de validación sin añadir tablas.
- [#373](https://github.com/medisofa/sofa-crm/pull/373) registra seis tablas de planes, [#375](https://github.com/medisofa/sofa-crm/pull/375) ocho de suscripciones y [#376](https://github.com/medisofa/sofa-crm/pull/376) cuatro de asignación de planes, honorarios y facturación.
- [#377](https://github.com/medisofa/sofa-crm/pull/377) aporta tres tablas adicionales y repite las definiciones de `submission_statuses`, `submissions` y `service_lines`. El inventario cuenta cada nombre una sola vez y conserva la primera referencia.
- [#378](https://github.com/medisofa/sofa-crm/pull/378) añade ocho tablas distintas y repite claim_statuses y claim_locations de #365.
- [#380](https://github.com/medisofa/sofa-crm/pull/380) añade tres tablas de pagos, [#381](https://github.com/medisofa/sofa-crm/pull/381) cuatro de servicios y [#382](https://github.com/medisofa/sofa-crm/pull/382) doce de glosas. De esas 19 tablas, `glosa_cause_catalog` ya tenía una declaración en `20261115_glosa_ai_analyze.sql`.
- #383–#389 añaden 21 tablas distintas al conjunto de snapshots de ARS, tarifas, hospitalización, catálogos médicos, habilitación y certificados SENASA. Diez ya tenían una declaración fuera de los snapshots. Las otras once no tenían una declaración localizada.

Entre #389 y #420 cambiaron 139 clasificaciones. El recuento de nombres por sí solo no demuestra que las definiciones sean compatibles.

## Cómo leer el inventario

Consulta de metadatos de solo lectura, sin filas de aplicación.

```sql
SELECT relkind, relname FROM pg_catalog.pg_class
WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')
ORDER BY relkind, relname;
```

Se buscaron sentencias CREATE TABLE al inicio de línea en los archivos SQL de supabase/migrations, excluyendo comentarios. Se prioriza el snapshot del CORE y después el primer archivo por nombre que declara el esquema public. Los nombres sin esquema requieren verificar el search_path. Este cruce textual puede omitir SQL dinámico o renombrados y contar definiciones condicionales. No demuestra que se pueda reconstruir el esquema ni que las políticas estén completas.

El primer uso literal de `.from(...)` en JS se muestra por ruta. Se localizaron 81 tablas y 30 vistas. Un guion indica ausencia de referencia literal. También existen consumidores por RPC y consultas dinámicas.

## Tablas

| Tabla | Evidencia | Archivo en supabase/migrations | Referencia JS |
|---|---|---|---|
| `access_review_items` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `access_reviews` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `activities` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | `js/services/crm.js:60` |
| `alerts` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `app_diagnostics_log` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | `js/modules/diagnostics.js:26` |
| `app_modules` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `app_settings` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/modules/entrada-mfa.js:134` |
| `appointments` | Snapshot CORE | `20270122000000_core_domain_agenda_receptions_snapshot.sql` | `js/services/clinical-dashboard.js:37` |
| `ars` | Snapshot CORE | `20261228000000_core_referential_tables_snapshot.sql` | `js/modules/senasa-certificados.js:57` |
| `ars_contact_log` | Snapshot CORE | `20270112000000_core_domain_ars_snapshot.sql` | — |
| `ars_contacts` | Snapshot CORE | `20270112000000_core_domain_ars_snapshot.sql` | — |
| `ars_plans` | Snapshot CORE | `20261228000000_core_referential_tables_snapshot.sql` | `js/services/tariffs.js:43` |
| `ars_submission_windows` | Snapshot CORE | `20270112000000_core_domain_ars_snapshot.sql` | — |
| `assistant_scopes` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | `js/services/claims.js:215` |
| `audit_log` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | `js/modules/diagnostics.js:67` |
| `backup_drills` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `bank_movements` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `bank_statements` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `capturer_scopes` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | `js/services/claims.js:212` |
| `care_modes` | Snapshot CORE | `20270122000000_core_domain_agenda_receptions_snapshot.sql` | — |
| `cash_closings` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `cie10_catalog` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `cie10_suggestion_rules` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `claim_audits` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | `js/services/claims.js:95` |
| `claim_diagnoses` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | — |
| `claim_dossier_exceptions` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | — |
| `claim_dossier_snapshots` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | — |
| `claim_duplicate_reviews` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | — |
| `claim_locations` | Snapshot CORE | `20261228000000_core_referential_tables_snapshot.sql` | `js/services/claims.js:102` |
| `claim_resubmissions` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | `js/services/claims.js:226` |
| `claim_status_history` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | `js/services/claims.js:91` |
| `claim_statuses` | Snapshot CORE | `20261228000000_core_referential_tables_snapshot.sql` | — |
| `claim_transitions` | Snapshot CORE | `20270108000000_core_domain_claim_satellites_snapshot.sql` | `js/services/claims.js:103` |
| `client_document_ars` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | `js/services/documents.js:143` |
| `client_document_reviews` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | `js/services/documents.js:124` |
| `client_storage_limits` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `clinic_departments` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `clinical_access_log` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_access_requests` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_addenda` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_attachments` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_consents` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_emergency_access` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | — |
| `clinical_import_batches` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_notes` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_orders` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_settings` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | — |
| `clinical_summaries` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `clinical_templates` | Snapshot CORE | `20270121000000_core_domain_clinical_snapshot.sql` | — |
| `collection_actions` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `collection_letter_templates` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `commercial_documents` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/crm.js:75` |
| `contacts` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/crm.js:100` |
| `data_resets` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `document_requirements` | Snapshot CORE | `20270101000000_core_domain_documents_snapshot.sql` | `js/services/submissions.js:127` |
| `document_rules` | Snapshot CORE | `20270101000000_core_domain_documents_snapshot.sql` | `js/services/dossier.js:54` |
| `document_templates` | Snapshot CORE | `20270101000000_core_domain_documents_snapshot.sql` | — |
| `document_types` | Snapshot CORE | `20270101000000_core_domain_documents_snapshot.sql` | `js/services/dossier.js:48` |
| `documents` | Snapshot CORE | `20270101000000_core_domain_documents_snapshot.sql` | `js/services/documents.js:111` |
| `dossier_params` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `dq_basic_checks` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `dq_capture_error_reasons` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `dq_nss_formats` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `dq_rules` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `ecf_client_steps` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `ecf_followup_log` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `ecf_providers` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `email_log` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `email_preferences` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `email_queue` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `email_settings` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `email_templates` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `email_topics` | Snapshot CORE | `20270119000000_core_domain_email_system_snapshot.sql` | — |
| `export_log` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | — |
| `fee_rules` | Snapshot CORE | `20270110000000_core_domain_sofa_catalogs_snapshot.sql` | — |
| `folio_counters` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `global_patients` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `glosa_appeals` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | `js/services/finance.js:40` |
| `glosa_cause_catalog` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosa_conciliation_acts` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | `js/services/finance.js:149` |
| `glosa_items` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | `js/services/claims.js:116` |
| `glosa_letter_templates` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosa_reasons` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | `js/services/finance.js:155` |
| `glosa_reconsiderations` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosa_response_templates` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosa_root_actions` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosa_status_history` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | `js/services/finance.js:41` |
| `glosa_support_requirements` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `glosas` | Snapshot CORE | `20270111000000_core_domain_glosas_snapshot.sql` | — |
| `golive_clients` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `golive_load_batches` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `golive_load_rows` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `golive_log` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `golive_step_defs` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `golive_steps` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `growth_targets` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/bi.js:103` |
| `habilitation_case_inspection_forms` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | — |
| `habilitation_case_services` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | — |
| `habilitation_cases` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | `js/services/habilitation.js:39` |
| `habilitation_fees` | Snapshot CORE | `20270116000000_core_domain_habilitation_catalogs_snapshot.sql` | — |
| `habilitation_followup_log` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | — |
| `habilitation_inspection_form_services` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | — |
| `habilitation_inspection_forms` | Snapshot CORE | `20270116000000_core_domain_habilitation_catalogs_snapshot.sql` | `js/modules/habilitation-case.js:775` |
| `habilitation_items` | Snapshot CORE | `20270117000000_core_domain_habilitation_cases_snapshot.sql` | `js/services/habilitation.js:36` |
| `habilitation_requirements` | Snapshot CORE | `20270116000000_core_domain_habilitation_catalogs_snapshot.sql` | `js/services/habilitation.js:50` |
| `habilitation_service_families` | Snapshot CORE | `20270116000000_core_domain_habilitation_catalogs_snapshot.sql` | — |
| `habilitation_services_catalog` | Snapshot CORE | `20270116000000_core_domain_habilitation_catalogs_snapshot.sql` | — |
| `health_centers` | Snapshot CORE | `20261229000000_core_domain_providers_tariffs_snapshot.sql` | `js/modules/centros.js:22` |
| `holidays` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `hospital_report_lines` | Snapshot CORE | `20270114000000_core_domain_hospitalization_snapshot.sql` | — |
| `hospital_report_log` | Snapshot CORE | `20270114000000_core_domain_hospitalization_snapshot.sql` | — |
| `hospital_reports` | Snapshot CORE | `20270114000000_core_domain_hospitalization_snapshot.sql` | — |
| `hospital_stays` | Snapshot CORE | `20270114000000_core_domain_hospitalization_snapshot.sql` | — |
| `inbox_absences` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | — |
| `inbox_assignments` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | — |
| `inbox_daily_close` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | — |
| `inbox_params` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | — |
| `intake_service_defs` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `intel_entities` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:44` |
| `intel_entity_notes` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:42` |
| `intel_guides` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:93` |
| `intel_ideas` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:54` |
| `intel_items` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:26` |
| `intel_runs` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:70` |
| `intel_sources` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | `js/services/intel.js:64` |
| `lead_users` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `leads` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/crm.js:40` |
| `leak_diagnostics` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | `js/services/crm.js:49` |
| `leak_proposals` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `legal_audit_reviews` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `legal_audit_settings` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `line_document_checks` | Snapshot CORE | `20270107000000_core_domain_submissions_claims_snapshot.sql` | `js/services/dossier.js:32` |
| `marketing_activities` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `marketing_materials` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `message_queue` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | `js/services/iter18.js:38` |
| `module_usage` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `notifications` | Snapshot CORE | `20270120000000_core_domain_inbox_notifications_snapshot.sql` | — |
| `office_reception_claims` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | `js/services/office-receptions.js:19` |
| `office_reception_lines` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | — |
| `office_receptions` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | `js/services/office-receptions.js:11` |
| `onboarding_followup_log` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `onboarding_items` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `onboarding_reviews` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `opportunities` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/crm.js:18` |
| `organization_plans` | Snapshot CORE | `20270106000000_core_domain_sofa_invoicing_snapshot.sql` | — |
| `organization_users` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/modules/usuarios.js:203` |
| `organizations` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/modules/usuarios.js:95` |
| `patient_access_log` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_global_links` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_identity_changes` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_notice_settings` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_payments` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `patient_portal_access` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_portal_links` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patient_portal_requests` | Snapshot CORE | `20270125000000_core_domain_patient_portal_snapshot.sql` | — |
| `patients` | Snapshot CORE | `20261225000000_core_clinical_complete_snapshot.sql` | `js/services/iter18.js:34` |
| `payment_allocations` | Snapshot CORE | `20270109000000_core_domain_payments_snapshot.sql` | `js/services/finance.js:78` |
| `payment_import_formats` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `payment_line_allocations` | Snapshot CORE | `20270109000000_core_domain_payments_snapshot.sql` | `js/services/claims.js:113` |
| `payment_remittance_applications` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `payment_remittance_lines` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `payment_remittances` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `payments` | Snapshot CORE | `20270109000000_core_domain_payments_snapshot.sql` | `js/services/finance.js:76` |
| `perf_func_backup` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `perf_metrics` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `perf_params` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `perf_policy_backup` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `perf_size_log` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `perf_throttle` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `period_archives` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `plan_feature_defs` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | — |
| `plan_features` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | — |
| `plan_limit_defs` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | — |
| `plan_limits` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | — |
| `plan_milestones` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | `js/services/admin.js:47` |
| `plans` | Snapshot CORE | `20270104000000_core_domain_plans_snapshot.sql` | — |
| `private_charges` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | `js/services/consultorio.js:54` |
| `private_tariffs` | Snapshot CORE | `20270130000000_core_domain_clinical_complementaria_snapshot.sql` | `js/services/consultorio.js:71` |
| `procedure_codes` | Snapshot CORE | `20261229000000_core_domain_providers_tariffs_snapshot.sql` | `js/services/catalog.js:16` |
| `procedures` | Snapshot CORE | `20261229000000_core_domain_providers_tariffs_snapshot.sql` | `js/modules/insumos.js:96` |
| `profiles` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/modules/historial-acciones.js:53` |
| `provider_ars_code_events` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_ars_codes` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | `js/services/clients.js:62` |
| `provider_blocks` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_calendar_feeds` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_centers` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_contracts` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_message_settings` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `provider_schedules` | Snapshot CORE | `20261230000000_core_domain_provider_satellites_snapshot.sql` | — |
| `providers` | Snapshot CORE | `20261229000000_core_domain_providers_tariffs_snapshot.sql` | `js/modules/provider360.js:17` |
| `quarterly_reports` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `reception_items` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | `js/services/claims.js:132` |
| `reception_scopes` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | — |
| `receptions` | Snapshot CORE | `20270102000000_core_domain_receptions_snapshot.sql` | `js/services/claims.js:121` |
| `reconciliations` | Snapshot CORE | `20270123000000_core_domain_payments_extended_snapshot.sql` | — |
| `referral_partners` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/crm.js:106` |
| `role_capabilities` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `role_menu` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `role_menu_versions` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `role_modules` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `roles` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/modules/usuarios.js:96` |
| `rpc_idempotency` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `senasa_certificate_authorizations` | Snapshot CORE | `20270118000000_core_domain_senasa_certificates_snapshot.sql` | — |
| `senasa_certificate_invoices` | Snapshot CORE | `20270118000000_core_domain_senasa_certificates_snapshot.sql` | — |
| `senasa_payment_certificates` | Snapshot CORE | `20270118000000_core_domain_senasa_certificates_snapshot.sql` | `js/modules/senasa-certificados.js:238` |
| `service_contracts` | Snapshot CORE | `20270110000000_core_domain_sofa_catalogs_snapshot.sql` | — |
| `service_installments` | Snapshot CORE | `20270110000000_core_domain_sofa_catalogs_snapshot.sql` | — |
| `service_lines` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | `js/services/claims.js:191` |
| `service_request_ars` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `service_request_events` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `service_request_services` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `service_requests` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `service_types` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | `js/services/dossier.js:51` |
| `simon_requests` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `sofa_fees` | Snapshot CORE | `20270106000000_core_domain_sofa_invoicing_snapshot.sql` | `js/services/bi.js:88` |
| `sofa_invoice_payments` | Snapshot CORE | `20270106000000_core_domain_sofa_invoicing_snapshot.sql` | `js/services/finance.js:100` |
| `sofa_invoices` | Snapshot CORE | `20270106000000_core_domain_sofa_invoicing_snapshot.sql` | `js/services/finance.js:104` |
| `sofa_service_case_events` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `sofa_service_cases` | Snapshot CORE | `20270131000000_core_domain_sofa_interno_perf_snapshot.sql` | — |
| `sofa_services` | Snapshot CORE | `20270110000000_core_domain_sofa_catalogs_snapshot.sql` | `js/modules/servicios-sofa.js:63` |
| `specialties` | Snapshot CORE | `20270122000000_core_domain_agenda_receptions_snapshot.sql` | `js/services/especialidades.js:12` |
| `specialty_care_modes` | Snapshot CORE | `20270122000000_core_domain_agenda_receptions_snapshot.sql` | — |
| `staff_client_access` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | — |
| `staff_time_entries` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `submission_status_history` | Snapshot CORE | `20270107000000_core_domain_submissions_claims_snapshot.sql` | `js/services/submissions.js:81` |
| `submission_statuses` | Snapshot CORE | `20261228000000_core_referential_tables_snapshot.sql` | — |
| `submission_transitions` | Snapshot CORE | `20270107000000_core_domain_submissions_claims_snapshot.sql` | `js/services/submissions.js:78` |
| `submissions` | Snapshot CORE | `20261224000001_core_domain_public_tables_snapshot.sql` | `js/services/claims.js:186` |
| `subscription_events` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_export_requests` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_invoice_lines` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_invoices` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_params` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_payments` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscription_volume_discounts` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `subscriptions` | Snapshot CORE | `20270105000000_core_domain_subscriptions_snapshot.sql` | — |
| `success_cases` | Snapshot CORE | `20270126000000_core_domain_crm_comercial_snapshot.sql` | — |
| `supplies` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `supply_dispatches` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `supply_movements` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `supply_usage` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | — |
| `support_view_sessions` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | `js/services/admin.js:126` |
| `tariff_discrepancies` | Snapshot CORE | `20261231000000_core_domain_tariff_satellites_snapshot.sql` | `js/services/claims.js:98` |
| `tariff_import_log` | Snapshot CORE | `20261231000000_core_domain_tariff_satellites_snapshot.sql` | — |
| `tariff_renewal_reminders` | Snapshot CORE | `20261231000000_core_domain_tariff_satellites_snapshot.sql` | — |
| `tariff_versions` | Snapshot CORE | `20261231000000_core_domain_tariff_satellites_snapshot.sql` | — |
| `tariffs` | Snapshot CORE | `20261229000000_core_domain_providers_tariffs_snapshot.sql` | `js/modules/capture-identifiers.js:29` |
| `tasks` | Snapshot CORE | `20270129000000_core_domain_ops_diarias_snapshot.sql` | `js/services/tasks.js:27` |
| `trusted_devices` | Snapshot CORE | `20261223000002_core_public_tables_snapshot.sql` | — |
| `user_access_repair_audit` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `user_access_revocation_audit` | CREATE en public | `20261029_revocacion_accesos_seleccionados.sql` | — |
| `user_admin_log` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `user_connection_days` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `user_onboarding` | Snapshot CORE | `20270127000000_core_domain_intel_golive_snapshot.sql` | — |
| `user_requests` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |
| `user_training_progress` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | `js/modules/autoentrenamiento.js:184` |
| `validation_runs` | Snapshot CORE | `20270128000000_core_domain_compliance_audit_snapshot.sql` | — |

## Vistas

| Vista | Referencia JS |
|---|---|
| `sofa_demo_client_organizations` | — |
| `sofa_real_client_organizations` | `js/services/bi.js:63` |
| `sofa_real_financial_summary` | — |
| `v_claim_dossier` | `js/services/dossier.js:18` |
| `v_claim_dossier_semaforo` | — |
| `v_claim_milestones` | — |
| `v_claims` | `js/services/claims.js:134` |
| `v_client_360` | `js/services/clients.js:17` |
| `v_collection_days` | — |
| `v_contract_tariffs` | `js/services/claims.js:152` |
| `v_ecf_readiness` | `js/services/claims.js:265` |
| `v_encounter_family` | `js/services/consultorio.js:284` |
| `v_encounter_feed` | `js/services/consultorio.js:141` |
| `v_fee_summary` | `js/services/bi.js:99` |
| `v_financial_events` | — |
| `v_glosa_pareto` | `js/services/finance.js:34` |
| `v_glosa_template_stats` | `js/services/finance.js:150` |
| `v_glosas` | `js/services/finance.js:21` |
| `v_growth_monthly` | — |
| `v_growth_monthly_real` | — |
| `v_habilitation_case_forms` | `js/services/habilitation.js:83` |
| `v_habilitation_case_services` | `js/services/habilitation.js:74` |
| `v_habilitation_cases` | `js/services/habilitation.js:25` |
| `v_habilitation_services_catalog` | `js/services/habilitation.js:71` |
| `v_intel_entities` | `js/services/intel.js:34` |
| `v_intel_items` | `js/services/intel.js:11` |
| `v_line_checklist` | `js/services/submissions.js:99` |
| `v_mrr` | — |
| `v_mrr_real` | — |
| `v_opportunities` | `js/services/crm.js:17` |
| `v_payments` | `js/services/finance.js:58` |
| `v_pipeline` | — |
| `v_referral_stats` | `js/services/crm.js:105` |
| `v_service_catalog` | `js/services/claims.js:37` |
| `v_service_contracts` | `js/services/finance.js:121` |
| `v_service_mix` | — |
| `v_sofa_invoices` | `js/services/finance.js:85` |
| `v_staff` | `js/services/crm.js:114` |
| `v_stage_times` | — |
| `v_stage_times_real` | — |
| `v_submission_balance` | — |
| `v_submission_checklist` | — |
| `v_submissions` | `js/modules/documents.js:23` |
| `v_tariff_gaps` | `js/services/tariffs.js:21` |
| `v_tariffs_current` | `js/services/tariffs.js:9` |
| `v_tasks` | `js/services/tasks.js:15` |
