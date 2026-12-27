# Plan de trabajo de SOFA

## ETAPA 00 · Inventario

Claude documenta esquemas, permisos y dependencias en `backend/BACKEND_INVENTORY.md` (#350). El inventario distingue objetos versionados de los que solo existen en producción.

## ETAPA 01 · Contratos y recuperación

Codex contrasta las llamadas de la interfaz con las migraciones, documenta Agenda y verifica las vistas con datos sintéticos. Claude completa las dependencias del esquema y propone una restauración de prueba. Gustavo resuelve los ADR de DECISIONS.md antes de autorizar cambios en producción.

## ETAPA 02+ · Entorno reproducible

Según [#346](https://github.com/medisofa/sofa-crm/issues/346), reconstruir el esquema en un entorno aislado, cargar datos sintéticos y automatizar las pruebas. Verificar que un equipo nuevo pueda repetir la instalación y restaurar una copia de prueba.

## Próximas etapas propuestas tras #420

Los nombres describen el objetivo de cada entrega. La numeración de Claude y la de Codex han avanzado por separado.

| Orden | Entrega | Responsable | Evidencia para cerrar |
|---|---|---|---|
| 1 | Restauración reproducible | Claude y Codex | Historial conciliado, reversión separada, sintaxis correcta y reconstrucción limpia repetida en CI. |
| 2 | Validación funcional en staging | Ambos | Cuentas de prueba por rol, separación de consultorios, datos sintéticos y resultados de lectura y escritura autorizadas. |
| 3 | Firma clínica y Agenda | Gustavo, Codex y Claude | Decisión de roles, validación de permisos de servidor, revisión visual de ambos modos y aprobación de activación. |
| 4 | Recuperación y continuidad | Gustavo y Claude | Copia cifrada, custodia definida, restauración de ensayo y tiempos documentados. |
| 5 | Operación y mantenimiento | Ambos | Evidencia de verificación de Storage y Edge Functions en entorno aislado, actualización de inventarios y responsable de cada incidencia. |

Consultar [el estado de esta entrega](../../PROJECT_STATE.md) para distinguir pruebas locales de las verificaciones pendientes de servidor. Ninguna fase autoriza por sí sola una fusión o un despliegue.
