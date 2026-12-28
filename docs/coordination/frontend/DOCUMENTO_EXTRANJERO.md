# Identificación del afiliado extranjero

El formulario de servicios admite 14 dígitos para el documento extranjero y 11 para la cédula dominicana. El número se transmite como texto sin espacios ni guiones. El NSS sigue siendo independiente.

## Pendiente de Claude Code

La restricción activa `public.service_lines.service_lines_patient_doc_check` solo permite nulos o 11 dígitos. La consulta de metadatos del 28 de diciembre de 2026 lo confirmó.

- Admitir también 14 dígitos en `patient_doc` sin alterar los registros actuales.
- Revisar `dq_check_claim`, `capture_claim_dx`, importación y validaciones de escritura. Aplicar el dígito verificador dominicano únicamente a cédulas de 11 dígitos.
- Verificar en staging alta, edición, captura y relectura con datos sintéticos. Conservar ceros iniciales y NSS. Rechazar letras y longitudes de 12, 13 y 15 dígitos.

El guardado de 14 dígitos sigue bloqueado hasta actualizar el servidor. Las pruebas del navegador simulan tanto aceptación como rechazo.
