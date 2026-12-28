# Estado del proyecto SOFA

Snapshot: 2026-12-25
Versión en producción: 5.72.1 (según js/version.js de main)
HEAD de main: e60da95 — chore(migrations): snapshot 8 satelites de providers (PR 10.2b, ETAPA 02) (#368)

## PRs abiertos

| Número | Título | Autor | Estado | Bloqueador |
|---|---|---|---|---|
| #367 | Pruebas de permisos de contrato y cambio de ARS | medisofa | En revisión | Aprobación pendiente |
| #361 | Corrección clínica 5.72.2 y QA 8.1 | medisofa | En revisión | Coordinar versión con #352 |
| #355 | Cierre documental de ETAPA 01 | medisofa | Borrador | Conciliar tres documentos con #350 |
| #352 | SOFA 5.73.0 · Navegación opcional de Agenda y contexto por rol | medisofa | Borrador | Pendiente de revisión del borrador |
| #350 | [CLAUDE][ETAPA-00] Inventario y estabilización del backend | medisofa | Abierto | [Tres bloqueantes de Codex](https://github.com/medisofa/sofa-crm/pull/350#issuecomment-7992073266) |
| #337 | perf(rls): fusionar 20 multiple_permissive_policies en 7 tablas | medisofa | Borrador | Pendiente de revisión del borrador |
| #336 | sec(rls): revocar EXECUTE a anon de 3 funciones DEFINER internas | medisofa | Borrador | Pendiente de revisión del borrador |

## Pendientes por owner

### Claude Code
- Verificar #336, dependencias del esquema y restauración sintética.

### Codex
- Contrastar las simulaciones de correo con las plantillas activas cuando se autorice su lectura.

### Gustavo (decisiones)
- ADR-AGENDA-01 sobre la activación posterior de la navegación unificada. #352 mantiene el indicador desactivado.
- ADR-D1 a D7 sobre migraciones, staging, CI, protección y roles.
- ADR-R-D1 a R-D5 sobre respaldo y recuperación.
- Confirmar correspondencia y resolver ADR-ETAPA01-D1 y D2 sobre #336 y seed.

## Última ejecución del protocolo ETAPA 01
- Claude Code: 5 merges (#345, #353, #347, #348, #354).
- Codex: contrato de Agenda, inventario de llamadas, coordinación, 257 tablas clasificadas, #313 cerrado por redundancia sin merge, 12 capturas (6 simulaciones de correo), comentario de revisión en #350 y tres hallazgos de #354.
