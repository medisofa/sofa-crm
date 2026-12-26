# Etapa 07 de Codex · Revisión estática de la migración de #413

Revisión propuesta para coordinar con la etapa 03 de Claude. Base e3f4653 y revisión 3067049 de #413. Ningún archivo SQL se ha ejecutado.

## Bloqueo antes de integrar

El PR describe una reversión de uso manual. Los dos archivos están en supabase/migrations y siguen la convención de nombres de las migraciones versionadas. Ambos contienen una transacción ejecutable. El comentario sobre uso manual no impide que un ejecutor que descubre los dos archivos procese la reversión.

| Archivo | Políticas | Rol al finalizar el archivo |
|---|---:|---|
| 20270204000000_etapa03_policies_to_authenticated.sql | 29 | authenticated |
| 20270204000001_etapa03_policies_rollback.sql | 29 | PUBLIC |

Si ambos archivos pendientes se aplican correctamente en orden de versión, el segundo deshace el cambio de rol del primero en las 29 políticas. PUBLIC amplía el conjunto de roles sujetos a la política. Los permisos de tabla y las expresiones de RLS también influyen en el acceso efectivo.

Antes de integrar #413, se recomienda que Claude separe la reversión manual del directorio de migraciones automáticas y verifique en un entorno desechable qué versiones se descubren y cuál es el estado final del catálogo. Si alguna versión ya se aplicó, revisar el historial antes de cambiar rutas. La revisión no determina si hubo despliegue.

## Evidencia

- Cada archivo contiene 60 sentencias. Se identificaron la apertura y el cierre de la transacción y 29 pares DROP y CREATE sobre 19 tablas.
- Se compararon las estructuras de CREATE POLICY ignorando solo el campo de roles. No se detectaron diferencias adicionales entre los dos archivos. Esta comparación no utiliza el catálogo de producción.
- La lista de 29 pares de tabla y política coincide con la matriz de #412 al corte 8a70ce9. El encabezado de la reversión todavía indica 28. La revisión de los siete casos de PUBLIC implícito en #411 sigue pendiente por separado.

## Reproducción

Usar un clon completo del repositorio con Python 3.12 y pglast 8.9 en un entorno virtual. El script lee el commit fijado de #413 con git show. Si no está disponible en el clon, obtener la referencia del PR.

```bash
git fetch origin refs/pull/413/head
python3 -m unittest discover -s tests -p test_review_policy_pair.py
python3 scripts/review_policy_pair.py > /tmp/sofa-413.json
```

Las seis pruebas sintéticas pasan. Para el corte revisado el proceso de diagnóstico termina con código 1 porque la reversión tiene una versión en el directorio automático. La detección es estática. No reproduce el historial local de Supabase, no ejecuta un reset ni prueba permisos de usuarios. Para revisar otro commit hay que actualizar la referencia y las rutas del script.
