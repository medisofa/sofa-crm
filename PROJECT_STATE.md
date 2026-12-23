# Estado del proyecto SOFA

Snapshot: 2026-12-23
Versión en producción: 5.72.1 (según js/version.js de main)
HEAD de main: 0e53359 — chore(migrations): snapshot de las 6 funciones app.* dependientes del CORE (paso 3.2) (#354)

## PRs abiertos

| Número | Título | Autor | Estado | Bloqueador |
|---|---|---|---|---|
| #352 | SOFA 5.73.0 · Navegación opcional de Agenda y contexto por rol | medisofa | Borrador | Pendiente de revisión del borrador |
| #350 | [CLAUDE][ETAPA-00] Inventario y estabilización del backend | medisofa | Abierto | Sin confirmar |
| #337 | perf(rls): fusionar 20 multiple_permissive_policies en 7 tablas | medisofa | Borrador | Pendiente de revisión del borrador |
| #336 | sec(rls): revocar EXECUTE a anon de 3 funciones DEFINER internas | medisofa | Borrador | Pendiente de revisión del borrador |
| #313 | Feat/agenda role navigation v2 | medisofa | Abierto | Sin confirmar |

## Pendientes por owner

### Claude Code
- Verificar #336, dependencias del esquema y restauración sintética.

### Codex
- Clasificar tablas, preparar #313, realizar QA visual, revisar #350 y actualizar los hallazgos.

### Gustavo (decisiones)
- ADR-D1 a D7 sobre migraciones, staging, CI, protección y roles.
- ADR-R-D1 a R-D5 sobre respaldo y recuperación.
- Confirmar correspondencia y resolver ADR-ETAPA01-D1 y D2 sobre #336 y seed.

## Última ejecución del protocolo ETAPA 01
- Claude Code: 5 merges (#345, #353, #347, #348, #354).
- Codex: respuestas de Agenda, inventario de llamadas y documentos de coordinación (corte C3).
