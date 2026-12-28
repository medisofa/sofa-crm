# Estado del proyecto SOFA

Corte del 27 de diciembre de 2026 sobre 73c66b7 (#427), con la rama original basada en #420. La base declara 5.72.1. La consolidación propone 5.73.0. La publicación de esta versión requiere autorización de Gustavo.

## Cambios reunidos para revisión

| Procedencia | Resultado en la rama |
|---|---|
| #352, #361, #394 | Agenda y cambios de consultorio usan una versión común. Se conservan el contexto de #352 y la prueba de respuesta tardía de #394. Agenda unificada continúa desactivada. |
| #367, #374, #379, #391 | QA de tarifas, recepciones, lotes, hospitalización, planes y datos sintéticos. |
| #396 | La prueba de flujo distingue atendidas y facturadas. El nuevo perfil completo incluye la cartera histórica sobre PostgreSQL aislado. |
| #407, #412, #414 | Diagnósticos de sintaxis, alcance de políticas y orden de la reversión. El análisis distingue archivos activos e históricos. |
| #355 | Documentación, decisiones y capturas históricas. Las tres versiones de Codex que coinciden en ruta con #350 se conservan en [el archivo de la etapa 01](docs/coordination/archivo/etapa01/). Claude puede mantener sus originales en docs/coordination/backend. |

Los PR son antecedentes de una sola propuesta. Revisar la consolidación en conjunto evita aplicar dos veces los cambios de Agenda o retroceder la versión de la caché. Los documentos de etapas anteriores describen sus cortes originales.

## Pendientes por responsable

### Claude Code

#425–#427 sincronizaron el historial y archivaron la reversión. El análisis estático de las 280 migraciones activas pasó. El avance 20261226193659 y la reversión archivada coinciden en las 29 políticas de 19 tablas salvo por los roles. La reversión ya no está en el directorio de ejecución automática.

1. Resolver las tres vistas ausentes al corte #423 y acordar la proyección de datos personales de Agenda. Ver [el contraste de contratos](docs/coordination/frontend/CONTRATOS_423.md).
2. De los 45 snapshots históricos, tres conservan errores de sintaxis. Antes de reutilizarlos, revisar también los siete casos de PUBLIC implícito. El diagnóstico conserva la salida 1 por estos errores históricos.
3. #349 y #360 están cerrados. El análisis sintáctico no comprueba una restauración ni los permisos en ejecución.

### Codex

- #351 requiere validación visual en staging y aprobación de la navegación por rol antes de activar Agenda. Pasaron agenda-context-roles, agenda-entrega1, agenda-respuestas y shell-role-workspace con sesiones sintéticas.
- Revisar con Gustavo y Claude el acceso a firmar-encuentro. La declaración inicial en js/utils/permissions.js incluye client, pero el recorte posterior por ESENCIALES deja la ruta sin roles. La referencia de permisos tampoco la incluye. La interfaz sigue respetando la referencia vigente. No ampliar acceso sin acordar quién puede firmar y comprobar la autorización de servidor.
- Una vez disponible staging, repetir la prueba de aislamiento de pacientes, tarifas y agenda con cuentas desechables y comparar la navegación real con el catálogo de permisos.

### Gustavo

Priorizar la decisión sobre la firma clínica y la aprobación visual de Agenda. Las decisiones registradas en [DECISIONS.md](DECISIONS.md) incluyen el entorno de prueba, protección de main y recuperación. Las decisiones sobre copias y custodia deben preceder al primer ensayo de restauración.

## Cómo verificar esta rama

Con Node 24, Playwright y Chromium local en /usr/bin/chromium, ejecutar desde la raíz. El perfil completo también necesita Docker con la imagen postgres:17-alpine disponible localmente. El contenedor usa datos sintéticos, sin red ni publicación de puertos, y se elimina al finalizar. No configurar una conexión externa.

```bash
npm test
node scripts/check-imports.mjs
node scripts/qa-stage04.mjs --complete > /tmp/sofa-completo.json
SOFA_TABLE_INVENTORY="$PWD/docs/coordination/frontend/ETAPA02_CATALOGO.md" node scripts/check-stage02.mjs
```

Si Playwright está instalado fuera del proyecto, configurar SOFA_PLAYWRIGHT_MODULE con su index.mjs. Para pruebas que buscan Chromium en otra ruta, indicar SOFA_CHROME y SOFA_CHROMIUM. La prueba de cartera histórica solo instala el esquema sintético y la migración de ese módulo. No equivale a restaurar todo Supabase.

Las pruebas de los verificadores requieren Python 3.12 y pglast 8.9. Los diagnósticos reales pueden terminar con código 1 mientras existan hallazgos. El comparador de #412 necesita además el historial Git de #411.

```bash
python3 -m unittest discover -s tests -p 'test_*.py'
python3 scripts/review_snapshots.py
python3 scripts/compare_snapshot_policies.py
python3 scripts/review_policy_pair.py --local
```
