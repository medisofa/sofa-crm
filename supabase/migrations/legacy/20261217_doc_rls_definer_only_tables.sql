-- ============================================================================
-- doc(rls): documentar las 107 tablas DEFINER-only con COMMENT ON TABLE
-- aplicada-primero: ya aplicado en producción (2026-12-17) vía mcp__Supabase__apply_migration
-- ============================================================================
--
-- Verificación empírica (Bash):
--   grep -rE "\.from\(['\"]<tabla>['\"]" js/ supabase/functions/
--   → 0 ocurrencias para las 107 tablas en cuestión.
--
-- Todas las tablas con `rls_enabled_no_policy` (INFO del advisor) son
-- accedidas exclusivamente a través de funciones SECURITY DEFINER con sus
-- propias guardas de rol (app.can(), app.is_staff(), app.role_for_org(),
-- app.capturer_*(), app.pm_require(), app.recon_role(), app.can_clinical()).
--
-- Esta migración NO cambia la semántica: solo añade `COMMENT ON TABLE` a
-- cada una explicando por qué RLS está enabled sin policy, para que un dev
-- futuro no intente «arreglar» el advisor añadiendo una policy abierta por
-- error. La agrupación temática queda en la descripción de cada comentario.
--
-- El advisor seguirá reportando las 107 como INFO (no WARN/ERROR), pero
-- ahora el motivo está en el esquema mismo, no solo en el CLAUDE.md.
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-17).
-- Verificación post-apply: 107/107 tablas con comment que empieza con [rls: DEFINER-only].
-- ============================================================================

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

comment on table public.clinical_access_log is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_access_requests is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_addenda is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_attachments is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_consents is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_emergency_access is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_import_batches is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_notes is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_orders is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_settings is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.clinical_summaries is '[rls: DEFINER-only] Expediente clínico. Acceso vía RPCs clinical_* con guardas app.can_clinical() y app.role_for_org(). RLS enabled sin policy es intencional (defensa en profundidad: aún si una RPC se escribiera mal, la tabla no se expone directamente).';
comment on table public.email_log is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.email_preferences is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.email_queue is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.email_settings is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.email_templates is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.email_topics is '[rls: DEFINER-only] Sistema de correos SOFA. Acceso vía RPCs email_* + Edge Function `enviar-correos`. RLS enabled sin policy es intencional (contiene templates y cola con datos cross-org).';
comment on table public.subscription_events is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_export_requests is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_invoice_lines is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_invoices is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_params is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_payments is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscription_volume_discounts is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.subscriptions is '[rls: DEFINER-only] Facturación SOFA (suscripciones ARS en pesos). Acceso vía RPCs subscription_* con guarda app.is_staff(). RLS enabled sin policy es intencional; datos financieros entre organizaciones.';
comment on table public.golive_clients is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.golive_load_batches is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.golive_load_rows is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.golive_log is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.golive_step_defs is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.golive_steps is '[rls: DEFINER-only] Pipeline de implementación (go-live). Acceso vía RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';
comment on table public.plan_feature_defs is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.plan_features is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.plan_limit_defs is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.plan_limits is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.plans is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.organization_plans is '[rls: DEFINER-only] Planes comerciales y sus límites/features. Acceso vía RPCs plan_* + organization_plans. Edición solo super_admin. RLS enabled sin policy es intencional.';
comment on table public.glosa_letter_templates is '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raíces, requisitos). Acceso vía RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';
comment on table public.glosa_reconsiderations is '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raíces, requisitos). Acceso vía RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';
comment on table public.glosa_root_actions is '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raíces, requisitos). Acceso vía RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';
comment on table public.glosa_support_requirements is '[rls: DEFINER-only] Glosas (reconsideraciones, templates, raíces, requisitos). Acceso vía RPCs glosa_* y recon_* con guarda app.recon_role(). RLS enabled sin policy es intencional.';
comment on table public.service_request_ars is '[rls: DEFINER-only] Portal público de solicitudes de servicio. Acceso vía RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';
comment on table public.service_request_events is '[rls: DEFINER-only] Portal público de solicitudes de servicio. Acceso vía RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';
comment on table public.service_request_services is '[rls: DEFINER-only] Portal público de solicitudes de servicio. Acceso vía RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';
comment on table public.patient_portal_access is '[rls: DEFINER-only] Portal de pacientes. Acceso vía RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';
comment on table public.patient_portal_links is '[rls: DEFINER-only] Portal de pacientes. Acceso vía RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';
comment on table public.patient_portal_requests is '[rls: DEFINER-only] Portal de pacientes. Acceso vía RPCs portal_* con token anon. RLS enabled sin policy es intencional (token-gated access).';
comment on table public.inbox_absences is '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso vía RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';
comment on table public.inbox_assignments is '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso vía RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';
comment on table public.inbox_daily_close is '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso vía RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';
comment on table public.inbox_params is '[rls: DEFINER-only] Inbox de staff SOFA (asignaciones, ausencias, cierre diario, params). Acceso vía RPCs inbox_* con guarda app.is_staff(). RLS enabled sin policy es intencional.';
comment on table public.access_review_items is '[rls: DEFINER-only] Auditoría de accesos y revisiones trimestrales. Acceso vía RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorización).';
comment on table public.access_reviews is '[rls: DEFINER-only] Auditoría de accesos y revisiones trimestrales. Acceso vía RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorización).';
comment on table public.user_access_repair_audit is '[rls: DEFINER-only] Auditoría de accesos y revisiones trimestrales. Acceso vía RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorización).';
comment on table public.user_access_revocation_audit is '[rls: DEFINER-only] Auditoría de accesos y revisiones trimestrales. Acceso vía RPCs access_review_*, admin_access_revoke_*, admin_repair_user_access. RLS enabled sin policy es intencional (datos sensibles de autorización).';
comment on table public.onboarding_followup_log is '[rls: DEFINER-only] Onboarding (log de seguimientos y reviews). Acceso vía RPCs onboarding_*. RLS enabled sin policy es intencional.';
comment on table public.onboarding_reviews is '[rls: DEFINER-only] Onboarding (log de seguimientos y reviews). Acceso vía RPCs onboarding_*. RLS enabled sin policy es intencional.';
comment on table public.ecf_client_steps is '[rls: DEFINER-only] eCF (facturación electrónica fiscal). Acceso vía RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';
comment on table public.ecf_followup_log is '[rls: DEFINER-only] eCF (facturación electrónica fiscal). Acceso vía RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';
comment on table public.ecf_providers is '[rls: DEFINER-only] eCF (facturación electrónica fiscal). Acceso vía RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';
comment on table public.dq_basic_checks is '[rls: DEFINER-only] Catálogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso vía RPCs dq_*. Edición super_admin. RLS enabled sin policy es intencional.';
comment on table public.dq_capture_error_reasons is '[rls: DEFINER-only] Catálogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso vía RPCs dq_*. Edición super_admin. RLS enabled sin policy es intencional.';
comment on table public.dq_nss_formats is '[rls: DEFINER-only] Catálogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso vía RPCs dq_*. Edición super_admin. RLS enabled sin policy es intencional.';
comment on table public.dq_rules is '[rls: DEFINER-only] Catálogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso vía RPCs dq_*. Edición super_admin. RLS enabled sin policy es intencional.';
comment on table public.hospital_report_lines is '[rls: DEFINER-only] Hospitalización (líneas de reporte, estancias). Acceso vía RPCs hospital_*. RLS enabled sin policy es intencional.';
comment on table public.hospital_stays is '[rls: DEFINER-only] Hospitalización (líneas de reporte, estancias). Acceso vía RPCs hospital_*. RLS enabled sin policy es intencional.';
comment on table public.supplies is '[rls: DEFINER-only] Insumos (catálogo, despachos, movimientos, uso). Acceso vía RPCs supply_*. RLS enabled sin policy es intencional.';
comment on table public.supply_dispatches is '[rls: DEFINER-only] Insumos (catálogo, despachos, movimientos, uso). Acceso vía RPCs supply_*. RLS enabled sin policy es intencional.';
comment on table public.supply_movements is '[rls: DEFINER-only] Insumos (catálogo, despachos, movimientos, uso). Acceso vía RPCs supply_*. RLS enabled sin policy es intencional.';
comment on table public.supply_usage is '[rls: DEFINER-only] Insumos (catálogo, despachos, movimientos, uso). Acceso vía RPCs supply_*. RLS enabled sin policy es intencional.';
comment on table public.tariff_renewal_reminders is '[rls: DEFINER-only] Tarifas (versiones, recordatorios de renovación). Acceso vía RPCs tariff_* + triggers. RLS enabled sin policy es intencional.';
comment on table public.tariff_versions is '[rls: DEFINER-only] Tarifas (versiones, recordatorios de renovación). Acceso vía RPCs tariff_* + triggers. RLS enabled sin policy es intencional.';
comment on table public.perf_func_backup is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.perf_metrics is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.perf_params is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.perf_policy_backup is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.perf_size_log is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.perf_throttle is '[rls: DEFINER-only] Herramientas internas de performance (métricas, params, throttle, size log, backups de funciones/policies). Acceso vía RPCs perf_* y jobs internos. RLS enabled sin policy es intencional.';
comment on table public.legal_audit_reviews is '[rls: DEFINER-only] Auditoría legal (reviews, settings). Acceso vía RPCs legal_audit_*. RLS enabled sin policy es intencional.';
comment on table public.legal_audit_settings is '[rls: DEFINER-only] Auditoría legal (reviews, settings). Acceso vía RPCs legal_audit_*. RLS enabled sin policy es intencional.';
comment on table public.collection_actions is '[rls: DEFINER-only] Cobros (acciones de cobro, templates de cartas). Acceso vía RPCs collection_*. RLS enabled sin policy es intencional.';
comment on table public.collection_letter_templates is '[rls: DEFINER-only] Cobros (acciones de cobro, templates de cartas). Acceso vía RPCs collection_*. RLS enabled sin policy es intencional.';
comment on table public.ars_contacts is '[rls: DEFINER-only] Contactos de ARS (directorio). Acceso vía RPCs ars_contact_*. Edición staff; lectura por médicos de la org vía ars_contacts_overview. RLS enabled sin policy es intencional.';
comment on table public.clinic_departments is '[rls: DEFINER-only] Departamentos de clínica. Acceso vía RPCs clinic_departments_*. RLS enabled sin policy es intencional.';
comment on table public.dossier_params is '[rls: DEFINER-only] Parámetros globales de expediente (dossier). Acceso vía RPCs. RLS enabled sin policy es intencional.';
comment on table public.folio_counters is '[rls: DEFINER-only] Contadores atómicos de folio por organización. Acceso vía RPCs folio_* con SELECT ... FOR UPDATE. RLS enabled sin policy es intencional (concurrencia controlada).';
comment on table public.global_patients is '[rls: DEFINER-only] Pacientes globales (identidad cross-org). Acceso vía RPCs global_patient_* + attach_global_patient. RLS enabled sin policy es intencional (datos PII cross-org).';
comment on table public.holidays is '[rls: DEFINER-only] Días feriados RD. Acceso vía RPCs holidays_* y app.is_business_day(). RLS enabled sin policy es intencional (edición super_admin).';
comment on table public.patient_payments is '[rls: DEFINER-only] Pagos de pacientes (en efectivo, directo al médico). Acceso vía RPCs patient_payment_*. RLS enabled sin policy es intencional (dinero, exige MFA fresh).';
comment on table public.patient_notice_settings is '[rls: DEFINER-only] Configuración de avisos a pacientes por org. Acceso vía RPCs. RLS enabled sin policy es intencional.';
comment on table public.patient_global_links is '[rls: DEFINER-only] Links entre paciente de la org y paciente global. Acceso vía RPCs global_patient_*. RLS enabled sin policy es intencional.';
comment on table public.patient_identity_changes is '[rls: DEFINER-only] Cambios de identidad de paciente (auditoría). Acceso vía RPCs. RLS enabled sin policy es intencional.';
comment on table public.period_archives is '[rls: DEFINER-only] Archivado de periodos facturados. Acceso vía RPCs archive_period/archive_periods_until/archives_list. RLS enabled sin policy es intencional.';
comment on table public.provider_calendar_feeds is '[rls: DEFINER-only] Feeds iCal del médico. Acceso vía RPCs + token por URL. RLS enabled sin policy es intencional.';
comment on table public.quarterly_reports is '[rls: DEFINER-only] Reportes trimestrales. Acceso vía RPCs quarterly_report_*. RLS enabled sin policy es intencional.';
comment on table public.sofa_service_cases is '[rls: DEFINER-only] Casos del servicio de soporte SOFA. Acceso vía RPCs sofa_service_case_*. RLS enabled sin policy es intencional.';
comment on table public.sofa_service_case_events is '[rls: DEFINER-only] Eventos de casos del servicio SOFA. Acceso vía RPCs sofa_service_case_event_*. RLS enabled sin policy es intencional.';
comment on table public.staff_time_entries is '[rls: DEFINER-only] Horas trabajadas por staff. Acceso vía RPCs staff_time_entry_*. RLS enabled sin policy es intencional.';
comment on table public.success_cases is '[rls: DEFINER-only] Casos de éxito (marketing). Acceso vía RPCs. RLS enabled sin policy es intencional.';
comment on table public.user_connection_days is '[rls: DEFINER-only] Métrica de días de conexión por user. Acceso vía RPCs + triggers. RLS enabled sin policy es intencional.';
comment on table public.backup_drills is '[rls: DEFINER-only] Simulacros de backup (QA). Acceso vía RPCs backup_drill_*. RLS enabled sin policy es intencional.';
comment on table public.leak_proposals is '[rls: DEFINER-only] Propuestas de hardening de RLS (herramienta interna). Acceso vía RPCs leak_*. RLS enabled sin policy es intencional.';
comment on table public.claim_dossier_snapshots is '[rls: DEFINER-only] Snapshots de dossier de reclamación. Acceso vía RPCs dossier_*. RLS enabled sin policy es intencional.';
comment on table public.module_usage is '[rls: DEFINER-only] Métricas de uso de módulos. Acceso vía RPCs. RLS enabled sin policy es intencional.';
comment on table public.export_log is '[rls: DEFINER-only] Log de exportaciones. Acceso vía RPCs export_*. RLS enabled sin policy es intencional (auditoría).';
comment on table public.client_storage_limits is '[rls: DEFINER-only] Límites de storage por cliente. Acceso vía RPCs + triggers de documents. RLS enabled sin policy es intencional.';
comment on table public.habilitation_followup_log is '[rls: DEFINER-only] Log de seguimientos de habilitación. Acceso vía RPC habilitation_followup_*. RLS enabled sin policy es intencional.';

commit;
