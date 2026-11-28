# `public.v_claims` — baseline de rendimiento (2026-11-28)

Medido durante la auditoría post-enjambre (Fase B SUGERIDO S4). Capturado aquí
para tener un punto de comparación antes de refactorizar la vista a LATERAL.

## Contexto

`v_claims` es la vista principal que alimenta el módulo de reclamaciones
(`claims.js`, `glosas.js`, cobros/estado). Compone cada fila de `service_lines`
con:

- 11 subselects correlacionados: glosado total, glosa aceptada, recuperado,
  reconocido, balance, último motivo de glosa, última fecha de pago,
  referencias de pago, última acción histórica, timestamp de última acción,
  estado de discrepancia tarifaria.
- 6 llamadas a funciones `app.*`: `claim_paid_visible` (x4),
  `claim_dossier_ok`, `claim_missing_docs`.
- 8 joins LEFT/INNER contra catálogos (submissions, providers, ars,
  organizations, procedures, claim_statuses, claim_locations, profiles x2).

## Volumen actual en producción

| Tabla                        | Filas |
| ---------------------------- | ----- |
| `service_lines`              |   293 |
| `claim_status_history`       |   827 |
| `payment_line_allocations`   |   336 |
| `tariff_discrepancies`       |    24 |
| `submissions`                |    16 |
| `glosa_items`                |     6 |
| `payments`                   |     2 |

Todos los sub-cálculos son pequeños, dominados por índices
(`perf64_pla_line_ix`, `perf64_csh_line_ix`, `procedures_pkey`,
`claim_statuses_pkey`, `claim_locations_pkey`).

## Baseline medido

```sql
explain (analyze, buffers, format json) select * from public.v_claims limit 100;
```

- **Planning Time**: 208.5 ms
- **Execution Time**: 194.3 ms
- **Total**: 402.8 ms para 100 filas
- Shared hit blocks: 23 424 (todo en cache)

El planning es casi la mitad del costo total. Se debe a que el optimizador
desdobla los 11 subselects correlacionados + 6 funciones por fila, incluso
cuando la ejecución en sí es barata.

## Por qué NO refactorizar ahora

- A 293 `service_lines` la vista no es cuello de botella del usuario (< 0.5 s).
- El "1.2 s/call × 387 llamadas = 464 s" del reporte de la auditoría
  corresponde a condiciones concurrentes/cache frío que el usuario común no
  encuentra. En uso real, la vista está caliente.
- Un LATERAL join bien hecho requiere reescribir los 11 cálculos, verificar
  paridad columna-por-columna contra el consumo de `claims.js`/`glosas.js`
  (rpc `claims_list`, `glosa_pareto`, `cobros_kpi`), y ejecutar las políticas
  RLS con `SECURITY INVOKER` explícito. Riesgo alto para una ganancia marginal
  hoy.

## Cuándo refactorizar

Umbral sugerido: cuando `service_lines` supere ~5 000 filas **o** la mediana de
`Execution Time` de esta misma consulta pase de 1.5 s en producción (lo que
ocurra primero).

### Plan para ese refactor (borrador, no ejecutado)

1. Crear `supabase/migrations/<fecha>_v_claims_lateral_refactor.sql` con:
   - `v_claims_v2` idéntica en columnas pero construyendo los 11 agregados
     con `LEFT JOIN LATERAL` por `l.id`.
   - `grant select on public.v_claims_v2 to authenticated;`
   - Verificar con `select count(*) from (select * from v_claims except
     select * from v_claims_v2) q;` que da 0 filas.
2. Benchmark side-by-side:
   ```sql
   explain (analyze, buffers) select * from public.v_claims     limit 100;
   explain (analyze, buffers) select * from public.v_claims_v2  limit 100;
   ```
3. En un PR separado, `drop view v_claims; alter view v_claims_v2 rename
   to v_claims;` + rollback inmediato si algún RPC consumidor falla.

## Consumidores de `v_claims` a verificar en el refactor

- `js/services/claims.js` → `claims_list`, `claims_detail`
- `js/services/glosas.js` → `glosa_pareto`, `glosa_rate`
- `js/services/cobros.js` → `cobros_kpi`, `cobros_pareto`
- `js/modules/cobros-cliente.js` y `js/modules/cobros-equipo.js`

La proyección de cada consumer debe ser enumerada y validada contra `v_claims_v2`
antes del rename.
