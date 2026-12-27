# Diagnóstico — ETAPA 08 · Preparación multi-operator

Fecha: 2026-12-27
Alcance: identificar puntos del CORE que asumen la existencia de un
único `organization` con `kind='operator'` (es decir: SOFA es el único
operator, no hay "franquicias" ni white-label). Es deuda latente, no
un bug activo.
Análisis estático. Sin cambios en producción.

---

## Contexto

Hoy SOFA opera como **single-operator**: una sola fila en
`organizations` con `kind='operator'` corresponde a la empresa SOFA.
Todas las `kind='client'` son clientes SOFA.

El modelo de datos soporta multi-operator en el esquema (hay
`operator_id` en muchas tablas), pero varios puntos del código
asumen operator único. Si en el futuro SOFA abre franquicias o
revende el CRM a otras operadoras de facturación médica, estos puntos
requerirán refactor.

**No es prioridad hoy**. Documentado para memoria institucional.

## Puntos que asumen operator único

### 1. Funciones que llaman `app.intake_operator()` (11)

`app.intake_operator()` devuelve el ÚNICO operator_id disponible.
Usado en todos los endpoints de intake público (donde el usuario
anónimo no tiene contexto de a qué operator pertenece).

En un mundo multi-operator, cada endpoint público tendría que
recibir qué operator sirve el link (vía subdominio, query param, o
tenant key).

### 2. Funciones con `kind='operator' limit 1` (20)

Patrón:
```sql
select id into v_op from organizations where kind='operator' limit 1;
```
Es el patrón equivalente a `intake_operator()` pero inline, en 20
sitios. Si se activa multi-operator, `limit 1` es incorrecto: devuelve
cualquier operator.

### 3. Referencias a `organizations.kind='operator'` sin `limit 1` (41)

41 funciones filtran por `kind='operator'` sin asumir unicidad —
pero muchas asumen implícitamente que el usuario autenticado tiene
rol en EL operator. Revisión caso por caso requerida.

### 4. Policies Storage sin scope por operator_id (17)

17 policies en `storage.objects` no filtran por `operator_id`. El
caso más crítico documentado en ETAPA 04 fue `hab_staff_reader`:
staff de habilitación lee cualquier bucket de staff. En single-
operator no hay riesgo; en multi-operator, un staff de operator A
podría leer documentos de operator B si tiene el `storage_path`.

### 5. `app.intake_source()` deriva de un único operator

Función invocada desde `service_request_create` que mapea el canal
de intake a una fuente de lead del único operator.

## Hallazgos ETAPA 08

Sin hallazgos críticos para single-operator. Deuda latente:

| ID | Punto | Severidad latente | Trigger de riesgo |
|---|---|---|---|
| MO-01 | `intake_operator()` + inline `kind='operator' limit 1` (31 sitios) | alta | activación multi-operator |
| MO-02 | 17 policies Storage sin scope operator_id | alta | activación multi-operator |
| MO-03 | 41 funciones filtran por `kind='operator'` — cada una requiere auditoría individual | media | activación multi-operator |
| MO-04 | `hab_staff_reader` sin scope por operator_id | media | activación multi-operator O rol hab compartido entre operadores |

## Recomendación

Si en el futuro se decide activar multi-operator:

1. **Introducir tenant resolution** por subdominio o header (`x-sofa-operator`).
2. **Migrar `intake_operator()`** a `intake_operator(p_hint text)`
   que resuelve el operator desde el hint.
3. **Refactorizar las 31 queries inline** para que acepten un
   operator_id explícito como parámetro.
4. **Añadir scope `operator_id`** a las 17 policies de Storage
   identificadas en ETAPA 04 snapshot.
5. **Auditar las 41 funciones** con filtro `kind='operator'` caso
   por caso.
6. **Añadir `operator_id` a `profiles`** o a una tabla puente
   `profile_operators` si un usuario puede pertenecer a múltiples
   operators.

## Sin acción correctiva

El sistema actual es single-operator por diseño. La deuda listada
aquí es para memoria institucional, no requiere cambios hoy. Si se
activa multi-operator, esta lista sirve como punto de partida del
refactor.
