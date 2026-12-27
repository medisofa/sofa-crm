# Contraste entre frontend y backend para #349 y #351

Revisión de Codex sobre main bc671f3 y la propuesta de interfaz de #421. La consulta de Supabase se limitó a nombres de pg_catalog.pg_proc y pg_catalog.pg_class en el esquema public. No se leyeron filas de aplicación.

## Referencias de la interfaz

Ejecutar `node scripts/check-ui-contracts.mjs > /tmp/sofa-referencias.json` desde el repositorio. El análisis local busca nombres literales de rpc y .from en js, incluidas llamadas mediante el auxiliar rpc. Evita Array.from y storage.from. No resuelve nombres dinámicos y puede incluir comentarios o código inactivo. Las referencias se agrupan por archivo y línea.

| Medida | Resultado |
|---|---:|
| Funciones distintas / ubicaciones | 576 / 658 |
| Funciones sin CREATE FUNCTION public explícito reconocido en el historial local | 421 |
| Nombres de función sin coincidencia en el catálogo del servidor | 0 |
| Relaciones distintas / ubicaciones | 114 / 276 |
| Relaciones ausentes del inventario local y del catálogo del servidor | 3 |

El servidor confirmó los 576 nombres. El análisis local solo busca declaraciones explícitas al inicio de línea, por lo que las 421 sin coincidencia requieren contraste adicional. No se verificaron las firmas, los permisos de ejecución ni los resultados. La herramienta local no consulta producción.

| Relación que falta | Consumidor | Efecto y acción |
|---|---|---|
| v_pipeline_real | bi.js → dashboard.js | Si falla, #421 muestra el indicador como no disponible y omite la proyección. No sustituir por v_pipeline sin comprobar el filtro de datos reales. |
| v_ars_reconciliation | finance.js → glosas.js y payments.js | #421 mantiene los indicadores independientes en Glosas y marca la tasa como no disponible. Pagos todavía necesita la fuente de conciliación. |
| v_prerad_batches | dossier.js → prerad.js | Preparación por lotes requiere la vista. La pantalla distingue un error de una lista vacía y permite reintentar. |

Claude debe confirmar si las tres relaciones fueron reemplazadas o si falta versionarlas. Antes de cambiar servicios, verificar campos, filtros de organización, permisos y tratamiento de datos de demostración. Repetir con respuestas vacías y con datos sintéticos positivos.

## Agenda · revisión de AGENDA_CONTRACT §12

El servicio usado es js/services/consultorio.js. Las funciones de permisos en app no son equivalentes a las llamadas públicas. En las pantallas revisadas no se usan los nombres de lectura propuestos en §6.

| Vista | Lectura observada |
|---|---|
| Día | listAppointments consulta appointments por provider_id y appointment_date. |
| Semana | agenda_week y my_agenda_scopes |
| Recepción | reception_day, reception_staff y my_agenda_scopes |
| Sala | flow_board |

Entre las escrituras reales figuran save_appointment_modality, set_appointment_status, call_appointment_in, hold_appointment_slot, confirm_held_appointment y release_held_slot. La búsqueda por cédula y NSS usa global_patient_lookup. El formulario de #421 descarta respuestas antiguas al editar ambos identificadores.

**Pendiente de privacidad.** El listado diario pide 20 columnas y la relación ars(name), incluidos patient_name, patient_doc y phone. El contrato de §5 excluye esos datos del listado. La edición y los recordatorios actuales dependen de ellos. Acordar una proyección reducida y consultar el detalle solo al realizar la acción autorizada. La prueba de nueve campos en tests/capture-appointment-projection.test.mjs corresponde a getAppointmentForCapture y no acredita el listado diario. La lectura getAppointment usa un comodín. El panel clínico y la asociación de líneas también consultan appointments con otras proyecciones.

El contexto está en js/utils/agenda-context.js. Mantiene provider, center y date en memoria y cambia de generación por usuario, organización, rol o sesión de soporte. La ruta representa la vista. El modelo de §2 coincide en intención, no literalmente en nombres ni campos. Las propuestas de §10 de Codex se conservan en [la revisión histórica](../archivo/etapa01/AGENDA_CONTRACT.md). No implican activación ni aprobación de negocio.

## Dependencias de BACKEND_CONTRACTS §5 y decisiones

- Los recordatorios de citas se encolan desde el backend. La referencia está en 20261129_cita_notificaciones.sql. No se verificó la ejecución de cron.
- permissions.js modela 11 roles. Un cambio de rol requiere revisar el menú y la autorización efectiva. La ruta de firma clínica permanece sin roles tras aplicar ESENCIALES.
- Los filtros de organización del cliente no sustituyen las políticas del servidor. No se infiere aislamiento a partir de una prueba con datos simulados.
- El enlace de calendario se construye en agenda-semana.js con CALENDAR_FEED_URL. El contrato depende de la función calendario-medico.
- Storage se consume desde varios módulos y servicios, incluidos documents.js, expediente.js e historia-clinica.js. El inventario vigente del repositorio se encuentra en docs/DIAGNOSTICO_STORAGE_ETAPA_04.md.
- La clasificación de las 257 tablas está en [el inventario de Codex](../archivo/etapa01/DATABASE_SCHEMA.md). La evidencia por archivo y referencia literal se recoge en [el catálogo](ETAPA02_CATALOGO.md).
- Codex recomienda la convención de 14 dígitos de MIGRATION_STATUS §6 para archivos nuevos. No renombrar versiones ya aplicadas sin reconciliar el historial. La decisión formal D1 sigue en manos de Gustavo.
