# Agenda · privacidad de la lista diaria y firma

## Alcance local

En la lista diaria, «Ver datos de cita» incorpora al DOM el motivo, el NSS, el teléfono y la referencia de elegibilidad de una sola cita. Al cerrar los detalles, abrir otra cita o recargar la lista, se retiran esos nodos. La ficha de edición y la acción de WhatsApp conservan los datos necesarios. El nombre del paciente continúa visible para distinguir las citas. Esta medida reduce la exposición visual en recepción.

## Contrato pendiente

El §5 de `docs/coordination/backend/AGENDA_CONTRACT.md` en main pide nueve campos y un nombre abreviado. En `js/services/consultorio.js`, `listAppointments` sigue pidiendo 20 columnas y la relación `ars(name)`. El navegador aún recibe nombre completo, documento, NSS, teléfono, autorización y motivo. La información sigue en memoria. Los nueve campos de `getAppointmentForCapture` son para captura y no sustituyen la proyección de la lista. `getAppointment` solicita todas las columnas.

Para cerrar el contrato se requiere acordar con backend una lista mínima y una consulta de detalle limitada por rol, centro y organización. Validar los usos de edición, cobro, elegibilidad, identificación de homónimos y consulta virtual antes de retirar campos.

## Firma

La ruta `firmar-encuentro` apunta a `hce-firma.js`. El registro inicial declara `client`, pero el filtro `ESENCIALES` lo retira. La comprobación local de `canOpen` con la configuración de fábrica dio cero de once roles. Agenda conserva ese control para citas atendidas y en consulta. No se concedieron permisos ni se ejecutó ninguna firma. Gustavo debe decidir el alcance y backend debe comprobar que solo pueda firmar el médico asignado.

## Validación

Las pruebas de navegador usan respuestas locales sintéticas. Para validar en staging aún falta comprobar la respuesta de red con cuentas desechables de médico y recepción, verificar la separación entre centros y organizaciones y revisar el flujo de Agenda en móvil y escritorio. No se usaron credenciales ni datos de pacientes.

Pasaron `agenda-entrega1.mjs`, `agenda-context-roles.mjs`, `agenda-respuestas.mjs` y `consulta-virtual.mjs` en Chromium. La primera prueba comprueba la ausencia de los cuatro datos en HTML, la apertura por teclado, el enlace telefónico y el borrado al alternar o cerrar.
