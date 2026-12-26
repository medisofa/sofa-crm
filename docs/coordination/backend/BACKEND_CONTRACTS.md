# BACKEND_CONTRACTS — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Contratos de interfaz entre el backend (SQL + Edge Functions) y el frontend (`js/services/*.js`).
> Este documento es el punto de verdad para cambios que afecten a Codex en frontend.

---

## 1. Qué es un "contrato" en SOFA

SOFA es JavaScript plano sin bundler ni TypeScript. No hay DTOs ni tipos compartidos. El contrato entre backend y frontend se materializa en **tres planos**:

1. **Firma de la función SQL o RPC** (nombre, parámetros, tipos, retorno).
2. **JSDoc de la función wrapper en `js/services/*.js`** que la llama.
3. **Shape del objeto consumido** por los módulos en `js/modules/*.js`.

Un cambio en cualquiera de los tres debe reflejarse en los otros dos. **Ésta es la fuente principal de regresiones cuando dos agentes trabajan sin coordinar.**

## 2. Convenciones de servicios (ya establecidas en `CLAUDE.md`)

### 2.1 Proyección explícita

Toda función que devuelve listas o resultados paginados usa `.select('col1, col2, ...')` con las columnas exactas que consumen los módulos. **Nunca `select('*')`**. Las de detalle por ID (`.maybeSingle()`, `.single()`) pueden seguir usando `select('*')`.

Patrón de referencia (PR #122):

```javascript
// js/services/entity.js
const ENTITY_LIST_COLS = 'id, organization_id, name, status, created_at, updated_at';

export async function listEntities({ orgId, status }) {
  const q = supabase
    .from('entities')
    .select(ENTITY_LIST_COLS)
    .eq('organization_id', orgId);
  if (status) q.eq('status', status);
  const { data, error } = await q;
  if (error) throw friendlyError(error);
  return data;
}

export async function getEntity(id) {
  const { data, error } = await supabase
    .from('entities')
    .select('*')
    .eq('id', id)
    .maybeSingle();
  if (error) throw friendlyError(error);
  return data;
}
```

**Antes de editar**: leer todos los módulos consumidores para verificar qué propiedades acceden realmente.

### 2.2 Manejo de errores

Nunca errores silenciosos:

```javascript
if (error) {
  toast(friendlyError(error));
  throw error;  // o return null / Err()
}
```

### 2.3 Separación servicio ↔ módulo

- `js/services/*.js`: SOLO llamadas a Supabase/RPC. No UI, no DOM.
- `js/modules/*.js`: SOLO UI y eventos. No llamadas directas a Supabase.
- `js/utils/*.js`: helpers puros (sin side effects).

Violar esta separación produce acoplamiento que ambos agentes van a querer corregir independientemente → duplicación.

## 3. Convención de RPCs

### 3.1 Naming

- Funciones de lectura: verbo + sustantivo, p. ej. `list_patients_by_org`, `get_patient_detail`.
- Funciones de escritura: imperativo, p. ej. `create_appointment`, `cancel_appointment`.
- Funciones del CORE (helpers de RLS): nombre semántico, p. ej. `visible_org_ids`, `role_for_org`.

### 3.2 Security

- Funciones del CORE (helpers de autorización): `SECURITY DEFINER` con `search_path = public, app`.
- Funciones de dominio: `SECURITY INVOKER` salvo que haya una razón documentada.
- **Nunca** `GRANT EXECUTE ... TO anon` sin revisión explícita.

### 3.3 Argumentos

Postgres soporta argumentos nombrados. En SOFA la convención es llamar desde JS siempre con un objeto:

```javascript
// JS
const { data, error } = await supabase.rpc('create_appointment', {
  p_organization_id: orgId,
  p_patient_id: patientId,
  p_starts_at: startsAt,
  p_duration_minutes: 30,
});

-- SQL
create or replace function public.create_appointment(
  p_organization_id uuid,
  p_patient_id uuid,
  p_starts_at timestamptz,
  p_duration_minutes integer default 30
) returns ... language plpgsql security definer ...
```

Parámetros con prefijo `p_` para no colisionar con nombres de columnas.

## 4. Edge Functions como contratos

Las 6 Edge Functions tienen contratos de request/response HTTP. Deben documentarse por separado (ver `EDGE_FUNCTIONS.md` §2). Un cambio en la shape del payload o la URL **rompe el frontend**.

Convención para cambios incompatibles:

1. Versionar la función (p. ej. `enviar-correos` → `enviar-correos-v2`).
2. Mantener v1 operativa mientras el frontend migra.
3. Deprecar y eliminar v1 solo tras confirmar que no hay callers.

## 5. Dependencias cruzadas conocidas backend ↔ frontend

(No exhaustivo; estas son las que afloré en el trabajo de esta sesión)

| Backend | Frontend | Dependencia |
|---|---|---|
| `citas-recordatorio-24h` (cron) | `app.cita_recordatorios_hoy()` | cron dispara RPC, RPC escribe en `email_queue`, Edge Function lee queue |
| `role_for_org(uid, org_id)` | `js/utils/permissions.js` `FAMILIAS_ROL` | JS asume los 11 role_code posibles; SQL devuelve role_code que puede ser nuevo |
| `visible_org_ids(uid)` | `supabase.from('x').eq('organization_id', ...)` | NO — el RLS lo hace automático, el JS no llama a esta función |
| `calendario-medico` (Edge) | `js/modules/agenda.js` o URL compartida | Genera iCal; cambio de shape rompe apps calendario |
| Buckets Storage | `js/services/storage.js` (probable) | Path pattern `<org_id>/...` — cambiar ruta rompe acceso |

## 6. Reglas obligatorias para cambios de contrato

De `CLAUDE.md` + brief de etapa 00:

1. Cuando un cambio de backend afecte al frontend, **documentar previamente** (en el PR o en el issue):
   - Nombre de la función o recurso.
   - Parámetros de entrada.
   - Tipos de datos.
   - Valores obligatorios y opcionales.
   - Estructura de respuesta.
   - Manejo de errores.
   - Roles autorizados.
   - Dependencias.
   - Compatibilidad con versiones anteriores.
   - Migraciones necesarias.
   - Pruebas de aceptación.

2. **No cambiar unilateralmente el nombre, firma o comportamiento** de una función consumida por el frontend. Cualquier cambio incompatible debe incluir estrategia de transición y coordinación con Codex.

3. Cambios de contrato que requieren coordinación con Codex se registran como **comentario en el issue correspondiente** antes de abrir el PR.

## 7. Storage: buckets y paths

7 buckets privados. Contrato típico:

```
<bucket_name>/<organization_id>/<sub_path>/<file_name>
```

El `<organization_id>` como primer segmento permite que la policy de `storage.objects` haga:

```sql
(storage.foldername(name))[1]::uuid = any(public.visible_org_ids(auth.uid()))
```

**Cualquier cambio en el path pattern rompe la visibilidad** y puede recrear el precedente de fuga entre orgs (ver `CLAUDE.md` §1).

## 8. Cron jobs y sus consumidores

Los 32 jobs activos escriben en tablas que el frontend lee. Ejemplos:

- `citas-recordatorio-24h` → escribe en `email_queue` (o equivalente) → lo drena `enviar-correos`.
- `agenda-release-expired-holds` → libera holds de agenda → frontend ve slots disponibles.
- `support_view_auto_close` → cierra sesiones de "ver como" → frontend pierde acceso temporal.
- `sofa_demo_refresco` → refresca datos demo → frontend demo muestra datos frescos.

**Pausar o cambiar un cron sin avisar al frontend** causa datos stale visibles al usuario. Lista completa en `BACKEND_INVENTORY.md` §7.

## 9. Trabajo abierto

Ver `BACKEND_PENDING.md` §Contratos.
