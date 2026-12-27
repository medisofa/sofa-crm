# ETAPA 02 · Contrato de interfaz para el paso 8.1

Contrato contrastado con `origin/main` en `4e3693e` · 2026-12-25 · [#360](https://github.com/medisofa/sofa-crm/issues/360)

## Dependencias que debe conservar el paso 8.1

La interfaz lista pacientes mediante una consulta directa a `public.patients`. La búsqueda usa una RPC distinta. El [inventario del catálogo](ETAPA02_CATALOGO.md) recoge la definición incorporada por [#362](https://github.com/medisofa/sofa-crm/pull/362) en `20261225000000_core_clinical_complete_snapshot.sql`. Se verificaron las siete columnas que usa el listado, incluidos los filtros de organización y actividad. El snapshot de #358 incluye `clinical_settings` y `clinical_emergency_access`.

| Flujo | Consumidor | Contrato observado |
|---|---|---|
| Lista | `js/services/iter18.js:34-37` | Lee id, full_name, doc_number, member_number y phone. Filtra por organization_id e is_active. Ordena por full_name e id. El rango inclusivo permite detectar una página adicional. |
| Búsqueda | `js/modules/pacientes.js:84` | search_patients recibe p_org y p_q. Al cambiar de centro se reinicia la búsqueda. |
| Estado clínico | `js/modules/hc-control.js:34-55` | clinical_status recibe p_org y devuelve mode y require_mfa. El modo desactivada oculta la sección de acceso temporal. |
| Solicitudes | `js/modules/hc-control.js:95-117` | clinical_access_pending consulta por p_org. clinical_access_request envía p_org, p_minutes y p_reason. La interfaz indica que se envió la solicitud. El médico decide si la aprueba. |

## Verificación reproducible

Desde la raíz del repositorio, con Chromium en `/usr/bin/chromium` y Playwright resoluble por Node. Cuando Playwright se instala fuera del repositorio, indicar la ruta absoluta de su archivo index.mjs en SOFA_PLAYWRIGHT_MODULE.

```bash
node tests/browser/patients-list.mjs
node tests/browser/clinical-control.mjs
node scripts/check-imports.mjs
```

Las pruebas cargan los módulos de la aplicación con un cliente simulado en el navegador. La primera comprueba paginación, búsqueda y cambio de consultorio. La segunda comprueba el indicador de MFA, la duración inicial, el rechazo de motivos vacíos, los parámetros de una solicitud y la retirada de controles al pasar al consultorio desactivado.

## Cambio de consultorio con respuestas pendientes

En la versión 5.72.1, una respuesta tardía de clinical_status del consultorio A podía sustituir el estado de B después de seleccionarlo. La prueba reproduce la secuencia con A en modo de prueba y B desactivado. También comprueba que un error de A no borre el panel de B y que la confirmación de guardado solo se muestre en el consultorio de origen. El cambio en 5.72.2 descarta resultados de una selección anterior. Las solicitudes ya enviadas pueden finalizar en el servidor.

## Límite de la validación

El filtro de organización en la interfaz no garantiza el aislamiento en el servidor. Quedan para la validación de backend en un entorno desechable la reconstrucción desde cero, las políticas de patients, la autorización efectiva de la RPC de búsqueda y la caducidad del acceso temporal. No se ejecutaron migraciones ni se solicitaron accesos reales.
