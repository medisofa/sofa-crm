# STAGING_PLAN — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Plan para disponer de una base de datos reproducible en un entorno independiente, usando exclusivamente datos sintéticos.
> **Referencia primaria**: [issue #346](https://github.com/medisofa/sofa-crm/issues/346).

---

## 1. Objetivo

Que cualquier agente (Claude, Codex u otro) pueda **reconstruir SOFA entero desde cero** en su propia máquina o en CI, sin tocar producción, sin datos reales, y sin pedir credenciales a Gustavo.

**Casos de uso**:

1. **Pentest** de Shannon/KeygraphHQ contra un SOFA no-productivo.
2. **Onboarding** de un desarrollador nuevo.
3. **CI**: cada PR corre `db reset` + migrations + tests en un entorno limpio antes de merge.
4. **Debug aislado**: reproducir un bug sin riesgo sobre datos reales.

## 2. Estado actual

**El repo NO es re-ejecutable desde cero** — verificado experimentalmente en esta sesión (ver `MIGRATION_STATUS.md` §4). Al ejecutar `supabase db reset` en limpio, falla en:

1. 3 archivos con naming inválido → **resuelto en PR #347**.
2. 5 bloques de `cron.schedule` sin guard → **resuelto en PR #348**.
3. Tabla `app.schema_migrations` no versionada.
4. 11 funciones del CORE no versionadas (`register_new_user`, `visible_org_ids`, `role_for_org`, `can_orgs`, `clinical_role`, `patient_access`, `email_user_orgs`, `inbox_user_sees`, `require_mfa_fresh`, `mfa_ok`, `mfa_fresh`).
5. ~27 cron jobs no versionados.
6. Varias tablas `app.*` no versionadas.

## 3. Roadmap propuesto (sprint de #346)

| PR | Estado | Alcance | Responsable | Dependencias |
|---|---|---|---|---|
| **1a** | [#347](https://github.com/medisofa/sofa-crm/pull/347) draft | Rename de 3 archivos con naming inválido | Claude | — |
| **1b** | pendiente | Reorganizar 91 archivos `_test.sql` + desacoplar gate QA | Claude | 1a |
| **2** | [#348](https://github.com/medisofa/sofa-crm/pull/348) draft | Guard de `pg_cron` en 5 migraciones con `cron.schedule` | Claude | — |
| **3** | pendiente ⚠️ **el grande** | Dump sanitizado del schema de prod (incluye las 11 funciones del CORE + 27 cron) | Claude | 1a, 2 |
| **4** | pendiente | Seed sintético generado por script, idempotente, reproducible | Claude + Codex | 3 |
| **5** | pendiente | `js/config.local.js` auto-cargado por `supabase start`, apuntando al stack local | Codex | 4 |
| **6** | pendiente | CI workflow con `db reset` limpio en cada PR | Claude | 3, 4 |
| **7** | pendiente | `docs/STAGING.md` + update de `CLAUDE.md` | Codex | 3-6 |

## 4. Diseño del PR 3 (el salto cualitativo)

### 4.1 Problema

El schema vigente en producción tiene objetos que no están versionados. Reconstruirlo "desde cero" significa capturar su estado actual y hacerlo versionable sin exponer datos reales.

### 4.2 Enfoque propuesto

**Dump del schema con `pg_dump --schema-only --no-owner --no-privileges`** → sanitizar → commitear como una migración "snapshot" nueva.

Flujo:

```bash
# 1. Dump en máquina local (NUNCA en el container de Claude: requiere pg_dump, no lo tengo aquí)
pg_dump --schema-only --no-owner --no-privileges \
  --exclude-schema='auth|storage|realtime|supabase_functions|graphql|graphql_public|pgbouncer|pgsodium|pgsodium_masks|vault|net|cron|extensions' \
  -h <prod_host> -U <prod_user> -d postgres > /tmp/sofa-schema-raw.sql

# 2. Sanitizar
# - Reemplazar nombres de owners por 'postgres'
# - Quitar comentarios de extensiones
# - Quitar INSERT en tablas de configuración que contengan PII
# - Verificar que ninguna línea contiene un hostname, token, email o UUID productivo

# 3. Dividir en varias migraciones versionadas
# - 20270101000001_core_schema_snapshot_schema_app.sql
# - 20270101000002_core_schema_snapshot_schema_public.sql
# - 20270101000003_core_schema_snapshot_functions.sql
# - 20270101000004_core_schema_snapshot_rls.sql
# - 20270101000005_core_schema_snapshot_cron.sql (con guard de pg_cron)
```

### 4.3 Consideraciones críticas

- **Las 11 funciones CORE** deben quedar reproducibles idénticamente byte-a-byte a producción, porque **toda la RLS depende de ellas**.
- **Ningún INSERT con datos reales** debe entrar al repo. Verificar con `grep -iE '(cedula|rnc|email@)' snapshot.sql | wc -l` antes de commitear.
- **La migración snapshot sustituye** a varias migraciones legacy. Mantener un documento `docs/coordination/backend/MIGRATION_HISTORY.md` que explique qué migraciones se consolidaron.
- **El snapshot no corre en producción** — producción ya tiene el estado. Solo corre en local y CI.

### 4.4 Validación

Antes de mergear PR 3:

1. `supabase start && supabase db reset` → debe terminar sin errores.
2. Hacer `pg_dump --schema-only` de producción y del local, diffear. El diff debe ser ≤ un umbral aceptable (p. ej. solo metadatos de owner).
3. Correr un test suite mínimo contra el local (CRUD básico en cada dominio).

## 5. Diseño del PR 4 (seed sintético)

### 5.1 Qué incluye

- 3 organizaciones ficticias (p. ej. "Hospital Central Demo", "Consultorio Dra. Pérez", "Clínica Multi-Médicos").
- 11 roles distintos (uno por cada role_code) — permite probar cada vista de la app.
- 20 pacientes con nombres ficticios tipo "Paciente Uno", "Paciente Dos".
- 10 citas en distintos estados.
- 5 reclamaciones con ciclo de vida completo (borrador → enviada → aprobada → pagada).
- 3 ARS ficticias ("ARS Ejemplo A", "ARS Ejemplo B", "ARS Demo").

### 5.2 Convenciones

- Nombres **claramente ficticios** (ningún nombre real, ninguna cédula válida).
- UUIDs **determinísticos** generados por `uuid_generate_v5()` con namespace y seed conocidos, para que el seed sea reproducible byte-a-byte.
- Fechas **relativas a `now()`** para que no envejezcan: "cita hace 2 días", "reclamación hace 30 días".

### 5.3 Entregable

`supabase/seed.sql` (o `supabase/seed/` con un fichero por dominio).

Supabase CLI lo ejecuta automáticamente después de las migraciones en `supabase db reset`.

## 6. Diseño del PR 5 (config local)

Codex lidera. Yo solo defino el contrato que necesita el backend local:

- URL del stack local de Supabase (`http://127.0.0.1:54321`).
- Keys locales (auto-rotadas por el CLI; se generan nuevas en cada `start`).
- Flags para distinguir entorno local vs prod (p. ej. mostrar banner "DATOS SINTÉTICOS" en modo local).

## 7. Diseño del PR 6 (CI)

Workflow nuevo: `.github/workflows/supabase-smoke.yml`.

```yaml
name: Supabase smoke (db reset limpio)
on: [pull_request]
jobs:
  smoke:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: supabase/postgres:...
    steps:
      - uses: actions/checkout@v4
      - name: Install Supabase CLI
        run: brew install supabase/tap/supabase
      - name: Start Supabase local
        run: supabase start
      - name: Reset DB (aplica todas las migraciones + seed)
        run: supabase db reset
      - name: Validate schema
        run: |
          # confirma que las tablas esperadas existen
          # confirma que las funciones CORE existen
          # confirma que no hay RLS "permissive" donde no debería
```

## 8. Reglas durante este sprint (ETAPA 00 + staging)

1. **Ningún cambio funcional en producción**. Solo migraciones de higiene y documentación.
2. **Datos sintéticos siempre**. Nunca copiar dumps reales ni siquiera parciales.
3. **Secretos en Vault**. Nunca en el seed, nunca en el repo.
4. **Cada PR del sprint es draft** hasta aprobación explícita de Gustavo.
5. **Coordinación backend ↔ frontend**: comentarios en #346 antes de cada PR 4-7.

## 9. Riesgos

| Riesgo | Mitigación |
|---|---|
| El dump del schema incluye datos reales por error | Sanitización explícita + grep de PII antes de commit |
| Las 11 funciones CORE cambian durante el sprint | Snapshot congelado en una fecha, re-sincronizar antes de merge final |
| Codex trabaja frontend asumiendo un schema que PR 3 modifica | PR 3 no modifica schema de producción; solo lo captura. Frontend sigue igual |
| Supabase CLI versiones distintas entre dev y CI | Fijar versión del CLI en `.tool-versions` o en el workflow |
| El seed se vuelve desactualizado vs schema real | Regenerar como parte de PR 3 cada vez que haya cambio significativo |

## 10. Decisiones pendientes de autorización (Gustavo)

1. ¿Aprobar el enfoque de dump sanitizado vs reconstruir desde migraciones históricas? (Recomendado: dump — más pragmático).
2. ¿Qué orgs ficticias usar en el seed? (Nombres y perfiles).
3. ¿CI sobre cada PR o solo sobre PRs que tocan `supabase/`? (Recomendado: solo los que tocan `supabase/` para no bloquear PRs de frontend).
4. ¿Pentest de Shannon se ejecuta sobre staging local (laptop del dev) o sobre un entorno cloud dedicado? (Recomendado: local primero, cloud después si Gustavo lo aprueba).
