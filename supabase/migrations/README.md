# `supabase/migrations/`

Migraciones de base de datos de SOFA CRM.

## Patrón actual: migraciones aplicadas primero en producción

Este repositorio opera bajo el patrón documentado en `CLAUDE.md §2`:

> Toda migración de base de datos se aplica primero en producción
> (`mcp__Supabase__apply_migration`) y después se documenta en
> `supabase/migrations/` con la nota "ya aplicado en producción" — nunca al revés.

Por eso cada archivo en esta carpeta refleja un estado que ya existe en el
proyecto de producción `bpwjhgpzhzhiocoxrvzq`. El CI valida este patrón con el
workflow `.github/workflows/migrations-applied-first.yml` y la etiqueta
`aplicada-primero: no aplica` en los snapshots informativos se usa para que el
guard CI los ignore.

## Tipos de archivo

| Prefijo / sufijo | Significado |
|---|---|
| `YYYYMMDDHHMMSS_*.sql` | Migración aplicada primero en prod y luego documentada aquí |
| `*_snapshot.sql` | Snapshot informativo del estado de prod, con guard `raise exception` inicial |

Los snapshots tienen el guard porque capturan objetos ya presentes en prod,
así que **no deben ejecutarse en prod** (crearían duplicados o fallarían). En
entornos nuevos (`supabase db reset`), el guard es temporal — se removerá cuando
ETAPA 02 complete las dependencias que faltan.

## Estado del snapshot del CORE (al 2026-12-24)

El PR 3 del roadmap de [#346](https://github.com/medisofa/sofa-crm/issues/346)
dejó **39 objetos del CORE** versionados por primera vez:

| Archivo | Paso | Objetos |
|---|---|---|
| `20261220000000_core_extensions_snapshot.sql` | 3.4 | 2 extensiones (pgcrypto, pg_trgm) |
| `20261223_core_app_functions_snapshot.sql` | 3.1 | 15 funciones `app.*` del CORE |
| `20261223000001_core_app_dependencies_snapshot.sql` | 3.2 | 6 funciones `app.*` dependientes |
| `20261223000002_core_public_tables_snapshot.sql` | 3.3 | 7 tablas CORE puras |
| `20261224000000_core_app_extra_helpers_snapshot.sql` | 3.2.b | 2 funciones `app.*` correctivas |
| `20261224000001_core_domain_public_tables_snapshot.sql` | 3.3.b | 7 tablas de dominio |

**Las 23 funciones del CORE de autorización:**

```
Núcleo (3.1):
  mfa_ok, mfa_fresh, require_mfa_fresh, role_for_org, can, can_orgs,
  visible_org_ids, my_operator_ids, clinical_role, clinical_mode,
  patient_access, capturer_org_ids, capturer_line_ok, capturer_providers,
  assistant_org_ids

Dependientes (3.2):
  assistant_providers, email_user_orgs, inbox_user_sees, view_as_user,
  is_staff, live_capturer_scopes

Correctivas (3.2.b):
  is_active_user, can_operator
```

**Las 14 tablas del CORE:**

```
Puras (3.3, 7 tablas):
  roles, organizations, profiles, organization_users,
  trusted_devices, app_settings, support_view_sessions

De dominio (3.3.b, 7 tablas):
  clinical_settings, service_lines, staff_client_access,
  clinical_emergency_access, assistant_scopes, capturer_scopes, submissions
```

## Por qué `supabase db reset` NO funciona todavía

Durante los pasos 3.3 y 3.3.b descubrimos que el CORE semántico depende de un
conjunto MAYOR que no está versionado:

- **12 tablas de `public`** referenciadas por FK desde el CORE pero fuera del
  inventario de ETAPA 00:

  ```
  procedures, tariffs, health_centers, claim_statuses, claim_locations,
  ars, ars_plans, providers, documents, patients, submission_statuses,
  receptions
  ```

- **6+ funciones `app.*`** referenciadas por policies/comentarios del CORE:

  ```
  i_am_limited_client, client_submission_ok, capturer_any,
  capturer_submission_ok, client_provider_ok, can_clinical
  ```

- **~595 funciones adicionales** del schema `app` que cubren los dominios de
  negocio:

  | Dominio | Prefijo | Aprox |
  |---|---|---|
  | QA harness interno | `qa_run_tests_*` | 120 |
  | Suscripciones y facturación | `sub_*` | 45 |
  | Correos operacionales | `email_*` | 25 |
  | Hospitalización | `hospital_*` | 20 |
  | Tarifas | `tariff_*` | 20 |
  | Glosas y pagos matched | `glosa_*`, `pm_*` | 15 |
  | Reclamaciones | `claim_*` | 15 |
  | Historia clínica | `clinical_*` | 15 |
  | Habilitación MISPAS | `hab_*` | 12 |
  | Otros 12+ dominios | varios | 120 |
  | Utilidades, guards, calendario, portal paciente | varios | 180 |
  | **Total** | | **~595** |

Con solo el 4% del schema `app` versionado, un `db reset` no puede funcionar
aunque removamos los guards. El `db reset` ejecutable es trabajo de ETAPA 02.

## Roadmap ETAPA 02

[#346](https://github.com/medisofa/sofa-crm/issues/346) se extenderá con un nuevo trayecto que capture el resto del
schema en PRs revisables (~20 PRs, uno por dominio funcional):

| Prioridad | Dominio | Razón |
|---|---|---|
| P0 | `qa_run_tests_*` (~120) | Harness interno de regresión |
| P0 | `app.can_clinical()` + resto del CORE clínico | Policies DEFINER-only lo requieren |
| P1 | `handle_new_user()` + `bootstrap_super_admin()` | Sin ellos, un entorno nuevo queda roto |
| P2 | Guards de trigger (`guard_*`, ~25) | Integridad de datos |
| P3 | Suscripciones (`sub_*`) | Revenue |
| P4 | Glosas y pagos (`glosa_*`, `pm_*`) | Valor diferencial |
| P5 | Resto (~400 funciones + ~277 tablas) | |

Al cerrar ETAPA 02 se removerán los **6 guards de aborto** en orden topológico
correcto y `supabase db reset` quedará ejecutable por primera vez.

## Cómo se genera un snapshot informativo

Cuando se descubre que un objeto crítico de prod no está versionado:

1. Extraer el DDL con `pg_catalog`:
   - Funciones: `SELECT pg_get_functiondef(oid) FROM pg_proc WHERE ...`
   - Tablas: combinación de `pg_attribute`, `format_type`, `pg_get_constraintdef`,
     `pg_policies`, `pg_indexes`.
2. Crear archivo con:
   - Header con `aplicada-primero: no aplica` en las primeras 30 líneas
   - Guard `do $$ begin raise exception ... end $$;` que previene ejecución
   - Los `CREATE OR REPLACE FUNCTION` / `CREATE TABLE IF NOT EXISTS` con DDL
     byte-idéntico a prod
   - Bloque de hallazgos al final documentando dependencias no versionadas,
     patrones de seguridad relevantes, y lo que queda pendiente
3. Commit + PR en draft + ready-for-review + merge solo con confirmación
   explícita del usuario.

## Referencias

- `CLAUDE.md §2` — reglas permanentes del repo
- `.github/workflows/migrations-applied-first.yml` — guard de CI
- [#346](https://github.com/medisofa/sofa-crm/issues/346) — roadmap ETAPA 01 y ETAPA 02
