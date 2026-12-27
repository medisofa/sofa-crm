# Etapa 06 de Codex · Contraste de la propuesta de políticas

> Corte histórico. Consultar el [estado consolidado](../../../PROJECT_STATE.md) antes de usar estos recuentos o decidir una integración.

Revisión local propuesta para coordinar con la etapa 03 de Claude. Se compararon main e3f4653, la tabla de #410 en a956a62 y los snapshots de #411 en 98a88af. Esta revisión no aplica cambios ni determina los permisos efectivos de ningún usuario.

## Resultado

La suma de la tabla de #410 da 29 políticas distintas sobre 19 tablas, aunque el texto indica 28. El comparador distingue el par tabla y política de cada aparición física en un archivo.

- Se localizaron los 29 pares de la tabla de alcance.
- En #411 cambiaron 29 declaraciones de 23 pares distintos en 14 archivos. El archivo adicional de QA solo cambia un comentario. En las declaraciones modificadas el único cambio de estructura detectado fue el rol.
- Permanecen siete declaraciones de siete pares sin cláusula TO. PostgreSQL utiliza PUBLIC por omisión. Seis de estos pares no recibieron ningún cambio. Para patients_select se actualizó la copia del catálogo médico, pero permanece otra anterior.

## Declaraciones pendientes en #411

| Snapshot en supabase/migrations | Líneas | Tabla | Política |
|---|---|---|---|
| 20261223000002_core_public_tables_snapshot.sql | 298 | trusted_devices | td_select_own |
| 20261223000002_core_public_tables_snapshot.sql | 438, 441, 443, 446 | support_view_sessions | support_view_sessions_select, support_view_sessions_insert, support_view_sessions_update, support_view_sessions_delete |
| 20261224000001_core_domain_public_tables_snapshot.sql | 377 | assistant_scopes | assistant_scopes_select |
| 20261225000000_core_clinical_complete_snapshot.sql | 625 | patients | patients_select |

Antes de integrar, conviene que Claude reconcilie el total de #410, confirme el rol previsto para cada declaración y revise las copias repetidas. La sección 3.1 de #410 también requiere corrección. PostgreSQL admite cambiar roles mediante ALTER POLICY según la [documentación de PostgreSQL 15](https://www.postgresql.org/docs/15/sql-alterpolicy.html).

## Reproducción

En un clon con los commits indicados y Python 3.12, usar un entorno virtual con pglast 8.9.

```bash
git fetch origin main refs/pull/411/head
python3 -m unittest discover -s tests -p test_compare_snapshot_policies.py
python3 scripts/compare_snapshot_policies.py > /tmp/sofa-411.json
```

El script fija ambos commits para reproducir esta revisión. La lista esperada es una transcripción manual de la tabla de #410. Se deben actualizar las referencias para evaluar una revisión posterior. El programa devuelve 1 si falta un par, hay roles pendientes o se detectan otros cambios en declaraciones CREATE POLICY. En el corte revisado devuelve 1 por las siete declaraciones pendientes. Las cuatro pruebas sintéticas pasan.

El análisis aísla CREATE POLICY con el analizador léxico de PostgreSQL para evitar que los errores de sintaxis en funciones ajenas impidan comparar las declaraciones. No evalúa sentencias dinámicas, ALTER, DROP, permisos de tabla, orden de restauración ni comportamiento de RLS. La validación de servidor sigue pendiente en el entorno aislado de #360.

## Cierre del diagnóstico de Codex

Repetido sobre la misma base e3f4653 y la misma revisión 98a88af de #411. Se verificaron las 36 apariciones de los 29 pares. El comparador conserva código 1 por las siete declaraciones pendientes. Las cuatro pruebas sintéticas pasan. No hay cambios inesperados en las declaraciones comparadas. El PR #413 se revisa por separado porque su migración no modifica estas copias.

| Tabla y política | Declaraciones modificadas | PUBLIC implícito pendiente |
|---|---:|---:|
| `public.appointments.appointments_select` | 1 | 0 |
| `public.assistant_scopes.assistant_scopes_select` | 0 | 1 |
| `public.contacts.contacts_clinica_propio` | 1 | 0 |
| `public.glosa_cause_catalog.glosa_cause_catalog_read` | 2 | 0 |
| `public.hospital_report_log.hospital_report_log_insert` | 1 | 0 |
| `public.hospital_report_log.hospital_report_log_select` | 1 | 0 |
| `public.marketing_activities.marketing_activities_rw` | 1 | 0 |
| `public.marketing_materials.marketing_materials_rw` | 1 | 0 |
| `public.message_queue.message_queue_select` | 1 | 0 |
| `public.office_receptions.office_receptions_clinica_propio` | 2 | 0 |
| `public.patients.patients_select` | 1 | 1 |
| `public.provider_blocks.provider_blocks_select` | 2 | 0 |
| `public.provider_schedules.provider_schedules_select` | 2 | 0 |
| `public.reception_scopes.reception_scopes_select` | 2 | 0 |
| `public.rpc_idempotency.rpc_idempotency_no_delete` | 1 | 0 |
| `public.rpc_idempotency.rpc_idempotency_no_insert` | 1 | 0 |
| `public.rpc_idempotency.rpc_idempotency_no_update` | 1 | 0 |
| `public.rpc_idempotency.rpc_idempotency_read` | 1 | 0 |
| `public.simon_requests.simon_requests_clinica_propio` | 1 | 0 |
| `public.simon_requests.simon_requests_insert` | 1 | 0 |
| `public.simon_requests.simon_requests_select` | 1 | 0 |
| `public.simon_requests.simon_requests_update` | 1 | 0 |
| `public.support_view_sessions.support_view_sessions_delete` | 0 | 1 |
| `public.support_view_sessions.support_view_sessions_insert` | 0 | 1 |
| `public.support_view_sessions.support_view_sessions_select` | 0 | 1 |
| `public.support_view_sessions.support_view_sessions_update` | 0 | 1 |
| `public.tariff_import_log.tariff_import_log_clinica_propio` | 2 | 0 |
| `public.trusted_devices.td_select_own` | 0 | 1 |
| `public.user_onboarding.user_onboarding_self_sel` | 1 | 0 |
