# BACKEND_INVENTORY — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00 (inventario, solo lectura)
> **Fuente de verdad**: Supabase project `bpwjhgpzhzhiocoxrvzq` (consulta directa, no derivado de GitHub).
> **Estado**: inventario inicial verificado contra producción. Algunas cifras divergen de las reportadas previamente — ver §9.

---

## 1. Resumen numérico

| Categoría | Cantidad | Fuente |
|---|---:|---|
| Tablas `public` | **303** | `information_schema.tables` |
| Tablas `app` | **22** | `information_schema.tables` |
| Vistas `public` | **46** | `information_schema.views` |
| Vistas `app` | **0** | — |
| Políticas RLS `public` | **375** | `pg_policies` |
| Políticas RLS `app` | **10** | `pg_policies` |
| **Total RLS** | **385** | — |
| Funciones `public` | **668** | `pg_proc` |
| Funciones `app` | **618** | `pg_proc` |
| **Total funciones SQL** | **1 286** | — |
| Funciones `SECURITY DEFINER` (public+app) | **948** | `pg_proc.prosecdef` |
| Buckets de Storage | **7** | `storage.buckets` |
| Edge Functions activas | **6** | Supabase API |
| Cron jobs activos | **32** | `cron.job` |
| Roles distintos en uso | **9** | `organization_users.role_code` |
| Migraciones versionadas en el repo | **275** | `supabase/migrations/*.sql` |
| Archivos JS del cliente | **252** | `find js -name '*.js'` |

## 2. Breakdown de tablas `public` por dominio

Clasificación por prefijo del nombre (automática, puede incluir falsos positivos):

| Dominio | Tablas |
|---|---:|
| `other` (sin prefijo canónico) | 152 |
| providers / services / tariffs | 22 |
| claims / radicacion / submission | 14 |
| audit / logs | 14 |
| payments / billing / honorarios / sofa_* | 13 |
| communications (email, inbox, notif) | 11 |
| patients | 9 |
| auth / user | 7 |
| ars | 5 |
| hospital | 4 |
| organizations | 3 |
| tasks | 1 |
| support_view / break_glass | 1 |
| appointments / agenda | 1 |

> **Nota**: el grupo `other` es el 50% del total. Clasificar estas 152 tablas por dominio real es trabajo pendiente — ver `BACKEND_PENDING.md`.

## 3. Schema `app` (22 tablas)

El schema `app` es la capa de **helpers y utilidades internas** del backend (QA, patches, control de sesiones, etc.). No es consumida directamente por el frontend salvo a través de RPCs explícitas.

Inventariar detalle en `DATABASE_SCHEMA.md`.

## 4. Edge Functions (6 activas)

| Slug | verify_jwt | Último deploy | Rol operativo |
|---|:---:|---|---|
| `admin-users` | ✓ | hace ~2.5 meses | Alta/baja/edición de usuarios (super_admin) |
| `crear-usuario` | ✓ | hace ~1.3 meses | Onboarding de usuarios |
| `restablecer-clave` | ✓ | hace ~1.3 meses | Reset de contraseña |
| `enviar-correos` | ✓ | hace **1 día** | Puente a Resend (drain de bandeja email) |
| `calendario-medico` | ✗ | hace ~5.5 meses | Feed iCal público para médicos |
| `market-intel` | ✗ | hace ~1 mes | Inteligencia externa (sin JWT, revisar riesgo) |

Detalle en `EDGE_FUNCTIONS.md`.

## 5. Buckets de Storage (7 privados)

Todos los buckets están configurados como **privados** (no públicos) según la convención del proyecto. Los nombres específicos y sus políticas se documentan en `BACKEND_CONTRACTS.md` §Storage.

> ⚠️ **Precedente**: ya hubo una fuga de datos entre organizaciones vía Storage. Cualquier cambio en RLS de buckets debe ser revisado con escrutinio especial (ver `CLAUDE.md` §1).

## 6. Roles de aplicación (9 distintos en uso)

Según `organization_users.role_code` al 2026-12-22:

| role_code | Usuarios | Orgs | Activos | Nota |
|---|---:|---:|:---:|---|
| `client` | 19 | 7 | ✓ | Rol principal portal cliente |
| `capturer` | 6 | 5 | ✓ | Captura de datos (digitador ARS) |
| `super_admin` | 3 | 1 | ✓ | Administración plataforma |
| `billing` | 2 | 1 | ✓ | Facturación |
| `assistant` | 2 | 1 | ✓ | Asistente (nombre en inglés) |
| `glosas` | 2 | 1 | ✓ | Gestión de glosas |
| `auditor` | 1 | 1 | ✓ | Auditoría |
| `asistente` | 1 | 1 | ✗ | **⚠️ Duplicado con `assistant`** (todo inactivo) |
| `admin` | 1 | 1 | ✓ | Admin de organización |

**Hallazgos**:
- `assistant` + `asistente` conviven: typo o residuo de migración de código. Verificar con `js/utils/permissions.js` qué `FAMILIAS_ROL` espera y si ambos se mapean al mismo conjunto de permisos. Tarea en `BACKEND_PENDING.md`.
- El inventario previo reportaba **11 roles**; hoy hay 9 en uso. Los 2 faltantes pueden existir en `js/utils/permissions.js` sin usuario asignado aún (p. ej. `operations`, `admin_sofa`). Verificar.

## 7. Cron Jobs (32 activos en producción)

Cadencias y nombres completos en `BACKEND_CONTRACTS.md` §Cron. Los relevantes:

- **5 de ellos están codificados en migraciones versionadas del repo** (ver PR #348 que agrega guard de `pg_extension`):
  - `citas-recordatorio-24h`, `support_view_auto_close`, `agenda-release-expired-holds`, `sofa_demo_refresco`, `sofa_agenda_medico`
- **27 adicionales** están en producción pero **no aparecen en las migraciones versionadas del repo** → candidatos a estar en las 11 funciones del CORE no versionadas (ver `MIGRATION_STATUS.md` §4).

## 8. Migraciones (275 archivos vs 303+22 tablas)

Repo: **275 archivos** en `supabase/migrations/`. Base real: 325 tablas (public + app). La brecha se cubre con:

1. Migraciones aplicadas directamente en producción que nunca se versionaron en el repo (ver §4 de `MIGRATION_STATUS.md`).
2. Tablas de sistema internas de Supabase (no son migraciones de la app).

Detalle en `MIGRATION_STATUS.md`.

## 9. Divergencias con el inventario reportado previamente

El brief de la etapa 00 mencionaba:

| Métrica | Reportado | Real al 2026-12-22 | Nota |
|---|---:|---:|---|
| Tablas públicas | 257 | **303** | +46; crecimiento en ~2 meses |
| Políticas RLS | 375 | **385** | +10 en schema `app` |
| Edge Functions | 6 | 6 | ✓ coincide |
| Archivos JS | 252 | 252 | ✓ coincide |
| Roles | 11 | **9 en uso** | 2 posibles sin usuarios (verificar) |
| Buckets | 7 | 7 | ✓ coincide |

> **Importancia**: el crecimiento de 257 → 303 tablas en ~2 meses confirma que SOFA está en expansión activa. El riesgo de duplicación ChatGPT ↔ Claude es alto si no hay inventario vigente consultado antes de cada cambio.

## 10. Lo que NO se verificó en este inventario (honestidad)

- Dependencias entre funciones SQL (grafo de `pg_proc` → `pg_depend`).
- Índices totales y su uso real.
- Volumen de filas por tabla (seguimos las reglas de datos sintéticos: no consulto filas).
- Sincronía entre el código de Edge Functions en el repo (`supabase/functions/`) y lo desplegado en el panel.
- Ejecución real de cron jobs en los últimos 30 días.
- Si las **46 vistas de `public`** son materializadas o regulares.
- Cuántas de las **948 funciones `SECURITY DEFINER`** no tienen `search_path` fijado (vector de riesgo conocido).

Estas quedan como tareas abiertas en `BACKEND_PENDING.md`.
