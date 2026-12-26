# Cierre ETAPA 03 - Hardening de policies TO PUBLIC + revisión de advisors

Fecha: 2026-12-26
Estado: ETAPA 03 cerrada. 29 policies migradas a `TO authenticated` en prod.
Findings de `get_advisors` post-apply revisados y clasificados.

---

## Resumen de ejecución

| PR | Acción | Estado |
|---|---|---|
| #410 | Propuesta técnica | docs |
| #411 | Snapshots alineados `TO PUBLIC` → `TO authenticated` (15 archivos) | merged |
| #413 | Migración apliable + rollback (29 policies, 19 tablas) | merged |
| apply | `20270204000000` aplicada a prod (2026-12-26) | ejecutado, verificado 0 policies TO PUBLIC |
| #??? | Este documento (revisión de advisors) | PR 4 |

## Verificación post-apply

```sql
SELECT count(*) FROM pg_policy p
JOIN pg_class c ON c.oid=p.polrelid
JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
WHERE p.polroles = ARRAY[0::oid];
-- Resultado: 0
```

Las 29 policies afectadas quedaron todas en `TO authenticated`.

## Hallazgos de `get_advisors type=security` post-apply

Tres findings activos. Análisis:

### Finding 1: `rls_enabled_no_policy` (INFO, 117 tablas)

RLS habilitada sin ninguna policy. En el patrón del repo, esto es
intencional: las tablas se declaran RLS-only-DEFINER, lo que significa
que ningún cliente (authenticated o anon) puede acceder directamente
vía PostgREST — solo funciones `SECURITY DEFINER` con guard interno
pueden tocarlas.

**Diagnóstico**: patrón estructural del repo, pre-existente a ETAPA 03.
No se corrige.

**Acción**: ninguna.

### Finding 2: `authenticated_security_definer_function_executable` (WARN, 544 funciones)

Funciones `SECURITY DEFINER` ejecutables por `authenticated`. Son la
API RPC del repo: cada función ejecuta su lógica con permisos
elevados pero valida al llamador vía `app.is_staff()`,
`app.visible_org_ids()`, `app.appointment_access()` u otra función guard.

**Diagnóstico**: patrón API del repo, pre-existente a ETAPA 03.
Revisar las 544 caso por caso sería inviable en este sprint; el guard
interno es la capa de defensa.

**Acción**: ninguna en ETAPA 03. Si en el futuro una función se
identifica como innecesariamente expuesta, se audita individualmente.

### Finding 3: `anon_security_definer_function_executable` (WARN, 10 funciones)

Funciones `SECURITY DEFINER` ejecutables por `anon`. Lista:

| Función | Propósito | Mecanismo de autorización interna |
|---|---|---|
| `public.client_document_ars_options(p_org uuid)` | Opciones ARS en portal de cliente | `p_org` validado contra registros públicos |
| `public.client_document_portal_context(p_org uuid)` | Contexto del portal de cliente | `p_org` validado |
| `public.hold_appointment_slot(...)` | Reservar slot sin sesión | validación por disponibilidad + rate limit |
| `public.confirm_held_appointment(p_hold_id uuid, ...)` | Confirmar cita retenida | `p_hold_id` + TTL del hold |
| `public.release_held_slot(p_hold_id uuid)` | Liberar hold | `p_hold_id` |
| `public.portal_view(p_token text)` | Ver portal con token | token firmado |
| `public.portal_appointment_action(p_token text, ...)` | Acción sobre cita desde portal | token firmado |
| `public.service_request_create(p_payload jsonb)` | Crear solicitud desde formulario público | validación de payload |
| `public.service_request_view(p_token text)` | Ver solicitud | token firmado |
| `public.service_request_doc_register(p_token text, ...)` | Registrar documento en solicitud | token firmado |

**Diagnóstico**: endpoints de **portal público intencional**. Un
paciente recibe un link con token y confirma su cita sin iniciar
sesión. La función valida internamente el token o el parámetro de
identificación.

**Acción**: ninguna (son por diseño). Clasificadas como
`accepted_risk` con justificación.

**Condición de revisión futura** (ETAPA 04 o posterior):
- ¿El token de `portal_*` tiene expiración y es de un solo uso?
- ¿`service_request_create` tiene rate limit contra abuso?
- ¿`hold_appointment_slot` limita holds concurrentes por IP o
  parámetro?

Si alguna no cumple, es un hallazgo separado que requiere refactor,
no un REVOKE de EXECUTE.

---

## Resumen de ETAPA 03

**Alcance cerrado**:
- 29 policies migradas de `TO PUBLIC` a `TO authenticated` en 19 tablas de `public`.
- Snapshots del repo alineados byte-a-byte con el estado post-apply.
- Rollback versionado y disponible.
- `get_advisors` ejecutado, findings clasificados y documentados.
- Defensa en profundidad lograda: el guard interno sigue siendo la
  primera línea; `TO authenticated` corta antes.

**Lo que NO está en alcance de ETAPA 03**:
- Revisión caso-por-caso de las 544 funciones DEFINER auth.
- Audit del mecanismo de tokens de los 10 endpoints de portal público.
- Audit de Storage buckets (recordatorio: hubo fuga previa, CLAUDE.md).
- Versionado de Edge Functions (nunca versionadas).

Estos quedan como posibles alcances para ETAPAS futuras.
