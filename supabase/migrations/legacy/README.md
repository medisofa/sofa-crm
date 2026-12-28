# Migraciones legacy con prefix corto

Este directorio contiene 256 archivos `.sql` con prefix corto (`060_`,
`197_`, `278_`, etc.) que son **snapshots documentales históricos** de
migraciones aplicadas a producción antes de que SOFA adoptara el patrón
de version-id de 14 dígitos de Supabase CLI.

## Por qué viven acá

Supabase CLI procesa todos los `.sql` del directorio `supabase/migrations/`
en orden lexicográfico. Al ser `0` < `2`, los archivos con prefix `060_`,
`197_`, etc. corren **antes** de los `20261...` (14-digit). Pero su
contenido depende de funciones, tablas o datos que:

1. Se crearon con migraciones predecessoras que ya no están en el repo.
2. O existen en `supabase_migrations.schema_migrations` como una de las
   278 migraciones con version-id de 14 dígitos — que en `db reset` corren
   **después** de estos legacy.

Resultado: el check CI `Supabase Preview` fallaba porque, por ejemplo,
`060_estabilizacion.sql` intentaba parchar funciones de QA que todavía
no existían al ejecutarse en orden lexicográfico.

## Solución

Mover los 256 legacy a este subdirectorio. Supabase CLI **ignora**
subdirectorios, por lo que `db reset` ahora corre solo las 278 reales
pulled de prod — y esas son byte-a-byte el estado canónico de producción.

## Valor documental

Los archivos siguen siendo útiles para:

- Lectura histórica de la evolución del esquema.
- Auditoría de tests legacy (`*_test.sql`).
- Reconstrucción manual de un estado parcial si fuera necesario.

## No ejecutar

No correr estos archivos contra una base de datos real. El estado que
representan ya está presente en producción vía las 278 migraciones
canónicas de `supabase/migrations/`.
