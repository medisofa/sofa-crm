# MIGRATION_STATUS — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Divergencia entre el esquema versionado en GitHub y el esquema real en Supabase producción.

---

## 1. Estado del repo

- **275 archivos** en `supabase/migrations/*.sql`.
- Convención histórica mezclada: algunas con prefijo numérico (`060_estabilizacion.sql`, `231_demo_scenario_refresh.sql`), otras con prefijo de fecha (`20261129_cita_notificaciones.sql`, `20261209_support_view_ttl_and_break_glass_hardening.sql`).
- Hasta hace horas, **3 archivos tenían naming inválido** (Supabase CLI los saltaba silenciosamente). **Corregido por PR #347** (draft, pendiente de merge).

## 2. Estado de producción

- Supabase CLI local (`supabase db reset`) actualmente **no reconstruye** el esquema de producción por varios bloqueantes conocidos (ver §4).
- La función de verificación cruzada entre el repo y producción es manual.

## 3. Comparación numérica

| | Repo (archivos de migración) | Producción (estado real) | Brecha |
|---|---:|---:|---:|
| Tablas totales | ~derivadas de migraciones | 325 (303 public + 22 app) | ~50 probablemente no versionadas |
| Funciones SQL | ~derivadas de migraciones | 1 286 | difícil cuantificar sin dump |
| Cron jobs | 5 declarados en migraciones | 32 activos | **27 sin versionar** |

> El número exacto de objetos huérfanos (existen en prod pero no en el repo) solo se podrá cerrar con un `pg_dump --schema-only` sanitizado — tarea del PR 3 del roadmap de [#346](https://github.com/medisofa/sofa-crm/issues/346).

## 4. Bloqueantes conocidos para `supabase db reset` en limpio

Verificados durante trabajo previo de esta sesión (intento fallido de levantar Supabase local):

### 4.1 Naming inválido en 3 archivos → **resuelto en PR #347**

- `20261028b_view_as_secretaria_y_fail_open_role_for_org.sql`
- `20261028c_revoke_anon_on_session_functions.sql`
- `perf_indexes.sql`

PR renombra con naming canónico `<timestamp>_name.sql`.

### 4.2 Cinco migraciones programan `cron.schedule(...)` → **resuelto en PR #348**

- `20261129_cita_notificaciones.sql` → `citas-recordatorio-24h`
- `20261209_support_view_ttl_and_break_glass_hardening.sql` → `support_view_auto_close`
- `20261203_appointments_hold_motor.sql` → `agenda-release-expired-holds`
- `231_demo_scenario_refresh.sql` → `sofa_demo_refresco`
- `258_agenda_diaria_medico.sql` → `sofa_agenda_medico`

En Supabase local, `pg_cron` no está habilitado por defecto y las llamadas explotan con `schema "cron" does not exist`. PR agrega guard `if exists (select 1 from pg_extension where extname = 'pg_cron')`.

### 4.3 Tabla custom de versionado `app.schema_migrations` no versionada

La migración `060_estabilizacion.sql` y otras hacen `INSERT INTO app.schema_migrations` asumiendo que la tabla existe. En producción existe; en local, no.

### 4.4 Once funciones del CORE no versionadas

Descubiertas al intentar `supabase db reset` en esta sesión. Están en producción pero **no en el repo**:

1. `public.register_new_user(...)`
2. `public.visible_org_ids(...)`
3. `public.role_for_org(...)`
4. `public.can_orgs(...)`
5. `public.clinical_role(...)`
6. `public.patient_access(...)`
7. `public.email_user_orgs(...)`
8. `public.inbox_user_sees(...)`
9. `public.require_mfa_fresh(...)`
10. `public.mfa_ok(...)`
11. `public.mfa_fresh(...)`

Estas funciones son el **núcleo del modelo de autorización** de SOFA — están referenciadas por decenas de políticas RLS. Sin ellas versionadas, no hay forma de reconstruir el backend desde el repo. **Trabajo de PR 3** del roadmap.

### 4.5 ~27 cron jobs sin versionar

De los 32 jobs activos en producción, solo 5 están en migraciones del repo (ver §4.2). Los otros 27 fueron creados en algún momento directamente en producción o por una migración cuyo archivo se perdió. Candidatos a indagar:

- `email-drain-tick`, `sofa_alertas_diarias`, `sofa_auditoria_muestra`, `sofa_avisos_diarios`, `sofa_avisos_limpieza`, `sofa_avisos_pacientes`, `sofa_avisos_pagos`, `sofa_avisos_portal`, `sofa_bandeja_cierre`, `sofa_cuotas_mensuales`, `sofa_ecf_seguimiento`, `sofa_glosas_plazo`, `sofa_habilitacion_vencimientos`, `sofa_noticias_diarias`, `sofa_onboarding_30`, `sofa_perf_purge`, `sofa_perf_size`, `sofa_recordatorios_citas`, `sofa_renegociacion_tarifas`, `sofa_resumen_semanal`, `sofa_resumen_staff_preparacion`, `sofa_seguimiento_citas`, `sofa_seguimiento_codigos`, `sofa_seguridad_recordatorios`, `sofa_suscripciones`, `sofa_verificacion_manana`, `sofa_vincular_pacientes`.

## 5. PRs de hygiene de migraciones (abiertos, mi autoría)

| PR | Estado | Qué hace |
|---|---|---|
| [#345](https://github.com/medisofa/sofa-crm/pull/345) | draft | `.gitignore`: ignorar `supabase/.temp/` (cache de Supabase CLI) |
| [#347](https://github.com/medisofa/sofa-crm/pull/347) | draft | Rename de 3 archivos con naming inválido (3 renames, 0 cambios de contenido) |
| [#348](https://github.com/medisofa/sofa-crm/pull/348) | draft | Guard de `pg_cron` en 5 migraciones con `cron.schedule` |

Ninguno modifica schema ni lógica. Son cambios de higiene para que entornos locales/CI puedan reconstruir el esquema paso a paso.

## 6. Convención de migraciones a adoptar (propuesta, pendiente de aprobación)

> **No implementado**: propuesta para que Gustavo apruebe o rechace.

Para evitar más divergencias:

### 6.1 Naming obligatorio

`<timestamp>_<snake_case_descripcion>.sql` donde `<timestamp>` es `YYYYMMDDHHMMSS` o `NNN` (3 dígitos) para migraciones legacy. No se permite sufijo de letra (`28a`, `28b`) — si hace falta varias en un día, usar hora diferente.

### 6.2 Flujo de migración

Ya establecido en `CLAUDE.md` §2:

1. **Primero aplicar en producción** con `mcp__Supabase__apply_migration`.
2. **Después documentar en `supabase/migrations/`** con nota "ya aplicado en producción".
3. **Nunca al revés**.

Esta regla es específica de SOFA y tiene razones históricas; cualquier intento de "reset local primero" fracasa por §4.

### 6.3 Guard de extensiones opcionales

Toda migración que use `cron.*`, `net.*`, `vault.*` u otra extensión que pueda no estar en local **debe** envolver el bloque con `if exists (select 1 from pg_extension where extname = '<ext>')`.

Ver PR #348 como patrón de referencia.

### 6.4 Ningún `DROP TABLE` sin coordinación

Dado el precedente de fuga entre orgs, **ningún agente** debe hacer `DROP TABLE` en una migración sin discutirlo con Gustavo primero.

## 7. Trabajo abierto

Documentado en `BACKEND_PENDING.md` §Migraciones:

- Recuperar las 11 funciones del CORE en migraciones versionadas.
- Recuperar las 27 cron jobs en migraciones versionadas.
- Clasificar por dominio las ~50 tablas huérfanas.
- PR 3 del roadmap de [#346](https://github.com/medisofa/sofa-crm/issues/346): dump sanitizado del schema de prod.
