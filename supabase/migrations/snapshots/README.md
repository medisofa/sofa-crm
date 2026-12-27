# Snapshots documentales de las ETAPAS 02-08

Este directorio contiene 68 archivos `.sql` que **NO son migraciones
ejecutables**: son **snapshots byte-a-byte** del estado de producción
generados durante el proyecto defensivo multi-etapa (ETAPAS 02-08),
antes de que ETAPA 10 sincronizara las 278 migraciones reales de prod
al directorio padre `supabase/migrations/`.

## Por qué viven acá y no en `supabase/migrations/`

Supabase CLI sólo procesa archivos `.sql` directamente en
`supabase/migrations/`. Al estar acá en un subdirectorio, Supabase CLI
los **ignora** durante `db reset`, `db push` y `db pull`, lo que evita
que:

- Se intercalen con las 278 migraciones reales y corrompan la secuencia
  de `db reset`.
- Rompan el check CI `Supabase Preview` al redeclarar objetos ya
  creados por las migraciones reales.

## Qué contienen

Snapshots documentales del proyecto defensivo:

- Tablas base + Pfinal de ETAPA 02 (433 objetos versionados).
- Policies migradas en ETAPA 03 (`TO PUBLIC` → `TO authenticated`).
- Buckets + policies de Storage de ETAPA 04.
- Varios documentos intermedios (seeds, hardening tests).

## Valor documental

Siguen siendo útiles para:

- Lectura histórica del proyecto defensivo (`docs/CIERRE_PROYECTO_DEFENSIVO.md`).
- Reconstrucción manual de un estado parcial si las 278 reales se
  perdieran (poco probable).
- Auditoría de la secuencia de hardening.

## No ejecutar

No correr estos archivos contra una base de datos real. El estado que
representan ya está presente en producción vía las 278 migraciones
canónicas de `supabase/migrations/`.
