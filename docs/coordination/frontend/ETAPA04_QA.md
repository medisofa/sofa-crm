# Etapa 04 · Automatización local propuesta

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
| #379 | e0392ad | Lotes y autorizaciones de reclamaciones, inventario |
| #391 | 76f4756 | Datos sintéticos, Pacientes, reclamaciones, Hospitalización y Mi habilitación |
| #394 | 3a3a011 | Respuestas tardías de Agenda |

Si se integra #352, conservar su lógica de carga y trasladar la prueba de #394 según el comentario en la descripción de ese PR.

## Interpretación

La salida estándar es JSON. La salida de diagnóstico va a stderr. Cada proceso tiene 90 segundos. Un fallo permite continuar con los demás escenarios y deja el resultado global en rojo. El código 0 indica éxito, 1 pruebas fallidas o archivos faltantes y 2 argumentos incorrectos. Los tiempos se expresan en milisegundos.

Un resultado positivo no valida la restauración de #360, las políticas de servidor, los permisos de cuentas reales ni un despliegue. Para ese trabajo siguen pendientes el entorno aislado, la carga de datos sintéticos en él y la ejecución de CI con Claude.

## Ensayo sobre 66e0166 (#395)

Pasaron 18 procesos en el perfil básico y 29 en una copia temporal con los cuatro PR indicados. En una copia sin los PR, el perfil integrado detectó cinco archivos ausentes. Estos recuentos corresponden a procesos, no a casos individuales.
