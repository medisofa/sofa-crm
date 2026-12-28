# Etapa 03 · Datos sintéticos para QA local

> Corte histórico. Consultar el [estado consolidado](../../../PROJECT_STATE.md) antes de usar estos recuentos o decidir una integración.

Esta propuesta toma como referencia #346 y el plan de staging de #350 (secciones 5 a 7). El generador funciona sin red, credenciales ni base de datos. Solo escribe JSON en la salida estándar. Requiere Node 24 y se ejecuta desde la raíz.

```bash
node scripts/qa-stage03.mjs 2028-03-01 > /tmp/sofa-qa.json
node tests/stage03.test.mjs
```

Sin argumento usa el día UTC actual. Una fecha fija reproduce el contenido con la misma versión de permisos. Las claves UUID v5 usan el espacio DNS y el prefijo sofa.invalid/qa/. Cambiar la fecha conserva las identidades.

El conjunto contiene tres centros, tres ARS, una tarifa ficticia por centro, los 11 perfiles del frontend, 20 pacientes, diez citas y cinco reclamaciones con cuatro pasos hasta el pago. Los perfiles son etiquetas sin cuentas. Los importes y estados son ejemplos locales. No importar este JSON en Supabase.

Las pruebas validan fechas, claves y relaciones entre pacientes, centros y tarifas. También introducen referencias cruzadas para verificar que el control las detecte. Queda por acordar con Claude el mapeo al esquema restaurado y probar las políticas RLS con cuentas desechables en un entorno aislado.

## Verificación de la etapa 02

Base f848d2a (#389). El inventario de #361 y el verificador de #379 coinciden en las 257 tablas. Se localizaron 117 en snapshots y 13 solo en otras migraciones. Para 127 falta localizar la creación. Los 31 snapshots mantienen bloqueos de ejecución. El cierre de #360 requiere una reconstrucción limpia y CI.

Se comprobaron siete escenarios de tarifas con el ajuste de #367, la carga de pantallas y el avance de Hospitalización. Tras actualizar las pruebas también pasaron Hospitalización en soporte, el flujo de secretaría y Mi habilitación. Todas usaron datos simulados. Para repetir estas últimas se necesita Playwright con Chromium y, si corresponde, SOFA_CHROME y SOFA_PLAYWRIGHT_MODULE.

```bash
node tests/browser/hospital-support.mjs
node tests/browser/hospital-workflow.mjs
node tests/browser/mi-habilitacion.mjs
```

## Cambio de consultorio en Pacientes

Ejecutar con Node 24, Playwright y Chromium. SOFA_CHROME permite elegir el navegador y SOFA_PLAYWRIGHT_MODULE permite indicar la ruta de Playwright.

```bash
node tests/browser/stage03-patients.mjs
```

La prueba carga el módulo de Pacientes con los datos sintéticos y simula Supabase. Retiene una búsqueda de QA 01 en el centro A, cambia a B y libera la respuesta de A. Comprueba la lista completa de B, el campo de búsqueda vacío y los listados de C y A al cambiar de nuevo. Las peticiones externas quedan bloqueadas.

Sobre 1bfb223 (#392) pasó a 360, 768 y 1280 px. Al retirar en una copia temporal la comprobación de searchId, la prueba falló porque apareció QA 01 en B. Al restaurarla volvió a pasar. La prueba evalúa el comportamiento del módulo sin estilos globales. La revisión visual y los permisos del servidor requieren validación aparte.

## Seguimiento de #360 al corte de #392

Al volver a ejecutar el verificador de #379 contra las migraciones de 1bfb223 con el catálogo de #361 del corte #389, 12 tablas pasaron a estar declaradas en snapshots. De las 257 tablas, 129 aparecen en snapshots, 13 solo en otras migraciones y 115 siguen sin una definición localizada. Los 33 snapshots conservan bloqueos de ejecución. Esta comparación reutiliza el catálogo anterior sin consultar producción.

## Cierre del tramo local de frontend al corte #395

Desde la raíz, ejecutar con Playwright y Chromium.

```bash
node tests/browser/stage03-claims.mjs
```

La prueba ejecuta listClaims y listCurrentTariffs con el cliente Supabase incluido en vendor. El navegador intercepta los GET antes de salir a la red. La prueba comprueba los filtros enviados de médico y ARS en reclamaciones, organización y ARS en tarifas, conjuntos vacíos al cruzar ARS, recuentos y segunda página. Se usan cinco reclamaciones y tres tarifas sintéticas. Los importes proceden del ejemplo local. La prueba no valida cálculos del servidor, transiciones reales ni RLS.

Sobre el frontend de 66e0166 pasaron los datos sintéticos, Pacientes, filtros y búsqueda de reclamaciones, edición de precios, espacio de tarifas, soporte y flujo de Hospitalización y Mi habilitación. El selector de lote de main agotó el tiempo de espera. En una copia temporal pasaron lotes y autorizaciones con las pruebas de #379 e importación de tarifas con #367. Para Agenda, #394 aporta una prueba separada de respuestas tardías. Coordinar su implementación con #352.

El catálogo de #361 al corte #389 comparado con las migraciones de #395 muestra 143 tablas en snapshots, 11 solo en otras migraciones y 103 sin definición localizada. Los 35 snapshots tienen bloqueos de ejecución. La reconstrucción limpia de #360, las cuentas desechables y las comprobaciones de servidor en staging siguen abiertas.

### Seguimiento al corte #398

Se añadió la lectura de los 20 eventos de las cinco reclamaciones mediante claimHistory. Se verifica el filtro por línea, el orden descendente por fecha e identificador y la correspondencia entre el último evento y el estado de la línea. La simulación aplica el orden antes de paginar. Las etapas del historial son ejemplos sintéticos.

En 70ab235, usando el mismo catálogo anterior, 154 tablas aparecen en snapshots, 10 solo en otras migraciones y 93 siguen sin definición localizada. Los 37 snapshots están bloqueados. El PR #399 no se incluyó en esta medición.
