# Entrega local de gestión SoFa

Estado: primera entrega local; no publicada. La autorización de producción recibida no sustituye las verificaciones técnicas pendientes.

## Implementado

- Ruta `#/gestion-sofa`, visible para admin y super_admin, con búsqueda de accesos a funciones existentes.
- Familias gerenciales para consultorios, servicio, resultados, finanzas propias y equipo.
- Agenda y Pacientes agrupados en Atención para el médico, conservando pantallas separadas.
- Accesos diferenciados a facturación de consultorios y finanzas de SoFa.
- Accesos a tareas, bandeja, avisos, rendimiento y formación existentes.
- Ninguna modificación de roles de rutas existentes, RLS, datos o credenciales. La autorización efectiva sigue dependiendo del backend.

El centro es un directorio funcional de herramientas existentes, no la implementación completa de los bocetos. No presenta métricas simuladas ni envía avisos por sí mismo.

## Funciones que todavía faltan

| Función solicitada | Trabajo pendiente |
| --- | --- |
| Seguimiento unificado de facturación | Estados y responsables normalizados, vínculo verificable entre caso y tarea, historial, plazos y filtros por organización. Las pantallas existentes siguen disponibles. |
| Notificaciones de pendientes | Reglas por vencimiento y asignación, deduplicación, preferencias, canales y pruebas de entrega. Los avisos existentes no equivalen a estas nuevas reglas. |
| Registro de uso por médico y secretaria | Contrato mínimo de eventos, validación en servidor, alcance por organización, retención, información a usuarios y controles de consulta. No capturar pantallas, pulsaciones, notas clínicas ni parámetros sensibles. |
| Detección de dificultades y guías contextuales | Reglas explicables, revisión humana, distinción entre errores técnicos y de proceso, guías versionadas. No usar tiempo conectado como productividad. |
| Noticias por especialidad | Fuentes oficiales, metadatos de publicación y revisión, clasificación, revisión editorial y enlaces seguros. No publicar noticias inventadas ni contenido sin verificar. |
| Bitácora de citas y lista de espera | Modelo de eventos, consentimiento y disponibilidad, ofertas con vencimiento y reserva atómica para evitar doble asignación; pruebas de concurrencia y permisos. |

## Validación de esta entrega

- `node --test tests/frontend/*.test.mjs`: 48 pruebas aprobadas.
- Sintaxis JavaScript y diff sin errores de espacios.
- Comparación contra copia anterior: mismos permisos y mismos conjuntos de módulos visibles por rol, salvo la nueva entrada gerencial.
- Navegador: render gerencial, búsqueda, sin coincidencias, rechazo de secretaria y adaptación a 390 px; sin peticiones externas. No equivale a probar sesiones JWT ni RLS.

## Publicación pendiente

El usuario confirmó GitHub Pages y la URL https://app.sofamedica.com/login.html. El CNAME local contiene app.sofamedica.com y origin apunta a medisofa/sofa-crm. Esto confirma coherencia con el checkout, pero todavía no la revisión ni la rama efectivamente publicada. La comprobación HTTP desde este entorno fue bloqueada por el proxy (403 CONNECT); no es evidencia de un fallo del sitio. `gh auth status` indica credencial GH_TOKEN inválida. No se ha ejecutado push, publicación ni migración.

El checkout contiene cambios de seguridad anteriores sin publicar: no desplegarlo completo como si fuera únicamente esta entrega. El parche separado incluye solo los archivos de esta entrega. No aplica cambios de esquema ni las propuestas SQL anteriores.

Antes de publicar: verificar destino y revisión desplegada, completar las puertas de seguridad documentadas en PLAN_GO_VALIDACION_LOCAL.md, validar el flujo con cuentas de cada rol y datos aislados, preparar rollback de frontend y comprobar integridad tras el despliegue. El NO-GO previo no se considera resuelto por estas pruebas de navegación.
