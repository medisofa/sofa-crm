# Etapa 03 · Datos sintéticos para QA local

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
