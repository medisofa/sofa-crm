# Decisiones de SOFA

Los identificadores ETAPA01-D1 y ETAPA01-D2 son propuestas de correspondencia con §§7 y 6 del addendum, que carece de esos identificadores. La fecha corresponde a la revisión de las fuentes.

## Revisión del 27 de diciembre de 2026

Los quince registros originales conservan su fecha. Se retira la propuesta de reaplicar #336 sin comprobar primero el historial. Las otras catorce decisiones no cuentan con aprobación explícita registrada aquí. La configuración de pruebas de interfaz no determina la cobertura de CI de Supabase. Las semillas mínimas de #408 tampoco equivalen a autorizar cuentas de prueba en el servidor.

## ADR-D1 · Nombres de migraciones
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Los sufijos de letra dificultan ordenar cambios con la misma fecha.
  Nombres de migraciones requiere resolución de Gustavo.
- Opciones consideradas: Timestamp único / sufijos actuales
- Decisión: Gustavo debe elegir entre timestamp único / sufijos actuales.
- Consecuencias: La convención elegida condiciona los nuevos archivos.
  Conservar el historial aplicado.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D2 · Base de staging
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: El historial deja dependencias sin reconstruir en una base vacía.
  Base de staging requiere resolución de Gustavo.
- Opciones consideradas: Dump sanitizado / reconstrucción histórica
- Decisión: Gustavo debe elegir entre dump sanitizado / reconstrucción histórica.
- Consecuencias: Un dump requiere revisar la sanitización.
  Reproducir el historial exige completar dependencias.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D3 · Organizaciones sintéticas
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Las pruebas entre centros necesitan perfiles diferenciados.
  Organizaciones sintéticas requiere resolución de Gustavo.
- Opciones consideradas: Aprobar perfiles de STAGING_PLAN §10.2 / revisar nombres y perfiles
- Decisión: Gustavo debe elegir entre aprobar perfiles de staging_plan §10.2 / revisar nombres y perfiles.
- Consecuencias: El seed fija los escenarios disponibles.
  Los casos de aislamiento dependerán de esos perfiles.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D4 · Cobertura de CI
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Los cambios de interfaz también pueden alterar contratos.
  Cobertura de CI requiere resolución de Gustavo.
- Opciones consideradas: Todos los PR / solo cambios en supabase/
- Decisión: Gustavo debe elegir entre todos los pr / solo cambios en supabase/.
- Consecuencias: La cobertura completa consume más tiempo.
  El filtro puede omitir cambios de consumidores.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D5 · Entorno de Shannon
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: El plan de staging necesita delimitar el entorno de pruebas.
  Entorno de Shannon requiere resolución de Gustavo.
- Opciones consideradas: Local aislado / nube dedicada
- Decisión: Gustavo debe elegir entre local aislado / nube dedicada.
- Consecuencias: La nube requiere presupuesto y control de acceso.
  El entorno local requiere reproducibilidad.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D6 · Protección de main
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: La revisión previa depende de las reglas de la rama.
  Protección de main requiere resolución de Gustavo.
- Opciones consideradas: Exigir PR y revisión / mantener reglas actuales
- Decisión: Gustavo debe elegir entre exigir pr y revisión / mantener reglas actuales.
- Consecuencias: La revisión obligatoria necesita otro revisor disponible.
  Gustavo conserva la autorización de merge.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

## ADR-D7 · Rol de asistencia
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Los dos códigos del rol pueden producir resultados distintos en controles de acceso.
  Rol de asistencia requiere resolución de Gustavo.
- Opciones consideradas: assistant / asistente / conservar ambos
- Decisión: Gustavo debe elegir entre assistant / asistente / conservar ambos.
- Consecuencias: Unificar exige revisar los consumidores.
  La transición debe preservar los permisos existentes.
- Fuente: docs/coordination/backend/BACKEND_PENDING.md §7

Hallazgo PR 3.2: role_code se usa bilingüe en las RLS. Español:
'asistente', 'glosas', 'auditor'. Inglés: 'client', 'capturer',
'billing', 'super_admin', 'admin'. Decisión D7 requiere migración
coordinada de datos + funciones + código. Recomendación revisada:
unificar en 'asistente' (menos riesgo) en lugar de 'assistant'.

## ADR-R-D1 · Cobertura de recuperación
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: El código por sí solo no recupera los datos.
  Cobertura de recuperación requiere resolución de Gustavo.
- Opciones consideradas: Evaluar Pro y coste de PITR / respaldo externo sin cambio de plan
- Decisión: Gustavo debe elegir entre evaluar pro y coste de pitr / respaldo externo sin cambio de plan.
- Consecuencias: Verificar la retención contratada.
  Storage requiere cobertura específica.
- Fuente: docs/coordination/backend/RECOVERY_PLAN.md §7

## ADR-R-D2 · Ejecución diaria
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: La copia necesita un equipo disponible durante la ventana programada.
  Ejecución diaria requiere resolución de Gustavo.
- Opciones consideradas: Laptop / servidor doméstico / VPS
- Decisión: Gustavo debe elegir entre laptop / servidor doméstico / vps.
- Consecuencias: El operador debe supervisar fallos.
  La disponibilidad del equipo determina la continuidad.
- Fuente: docs/coordination/backend/RECOVERY_PLAN.md §7

## ADR-R-D3 · Destino cifrado
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Una copia fuera del entorno reduce el riesgo de pérdida conjunta.
  Destino cifrado requiere resolución de Gustavo.
- Opciones consideradas: iCloud / Drive / S3 propio / B2
- Decisión: Gustavo debe elegir entre icloud / drive / s3 propio / b2.
- Consecuencias: Revisar costes y retención.
  Probar la descarga antes del ensayo.
- Fuente: docs/coordination/backend/RECOVERY_PLAN.md §7

## ADR-R-D4 · Custodia GPG
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Sin la clave, una copia cifrada resulta irrecuperable.
  Custodia GPG requiere resolución de Gustavo.
- Opciones consideradas: Solo Gustavo / acceso de emergencia para Claude sujeto a autorización
- Decisión: Gustavo debe elegir entre solo gustavo / acceso de emergencia para claude sujeto a autorización.
- Consecuencias: Documentar la recuperación de la clave.
  Limitar y revisar el acceso.
- Fuente: docs/coordination/backend/RECOVERY_PLAN.md §7

## ADR-R-D5 · Primer ensayo
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: La existencia de una copia no demuestra que sea restaurable.
  Primer ensayo requiere resolución de Gustavo.
- Opciones consideradas: Fijar fecha ahora / acordarla al preparar staging
- Decisión: Gustavo debe elegir entre fijar fecha ahora / acordarla al preparar staging.
- Consecuencias: Reservar un entorno limpio.
  Medir tiempos y verificar integridad con datos sintéticos.
- Fuente: docs/coordination/backend/RECOVERY_PLAN.md §7

## ADR-ETAPA01-D1 · Seguimiento de #336
- Fecha propuesta: 2026-12-22
- Estado: Superada
- Contexto: Según #336, el cambio ya se aplicó en producción. El PR sigue abierto y el historial del repositorio requiere conciliación.
- Opciones consideradas: reaplicar, verificar lo ejecutado.
- Decisión: se retira la propuesta de reaplicación automática. El responsable de backend debe comprobar las versiones y permisos antes de intervenir.
- Consecuencias: cerrar esta pregunta no autoriza un despliegue ni acredita la resolución de #336.
- Fuente: #336, apartado Estado, y addendum de la etapa 01.

## ADR-ETAPA01-D2 · Autorización del seed
- Fecha propuesta: 2026-12-22
- Estado: Pendiente
- Contexto: Faltan cuentas sintéticas para las pruebas integrales.
  Autorización del seed requiere resolución de Gustavo.
- Opciones consideradas: Autorizar seed del PR 4 / aplazar hasta revisar perfiles
- Decisión: Gustavo debe elegir entre autorizar seed del pr 4 / aplazar hasta revisar perfiles.
- Consecuencias: La autorización permite preparar cuentas desechables.
  El aplazamiento mantiene pendientes las pruebas integrales.
- Fuente: docs/coordination/backend/ADDENDUM_ETAPA01.md §6

## ADR-AGENDA-01 · Activar la navegación unificada
- Fecha propuesta: 2026-12-25
- Estado: Pendiente
- Contexto: #352 añade navegación opcional entre Agenda, Semana, Recepción y Flujo de pacientes.
  La constante AGENDA_WORKSPACE_ENABLED sigue en false. La publicación del código y la activación son decisiones separadas.
- Opciones consideradas: Conservar la navegación clásica / activar en una entrega posterior aprobada por Gustavo.
- Decisión: Se propone mantener false hasta validar los criterios siguientes y obtener la autorización de Gustavo.
- Consecuencias: La navegación clásica continúa disponible. Una activación posterior requiere un PR con cambio de versión.
  Para revertir, restaurar false, incrementar la versión del frontend y comprobar que el menú clásico funciona tras renovar la caché.
- Fuente: revisión de Claude en #352, js/utils/agenda-navigation.js y AGENDA_CONTRACT.md §10.

### Criterios de activación propuestos
1. Ejecutar npm test con los permisos y rutas de los 11 roles. Confirmar que se respetan las exclusiones del menú configurado.
2. Con datos sintéticos, verificar ambos modos en móvil y escritorio, la selección compartida y su limpieza al cambiar de identidad o consultorio.
3. Validar Día, Semana, Recepción y Flujo de pacientes con los servicios disponibles en el entorno de prueba. Distinguir las RPC propuestas de las existentes.
4. Conciliar la versión con #361, comprobar la actualización del service worker y documentar la autorización de Gustavo en el PR de activación.
