# Hallazgos de seguridad - Pfinal-C de ETAPA 02 (#360)

Fecha: 2026-12-26
Alcance: revisión de ACL de funciones de test/QA y policies TO PUBLIC
con guard interno. Diagnóstico contra producción (proyecto
`bpwjhgpzhzhiocoxrvzq`).

Esta revisión forma parte del cierre de ETAPA 02. **Ningún cambio se
aplicó a producción**: solo se versionaron las migraciones correctivas
y se documentaron los hallazgos. Cada apply queda pendiente de
aprobación explícita del usuario.

---

## Hallazgo 1 - `tariff_discrepancies.diff_amount/diff_pct` documentado como DEFAULT pero en prod es GENERATED STORED

**Severidad**: alta (regresión de semántica en reset limpio)

**Snapshots afectados**:
- `20261231000000_core_domain_tariff_satellites_snapshot.sql`
- `20270113000000_core_domain_tariffs_snapshot.sql`

Ambos declaraban las columnas con `DEFAULT (...)`, que se evalúa una
sola vez en el INSERT y luego queda estática. En producción las columnas
son `GENERATED ALWAYS AS (...) STORED` (verificado con
`pg_attribute.attgenerated = 's'`), que se re-calcula en cada UPDATE que
afecta `tariff_amount` o `registered_amount`.

**Impacto**: un entorno de desarrollo creado con `supabase db reset`
habría tenido semántica distinta a prod. Los ajustes a tarifas no se
reflejarían automáticamente en `diff_amount/diff_pct`, generando datos
inconsistentes.

**Corrección aplicada**: ambos snapshots corregidos a
`GENERATED ALWAYS AS (...) STORED` para alinearse con prod. Solo afecta
reset limpio; en prod los objetos ya existen con la semántica correcta.

**Estado**: corregido en Pfinal-C.

---

## Hallazgo 2 - Funciones `_test_*` y una `qa_*` expuestas a `authenticated` y `anon`

**Severidad**: media (3 DEFINER expuestas a anon, 1 INVOKER)

**Diagnóstico** (`has_function_privilege`):

| Función | SECURITY | authenticated | anon |
|---|---|---|---|
| `app._test_branch2` | DEFINER | ✅ EXECUTE | ✅ EXECUTE |
| `app._test_uid` | DEFINER | ✅ EXECUTE | ✅ EXECUTE |
| `app._test_visible_org_ids_sql` | DEFINER | ✅ EXECUTE | ✅ EXECUTE |
| `app.qa_run_tests_hospital_progress` | INVOKER | ✅ EXECUTE | ✅ EXECUTE |

Las otras ~110 funciones `qa_*` del esquema `app` ya tienen correcta ACL
(authenticated=false, anon=false).

**Riesgo**: las 3 `_test_*` DEFINER podrían dar a un cliente anónimo
información del sistema de autenticación. `_test_uid` y
`_test_visible_org_ids_sql` por el nombre sugieren exposición de
identidad/visibilidad entre organizaciones.

**Corrección versionada**:
`20270203000000_pfinal_c_hardening_test_acl.sql` — ejecuta
`REVOKE EXECUTE ... FROM public, anon, authenticated` sobre las 4
funciones afectadas. Idempotente (`IF EXISTS`), seguro para reset limpio
y para producción.

**Estado**: versionada pero **PENDIENTE DE APPLY** a producción.
Requiere aprobación explícita del usuario (override de ETAPA 02).

**Verificación post-apply recomendada**:
```sql
SELECT p.proname,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='app' AND p.proname IN (
  '_test_branch2','_test_uid','_test_visible_org_ids_sql',
  'qa_run_tests_hospital_progress'
);
-- Esperado: todas con auth=false anon=false
```

---

## Hallazgo 3 - Policies `TO PUBLIC` con guard interno (28 policies, 15+ tablas)

**Severidad**: baja (defensa en profundidad, no exposición activa)

**Lista de tablas afectadas** (snapshot directo de producción):

| Tabla | # policies TO PUBLIC | Guard interno |
|---|---|---|
| appointments | 1 | `app.appointment_access()` |
| assistant_scopes | 1 | `auth.uid()` + `app.can_orgs()` |
| contacts | 1 | `app.i_am_limited_client()` + `app.client_provider_ok()` |
| glosa_cause_catalog | 1 | `app.is_staff()` + `organization_users` |
| hospital_report_log | 2 | `auth.uid()` + `app.is_staff()` |
| marketing_activities | 1 | `app.is_staff()` |
| marketing_materials | 1 | `app.is_staff()` |
| message_queue | 1 | `app.consultorio_access()` + `app.capturer_can()` |
| office_receptions | 1 | `app.i_am_limited_client()` + `app.client_provider_ok()` |
| patients | 1 | `app.patient_row_access()` |
| provider_blocks | 1 | `app.consultorio_access()` |
| provider_schedules | 1 | `app.consultorio_access()` + `app.reception_centers()` |
| reception_scopes | 1 | `auth.uid()` + `app.can_orgs()` |
| rpc_idempotency | 4 | 3 DENY (`false`) + 1 READ con `auth.uid()` |
| simon_requests | 4 | `app.i_am_limited_client()` + `visible_org_ids()` + `is_staff()` |
| support_view_sessions | 4 | `app.is_staff('super_admin')` |
| tariff_import_log | 1 | `app.i_am_limited_client()` + `app.client_provider_ok()` |
| trusted_devices | 1 | `auth.uid()` + `organization_users` |
| user_onboarding | 1 | `auth.uid() = user_id` |

**Análisis**: todas las policies tienen guard interno que llama directa
o indirectamente a `auth.uid()`, `app.is_staff()`, `app.can_orgs()`,
`app.visible_org_ids()` o funciones equivalentes. Para rol `anon`,
`auth.uid()` retorna `NULL`, lo que hace que:
- `visible_org_ids()` retorne lista vacía
- `is_staff()` retorne false
- Los subqueries `IN (...)` fallen por lista vacía
- Las comparaciones `auth.uid() = user_id` fallen por NULL

Por lo tanto, **el guard interno efectivamente protege contra anon**,
pero la práctica recomendada es `TO authenticated` para defensa en
profundidad: si en el futuro una función guard falla, se corrompe o
se re-escribe con bug, `TO authenticated` corta el ataque en la capa
superior.

**Corrección NO versionada**: cambiar las 28 policies de `TO PUBLIC` a
`TO authenticated` es un refactor grande que afecta 15+ snapshots y
requiere migración ALTER POLICY por cada una. No se incluye en Pfinal-C
por volumen.

**Propuesta para ETAPA 03**: migración única con
`ALTER POLICY ... ON tabla TO authenticated` para las 28 policies.
Impacto en runtime: mínimo (el guard ya hace el filtrado efectivo).

**Estado**: documentado, sin cambio.

---

## Resumen de acciones pendientes

| Acción | Estado | Bloqueado por |
|---|---|---|
| Hardening ACL `_test_*` + `qa_run_tests_hospital_progress` | migración lista | aprobación de apply a prod |
| Migración de policies `TO PUBLIC` → `TO authenticated` | no empezada | ETAPA 03 |
| Validar `supabase db reset` localmente | no verificado | requiere docker/CLI local |

---

## Notas adicionales sobre Pfinal

- **Pfinal-A** (#406): guards inertes removidos de 44 snapshots.
- **Pfinal-B** (#408): seeds mínimos de catálogos FK-root (74 filas).
- **Pfinal-C**: correcciones de semántica GENERATED STORED + hardening
  ACL versionado + este informe.

El conjunto `ETAPA 02` acumula **432 objetos versionados** en 94 tablas,
distribuidos en PRs #400-#408. La versión del esquema queda idempotente
(ON CONFLICT DO NOTHING en seeds, GENERATED STORED alineado con prod,
guards inertes removidos), lista para `supabase db reset` en entorno
local una vez que se complete la validación.
