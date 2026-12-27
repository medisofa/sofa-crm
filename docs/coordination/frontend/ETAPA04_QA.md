# Etapa 04 · Automatización local propuesta

> Corte histórico. Consultar el [estado consolidado](../../../PROJECT_STATE.md) antes de usar estos recuentos o decidir una integración.

El plan de entorno reproducible de #346 y #350 contempla automatizar las pruebas. Este primer paso cubre la interfaz con datos sintéticos. El alcance definitivo de la etapa 04 sigue por confirmar.

## Ejecución

Usar Node 24, Playwright disponible para Node y Chromium en /usr/bin/chromium. Si Playwright se instaló fuera del proyecto, definir SOFA_PLAYWRIGHT_MODULE con la ruta absoluta de su index.mjs. El comando no instala dependencias, arranca servidores ni solicita claves. Ejecutarlo desde la raíz de una copia de confianza.

```bash
node scripts/qa-stage04.mjs > /tmp/sofa-base.json
node scripts/qa-stage04.mjs --integrated > /tmp/sofa-integrado.json
```

El perfil básico ejecuta la comprobación de importaciones, cada archivo tests/*.test.mjs y cuatro pruebas de navegador sobre filtros y búsqueda de reclamaciones, precios y espacio de tarifas. El recuento varía con los archivos de pruebas presentes.

El perfil integrado requiere además los siguientes cambios en el árbol local. No descarga ni mezcla ramas. En main sin estos cambios, missing identifica los archivos ausentes y el proceso termina con código 1 antes de ejecutar las pruebas. La presencia del archivo por sí sola no garantiza que incluya el ajuste de su PR.

| PR | Referencia ensayada | Cobertura adicional |
|---|---|---|
| #367 | 13c75c2 | Importación de tarifas |
| #379 | e0392ad | Lotes, autorizaciones, factura, calidad de radicación e inventario |
| #391 | c470dd5 | Datos sintéticos, Pacientes, reclamaciones, Hospitalización y Mi habilitación |
| #394 | 3a3a011 | Respuestas tardías de Agenda |

Si se integra #352, conservar su lógica de carga y trasladar la prueba de #394 según el comentario en la descripción de ese PR.

## Interpretación

La salida estándar es JSON. La salida de diagnóstico va a stderr. Cada proceso tiene 90 segundos. Un fallo permite continuar con los demás escenarios y deja el resultado global en rojo. El código 0 indica éxito, 1 pruebas fallidas o archivos faltantes y 2 argumentos incorrectos. Los tiempos se expresan en milisegundos.

Un resultado positivo no valida la restauración de #360, las políticas de servidor, los permisos de cuentas reales ni un despliegue. Para ese trabajo siguen pendientes el entorno aislado, la carga de datos sintéticos en él y la ejecución de CI con Claude.

## Repetir el ensayo de #405 sin fusionar ramas

Con Git, tar, Node 24 y Playwright instalados, ejecutar desde la rama de #396.

```bash
node scripts/replay-stage04.mjs > /tmp/sofa-ensayo.json
```

El comando requiere el historial de 268bb2d, del catálogo 920d697 de #361 y de los cuatro commits de la tabla, incluidos sus ancestros comunes. Si aún faltan objetos, en un clon completo de medisofa/sofa-crm se pueden obtener las referencias con el comando siguiente mientras esos commits sigan en el historial de los PR.

```bash
git fetch origin main refs/pull/361/head refs/pull/367/head refs/pull/379/head refs/pull/391/head refs/pull/394/head
```

El ejecutor verifica que los commits estén disponibles, extrae la base con git archive, aplica los cuatro diffs en un directorio temporal, copia el ejecutor y la prueba de flujo de pacientes de esta rama y borra la copia al terminar. No cambia la rama de trabajo, el índice ni los PR. La ejecución está fijada al corte indicado y no acredita cambios posteriores en main. El informe identifica la base y los cuatro commits completos.

El perfil integrado incluye además conciliación, listado y flujo de pacientes. La prueba de flujo separa las citas atendidas sin facturar de las ya facturadas. Comprueba las seis columnas y la ubicación exacta de ambos pacientes ficticios.

El campo inventory del ensayo contiene la comparación estática de las migraciones con las 257 tablas de #361. Se incorpora únicamente el documento de ese PR. El valor ok indica el resultado de las pruebas locales. Los campos resetExecuted y rlsTested permanecen en false porque este comando no conecta a ninguna base de datos.
No combina #352 con #394 porque ambos cambian la carga de Agenda. No se usaron datos reales ni se ejecutó SQL.

## Resultados al corte 268bb2d

- 19 procesos básicos en la rama de #396, incluidas pruebas del propio ejecutor.
- 34 procesos integrados en la copia con los cuatro PR. Se ejecutaron la verificación de imports, 15 archivos de Node y 18 escenarios de navegador. Las pruebas del propio ejecutor pertenecen al perfil básico de esta rama.
- Se comprobaron por separado un fallo inducido con código 7, la continuación después del fallo, la detección de archivos ausentes y el rechazo de opciones desconocidas.

El perfil integrado usa datos locales y respuestas simuladas. El resultado no confirma las reglas RLS, una restauración de Supabase ni una ejecución del perfil en GitHub Actions.

## Cierre local de la etapa 04

Al corte de #405, el ensayo integrado pasó los 34 procesos. Del catálogo de #361 se localizaron 256 tablas en snapshots y una solo en el historial, public.user_access_revocation_audit en 20261029_revocacion_accesos_seleccionados.sql. No quedaron nombres sin localizar. El inventario textual no prueba que el SQL se pueda ejecutar ni que el esquema coincida con producción. Los 44 snapshots mantienen bloqueos y #360 sigue abierto.
