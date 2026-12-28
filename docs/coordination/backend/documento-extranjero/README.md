# Documento extranjero de 14 dígitos

Propuesta para revisión de Claude y Gustavo. Sin aplicar. Complementa el frontend de #421. Mantenerla fuera del historial de migraciones aplicadas hasta completar el proceso del repositorio.

## Alcance

- En servicios, aceptar NULL o texto de 11 o 14 dígitos. No se actualizan filas existentes ni el NSS.
- La longitud distingue el formato. El verificador dominicano se conserva para 11 dígitos. No se comprueba la identidad ni la nacionalidad del paciente.
- En importación y citas se eliminan espacios y guiones. Las letras ya no se descartan para formar números aparentemente válidos. En citas un formato no reconocido sigue produciendo NULL.
- La propuesta usa las firmas existentes y reemplazos acotados para mantener el resto de las funciones y sus permisos. Requiere el esquema esperado. Los siete fragmentos se cotejaron con metadatos de Supabase en modo de lectura. Si una comprobación falla, revertir la transacción y revisar las definiciones antes de reintentar.

## Ensayo aislado

Solo en una base PostgreSQL **vacía y desechable**, desde esta carpeta y con una conexión local confirmada, ejecutar en orden los siguientes archivos.

1. `ensayo.sql` crea una tabla y funciones mínimas con datos sintéticos.
2. `propuesta.sql` cambia las tres funciones y sustituye la restricción en una transacción.
3. `validar.sql` comprueba los registros existentes fuera del bloqueo exclusivo.
4. `verificar.sql` prueba longitudes, letras, nulos, ceros iniciales, verificador dominicano, importación, citas y acceso público.

Ensayo realizado con PGlite 0.6.4. También se alteró en otra base de ensayo el comparador de la función de citas de `<>` a `!=`. La propuesta se detuvo y tras ROLLBACK se confirmó que la función de calidad conservaba su comportamiento original.

## Antes de desplegar

Revisar en staging con funciones completas, datos sintéticos y roles reales de prueba. Solo `propuesta.sql` y después `validar.sql` corresponden al cambio. Nunca ejecutar los archivos de ensayo ni verificación en un entorno compartido. Probar captura, edición, importación, atención de cita y relectura con #421. Comprobar permisos, NSS y los controles de cédula existentes. Si falla la validación posterior al commit, mantener la restricción nueva y revisar la causa. No restaurar el formato anterior si hay documentos de 14 dígitos sin definir antes cómo preservarlos.
