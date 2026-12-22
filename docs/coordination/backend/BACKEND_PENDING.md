# BACKEND_PENDING — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Lista consolidada de trabajos pendientes del backend. Cada ítem con prioridad y dueño propuesto.

---

## Leyenda

- 🔴 **Crítico**: bloquea algo, riesgo de seguridad, pérdida de datos.
- 🟠 **Alto**: impacto significativo, debería resolverse pronto.
- 🟡 **Medio**: mejora clara pero no bloquea.
- 🟢 **Bajo**: nice-to-have.
- 👤 **Dueño propuesto**: `claude` | `codex` | `gustavo` (decisión) | `conjunto`

---

## 1. Migraciones y reproducibilidad

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| M1 | 🔴 | 11 funciones del CORE no versionadas (`register_new_user`, `visible_org_ids`, `role_for_org`, `can_orgs`, `clinical_role`, `patient_access`, `email_user_orgs`, `inbox_user_sees`, `require_mfa_fresh`, `mfa_ok`, `mfa_fresh`) | claude | PR #347, #348 merged | PR 3 de #346 |
| M2 | 🔴 | ~27 cron jobs no versionados (p. ej. `email-drain-tick`, `sofa_alertas_diarias`, `sofa_avisos_pagos`...) | claude | M1 | PR 3 de #346 |
| M3 | 🟠 | Tabla `app.schema_migrations` no versionada | claude | — | PR 3 de #346 |
| M4 | 🟠 | 19 tablas `app.*` no documentadas | claude | — | `DATABASE_SCHEMA.md` §3 |
| M5 | 🟠 | 91 archivos `_test.sql` necesitan reorganización + desacoplar gate QA de 3 migraciones productivas (`20261116_duplicate_exclusion_execute.sql`, `240_hospital_report_avance.sql`, `264_hospital_episodios.sql`) | claude | — | PR 1b de #346 |
| M6 | 🟡 | 152 tablas en `other` necesitan clasificación por dominio | conjunto | — | `DATABASE_SCHEMA.md` §2.3 |
| M7 | 🟡 | Convención de naming de migraciones (adoptar `<timestamp>_name.sql` canónico, prohibir sufijos de letra `28a`, `28b`) | gustavo (decisión) | — | `MIGRATION_STATUS.md` §6.1 |
| M8 | 🟡 | Catálogo de las 46 vistas públicas (cuáles son `SECURITY DEFINER`, materializadas, dependen de otras) | claude | — | `DATABASE_SCHEMA.md` §4 |

## 2. Row Level Security

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| R1 | 🔴 | Divergencia `assistant` vs `asistente` en `role_code` — verificar si hay fuga de permisos | claude | — | `RLS_INVENTORY.md` §4.1 |
| R2 | 🔴 | Verificar cuántas de las 948 funciones `SECURITY DEFINER` tienen `GRANT EXECUTE TO anon` sin justificación | claude | PR #336 merged | `RLS_INVENTORY.md` §4.3 |
| R3 | 🔴 | Verificar `search_path` fijado en todas las `SECURITY DEFINER` (vector de RCE) | claude | — | nuevo |
| R4 | 🟠 | 20 `multiple_permissive_policies` en 7 tablas (perf) — PR #337 abierto | claude (revisar) | — | PR #337 |
| R5 | 🟠 | Policies de los 7 buckets de Storage: verificar path pattern `<org_id>/...` | claude | — | `RLS_INVENTORY.md` §5 |
| R6 | 🟠 | Vistas `SECURITY DEFINER` que bypassean RLS de las tablas subyacentes | claude | M8 | `DATABASE_SCHEMA.md` §4 |

## 3. Edge Functions

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| E1 | 🔴 | `market-intel` sin `verify_jwt`: auditar que no filtra PII ni expone datos crudos | claude | — | `EDGE_FUNCTIONS.md` §2.6 |
| E2 | 🟠 | `calendario-medico` sin `verify_jwt`: verificar invalidación de token al salir el médico de la org | claude | — | `EDGE_FUNCTIONS.md` §2.5 |
| E3 | 🟠 | Verificar sincronía byte-a-byte entre `supabase/functions/*` del repo y lo desplegado | claude | — | `EDGE_FUNCTIONS.md` §3 |
| E4 | 🟡 | `restablecer-clave`: verificar rate-limiting (prevenir abuso) | claude | — | `EDGE_FUNCTIONS.md` §2.3 |
| E5 | 🟡 | `enviar-correos` actualizado hace 1 día: documentar qué cambió | claude | — | `EDGE_FUNCTIONS.md` §2.4 |

## 4. Contratos frontend ↔ backend

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| C1 | 🟠 | Grep de `from('...')` y `.rpc('...')` en frontend → cruzar contra inventario de tablas/funciones. Detectar llamadas a RPCs que no existen o viceversa | codex | M6 | `BACKEND_CONTRACTS.md` §6 |
| C2 | 🟠 | Documentar las dependencias cruzadas conocidas más allá de las 5 en `BACKEND_CONTRACTS.md` §5 | conjunto | — | `BACKEND_CONTRACTS.md` §5 |
| C3 | 🟡 | Convención de parámetros `p_` en RPC: verificar que todas las creadas en últimas 2 meses la siguen | claude | — | `BACKEND_CONTRACTS.md` §3.3 |
| C4 | 🟡 | Catálogo completo de buckets de Storage con su contrato (rol × operación × path pattern) | conjunto | R5 | `BACKEND_CONTRACTS.md` §7 |

## 5. Staging y onboarding

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| S1 | 🔴 | PR 3 del roadmap: dump sanitizado del schema de prod | claude | PR #347, #348 merged | #346 |
| S2 | 🟠 | PR 4 del roadmap: seed sintético idempotente con UUIDs deterministas | conjunto | S1 | #346 |
| S3 | 🟠 | PR 5 del roadmap: `js/config.local.js` auto-cargado por `supabase start` | codex | S2 | #346 |
| S4 | 🟠 | PR 6 del roadmap: CI workflow con `db reset` limpio | claude | S1, S2 | #346 |
| S5 | 🟡 | PR 7 del roadmap: `docs/STAGING.md` + update de `CLAUDE.md` | codex | S1-S4 | #346 |
| S6 | 🟡 | Proteger `main` con branch protection rule + required CI checks | gustavo (decisión) | — | nuevo |

## 6. Convenciones de coordinación multiagente

| # | Prio | Descripción | Dueño | Dependencias | Tracking |
|---|---|---|---|---|---|
| X1 | 🟠 | Codex: crear `AGENTS.md` en raíz que linkee a `CLAUDE.md` | codex | — | brief §10 |
| X2 | 🟠 | Codex: crear `docs/coordination/MASTER_PLAN.md`, `OWNERSHIP.md`, `DECISIONS.md`, `PROJECT_STATE.md` | codex | — | brief §10 |
| X3 | 🟠 | Codex: template de PR + workflow de PR-lint que valide naming de migración, bump de versión, proyección explícita | codex | — | relacionado a §4 CLAUDE.md |
| X4 | 🟡 | Convención de "Working on this" en issues para reclamar territorio antes de arrancar un PR | gustavo (decisión) | — | brief §4.10 |
| X5 | 🟡 | Branch protection: ambos agentes solo pueden abrir PR, no push directo a `main` | gustavo (decisión) | — | brief §7 |

## 7. Decisiones pendientes de Gustavo

Compiladas de los distintos documentos:

| # | Documento origen | Decisión |
|---|---|---|
| D1 | `MIGRATION_STATUS.md` §6 | Aprobar convención de naming `<timestamp>_name.sql` sin sufijos de letra |
| D2 | `STAGING_PLAN.md` §10.1 | Aprobar enfoque de dump sanitizado vs reconstrucción desde migraciones históricas |
| D3 | `STAGING_PLAN.md` §10.2 | Aprobar nombres y perfiles de las orgs ficticias del seed |
| D4 | `STAGING_PLAN.md` §10.3 | CI sobre todo PR o solo los que tocan `supabase/` |
| D5 | `STAGING_PLAN.md` §10.4 | Pentest de Shannon: local-only o cloud dedicado |
| D6 | nuevo | Branch protection en `main`: requerir PR + revisión antes de merge |
| D7 | nuevo | ¿`assistant` y `asistente` se unifican? ¿Cuál es el canónico? |

## 8. Lo que no se verificó en esta etapa (honestidad)

Repetido desde los documentos individuales para visibilidad:

- Dependencias entre funciones SQL (`pg_depend`).
- Índices y su uso real.
- Volumen de filas (regla de datos sintéticos).
- Sincronía entre código de Edge Functions local y desplegado.
- Logs de ejecución de cron jobs últimos 30 días.
- Si las 46 vistas públicas son materializadas o regulares.
- Grep exhaustivo de `from('...')` y `.rpc('...')` en frontend.
- Revisión completa de las 1.286 funciones SQL.
- Revisión completa de las 385 políticas RLS.

Estas tareas aparecen arriba como ítems específicos.
