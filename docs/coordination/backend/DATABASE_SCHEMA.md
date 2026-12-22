# DATABASE_SCHEMA — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Mapa del esquema físico de producción al 2026-12-22. Fuente: Supabase `bpwjhgpzhzhiocoxrvzq`.

---

## 1. Schemas en uso

| Schema | Rol | Tablas | Vistas | Funciones | Políticas RLS |
|---|---|---:|---:|---:|---:|
| `public` | Datos de aplicación accesibles al frontend vía PostgREST | 303 | 46 | 668 | 375 |
| `app` | Helpers internos (QA, patches, control de sesión, auditoría) | 22 | 0 | 618 | 10 |
| `auth` | Gestionado por Supabase Auth (no tocar) | — | — | — | — |
| `storage` | Gestionado por Supabase Storage (no tocar) | — | — | — | — |
| `cron` | Extensión `pg_cron` (32 jobs activos) | — | — | — | — |

## 2. Dominios funcionales identificados en `public`

Agrupación por prefijo + heurística. **152 tablas quedan en `other`** y requieren clasificación manual — tarea para coordinación con Codex (él conoce mejor qué módulo del frontend consume cada tabla).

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

### 2.3 El grupo `other` (152 tablas)

Representa el 50% de las tablas. Necesita clasificación manual. **Prioridad alta** porque:

1. Es donde con mayor probabilidad existen duplicidades (dos agentes crean algo equivalente por desconocer lo que existe).
2. Codex necesita este mapa para no reinventar frontend sobre tablas que ya existen.

**Tarea para Codex**: en frontend, grepear `from('...')` y `.rpc('...')` y cruzar contra este listado. Documentar en `docs/coordination/frontend/` cuando esa carpeta exista.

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

1. Clasificación manual del grupo `other` (152 tablas).
2. Inventario de las 19 tablas `app` no documentadas.
3. Catálogo de las 46 vistas: cuáles son `SECURITY DEFINER`, cuáles son materializadas, cuáles dependen de otras vistas (riesgo de N+1).
4. Lista completa de extensiones activas (`SELECT extname, extversion FROM pg_extension`).
5. Mapa de FKs principales por dominio (para que Codex entienda el grafo).

Estos se harán después de que Codex haya hecho su propio pass en frontend y podamos cruzar el modelo.
