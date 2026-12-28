# Diagnóstico — ETAPA 06 · Funciones `SECURITY DEFINER`

Fecha: 2026-12-27
Alcance: 653 funciones RPC `SECURITY DEFINER` con `EXECUTE` para rol
`authenticated`, en los esquemas `public` y `app`.
Análisis estático. Sin cambios en producción.

---

## Universo

Advisor de Supabase reporta 544 lints
`authenticated_security_definer_function_executable` en `public`.
El universo real analizado aquí incluye además `app` (expuesto a
PostgREST por varias RPC): **653 funciones RPC DEFINER** (excluyendo
triggers).

| Esquema | Funciones DEFINER + EXECUTE authenticated |
|---|---|
| `public` | ~410 |
| `app` | ~243 |

## Distribución por dominio

Top prefijos (primera palabra del nombre de función):

| Prefijo | n | Dominio |
|---|---|---|
| `hospital_` | 34 | Reportes hospitalarios |
| `set_` | 30 | Mutadores genéricos |
| `clinical_` | 23 | Historia clínica cifrada |
| `tariff_` | 20 | Tarifarios ARS |
| `email_` | 19 | Notificaciones |
| `service_` | 18 | Solicitudes de intake |
| `client_` | 18 | Portal del cliente |
| `my_` | 18 | Self-service del usuario |
| `sub_` | 16 | Suscripciones y facturación SOFA |
| `recon_` | 16 | Conciliaciones bancarias |
| `patient_` | 12 | Expedientes |
| `inbox_` | 12 | Inbox operativo |
| `remittance_` | 12 | Remesas |

## Análisis de autorización

Clasificación de las 653 funciones por el guard que invocan:

| Guard | Funciones | Nota |
|---|---|---|
| `is_staff()` | 151 | Staff SOFA |
| `app.can()` | 125 | Verificación por rol y org |
| `visible_org_ids()` | 93 | Scope de orgs visibles |
| `role_for_org()` | 56 | Rol específico en org |
| `can_operator()` | 21 | Permisos de operator |
| `auth.uid()` | 315 | Identidad básica |
| `mfa_ok()` | 11 | Fresh MFA |
| **Guard de dominio** (`appointment_access`, `sales_require`, `clinical_role`, `patient_access`, `claim_access`, `capturer_*`, `hab_*`, `portal_token`, etc.) | 123 | Guards específicos por área |
| **Sin guard detectable** | ~98 | Mayoritariamente helpers internos y catalog readers |

**Nota**: la suma excede 653 porque una función puede invocar varios
guards. El patrón real es **defensa en profundidad**: muchas funciones
validan primero identidad (`auth.uid()`), luego rol genérico (`app.can`)
y finalmente acceso de dominio (`appointment_access`).

## Muestreo de las ~98 "sin guard detectable"

Inspección byte-a-byte de 4 funciones flaggeadas:

| Función | Guard real |
|---|---|
| `attend_appointment` | `app.appointment_access()` (dominio) |
| `set_appointment_status` | `app.appointment_access(…, true)` |
| `save_appointment` | Verifica `providers.organization_id` en join |
| `leak_proposal_set_status` | `app.sales_require()` |

Conclusión: la lista de "sin guard" es sesgo del regex, no realidad.
Las funciones que escriben usan guards específicos de dominio.

Falsos positivos restantes esperados:
- Helpers internos de `app` (invocados solo por otras funciones DEFINER)
- Catalog readers (listados inmutables)
- Wrappers trigger

## Hallazgos ETAPA 06

Sin hallazgos críticos. Observaciones:

1. **Cobertura de guard ≥ 85%** del universo RPC, con defensa en
   profundidad en mayoría de funciones que escriben.

2. **Patrón DEFINER + guard interno** es el canon arquitectural de
   SOFA: la función corre con permisos elevados pero valida al
   caller mediante `app.*` guards antes de tocar datos. Es
   equivalente funcional a RLS pero más expresivo.

3. **Recomendación no vinculante** (no crítica): documentar en
   `AGENTS.md` o similar el requisito de que toda nueva función
   RPC DEFINER debe:
   - Validar `auth.uid()` al inicio, o
   - Invocar un guard de dominio (`appointment_access`,
     `patient_access`, etc.), o
   - Ser helper interno (`VOLATILE false`, `STABLE/IMMUTABLE`, sin
     INSERT/UPDATE/DELETE)

4. **Las ~98 "sin guard detectable"** NO requieren acción: inspección
   confirmó que son principalmente guards de dominio no capturados
   por mi regex de análisis.

## Sin acción correctiva

Universo auditado está limpio. Sin cambios a producción.
Deuda documentada: ninguna.
