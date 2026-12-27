# ADDENDUM — Correcciones y hallazgos de ETAPA 01

> **Responsable**: Claude · **Fecha**: 2026-12-22 · **Base**: documentos de ETAPA 00 publicados en PR #350
> Este addendum **no reescribe** los documentos previos; agrega correcciones verificadas durante la ETAPA 01.

---

## 1. Corrección: funciones del CORE están en `app`, no en `public`

En `BACKEND_INVENTORY.md`, `MIGRATION_STATUS.md` §4.4 y `RLS_INVENTORY.md` §2 listé 11 funciones del CORE como si fueran del schema `public`. **Verificación directa contra `pg_proc` muestra que están mayoritariamente en `app`**:

| Función (nombre real) | Schema real | granted_to | is_definer |
|---|---|---|---|
| `visible_org_ids()` | **app** | authenticated | ✓ |
| `role_for_org(uuid)` | **app** | authenticated | ✓ |
| `can(uuid, text[])` | **app** | authenticated | ✓ |
| `can_orgs(text[])` | **app** | authenticated | ✓ |
| `clinical_role(uuid)` | **app** | authenticated | ✓ |
| `patient_access(uuid)` | **app** | authenticated | ✓ |
| `email_user_orgs(uuid, text)` | **app** | **none** (solo RLS interna) | ✓ |
| `inbox_user_sees(uuid, uuid)` | **app** | **none** (solo RLS interna) | ✓ |
| `mfa_ok()` | **app** | authenticated | ✓ |
| `mfa_fresh()` | **app** | **anon** ⚠️ | ✓ |
| `require_mfa_fresh(text)` | **app** | **anon** ⚠️ | ✓ |
| `my_operator_ids()` | **app** | authenticated | ✓ |
| `capturer_org_ids()` | **app** | authenticated | ✓ |
| `assistant_org_ids()` | **app** | authenticated | ✓ |
| `capturer_line_ok(uuid)` | **app** | authenticated | ✓ |
| `register_new_user(uuid, uuid, text, uuid[], bool, bool, uuid)` | **public** | none | ✓ |
| `my_context()` | **public** | authenticated | ✓ |

**Consecuencia para el plan**:

- El schema `app` (618 funciones totales) **sí tiene su schema creado por la migración `060_estabilizacion.sql`** (y otras). Lo que falta en el repo es la `CREATE FUNCTION` específica de estas 15 helpers.
- `PR 3 del roadmap de #346` sigue siendo necesario, pero ahora sé que el prefijo de ubicación es `app.*` — ayuda a sub-dividir el dump por schema.

**Hallazgo nuevo (⚠️)**: `app.mfa_fresh()` y `app.require_mfa_fresh(text)` tienen `GRANT EXECUTE TO anon`. Posible residuo similar al que PR #336 atacó. Si se confirma que su cuerpo exige `auth.uid()`, deben revocarse — pero **solo tras verificar que ningún caller público legítimo las usa**.

Query de verificación pendiente para la próxima sesión:

```sql
-- ¿El cuerpo de estas dos funciones exige auth.uid()?
SELECT pg_get_functiondef(p.oid) FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'app' AND p.proname IN ('mfa_fresh','require_mfa_fresh');
```

## 2. Validación #337 — ya efectivo en producción

Advisor `multiple_permissive_policies` en public al 2026-12-22: **0 duplicaciones**. PR #337 consiguió el objetivo (20 → 0). Pendiente: resolver `mergeable_state=unstable` y merge.

Comentado directamente en el PR [#337](https://github.com/medisofa/sofa-crm/pull/337#issuecomment-7952839842).

## 3. Validación #336 — hallazgo crítico

PR #336 declara "ya aplicado en producción (2026-12-20)". Verificación real al 2026-12-22:

| Función | COMMENT `[anon-revoked ...]` | `anon_has_execute` |
|---|:---:|:---:|
| `confirm_held_appointment(...)` | ✅ aplicado | **🔴 true (sigue ejecutable)** |
| `hold_appointment_slot(...)` | ✅ aplicado | **🔴 true (sigue ejecutable)** |
| `release_held_slot(uuid)` | ✅ aplicado | **🔴 true (sigue ejecutable)** |

**Interpretación**: los `COMMENT ON FUNCTION` se aplicaron, los `REVOKE EXECUTE ... FROM anon` no — o algo las re-grantó. El advisor `anon_security_definer_function_executable` sigue listando 10 en public (debería ser 7).

Mitigación real: el cuerpo de las 3 funciones exige `auth.uid()` o `app.appointment_can_book(...)`, así que una llamada anónima falla internamente. La superficie de ataque sigue presente pero bloqueada por el cuerpo.

Comentado en [#336](https://github.com/medisofa/sofa-crm/pull/336#issuecomment-7952839432) con recomendaciones.

## 4. Adiciones a `BACKEND_PENDING.md`

Agregadas durante ETAPA 01:

| # | Prio | Descripción | Dueño |
|---|---|---|---|
| R2-bis | 🔴 | Investigar por qué `REVOKE EXECUTE FROM anon` de #336 no quedó efectivo | claude |
| R7 | 🟠 | Revisar anon EXECUTE en `app.require_mfa_fresh()` (ver A4) | claude |
| M9 | 🟠 | Dump específico del schema `app` con sus 618 funciones (sub-tarea del PR 3 de #346) | claude |
| T1 | 🟠 | Definir smoke-test runner único que cualquier PR pueda invocar localmente | conjunto |
| T2 | 🟠 | Correr TEST_MATRIX.md §2 contra el seed sintético cuando exista | claude |
| B1 | 🔴 | Backup externo diario de schema + datos (PostgreSQL + Storage) | gustavo (decisión) → claude (implementación) |
| B2 | 🟠 | Ensayo de restore en entorno limpio con datos sintéticos | claude |

### A4 · Aclaración de R7 sobre MFA

ACTUALIZACIÓN (PR 3.2, 2026-12-23): app.mfa_fresh() con anon EXECUTE
es intencional — pg_cron corre con auth.uid() = null y debe pasar
el gate. NO revocar mfa_fresh. Solo app.require_mfa_fresh sigue
bajo sospecha.

## 5. Nuevos archivos entregados en esta rama

Rama: `claude/etapa00-backend-inventory-1797941496` (PR [#350](https://github.com/medisofa/sofa-crm/pull/350)).

| Archivo | Propósito |
|---|---|
| `docs/coordination/backend/AGENDA_CONTRACT.md` | Contrato backend para PR #313 (consumo Codex) |
| `docs/coordination/backend/TEST_MATRIX.md` | Matriz de pruebas defensiva por rol × org × módulo × operación |
| `docs/coordination/backend/RECOVERY_PLAN.md` | Plan de backup y restauración |
| `docs/coordination/backend/ADDENDUM_ETAPA01.md` | Este documento |

## 6. Lo que no se ejecutó (y por qué)

- **No se aplicó ninguna migración en producción.** El brief ETAPA 01 pide "Deja para mi aprobación expresa cualquier ... cambio en producción". El patrón CLAUDE.md §2 (primero aplicar, luego versionar) queda pausado en esta etapa — todo lo nuevo se prepara en PR draft para que Gustavo autorice el apply.
- **No se ejecutó pentest** — explícitamente prohibido en §1 del brief ETAPA 01.
- **No se levantó Supabase local en esta sesión** — el PR 3 del roadmap de #346 sigue siendo el prerequisito.
- **No se crearon cuentas sintéticas nuevas** — para los flujos end-to-end del §5 de TEST_MATRIX.md, Gustavo necesita autorizar el seed del PR 4.

## 7. Siguiente acción recomendada

1. **Gustavo**: revisar [#336](https://github.com/medisofa/sofa-crm/pull/336#issuecomment-7952839432) y decidir si re-aplicar los REVOKE manualmente o esperar al PR correctivo.
2. **Codex**: revisar `AGENDA_CONTRACT.md` y responder las 3 preguntas abiertas del §10 en el PR [#313](https://github.com/medisofa/sofa-crm/pull/313).
3. **Claude en próxima sesión**: comenzar PR 3 del roadmap de #346 con dump específico del schema `app` (tiene menor superficie que `public`).
