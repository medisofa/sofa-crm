# Estado del proyecto SOFA

Corte del 27 de diciembre de 2026 sobre bc671f3 (#423), con la rama original basada en #420. La base declara 5.72.1. La consolidación propone 5.73.0. La publicación de esta versión requiere autorización de Gustavo.

## Cambios reunidos para revisión

| Procedencia | Resultado en la rama |
|---|---|
| #352, #361, #394 | Agenda y cambios de consultorio usan una versión común. Se conservan el contexto de #352 y la prueba de respuesta tardía de #394. Agenda unificada continúa desactivada. |
| #367, #374, #379, #391 | QA de tarifas, recepciones, lotes, hospitalización, planes y datos sintéticos. |
| #396 | La prueba de flujo distingue atendidas y facturadas. El nuevo perfil completo incluye la cartera histórica sobre PostgreSQL aislado. |
| #407, #412, #414 | Diagnósticos de sintaxis, alcance de políticas y orden de la reversión. Sus códigos de salida siguen reflejando pendientes de backend. |
| #355 | Documentación, decisiones y capturas históricas. Las tres versiones de Codex que coinciden en ruta con #350 se conservan en [el archivo de la etapa 01](docs/coordination/archivo/etapa01/). Claude puede mantener sus originales en docs/coordination/backend. |

Los PR son antecedentes de una sola propuesta. Revisar la consolidación en conjunto evita aplicar dos veces los cambios de Agenda o retroceder la versión de la caché. Los documentos de etapas anteriores describen sus cortes originales.

## Pendientes por responsable

### Claude Code

1. Antes del próximo despliegue automático, conciliar el historial del avance de #413 y retirar la reversión manual del directorio de ejecución automática. En el control posterior a #415, el catálogo mostraba las 29 políticas solo para authenticated. El riesgo identificado corresponde a una ejecución futura.
2. Corregir los errores de sintaxis en los tres snapshots de #407. Revisar los siete casos de PUBLIC implícito de #412 y comparar las declaraciones repetidas. El resultado en producción y una reconstrucción desde cero deben validarse por separado.
3. Para #360, reconstruir desde cero en un entorno desechable, registrar las versiones aplicadas, probar permisos con cuentas sintéticas y automatizar la comprobación. Hay configuración local en #420. No se encontró un workflow que ejecute literalmente supabase db reset.
4. Resolver las tres vistas ausentes y la proyección de datos personales de Agenda. Ver [el contraste de contratos](docs/coordination/frontend/CONTRATOS_423.md).
5. #350 y #337 ya están integrados. #423 sustituyó a #336. La afirmación de restauración completa de #422 requiere evidencia de un ensayo reproducible. En el corte #423 persisten los errores de sintaxis y la reversión numerada.

### Codex

- #351 requiere validación visual en staging y aprobación de la navegación por rol antes de activar Agenda. Las pruebas locales simulan sesiones.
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
