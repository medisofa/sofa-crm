# Sincronización repo ← prod · ETAPA 10

Fecha: 2026-12-27
Alcance: pull de las 278 migraciones aplicadas en producción que no
tenían contraparte en `supabase/migrations/` del repo, para cerrar la
divergencia que hacía fallar el check CI `Supabase Preview`.

---

## Contexto

El patrón canónico de SOFA, descrito en `CLAUDE.md §2`, es:

> "toda migración de base de datos se aplica primero en producción
> (`mcp__Supabase__apply_migration`) y después se documenta en
> `supabase/migrations/` con la nota 'ya aplicado en producción' —
> nunca al revés."

Este patrón invierte el flujo canónico de Supabase (repo = fuente de
verdad). En SOFA la fuente de verdad es `supabase_migrations.schema_migrations`
en la BD remota. El repo es snapshot documental.

A lo largo del tiempo, muchas migraciones se aplicaron a prod via
MCP/Dashboard pero el snapshot al repo quedó con nombre + version
distintos (archivos tipo `271_cierre_accesos_test.sql`, sin version-id
de 14 dígitos), o directamente se olvidó. Resultado:

- 280 migraciones aplicadas en prod.
- 70 con version-id de 14 dígitos coincidente en el repo (`20261XXXYYYYYY_*.sql`).
- **278 con version-id solo presente en prod, no en el repo**.

Supabase CLI compara la tabla `schema_migrations` remota con el
directorio `supabase/migrations/` local. Al detectar 278 versions
remotas no presentes localmente, falla con:

```
Remote migration versions not found in local migrations directory.
```

## Procedimiento

1. **Pull byte-a-byte**: query sobre `supabase_migrations.schema_migrations`
   extrajo `(version, name, statements[])` para las 280 migraciones.
2. **Cruce con repo**: identificadas las 278 que no tenían archivo con
   prefix `<version>_` en `supabase/migrations/`.
3. **Generación de archivos**: para cada una, creado
   `supabase/migrations/<version>_<name>.sql` con el contenido
   reconstruido desde `statements`:
   - Header documental: `ya aplicado en produccion (pull desde
     supabase_migrations.schema_migrations)` — pasa el guard
     `migrations-applied-first.yml`.
   - Línea con version + name.
   - Cada statement del array concatenado con `\n\n` como separador.

## Decisiones

- **No se tocaron los 138 archivos con prefix corto** (`060_`, `271_`,
  `278_`, etc.) que ya existían en el repo. Son legacy documentales
  que Supabase CLI ignora por no tener version-id de 14 dígitos.
- **No se tocaron los 97 archivos "sintéticos"** de ETAPAS 02-08
  con versions `202610..` o `20270205..` no aplicadas a prod. Son los
  snapshots byte-a-byte que generamos durante el proyecto defensivo
  para versionar el estado de `public` + `storage`. Documentalmente
  siguen siendo útiles.
- **No hay cambios en producción**. Esta sincronización es puramente
  del repo hacia el estado remoto.

## Verificación esperada post-merge

- `Supabase Preview` check: ✅ verde (los 278 versions ahora existen
  localmente).
- `migrations-applied-first guard`: ✅ verde (todos los archivos
  nuevos tienen el header "ya aplicado en produccion").
- `supabase db reset` local: parcialmente operativo. Las 278
  migraciones reales reconstruyen prod; los 97 snapshots sintéticos
  pueden fallar al intentar re-crear objetos ya existentes. Es deuda
  conocida y no bloqueante.

## Alcance que queda fuera

- Los 138 archivos legacy con prefix corto (`271_cierre_accesos_test.sql`
  etc.) siguen sin ser migraciones efectivas desde el punto de vista
  de Supabase CLI. Si se quisiera limpiarlos, requiere auditar uno
  por uno si están subsumidos por las 278 reales o si contenían
  trabajo adicional. **Fuera de alcance de esta ETAPA**.
- Los 97 snapshots sintéticos de ETAPAS 02-08 también podrían
  renombrarse a prefix corto para que Supabase CLI no intente
  aplicarlos. **Fuera de alcance de esta ETAPA**.

## Deuda

- **SYNC-01**: 138 archivos legacy prefix corto pendientes de
  auditoría individual.
- **SYNC-02**: 97 snapshots sintéticos ETAPAS 02-08 pendientes de
  renombrar o marcar como no-aplicables.
