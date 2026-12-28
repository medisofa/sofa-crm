# AGENDA_CONTRACT — Contrato backend para la Agenda unificada

> **Responsable**: Claude (backend) · **Consumidor**: Codex (frontend, PR #313 y sucesores) · **Actualizado**: 2026-12-22 · **Etapa**: 01
> Contratos SQL y de servicios que respaldan las 4 vistas (Día, Semana, Recepción, Sala de espera). Fuente única para que Codex no reinvente API.

---

## 1. Principios

1. **Reutilizar lo existente**. Las 4 vistas se sirven con RPCs/tablas ya vigentes. Cualquier necesidad nueva se discute en #346 antes de añadir.
2. **Mismo contexto de permisos para todas las vistas**. No hay "capturer solo ve Día" vs "secretaria ve todo": el control de qué vista aparece en el menú es responsabilidad del frontend (`FAMILIAS_ROL`), pero el backend aplica RLS igual en las 4.
3. **Idempotencia**. Cambiar de vista con el mismo médico + centro + fecha no debe cambiar los datos devueltos.

## 2. Modelo de contexto compartido

El frontend sostiene en memoria un objeto `agendaContext`:

```typescript
type AgendaContext = {
  providerId: string | null,       // uuid del médico (null = "todos")
  centerId: string | null,         // uuid del centro (null = por defecto del usuario)
  date: string,                    // 'YYYY-MM-DD' en zona local del usuario
  view: 'dia' | 'semana' | 'recepcion' | 'sala_espera',
};
```

**Reglas de preservación entre vistas**:

- `providerId`, `centerId`, `date` se **mantienen** al cambiar entre `dia` ↔ `semana` siempre que el usuario conserve autorización (`app.appointment_access(provider, center, false)` devuelve `true`).
- Se **limpian** al cambiar de identidad, rol u organización (evento `auth.user.change` o `user.org.change`).
- Para `recepcion` y `sala_espera`, `providerId` puede ser `null` (son vistas de centro, no de médico).

## 3. Funciones SQL del CORE que dan permisos a Agenda

| Función | Schema | Argumentos | Retorno | Caller |
|---|---|---|---|---|
| `appointment_access(p_provider, p_center, p_write)` | `app` | `uuid, uuid, boolean` | `boolean` | RLS de `appointments` |
| `appointment_can_book(p_provider, p_center)` | `app` | `uuid, uuid` | `boolean` | Portal + RPCs de reserva |
| `agenda_busy(p_provider, p_from, p_to, p_center)` | `app` | `uuid, date, date, uuid` | `setof` slots ocupados | Vista Semana + Día |
| `visible_org_ids()` | `app` | — | `setof uuid` | RLS genérico |
| `role_for_org(p_org)` | `app` | `uuid` | `text` | Decisiones de UI y RLS |
| `clinical_role(p_org)` | `app` | `uuid` | `text` | Historia clínica, no agenda |
| `my_operator_ids()` | `app` | — | `setof uuid` | Vista "mis providers" |
| `capturer_org_ids()` | `app` | — | `setof uuid` | Capturer: orgs donde captura |
| `appointment_default_center()` | `app` | — | trigger fn | Default del centro |

## 4. Tablas principales consumidas

| Tabla | Shape principal | Uso en Agenda |
|---|---|---|
| `public.appointments` | `id, organization_id, provider_id, center_id, starts_at, duration_minutes, patient_name, patient_doc, status, confirmed_at, arrived_at, authorization_code, phone, notes, created_by, updated_at` | Fuente primaria de las 4 vistas |
| `public.appointment_holds` | `id, provider_id, center_id, date, time, duration_min, expires_at, patient_*` | Vista Día (bloques en reserva) |
| `public.providers` | `id, organization_id, display_name, specialty, active` | Selector de médico |
| `public.centers` (o equivalente) | `id, organization_id, name` | Selector de centro |
| `public.patients` | `id, organization_id, display_name, document` | Autocomplete en nueva cita |

**⚠️ No versionadas en el repo (ver `MIGRATION_STATUS.md` §4)**. Si la vista cambia de shape, hay que coordinarlo aquí antes.

## 5. Proyección de columnas (acordada con PR #343)

La función de listado de citas debe devolver **estos 9 campos** (ni más, ni menos — PR #343 corrigió una regresión de over-fetch):

```sql
-- Proyección oficial para listados de citas en frontend:
select
  id,
  organization_id,
  provider_id,
  center_id,
  starts_at,
  duration_minutes,
  status,
  patient_display,   -- función nombre + apellido abreviado (NO cédula)
  authorization_code
from public.appointments
where ...;
```

**NO devolver** en listados: `patient_doc`, `phone`, `notes`, `patient_name` completo. Esos se piden en el detalle (`get_appointment(id)`).

Razón: RGPD-equivalente + protección de PII en network traffic.

## 6. RPCs vigentes para Agenda

### Lectura

| RPC | Devuelve | Caller |
|---|---|---|
| `list_appointments_day(p_provider, p_center, p_date)` | 9-col shape §5 | Vista Día |
| `list_appointments_week(p_provider, p_center, p_week_start)` | 9-col shape §5 agrupado por día | Vista Semana |
| `list_reception_queue(p_center, p_date)` | citas del día con `status in ('confirmed','arrived')` | Vista Recepción |
| `list_waiting_room(p_center, p_date)` | citas con `status = 'arrived'` AND `attended_at is null` | Vista Sala de espera |
| `get_appointment(p_id)` | row completo con PII | Detalle |

### Escritura

| RPC | Efecto | Caller |
|---|---|---|
| `create_appointment(p_*)` | nueva cita | Nueva cita |
| `confirm_appointment(p_id, p_phone)` | `status='confirmed', confirmed_at=now()` | Secretaria |
| `mark_arrived(p_id)` | `status='arrived', arrived_at=now()` | Recepción |
| `cancel_appointment(p_id, p_reason)` | `status='cancelled', cancelled_at=now()` | Secretaria |
| `reschedule_appointment(p_id, p_new_starts_at, p_reason)` | nueva cita + marca original | Secretaria |
| `hold_appointment_slot(...)` | hold temporal | Portal (requiere auth, ver #336) |
| `confirm_held_appointment(...)` | hold → cita real | Portal (requiere auth, ver #336) |
| `release_held_slot(p_hold_id)` | libera hold | Portal / cron |

**Todas respetan RLS automática por `organization_id` + `app.appointment_access(...)`**.

## 7. Estados posibles de una cita

```
'draft'      → creada sin confirmar, útil para flujos portal
'scheduled'  → confirmada por secretaria/sistema, pendiente llegada
'confirmed'  → paciente confirmó (por SMS/portal)
'arrived'    → paciente llegó a recepción
'in_room'    → pasó a sala del médico
'attended'   → consulta terminada
'cancelled'  → cancelada por paciente/centro
'no_show'    → paciente no llegó, timeout
```

**Transiciones válidas**: `draft` → `scheduled` → `confirmed` → `arrived` → `in_room` → `attended` (feliz). Desde cualquier previo-a-`attended` puede ir a `cancelled` o `no_show`.

## 8. Errores esperables (Codex: manejar con `friendlyError()`)

| Código | Significado | Mensaje al usuario |
|---|---|---|
| `42501` (RLS) | Usuario no tiene acceso a ese provider/center | "No tienes acceso a esta agenda" |
| `P0001` (raise exception) + `appointment_overlap` | Slot ocupado | "Este horario ya está ocupado" |
| `P0001` + `appointment_can_book` | Rol sin permiso de reserva | "No puedes crear citas para este médico" |
| `P0002` (no data found) | Cita no existe o fue borrada | "La cita ya no existe" |
| `23505` (unique violation) | Hold ya existe para ese slot | "Alguien acaba de reservar este horario" |

## 9. Zonas horarias

- `starts_at` siempre es `timestamptz` en UTC.
- El frontend convierte a zona local del usuario para mostrar.
- Los filtros por "día" usan `date` (sin TZ) interpretado como zona del centro — **no de la browser**, para evitar que la agenda del médico "salte" entre países.

## 10. Preguntas abiertas para Codex

1. ¿La vista Semana paginará en bloques de 1 semana, o scroll infinito? Afecta si necesitamos `list_appointments_range(p_from, p_to)` adicional.
2. ¿La Sala de Espera muestra orden por `arrived_at` o por hora original de cita? Afecta índice.
3. ¿Qué pasa con citas del portal público que todavía están en `hold` — se muestran en Día como "reservado sin confirmar"? Afecta `list_appointments_day`.

Dejar respuesta en comentarios de #313.

### P1 · Navegación semanal

**Decisión**: Paginar de una semana en una semana.

**Razonamiento**
Cada cambio de página corresponde a una sola consulta y permite volver a la misma semana.
La fecha inicial se calcula en la zona del centro para mantener los límites del calendario.

**Frontend** — Mostrar controles de semana anterior, actual y siguiente.
**Backend** — Usar `list_appointments_week` sin añadir una RPC de rango.

### P2 · Orden de la sala de espera

**Decisión**: Ordenar por `arrived_at` ascendente, con desempate por `starts_at` e `id`.

**Razonamiento**
La llegada registra cuándo empezó la espera efectiva de cada paciente.
El desempate mantiene el orden al actualizar la pantalla si dos llegadas coinciden.

**Frontend** — Conservar el orden recibido y mostrar la hora programada como referencia.
**Backend** — Aplicar ese orden en `list_waiting_room` y evaluar el índice por centro y llegada con el plan de consulta.

### P3 · Reservas temporales del portal

**Decisión**: Mostrar cada reserva vigente en Día como «Reservado sin confirmar», sin datos personales.

**Razonamiento**
El horario queda ocupado mientras la reserva esté vigente y ofrecerlo causaría intentos fallidos.
Al confirmar, la cita sustituye al bloqueo. Al vencer o liberarse, se vuelve a consultar la disponibilidad.

**Frontend** — Deshabilitar la reserva del intervalo y actualizar la vista al vencer el bloqueo.
**Backend** — Mantener las nueve columnas de `list_appointments_day` y entregar por separado los intervalos activos autorizados del centro y profesional, con su vencimiento. Queda pendiente acordar ese canal.

## 11. Cambios propuestos al contrato (ninguno ejecutado aún)

Pendiente de autorización de Gustavo:

- Agregar `list_appointments_range(p_from, p_to, p_provider, p_center)` para cubrir scroll infinito en Semana, si se decide.
- Agregar función `appointment_timezone_of_center(p_center)` para que frontend no tenga que inferir zona.

Ambos son opt-in, ningún breaking change.

## 12. Verificación cruzada pendiente de Codex

- [ ] Grepear `supabase.rpc('...')` en `js/services/agenda*.js` y verificar que todos los RPCs usados existen en este contrato.
- [ ] Grepear `.from('appointments')` y verificar que la proyección use los 9 campos del §5.
- [ ] Confirmar que `appointment_context.js` (del PR #313) usa el modelo del §2.
