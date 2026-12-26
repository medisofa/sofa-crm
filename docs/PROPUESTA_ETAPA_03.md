# Propuesta técnica — ETAPA 03

Fecha: 2026-12-26
Autor: Claude Opus 4.7 (orquestado por el flujo de ingeniería defensiva de ETAPA 02)
Estado: **propuesta, sin autorización de ejecución todavía**

---

## 1. Objetivo

Elevar la postura de seguridad del esquema `public` con **defensa en
profundidad sobre policies RLS**, cerrando el hallazgo H3 de Pfinal-C
(ETAPA 02) y añadiendo dos mejoras complementarias que solo tienen
sentido una vez que el esquema está completamente versionado.

ETAPA 03 **no agrega funcionalidad nueva**. Es un capítulo de
hardening pos-versionado: lo único que se mueve es la superficie de
ataque contra el rol `anon` y la trazabilidad de policies.

## 2. Alcance

### Lote principal — 28 policies `TO PUBLIC` → `TO authenticated`

19 tablas, 28 policies. Lista completa verificada contra prod (proyecto
`bpwjhgpzhzhiocoxrvzq`) el 2026-12-26:

| # | Tabla | # policies | Policies |
|---|---|---|---|
| 1 | `appointments` | 1 | `appointments_select` |
| 2 | `assistant_scopes` | 1 | `assistant_scopes_select` |
| 3 | `contacts` | 1 | `contacts_clinica_propio` (ALL) |
| 4 | `glosa_cause_catalog` | 1 | `glosa_cause_catalog_read` |
| 5 | `hospital_report_log` | 2 | `hospital_report_log_insert`, `..._select` |
| 6 | `marketing_activities` | 1 | `marketing_activities_rw` (ALL) |
| 7 | `marketing_materials` | 1 | `marketing_materials_rw` (ALL) |
| 8 | `message_queue` | 1 | `message_queue_select` |
| 9 | `office_receptions` | 1 | `office_receptions_clinica_propio` (ALL) |
| 10 | `patients` | 1 | `patients_select` |
| 11 | `provider_blocks` | 1 | `provider_blocks_select` |
| 12 | `provider_schedules` | 1 | `provider_schedules_select` |
| 13 | `reception_scopes` | 1 | `reception_scopes_select` |
| 14 | `rpc_idempotency` | 4 | `no_delete`, `no_insert`, `no_update`, `read` |
| 15 | `simon_requests` | 4 | `clinica_propio` (ALL), `insert`, `select`, `update` |
| 16 | `support_view_sessions` | 4 | `delete`, `insert`, `select`, `update` |
| 17 | `tariff_import_log` | 1 | `tariff_import_log_clinica_propio` (ALL) |
| 18 | `trusted_devices` | 1 | `td_select_own` |
| 19 | `user_onboarding` | 1 | `user_onboarding_self_sel` |

**Riesgo residual actual** (sin cambio): bajo. Todas las policies
tienen guard interno que llama a `auth.uid()`, `app.is_staff()`,
`app.can_orgs()`, `app.visible_org_ids()` o funciones equivalentes.
Para `anon`, `auth.uid()` retorna `NULL`, lo que hace que:
- `visible_org_ids()` → lista vacía
- `is_staff()` → `false`
- Subqueries `IN (…)` → no match
- Comparaciones `auth.uid() = user_id` → `NULL = x` → falso

El guard interno **sí** protege contra anon de manera efectiva. Lo que
este lote añade es una **segunda capa**: aunque un futuro refactor
rompa una función guard, `TO authenticated` corta el acceso antes de
evaluar el guard.

### Lote complementario A — snapshots alineados al nuevo `TO`

Los 15 snapshots de ETAPA 01+02 que declaran policies `TO PUBLIC` se
actualizan a `TO authenticated`. Es documentación del nuevo estado, y
hace que `supabase db reset` reproduzca byte-a-byte lo que hay en prod
después del Lote principal.

Snapshots afectados (identificados en Pfinal-C):
- `20261226000000_core_qa_harness_plumbing_snapshot.sql`
- `20261230000000_core_domain_provider_satellites_snapshot.sql`
- `20261231000000_core_domain_tariff_satellites_snapshot.sql`
- `20270102000000_core_domain_receptions_snapshot.sql`
- `20270111000000_core_domain_glosas_snapshot.sql`
- `20270113000000_core_domain_tariffs_snapshot.sql`
- `20270114000000_core_domain_hospitalization_snapshot.sql`
- `20270115000000_core_domain_medical_catalogs_snapshot.sql`
- `20270120000000_core_domain_inbox_notifications_snapshot.sql`
- `20270122000000_core_domain_agenda_receptions_snapshot.sql`
- `20270124000000_core_domain_glosas_extended_snapshot.sql`
- `20270126000000_core_domain_crm_comercial_snapshot.sql`
- `20270127000000_core_domain_intel_golive_snapshot.sql`
- `20270128000000_core_domain_compliance_audit_snapshot.sql`
- `20270131000000_core_domain_sofa_interno_perf_snapshot.sql`

### Lote complementario B — RLS advisor 0

Después del apply del Lote principal, correr `get_advisors` sobre
`type=security` y resolver todos los findings de severidad ≥ WARN.
Documentar los que quedan como `justified` o `accepted_risk`.

---

## 3. Diseño técnico

### 3.1 Postgres NO permite `ALTER POLICY … TO rol`

Verificado en PG 15 (Supabase corre 15.x / 17.x): `ALTER POLICY` solo
acepta cambiar `USING`, `WITH CHECK` y el nombre. El `TO` (lista de
roles) no es alterable in-place.

**Patrón obligado**: `DROP POLICY IF EXISTS … ON tabla; CREATE POLICY
… ON tabla AS PERMISSIVE FOR <cmd> TO authenticated USING (<expr
idéntica>) WITH CHECK (<expr idéntica>);` — dentro de una **transacción
única** para que RLS nunca quede desprotegido entre DROP y CREATE.

### 3.2 Esqueleto de la migración

```sql
-- 20270204000000_etapa03_policies_to_authenticated.sql
-- aplicada-primero: PENDIENTE DE APROBACION PARA PRODUCCION.

BEGIN;

-- 1. appointments.appointments_select (SELECT)
DROP POLICY IF EXISTS appointments_select ON public.appointments;
CREATE POLICY appointments_select ON public.appointments
  FOR SELECT TO authenticated
  USING (app.appointment_access(provider_id, center_id, false));

-- 2. assistant_scopes.assistant_scopes_select (SELECT)
DROP POLICY IF EXISTS assistant_scopes_select ON public.assistant_scopes;
CREATE POLICY assistant_scopes_select ON public.assistant_scopes
  FOR SELECT TO authenticated
  USING ((user_id = (SELECT auth.uid()))
         OR (organization_id IN (
              SELECT app.can_orgs(ARRAY['super_admin','admin','auditor','operations'])
            )));

-- … 26 bloques análogos, uno por policy afectada.

COMMIT;
```

**Garantías**:
- `BEGIN/COMMIT` envuelve todo. Si un `CREATE POLICY` falla por
  cualquier razón, el `DROP POLICY` previo también se revierte y las
  tablas quedan con la policy original.
- Cada expresión `USING` / `WITH CHECK` se transcribe byte-a-byte de
  `pg_get_expr(polqual, …)` / `pg_get_expr(polwithcheck, …)` para
  garantizar que el comportamiento runtime no cambia.
- Idempotencia: `DROP POLICY IF EXISTS` permite re-aplicar sin error.
  Si alguien corre la migración dos veces, la segunda es un no-op
  seguro.

### 3.3 Ventana de ejecución

El lote principal **debe correr en una sola transacción de pocos
segundos**: el DROP+CREATE de 28 policies bloquea las tablas
afectadas con `AccessExclusiveLock` brevísimamente.

- Horario propuesto: ventana de bajo tráfico (domingo madrugada RD,
  ~03:00-05:00 AM GMT-4) o justo después de un release coordinado.
- Rollback disponible: migración inversa pre-escrita con `TO PUBLIC`
  byte-a-byte si algo falla en runtime.

---

## 4. Plan de PRs (encadenados)

| PR | Alcance | Riesgo | Reversible |
|---|---|---|---|
| ETAPA 03 PR 1 | Lote complementario A — snapshots alineados | ninguno (snapshot-only) | Sí, revert |
| ETAPA 03 PR 2 | Lote principal — migración apliable | bajo (defensa en profundidad) | Sí, migración inversa adjunta |
| ETAPA 03 PR 3 | Apply PR 2 a producción | bajo | Sí, migración inversa adjunta |
| ETAPA 03 PR 4 | Lote complementario B — advisor 0 | variable según findings | Sí, cada fix por separado |

**PR 1 y PR 2 son seguros de mergear sin apply**: cambian solo el
repo, no la base. PR 3 es el único que modifica prod.

**Autorización requerida**:
- PR 1: mergeable como ETAPA 02 (sin cambio en prod).
- PR 2: mergeable como ETAPA 02 (sin cambio en prod).
- PR 3: **requiere autorización explícita del usuario y ventana de
  mantenimiento** por ser cambio en prod sobre policies RLS.
- PR 4: cada finding se trata por separado, cada apply requiere su
  propia autorización.

---

## 5. Verificación post-apply (PR 3)

### 5.1 Esperado byte-a-byte

```sql
-- Debe retornar 0 filas
SELECT c.relname, p.polname
FROM pg_policy p
JOIN pg_class c ON c.oid=p.polrelid
JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
WHERE p.polroles = ARRAY[0::oid];  -- TO PUBLIC
```

### 5.2 Verificación funcional (smoke tests)

Cuentas QA desechables (nunca datos reales):
- Login como `authenticated` con rol `client`: puede leer `appointments`
  solo de providers autorizados (comportamiento idéntico al actual).
- Login como `authenticated` con rol `super_admin`: puede leer todos
  los `patients` visibles (comportamiento idéntico).
- Request sin token (rol `anon`): recibe `permission denied` sobre
  cualquiera de las 19 tablas (**nuevo**: antes recibía 0 filas con
  guard interno, ahora recibe error de policy directamente — cambio de
  diagnóstico, no de acceso).

### 5.3 RLS advisor

```
mcp__Supabase__get_advisors type=security
```

Esperado: cero findings sobre las 19 tablas afectadas (tipo
`policy_without_authenticated_roles` o similar).

---

## 6. Riesgos y mitigaciones

| Riesgo | Probabilidad | Impacto | Mitigación |
|---|---|---|---|
| Edge Function autenticada como `service_role` pierde acceso | baja | medio | `service_role` nunca se rige por RLS (bypass) — no afectada |
| Request desde `supabase-js` sin sesión (rol `anon`) rompe | baja | bajo | Antes retornaba 0 filas; ahora `permission denied`. Hay que revisar JS cliente para no asumir "sesión válida = puede hacer query". La búsqueda en el JS es `session && supabase.from(...)` así que el fallo prematuro es seguro. |
| Falla parcial en el DROP+CREATE | baja | alto | BEGIN/COMMIT envuelve todo |
| Rollback necesario | baja | bajo | Migración inversa pre-escrita adjunta al PR |

---

## 7. No alcance

Deliberadamente **fuera** de ETAPA 03:
- Cambios funcionales en RLS más allá del rol del policy.
- Refactor de funciones guard (`app.*`).
- Nuevas tablas, columnas, triggers o índices.
- Cambios en la UI o `js/services`.
- Bump de versión en `js/version.js` (no hay cambio de frontend).

---

## 8. Siguiente paso

Si autorizás esta propuesta:

1. Abro **ETAPA 03 PR 1** (snapshots alineados): mergeo sin apply.
2. Abro **ETAPA 03 PR 2** (migración + migración inversa): mergeo sin apply.
3. Espero tu autorización explícita y ventana para **ETAPA 03 PR 3** (apply).
4. Tras apply exitoso, abro **ETAPA 03 PR 4** si `get_advisors` muestra findings relevantes.

Si preferís un alcance distinto (p.ej. solo hacer PR 1 y PR 2 sin
calendarizar el apply), lo anoto y los PRs quedan preparados.
