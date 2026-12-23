# Plan de trabajo de SOFA

## ETAPA 00 · Inventario

Claude documenta esquemas, permisos y dependencias en `backend/BACKEND_INVENTORY.md` (#350). El inventario distingue objetos versionados de los que solo existen en producción.

## ETAPA 01 · Contratos y recuperación

Codex contrasta las llamadas de la interfaz con las migraciones, documenta Agenda y verifica las vistas con datos sintéticos. Claude completa las dependencias del esquema y propone una restauración de prueba. Gustavo resuelve los ADR de DECISIONS.md antes de autorizar cambios en producción.

## ETAPA 02+ · Entorno reproducible

Según [#346](https://github.com/medisofa/sofa-crm/issues/346), reconstruir el esquema en un entorno aislado, cargar datos sintéticos y automatizar las pruebas. Verificar que un equipo nuevo pueda repetir la instalación y restaurar una copia de prueba.
