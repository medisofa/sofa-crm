# ETAPA 02 · Verificación de cierre del 26 de diciembre de 2026

> Corte histórico. Consultar el [estado consolidado](../../../PROJECT_STATE.md) antes de usar estos recuentos o decidir una integración.

Base `f848d2a` (#389). [#360](https://github.com/medisofa/sofa-crm/issues/360) sigue abierto. El trabajo de interfaz se puede revisar por separado. No hay evidencia de una reconstrucción limpia del backend.

## Criterios de #360

| Criterio | Evidencia | Estado |
|---|---|---|
| Funciones de app | El catálogo de solo lectura contiene 618 nombres distintos. El análisis textual de las migraciones localizó 310 de ellos. | 308 nombres pendientes de contraste. |
| Tablas de public | 257 tablas y 46 vistas. Los snapshots declaran 117 tablas distintas. Otras 13 tienen CREATE localizado en otros archivos. | 127 sin declaración localizada. |
| Retirada de bloqueos de ejecución | 31 de 31 snapshots contienen un bloque inicial DO con RAISE EXCEPTION. | Pendiente de backend. |
| Reconstrucción local | No hay supabase/config.toml versionado. Los snapshots advierten que aún no deben ejecutarse en limpio. | No se ejecutó db reset. |
| Integración continua | Ningún workflow contiene el comando literal supabase db reset. Las pruebas de interfaz usan respuestas simuladas. | Falta demostrar el arranque y la ejecución de extremo a extremo en un entorno aislado. |

## Coordinación con Claude

El paso 13a (#377) declara seis tablas. Tres son nuevas en el inventario de snapshots y tres ya estaban incluidas. El paso 13b (#378) agrega ocho tablas distintas y repite dos de #365. Entre ambos pasos se repiten 22 combinaciones de tabla y nombre de política.

| Tabla | Origen anterior | Políticas con nombre repetido |
|---|---|---:|
| service_lines | #358 | 5 |
| submissions | #358 | 5 |
| submission_statuses | #365 | 4 |
| claim_statuses | #365 | 4 |
| claim_locations | #365 | 4 |

Con #383–#389, el total acumulado es de **15 tablas repetidas y 46 pares de tabla y nombre de política repetidos**. Los nuevos solapamientos afectan a ars, ars_plans, patients, procedures, providers, tariffs, tariff_versions, tariff_import_log, tariff_discrepancies y tariff_renewal_reminders. El detalle por archivo se obtiene con el verificador.

Antes de retirar los bloqueos, comparar definiciones, dependencias, restricciones y políticas de cada par. La coincidencia de nombres no implica equivalencia. CREATE TABLE IF NOT EXISTS no actualiza una tabla ya creada. Confirmar qué versión debe permanecer y verificar el orden desde una base limpia. Mantener cualquier operación de reconstrucción fuera de producción.

## Repetir el análisis

Desde la raíz de un checkout que contenga el verificador y las migraciones a revisar, ejecutar `node scripts/check-stage02.mjs`. El informe JSON enumera archivos con bloqueo, tablas y políticas repetidas, funciones por nombre y workflows detectados. El comando solo lee archivos. Su finalización correcta indica que se generó el informe.

Para comparar con un catálogo autorizado, exportar localmente la columna de esta consulta sin cabecera, una línea por nombre, y pasar la ruta como argumento al script. No versionar el archivo local.

```sql
SELECT DISTINCT proname
FROM pg_catalog.pg_proc
WHERE pronamespace = 'app'::regnamespace AND prokind = 'f'
ORDER BY proname;
```

El análisis busca declaraciones literales. Puede omitir SQL dinámico o nombres especiales e incluir definiciones retiradas. No verifica argumentos, permisos, contenido de funciones ni el resultado de ejecutar los archivos. El inventario de tablas y vistas se mantiene en el PR #361.

### Contraste automático con #361

Indicar la raíz de la copia de main que se quiere analizar y el archivo de inventario de #361. Se pueden usar dos copias distintas sin cambiar de rama. El verificador solo lee archivos y no contacta con Supabase.

```bash
SOFA_REPO_ROOT=/ruta/a/main SOFA_TABLE_INVENTORY=/ruta/a/ETAPA02_CATALOGO.md node scripts/check-stage02.mjs
node --test tests/stage02-inventory.test.mjs
```

En coverage, changes muestra las filas cuya clasificación ha cambiado. missing enumera los nombres sin declaración localizada en public. snapshotsOutsideCatalog identifica tablas de snapshots que requieren renovar o contrastar el catálogo. Se cuentan una sola vez las tablas presentes en varios archivos. Un inventario antiguo puede omitir objetos nuevos de producción.

El corte de #382 detectó 48 cambios frente al inventario de #372 y cero frente al actualizado. Las pruebas sintéticas de Glosas, Reportes, Habilitación y Conciliación pasaron con la copia de main en 93640a2.

## Pruebas de interfaz

Pasaron 24 escenarios de navegador y 23 pruebas de Node. El ensayo local usó main en 8343972 con #350, #355, #361, #352, #367 y #374, conciliando los documentos compartidos y manteniendo la versión 5.73.0 en el entorno de prueba. El indicador de navegación unificada se activó solo en memoria para las pruebas correspondientes.

Cuatro simuladores de radicación requerían actualización. El listado de lotes ahora recibe submission_folio, incluido en la proyección del servicio. Las pruebas de autorización, factura y calidad exponen las funciones que importan los módulos actuales y fallan si intentan usarlas fuera del escenario.

Para repetir las pruebas corregidas, configurar SOFA_PLAYWRIGHT_MODULE con la ruta de Playwright si no está instalado en el proyecto y disponer de Chromium en /usr/bin/chromium.

```bash
node tests/browser/claim-authorization.mjs
node tests/browser/claims-lot.mjs
node tests/browser/submission-invoice.mjs
node tests/browser/submission-quality.mjs
```
