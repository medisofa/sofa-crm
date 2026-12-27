# DATABASE_SCHEMA — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Mapa del esquema físico de producción al 2026-12-22. Fuente: Supabase `bpwjhgpzhzhiocoxrvzq`.

---

## 1. Schemas en uso

| Schema | Rol | Tablas | Vistas | Funciones | Políticas RLS |
|---|---|---:|---:|---:|---:|
| `public` | Datos de aplicación accesibles al frontend vía PostgREST | 257 | 46 | 668 | 375 |
| `app` | Helpers internos (QA, patches, control de sesión, auditoría) | 22 | 0 | 618 | 10 |
| `auth` | Gestionado por Supabase Auth (no tocar) | — | — | — | — |
| `storage` | Gestionado por Supabase Storage (no tocar) | — | — | — | — |
| `cron` | Extensión `pg_cron` (32 jobs activos) | — | — | — | — |

## 2. Dominios funcionales identificados en `public`

Los apartados 2.1 y 2.2 recogen estimaciones históricas. Para la clasificación actual, ver §2.3.

### 2.1 Dominios con cobertura clara

#### Organizaciones (3 tablas)
- `organizations`
- `organization_users`
- `organization_* ` (settings, invites, etc.)

→ RLS crítica: **toda otra tabla con `organization_id` depende de este dominio para aislamiento multi-tenant**.

#### Pacientes (9 tablas)
Ejemplos: `patients`, `patient_contacts`, `patient_history`, `patient_tags`, etc.

#### Proveedores y servicios (22 tablas)
Incluye `providers`, `services`, `tariffs`, `tariff_*`, `service_*`.

#### Reclamaciones y radicación (14 tablas)
Incluye `claims`, `claim_*`, `radicacion_*`, `submission_*`.

#### Facturación y pagos (13 tablas)
Incluye `payments`, `honorarios_*`, `invoice_*`, `sofa_*` (suscripciones, cuotas de plataforma SOFA).

#### ARS (5 tablas)
Catálogos y configuración de aseguradoras.

#### Hospital (4 tablas)
Admisiones, hospitalización, equipo médico.

#### Comunicaciones (11 tablas)
`email_*`, `notif_*`, `inbox_*` (bandeja de correo entrante), templates.

#### Auth/User (7 tablas)
Suele coexistir con `auth.users`. Tablas `public.user_*` son perfiles extendidos.

#### Audit/Logs (14 tablas)
`*_audit_log`, `audit_*`, varios `_log`. Convención no uniforme — oportunidad de estandarización.

### 2.2 Dominios menores

| Dominio | Tablas |
|---|---:|
| QA / tests | ⚠️ 0 bajo este prefijo, pero existen `qa_*` en schema `app` (ver §3) |
| Break-glass / Support view | 1 (`support_view_sessions`) |
| Appointments | 1 (?) — posible subconteo, ya que probablemente estén bajo `citas_*` |
| Tasks | 1 |

### 2.3 Clasificación de las tablas públicas

El 2026-12-23, `pg_catalog.pg_tables` devolvió 257 nombres de `public`. El recuento independiente en `pg_class` confirmó 257 tablas ordinarias y 46 vistas, 303 objetos en total. Las vistas quedan fuera del inventario de tablas.

El inventario anterior agrupaba 152 tablas en `other` sin enumerarlas ni conservar la regla exacta. Para cubrirlas se clasifica el conjunto completo. Las categorías son propuestas por función predominante según el nombre y los dominios documentados. Se agrupan administración y operaciones generales en `core`, trámites de habilitación en `billing` y trazas en `audit`. El catálogo confirma la existencia, no el uso ni la versión en Git.

| Tabla | Categoría |
|-------|-----------|
| `public.access_review_items` | audit |
| `public.access_reviews` | audit |
| `public.activities` | core |
| `public.alerts` | notifications |
| `public.app_diagnostics_log` | audit |
| `public.app_modules` | core |
| `public.app_settings` | core |
| `public.appointments` | scheduling |
| `public.ars` | billing |
| `public.ars_contact_log` | audit |
| `public.ars_contacts` | billing |
| `public.ars_plans` | billing |
| `public.ars_submission_windows` | billing |
| `public.assistant_scopes` | core |
| `public.audit_log` | audit |
| `public.backup_drills` | audit |
| `public.bank_movements` | billing |
| `public.bank_statements` | billing |
| `public.capturer_scopes` | core |
| `public.care_modes` | clinical |
| `public.cash_closings` | billing |
| `public.cie10_catalog` | clinical |
| `public.cie10_suggestion_rules` | clinical |
| `public.claim_audits` | audit |
| `public.claim_diagnoses` | billing |
| `public.claim_dossier_exceptions` | billing |
| `public.claim_dossier_snapshots` | billing |
| `public.claim_duplicate_reviews` | billing |
| `public.claim_locations` | billing |
| `public.claim_resubmissions` | billing |
| `public.claim_status_history` | billing |
| `public.claim_statuses` | billing |
| `public.claim_transitions` | billing |
| `public.client_document_ars` | billing |
| `public.client_document_reviews` | billing |
| `public.client_storage_limits` | core |
| `public.clinic_departments` | core |
| `public.clinical_access_log` | audit |
| `public.clinical_access_requests` | audit |
| `public.clinical_addenda` | clinical |
| `public.clinical_attachments` | clinical |
| `public.clinical_consents` | clinical |
| `public.clinical_emergency_access` | audit |
| `public.clinical_import_batches` | clinical |
| `public.clinical_notes` | clinical |
| `public.clinical_orders` | clinical |
| `public.clinical_settings` | clinical |
| `public.clinical_summaries` | clinical |
| `public.clinical_templates` | clinical |
| `public.collection_actions` | billing |
| `public.collection_letter_templates` | billing |
| `public.commercial_documents` | billing |
| `public.contacts` | core |
| `public.data_resets` | audit |
| `public.document_requirements` | billing |
| `public.document_rules` | billing |
| `public.document_templates` | billing |
| `public.document_types` | billing |
| `public.documents` | billing |
| `public.dossier_params` | billing |
| `public.dq_basic_checks` | billing |
| `public.dq_capture_error_reasons` | billing |
| `public.dq_nss_formats` | billing |
| `public.dq_rules` | billing |
| `public.ecf_client_steps` | billing |
| `public.ecf_followup_log` | audit |
| `public.ecf_providers` | billing |
| `public.email_log` | audit |
| `public.email_preferences` | notifications |
| `public.email_queue` | notifications |
| `public.email_settings` | notifications |
| `public.email_templates` | notifications |
| `public.email_topics` | notifications |
| `public.export_log` | audit |
| `public.fee_rules` | billing |
| `public.folio_counters` | billing |
| `public.global_patients` | clinical |
| `public.glosa_appeals` | billing |
| `public.glosa_cause_catalog` | billing |
| `public.glosa_conciliation_acts` | billing |
| `public.glosa_items` | billing |
| `public.glosa_letter_templates` | billing |
| `public.glosa_reasons` | billing |
| `public.glosa_reconsiderations` | billing |
| `public.glosa_response_templates` | billing |
| `public.glosa_root_actions` | billing |
| `public.glosa_status_history` | billing |
| `public.glosa_support_requirements` | billing |
| `public.glosas` | billing |
| `public.golive_clients` | core |
| `public.golive_load_batches` | core |
| `public.golive_load_rows` | core |
| `public.golive_log` | audit |
| `public.golive_step_defs` | core |
| `public.golive_steps` | core |
| `public.growth_targets` | core |
| `public.habilitation_case_inspection_forms` | billing |
| `public.habilitation_case_services` | billing |
| `public.habilitation_cases` | billing |
| `public.habilitation_fees` | billing |
| `public.habilitation_followup_log` | audit |
| `public.habilitation_inspection_form_services` | billing |
| `public.habilitation_inspection_forms` | billing |
| `public.habilitation_items` | billing |
| `public.habilitation_requirements` | billing |
| `public.habilitation_service_families` | billing |
| `public.habilitation_services_catalog` | billing |
| `public.health_centers` | core |
| `public.holidays` | scheduling |
| `public.hospital_report_lines` | billing |
| `public.hospital_report_log` | audit |
| `public.hospital_reports` | billing |
| `public.hospital_stays` | clinical |
| `public.inbox_absences` | notifications |
| `public.inbox_assignments` | notifications |
| `public.inbox_daily_close` | notifications |
| `public.inbox_params` | notifications |
| `public.intake_service_defs` | core |
| `public.intel_entities` | core |
| `public.intel_entity_notes` | core |
| `public.intel_guides` | core |
| `public.intel_ideas` | core |
| `public.intel_items` | core |
| `public.intel_runs` | core |
| `public.intel_sources` | core |
| `public.lead_users` | core |
| `public.leads` | core |
| `public.leak_diagnostics` | audit |
| `public.leak_proposals` | billing |
| `public.legal_audit_reviews` | audit |
| `public.legal_audit_settings` | audit |
| `public.line_document_checks` | billing |
| `public.marketing_activities` | core |
| `public.marketing_materials` | core |
| `public.message_queue` | notifications |
| `public.module_usage` | audit |
| `public.notifications` | notifications |
| `public.office_reception_claims` | billing |
| `public.office_reception_lines` | billing |
| `public.office_receptions` | billing |
| `public.onboarding_followup_log` | audit |
| `public.onboarding_items` | core |
| `public.onboarding_reviews` | core |
| `public.opportunities` | core |
| `public.organization_plans` | core |
| `public.organization_users` | core |
| `public.organizations` | core |
| `public.patient_access_log` | audit |
| `public.patient_global_links` | clinical |
| `public.patient_identity_changes` | audit |
| `public.patient_notice_settings` | notifications |
| `public.patient_payments` | billing |
| `public.patient_portal_access` | clinical |
| `public.patient_portal_links` | clinical |
| `public.patient_portal_requests` | clinical |
| `public.patients` | clinical |
| `public.payment_allocations` | billing |
| `public.payment_import_formats` | billing |
| `public.payment_line_allocations` | billing |
| `public.payment_remittance_applications` | billing |
| `public.payment_remittance_lines` | billing |
| `public.payment_remittances` | billing |
| `public.payments` | billing |
| `public.perf_func_backup` | audit |
| `public.perf_metrics` | audit |
| `public.perf_params` | audit |
| `public.perf_policy_backup` | audit |
| `public.perf_size_log` | audit |
| `public.perf_throttle` | audit |
| `public.period_archives` | billing |
| `public.plan_feature_defs` | core |
| `public.plan_features` | core |
| `public.plan_limit_defs` | core |
| `public.plan_limits` | core |
| `public.plan_milestones` | core |
| `public.plans` | core |
| `public.private_charges` | billing |
| `public.private_tariffs` | billing |
| `public.procedure_codes` | clinical |
| `public.procedures` | clinical |
| `public.profiles` | core |
| `public.provider_ars_code_events` | billing |
| `public.provider_ars_codes` | billing |
| `public.provider_blocks` | scheduling |
| `public.provider_calendar_feeds` | scheduling |
| `public.provider_centers` | core |
| `public.provider_contracts` | billing |
| `public.provider_message_settings` | notifications |
| `public.provider_schedules` | scheduling |
| `public.providers` | core |
| `public.quarterly_reports` | billing |
| `public.reception_items` | billing |
| `public.reception_scopes` | core |
| `public.receptions` | billing |
| `public.reconciliations` | billing |
| `public.referral_partners` | core |
| `public.role_capabilities` | core |
| `public.role_menu` | core |
| `public.role_menu_versions` | core |
| `public.role_modules` | core |
| `public.roles` | core |
| `public.rpc_idempotency` | core |
| `public.senasa_certificate_authorizations` | billing |
| `public.senasa_certificate_invoices` | billing |
| `public.senasa_payment_certificates` | billing |
| `public.service_contracts` | billing |
| `public.service_installments` | billing |
| `public.service_lines` | billing |
| `public.service_request_ars` | billing |
| `public.service_request_events` | billing |
| `public.service_request_services` | billing |
| `public.service_requests` | billing |
| `public.service_types` | billing |
| `public.simon_requests` | core |
| `public.sofa_fees` | billing |
| `public.sofa_invoice_payments` | billing |
| `public.sofa_invoices` | billing |
| `public.sofa_service_case_events` | billing |
| `public.sofa_service_cases` | billing |
| `public.sofa_services` | billing |
| `public.specialties` | clinical |
| `public.specialty_care_modes` | clinical |
| `public.staff_client_access` | core |
| `public.staff_time_entries` | core |
| `public.submission_status_history` | billing |
| `public.submission_statuses` | billing |
| `public.submission_transitions` | billing |
| `public.submissions` | billing |
| `public.subscription_events` | billing |
| `public.subscription_export_requests` | billing |
| `public.subscription_invoice_lines` | billing |
| `public.subscription_invoices` | billing |
| `public.subscription_params` | billing |
| `public.subscription_payments` | billing |
| `public.subscription_volume_discounts` | billing |
| `public.subscriptions` | billing |
| `public.success_cases` | core |
| `public.supplies` | clinical |
| `public.supply_dispatches` | clinical |
| `public.supply_movements` | clinical |
| `public.supply_usage` | clinical |
| `public.support_view_sessions` | audit |
| `public.tariff_discrepancies` | billing |
| `public.tariff_import_log` | audit |
| `public.tariff_renewal_reminders` | notifications |
| `public.tariff_versions` | billing |
| `public.tariffs` | billing |
| `public.tasks` | core |
| `public.trusted_devices` | core |
| `public.user_access_repair_audit` | audit |
| `public.user_access_revocation_audit` | audit |
| `public.user_admin_log` | audit |
| `public.user_connection_days` | audit |
| `public.user_onboarding` | core |
| `public.user_requests` | core |
| `public.user_training_progress` | core |
| `public.validation_runs` | audit |

## 3. Schema `app` — helpers internos

22 tablas. Las que conozco por trabajo previo en esta sesión:

- `app.schema_migrations` — tabla custom de control de versión (independiente del tracking de Supabase CLI; **no está versionada en el repo**, y bloquea `supabase db reset` en entornos nuevos → ver `MIGRATION_STATUS.md` §4).
- `app.qa_patch` — patches QA aplicados transacionalmente.
- `app.qa_run_*` — gates QA que se usan como barreras en migraciones productivas (`240_hospital_report_avance.sql`, `264_hospital_episodios.sql`, `20261116_duplicate_exclusion_execute.sql`).

Las 19 restantes → inventariar.

## 4. Vistas `public` (46)

No se ha hecho catálogo completo. **Riesgo conocido**: algunas vistas usan `SECURITY DEFINER` o están derivadas de tablas con RLS → hay que verificar que **cada vista expone solo lo que el rol consumidor puede ver** (el precedente de fuga entre orgs puede repetirse por una vista mal definida).

Workflow `.github/workflows/migrations-view-security-ci.yml` existe en el repo → señal de que ya hay disciplina sobre esto; revisar qué valida exactamente.

## 5. Extensiones habilitadas

Verificado al menos:
- `pg_cron` — 32 jobs activos
- `pg_net` — presente (usado en Edge Function hooks)
- `pgcrypto` — (asumido, confirmar)
- `vault` — presente (gestión de secretos SOFA)
- `uuid-ossp` — (asumido, confirmar)
- `pg_stat_statements` — (asumido por workflows de performance)

## 6. Trabajo pendiente para este documento

1. Validar las categorías propuestas en §2.3 con los responsables de cada módulo.
2. Inventario de las 19 tablas `app` no documentadas.
3. Catálogo de las 46 vistas: cuáles son `SECURITY DEFINER`, cuáles son materializadas, cuáles dependen de otras vistas (riesgo de N+1).
4. Lista completa de extensiones activas (`SELECT extname, extversion FROM pg_extension`).
5. Mapa de FKs principales por dominio (para que Codex entienda el grafo).

Estos se harán después de que Codex haya hecho su propio pass en frontend y podamos cruzar el modelo.

## Resumen de clasificación (post-ETAPA 01)

Generado: 2026-12-23 por Codex.

| Categoría | Conteo |
|-----------|--------|
| core | 59 |
| clinical | 27 |
| billing | 114 |
| scheduling | 5 |
| notifications | 15 |
| audit | 37 |
| demo | 0 |
| legacy | 0 |
| **Total** | **257** |

### Dependencias pendientes de versionar

El PR 3.2 (#354) eleva de 13 a **14 tablas de public pendientes de versionar** para el CORE. La dependencia adicional es `public.clinical_settings`, consultada por `app.clinical_mode` y ya incluida en las 257 tablas de §2.3. Fuente: `supabase/migrations/20261223000001_core_app_dependencies_snapshot.sql`, líneas 31–40.

### Tablas candidatas a deprecación

- `public.perf_func_backup` — comprobar si sigue siendo necesaria para revertir cambios de funciones.
- `public.perf_policy_backup` — verificar la vigencia de las copias de políticas antes de considerar su retirada.

Ambas conservan la categoría `audit` mientras se comprueban dependencias y retención.
