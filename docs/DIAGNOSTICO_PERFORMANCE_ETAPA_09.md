# Diagnóstico — ETAPA 09 · Performance advisors

Fecha: 2026-12-27
Alcance: 4 lints INFO del advisor `performance` de Supabase.
Análisis estático. Sin cambios en producción.

---

## Universo

| Lint | Nivel | Instancias | Acción |
|---|---|---|---|
| `unindexed_foreign_keys` | INFO | 70 FKs | Accepted_risk (97% columnas auditoría) |
| `no_primary_key` | INFO | 0 tablas | ✅ Sin ocurrencias reales |
| `unused_index` | INFO | 504 índices | Accepted_risk (riesgo de regresión > beneficio) |
| `auth_db_connections_absolute` | INFO | 1 config | Decisión del usuario (Supabase Dashboard) |

## 1. `unindexed_foreign_keys` (70)

**Hallazgo**: 68 de las 70 FKs (97%) son columnas de auditoría:

```
_by$ | _user$ | by_user
```

Ejemplos:
- `created_by`, `updated_by`, `signed_by`, `revoked_by`, `handled_by`
- `attended_by`, `held_by`, `decided_by`, `reviewed_by`
- `by_user`, `done_by`

Todas referencian `profiles.id` o `auth.users.id`.

**Por qué no es un problema**:

1. **No se consulta en esa dirección**: SOFA nunca pregunta "dame todos los
   appointments atendidos por este usuario". Siempre se parte del appointment
   y se lee el `attended_by`.

2. **No hay cascada**: `profiles` NUNCA se borra en SOFA. El patrón es
   `is_active = false`. Sin `DELETE`, no hay escaneo del child table.

3. **Costo de añadir el índice supera el beneficio**: cada INSERT/UPDATE
   sobre la tabla hija actualizaría un índice extra, sin query real que lo
   use.

**Los 2 restantes** (`email_preferences.topic`, `email_queue.topic`)
referencian `email_topics.code`. Cambios de topics son raros (migración),
lookup por topic es por texto directo. Similar categoría.

**Decisión**: accepted_risk. Si en el futuro se añade un reporte "trabajo
realizado por usuario X", añadir índice solo para las columnas consultadas.

## 2. `no_primary_key` (0)

El query SQL devuelve **0 tablas en `public` sin PK**. El lint INFO del
advisor existe como regla, pero no tiene ocurrencias activas.

**Decisión**: ✅ Sin acción. Todas las tablas tienen PK.

## 3. `unused_index` (504)

**Hallazgo**: `pg_stat_user_indexes` reporta 504 índices con `idx_scan = 0`
(excluyendo `*_pkey` y `*_key`).

**Por qué NO borrar automáticamente**:

1. **Estadísticas pueden estar incompletas**: `pg_stat_user_indexes` cuenta
   scans desde el último reset de estadísticas. Un índice que se usa en
   reportes mensuales, cierres de fin de año, o funciones admin
   infrecuentes puede aparecer como no usado en una ventana corta.

2. **Riesgo de regresión**: borrar un índice usado por una query ejecutada
   en el próximo deploy puede explotar la BD. Impacto operativo >
   beneficio de espacio liberado.

3. **Patrón SOFA**: muchos índices son `*_organization_id_idx` o
   `*_status_idx` creados preventivamente para listados paginados. El
   advisor no sabe si la query que los usaría está desactivada por
   configuración de rol o feature flag.

**Recomendación**:

- No borrar índices sin primero correr un análisis de queries reales
  con `pg_stat_statements` y ventanas de ≥ 30 días post-reset.
- Priorizar revisión de índices sobre tablas muy escritas si
  diagnóstico de I/O lo justifica.
- Si se aborda en el futuro, iterar en lotes pequeños (10 índices a la
  vez), con observabilidad activa.

**Decisión**: accepted_risk. Documentado para auditoría futura cuando
se tenga baseline de observabilidad.

## 4. `auth_db_connections_absolute` (1 config)

**Hallazgo**: Supabase recomienda usar estrategia porcentual de
conexiones para Auth en lugar de absoluta, por elasticidad al escalar
instancia.

**Dónde cambiar**: Supabase Dashboard → Settings → Database → Auth
connections, cambiar de "absolute" a "percentage".

**Impacto**: configuración puramente administrativa. No requiere cambio
de código ni de schema.

**Decisión**: queda a decisión del usuario. Es cambio de configuración de
instance, no de app. Cuando se escale el tamaño de instancia, considerar.

## Resumen ejecutivo

Los 4 performance advisors son todos **INFO**, sin impacto operativo
actual:

- 2 son accepted_risk estructural (FKs de auditoría, índices
  preventivos).
- 1 es falso positivo (no_primary_key = 0).
- 1 es decisión administrativa del usuario (auth_db_connections).

**Sin acción correctiva en producción**. Base de datos saludable desde
el punto de vista de advisors.

## Deuda documentada

| ID | Punto | Trigger |
|---|---|---|
| PERF-01 | 68 FKs de auditoría sin índice — añadir si surge reporte "trabajo por usuario" | Nuevo reporte |
| PERF-02 | 504 índices potencialmente no usados — requieren ventana de observación con `pg_stat_statements` ≥ 30 días | Diagnóstico I/O |
| PERF-03 | Auth connections: estrategia absolute → percentage | Escalado de instance |
