# Etapa 4 · SIMON · Envío a MISPAS — Diseño

> Documento de diseño. No es implementación. Léelo, pégame correcciones y después
> implemento. Las tres decisiones ya tomadas por el usuario quedan registradas
> arriba y mandan sobre el resto del texto.

Fecha: 2026-12-07
Autor: Claude Opus 4.7 (sesión `session_01Xfbv3MeZ9FbLPTYrn3bYyD`)
Cubre: Etapa 4 del plan integral (SOFA 5.66.0 — 5.67.0 aproximadamente).

## 0 · Decisiones tomadas por el usuario (grabar aquí)

1. **Canal de envío**: pendiente. El usuario respondió _"no lo sé todavía, necesito investigar MISPAS primero"_. Toda la arquitectura abajo se diseña para que el canal sea un **adapter** aislado, intercambiable sin tocar el resto del código.
2. **Credenciales**: nueva tabla `public.org_simon_credentials` con los valores sensibles en **Supabase Vault** (`vault.secrets`). RLS: lectura cero desde el cliente; descifrado sólo desde edge function con `service_role`.
3. **Trigger de envío**: **híbrido** — botón "Enviar ahora" en `#/simon` + `pg_cron` cada 5 minutos para rutina y reintentos.

Si cualquiera de estas tres decisiones cambia, este documento cambia antes que el código.

## 1 · Contexto · qué existe hoy

Tras las Etapas 1–3:

- `public.simon_requests` tiene filas con `status in ('pendiente_envio','enviado','aprobado','rechazado','anulado')`.
- `ars.requires_simon` marca qué ARS necesita SIMON.
- `cie10_suggestion_rules.simon` provee el código SIMON para cada procedimiento (vía service_type/keyword/cups).
- Al firmar un encuentro con ARS `requires_simon=true`, se genera un `simon_request` en estado `pendiente_envio` con `payload_jsonb` ya armado.
- Hoy el movimiento de estados es manual en `#/simon` (prompt pide referencia externa). **No hay envío real.**

Etapa 4 convierte ese estado `pendiente_envio` en un **envío autenticado** a MISPAS y refleja la respuesta (aprobado, rechazado, con observaciones).

## 2 · Alcance de Etapa 4 · dos PRs

### 2.1 · PR A · "Etapa 4.0 — Infra de envío (canal en stub)"

Toda la plomería que NO depende de saber el canal. Al final de este PR:

- Admin puede guardar credenciales MISPAS de su org (seguras en Vault).
- Operador puede dar clic en "Enviar ahora" desde `#/simon` → se llama a la edge function → el adapter stub devuelve `canal_no_configurado` → la request queda en `fallido_reintentable` con mensaje claro.
- `pg_cron` corre cada 5 minutos y procesa la cola con backoff.
- La única cosa que falta para enviar de verdad es implementar el adapter real (PR B).

### 2.2 · PR B · "Etapa 4.1 — Canal real a MISPAS"

Un único archivo `adapter.ts` (API) o `adapter_portal.ts` (playwright) que reemplaza el stub. Se implementa cuando el usuario termine la investigación MISPAS.

**Criterio de aceptación de PR B**: una request de prueba en sandbox MISPAS transita `pendiente_envio → en_proceso → enviado` y recibe respuesta real.

## 3 · Arquitectura

```
┌────────────────┐        ┌─────────────────────────────┐
│ UI #/simon     │ click  │ supabase.rpc('simon_enqueue')│
│ "Enviar ahora" ├───────▶│   (pendiente_envio→en_cola)  │
└────────────────┘        └──────────────┬──────────────┘
                                         │
                            ┌────────────▼────────────┐
                            │ edge function           │
┌────────────────┐          │   simon-dispatch        │
│ pg_cron        │ GET hits │   (Deno)                │
│ cada 5 min     ├─────────▶│                         │
└────────────────┘          │ 1. claim_simon_request  │
                            │ 2. get_creds_vault      │
                            │ 3. adapter.send(...)    │
                            │ 4. record_response      │
                            └────────────┬────────────┘
                                         │
                            ┌────────────▼────────────┐
                            │ app.simon_record_response│
                            │   (en_proceso→enviado   │
                            │     | fallido_* | ...)  │
                            └─────────────────────────┘
```

### 3.1 · Principios

- **Un solo punto de verdad**: `simon_requests` guarda estado y auditoría completa. Nunca duplicar fuera.
- **Adapter aislado**: la función `adapter.send(payload, creds) → { status, external_reference?, response_raw?, retryable? }` es la ÚNICA pieza acoplada al canal. Firma estable.
- **Sin espera larga del cliente**: el botón "Enviar ahora" encola e inmediatamente dispara el dispatcher, pero no espera la respuesta MISPAS. La UI lee estado por polling / revalidación.
- **Idempotencia**: cada envío lleva un `dispatch_id uuid` único. Si el adapter falla a mitad de camino, al reintentar MISPAS no debe recibir el doble (el `external_reference` lo confirma).
- **Timeouts duros**: el adapter tiene un budget de 30s. Si se pasa, abort y marcar `fallido_reintentable`.
- **Backoff exponencial con tope**: 1min → 5min → 15min → 1h → fallido_permanente.

### 3.2 · No-objetivos (explícitos)

- No construir dashboard analítico de SIMON en esta etapa (eso vendría en una Etapa 5 si se pide).
- No anexar archivos binarios al envío en PR A. Si MISPAS lo exige, se añade en PR B como parte del adapter.
- No hacer **batch** de envío por lote; es uno a uno. (MISPAS en general es por request individual; si resulta ser por lote diario, se revisa este documento.)
- No modificar el esquema de firma, Fase A/B queda intacto.

## 4 · Schema · cambios en base de datos

### 4.1 · Nueva tabla `public.org_simon_credentials`

```sql
create table public.org_simon_credentials (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  username text,                               -- en claro, no es secreto
  password_secret_id uuid references vault.secrets(id) on delete set null,
  cert_pem_secret_id uuid references vault.secrets(id) on delete set null,
  environment text not null default 'produccion'
    check (environment in ('sandbox','produccion')),
  notes text,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid(),
  active boolean not null default true
);

alter table public.org_simon_credentials enable row level security;

-- Sólo admin/owner ve/mueve las credenciales. Clientes jamás tocan vault directamente.
create policy osc_select on public.org_simon_credentials for select
  using (organization_id in (select app.visible_org_ids())
         and app.is_staff(array['owner','admin']));

create policy osc_upsert on public.org_simon_credentials for all
  using (organization_id in (select app.visible_org_ids())
         and app.is_staff(array['owner','admin']))
  with check (organization_id in (select app.visible_org_ids())
              and app.is_staff(array['owner','admin']));
```

### 4.2 · RPCs para credenciales

- `public.set_simon_credentials(p_org uuid, p_username text, p_password text, p_cert_pem text, p_environment text, p_notes text)` — `SECURITY DEFINER`, crea secretos nuevos en `vault.secrets`, borra los viejos. Sólo para roles owner/admin de esa org. Nunca retorna los valores.
- `public.clear_simon_credentials(p_org uuid)` — borra registros y secretos asociados.
- `app.get_simon_credentials_for_dispatch(p_org uuid)` — `SECURITY DEFINER`, llamada SÓLO desde la edge function con `service_role`. Retorna `{ username, password_plain, cert_pem_plain, environment }` descifrando `vault.decrypted_secrets`. No es `grant execute … to authenticated` — queda implícitamente sin exponer al cliente.

### 4.3 · Ampliación de `public.simon_requests`

```sql
alter table public.simon_requests
  drop constraint simon_requests_status_check;
alter table public.simon_requests
  add constraint simon_requests_status_check check (status in (
    'pendiente_envio',   -- recién generado (Fase B)
    'en_cola',           -- el usuario dio clic / cron lo tomó (nuevo)
    'en_proceso',        -- edge function tiene lock (nuevo)
    'enviado',           -- MISPAS acusó recibo (ya existía)
    'aprobado',          -- respuesta positiva (ya existía)
    'rechazado',         -- respuesta negativa (ya existía)
    'fallido_reintentable', -- error temporal, se reintenta (nuevo)
    'fallido_permanente',   -- ya no se reintenta (nuevo)
    'anulado'            -- humano lo detuvo (ya existía)
  ));

alter table public.simon_requests add column if not exists attempts int not null default 0;
alter table public.simon_requests add column if not exists last_error text;
alter table public.simon_requests add column if not exists last_attempt_at timestamptz;
alter table public.simon_requests add column if not exists next_retry_at timestamptz;
alter table public.simon_requests add column if not exists dispatch_id uuid;      -- idempotencia MISPAS
alter table public.simon_requests add column if not exists dispatch_mode text
  check (dispatch_mode is null or dispatch_mode in ('manual','cron'));
alter table public.simon_requests add column if not exists worker_id text;        -- qué edge instance tomó el lock
alter table public.simon_requests add column if not exists lease_until timestamptz;-- cuándo expira el lock

create index if not exists ix_simon_requests_ready
  on public.simon_requests(organization_id, next_retry_at)
  where status in ('en_cola','fallido_reintentable');

create index if not exists ix_simon_requests_in_proceso
  on public.simon_requests(lease_until)
  where status = 'en_proceso';
```

### 4.4 · Funciones de la máquina de estados

```sql
-- Transición pendiente_envio → en_cola (lo dispara el botón o el cron)
create or replace function public.simon_enqueue(p_id uuid, p_mode text)
  returns jsonb language plpgsql security definer set search_path to '' as $$
declare r public.simon_requests; begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  update public.simon_requests
     set status = 'en_cola',
         dispatch_mode = coalesce(p_mode, 'manual'),
         next_retry_at = now(),
         updated_at = now()
   where id = p_id
     and status in ('pendiente_envio','fallido_reintentable')
     and organization_id in (select app.visible_org_ids())
     and app.is_staff(array['owner','admin','facturacion','codificador'])
  returning * into r;
  if not found then raise exception 'No se pudo encolar (estado o permiso)' using errcode='22023'; end if;
  return jsonb_build_object('id', r.id, 'status', r.status);
end $$;

-- claim_simon_request: lock pesimista con SKIP LOCKED para la edge function
-- security definer, llamable sólo desde service_role (no se grant a authenticated)
create or replace function app.claim_simon_request(p_worker text, p_lease_seconds int default 60)
  returns public.simon_requests language plpgsql security definer set search_path to '' as $$
declare r public.simon_requests; begin
  update public.simon_requests set
      status = 'en_proceso',
      worker_id = p_worker,
      lease_until = now() + make_interval(secs => p_lease_seconds),
      dispatch_id = coalesce(dispatch_id, gen_random_uuid()),
      attempts = attempts + 1,
      last_attempt_at = now(),
      updated_at = now()
    where id = (
      select id from public.simon_requests
        where (status = 'en_cola' and (next_retry_at is null or next_retry_at <= now()))
           or (status = 'fallido_reintentable' and next_retry_at <= now())
           or (status = 'en_proceso' and lease_until < now())  -- lease expirada = libre
        order by next_retry_at nulls first
        for update skip locked
        limit 1
    )
  returning * into r;
  return r;
end $$;

-- record_response: cierra el request con el veredicto del adapter
create or replace function app.simon_record_response(
  p_id uuid, p_outcome text, p_external_reference text, p_response jsonb, p_error text
) returns void language plpgsql security definer set search_path to '' as $$
declare v_next_status text; v_delay int; begin
  if p_outcome in ('enviado','aprobado','rechazado') then
    v_next_status := p_outcome;
  elsif p_outcome = 'fallido_permanente' then
    v_next_status := 'fallido_permanente';
  else
    -- retryable: calcula backoff por attempts
    v_next_status := 'fallido_reintentable';
  end if;
  update public.simon_requests set
    status = v_next_status,
    external_reference = coalesce(p_external_reference, external_reference),
    response_jsonb = coalesce(p_response, response_jsonb),
    last_error = p_error,
    sent_at = case when v_next_status = 'enviado' then coalesce(sent_at, now()) else sent_at end,
    resolved_at = case when v_next_status in ('aprobado','rechazado','fallido_permanente','anulado')
                       then now() else resolved_at end,
    next_retry_at = case when v_next_status = 'fallido_reintentable' then
      now() + case attempts
        when 1 then interval '1 minute'
        when 2 then interval '5 minutes'
        when 3 then interval '15 minutes'
        else interval '1 hour'
      end
    else null end,
    worker_id = null, lease_until = null,
    updated_at = now()
  where id = p_id;
  -- después de N intentos el próximo reintento salta a fallido_permanente
  update public.simon_requests
     set status = 'fallido_permanente'
   where id = p_id
     and status = 'fallido_reintentable'
     and attempts >= 5;
end $$;
```

## 5 · Edge function `simon-dispatch` (Deno)

### 5.1 · Esqueleto

```typescript
// supabase/functions/simon-dispatch/index.ts
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { adapter } from './adapter.ts';          // stub en PR A, real en PR B

Deno.serve(async (req) => {
  const sb = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  const workerId = `edge-${crypto.randomUUID().slice(0,8)}`;
  const BUDGET_MS = 25_000;  // 25s, deja margen antes de los 30s de Supabase
  const deadline = Date.now() + BUDGET_MS;
  const processed: string[] = [];

  // Loop: toma hasta 10 requests por invocación o hasta agotar budget
  for (let i = 0; i < 10 && Date.now() < deadline; i++) {
    const { data: claim } = await sb.rpc('claim_simon_request', {
      p_worker: workerId,
      p_lease_seconds: 60
    });
    if (!claim) break;

    const { data: creds } = await sb.rpc('get_simon_credentials_for_dispatch', {
      p_org: claim.organization_id
    });
    if (!creds) {
      await sb.rpc('simon_record_response', {
        p_id: claim.id, p_outcome: 'fallido_reintentable',
        p_external_reference: null, p_response: null,
        p_error: 'sin credenciales configuradas para la organización'
      });
      continue;
    }

    try {
      const result = await Promise.race([
        adapter.send({ dispatch_id: claim.dispatch_id, payload: claim.payload_jsonb }, creds),
        new Promise((_, rej) => setTimeout(() => rej(new Error('timeout_30s')), 30_000))
      ]);
      await sb.rpc('simon_record_response', {
        p_id: claim.id, p_outcome: result.outcome,
        p_external_reference: result.external_reference ?? null,
        p_response: result.response_raw ?? null, p_error: result.error ?? null
      });
    } catch (err) {
      await sb.rpc('simon_record_response', {
        p_id: claim.id, p_outcome: 'fallido_reintentable',
        p_external_reference: null, p_response: null,
        p_error: String(err?.message ?? err)
      });
    }
    processed.push(claim.id);
  }

  return new Response(JSON.stringify({ worker: workerId, processed }), {
    headers: { 'content-type': 'application/json' }
  });
});
```

### 5.2 · Adapter interface

```typescript
// supabase/functions/simon-dispatch/adapter.ts (PR A: stub)
export interface AdapterInput {
  dispatch_id: string;
  payload: {
    simon_code: string;
    service_date: string;
    member_number: string | null;
    authorization_number: string | null;
    diagnoses: string[];
    [k: string]: unknown;
  };
}
export interface AdapterCreds {
  username: string;
  password_plain: string;
  cert_pem_plain?: string;
  environment: 'sandbox' | 'produccion';
}
export interface AdapterOutput {
  outcome: 'enviado' | 'aprobado' | 'rechazado' | 'fallido_reintentable' | 'fallido_permanente';
  external_reference?: string;
  response_raw?: Record<string, unknown>;
  error?: string;
}
export const adapter = {
  async send(_in: AdapterInput, _creds: AdapterCreds): Promise<AdapterOutput> {
    return {
      outcome: 'fallido_reintentable',
      error: 'canal_no_configurado · adapter en stub hasta Etapa 4.1'
    };
  }
};
```

En PR B este archivo se reemplaza por la implementación real.

## 6 · Scheduler

```sql
-- Requiere extension pg_cron; se habilita en una migración previa si no lo está.
select cron.schedule(
  'simon-dispatch-tick',
  '*/5 * * * *',
  $$ select net.http_post(
       url := 'https://bpwjhgpzhzhiocoxrvzq.supabase.co/functions/v1/simon-dispatch',
       headers := jsonb_build_object(
         'Authorization', 'Bearer ' || current_setting('app.service_role_key'),
         'Content-Type', 'application/json'
       ),
       body := jsonb_build_object('source','cron')
     ); $$
);
```

**Nota de seguridad**: `app.service_role_key` debe ponerse como `ALTER DATABASE ... SET app.service_role_key = '...'` ejecutado una sola vez por un admin con acceso físico al proyecto Supabase. No queda en el repo.

## 7 · Frontend

### 7.1 · `#/simon` (bandeja)

- Botón "Enviar ahora" en filas `pendiente_envio` → `supabase.rpc('simon_enqueue', { p_id, p_mode: 'manual' })` seguido de `supabase.functions.invoke('simon-dispatch')` sin esperar respuesta.
- Columnas nuevas: `attempts`, `next_retry_at`, `last_error` (truncado, con tooltip).
- Filtros nuevos: `en_cola`, `en_proceso`, `fallido_reintentable`, `fallido_permanente`.
- Polling suave cada 10s mientras hay filas en `en_cola | en_proceso`.
- Acción "Reintentar" en `fallido_reintentable`: resetea `next_retry_at = now()`.

### 7.2 · `#/simon/credenciales`

- Formulario simple: ARS (etiqueta fija "SIMON/MISPAS"), usuario, contraseña (campo password, nunca se muestra el valor guardado — se re-ingresa para cambiar), certificado (opcional, textarea PEM), ambiente (sandbox/producción), notas.
- Al enviar llama a `set_simon_credentials(...)`.
- Vista actual muestra "credenciales configuradas" / "no configuradas", nunca el valor. Botón "Reemplazar" / "Borrar".
- Sólo roles `owner` y `admin`.

### 7.3 · Servicio

`js/services/consultorio.js`:

- `simonEnqueue(id, mode='manual')`
- `simonInvokeDispatch()` — `supabase.functions.invoke('simon-dispatch', { body: { source: 'ui' }})` fire-and-forget.
- `setSimonCredentials({ org, username, password, certPem, environment, notes })`
- `simonCredentialsStatus(org)` — devuelve `{ configured, environment, updated_at }`.

## 8 · Reintentos · tabla

| Intento | Delay para el próximo | Estado |
|---|---|---|
| 1 fallido | +1 min | fallido_reintentable |
| 2 fallido | +5 min | fallido_reintentable |
| 3 fallido | +15 min | fallido_reintentable |
| 4 fallido | +1 hora | fallido_reintentable |
| 5 fallido | — | fallido_permanente |

`fallido_permanente` sólo se puede mover con intervención humana (botón "Anular" o "Reintentar manual", que resetea `attempts=0`).

## 9 · Concurrencia

- `FOR UPDATE SKIP LOCKED` en `claim_simon_request` evita doble envío cuando cron y botón corren a la vez.
- `lease_until` protege contra edge instance que muere a mitad de envío: al expirar el lease, otra instance puede tomar la misma request. **Riesgo**: si el envío real sí salió a MISPAS pero la edge murió antes de `record_response`, el reintento duplica. Por eso `dispatch_id` es estable y se envía a MISPAS: el adapter debe detectar duplicado por ese id (idempotencia de aplicación).
- MISPAS puede no soportar idempotency por id. Si es el caso, se decide en PR B si (a) aceptamos riesgo bajo de duplicado con alerta humana o (b) el adapter hace un GET previo para ver si ya se envió.

## 10 · Pruebas planificadas

PR A entrega smoke tests concretos:

1. **Vault**: guardar + descifrar + rotar credenciales en una cuenta QA. Verificar que no se ven desde policy del cliente.
2. **Estado machine**: `pendiente_envio → en_cola → en_proceso → fallido_reintentable → en_cola (por cron) → fallido_permanente` tras 5 intentos.
3. **Concurrencia**: lanzar dos invocaciones a la edge function en simultáneo contra la misma request pendiente — una gana el lock, la otra retorna sin tomar nada.
4. **Backoff**: verificar que `next_retry_at` sigue la tabla de §8.
5. **Botón UI**: clic en "Enviar ahora" → la request pasa a `en_cola` dentro de 1s, a `en_proceso` dentro de 10s (polling), a `fallido_reintentable` con "canal_no_configurado" dentro de 30s.

PR B entrega:

6. Flujo end-to-end contra sandbox MISPAS: `pendiente_envio → enviado → aprobado`.
7. Respuesta de rechazo real → `rechazado` con `response_jsonb` legible en UI.

## 11 · Preguntas abiertas para la investigación MISPAS

A llenar en `docs/etapa4-simon-canal-investigacion.md` cuando el usuario comparta lo que encuentre:

1. ¿MISPAS expone una API REST/SOAP para envío de SIMON? Link a doc.
2. ¿Qué autenticación? (API key por consultorio, cert digital, usuario/clave, OAuth, otro).
3. ¿Hay ambiente sandbox?
4. Si no hay API: ¿cuál es la URL del portal, qué formulario se llena, hay captcha, hay 2FA?
5. ¿Qué respuesta devuelve MISPAS? (JSON con folio, PDF, HTML scrapeable, email asíncrono).
6. ¿La respuesta es síncrona (segundos) o asíncrona (minutos/horas con webhook/polling)?
7. ¿MISPAS soporta un header de idempotencia, o hay que diseñarlo por nuestra cuenta?
8. ¿Hay límite de requests por consultorio por minuto / hora / día?
9. ¿El PDF de respuesta hay que archivarlo? ¿Dónde? (Storage con RLS por org).
10. ¿Hay un horario de ventana para envíos?

## 12 · Riesgos y mitigaciones

| Riesgo | Mitigación |
|---|---|
| Doble envío por reintento tras muerte de edge | `dispatch_id` estable + idempotencia MISPAS (o GET previo en adapter si MISPAS no la soporta) |
| Credenciales expuestas en logs | Prohibir logging del objeto `creds`. Eslint rule o convención documentada en adapter |
| Cola crece sin fin si MISPAS cae | `fallido_permanente` tras 5 intentos + alerta via badge en agenda cuando la cola > N |
| Admin equivocado ve credenciales de otra org | RLS con `app.visible_org_ids()` + `app.is_staff('owner','admin')`. Testing con cuenta QA de otra org |
| Cron corre durante mantenimiento MISPAS | Tabla `simon_dispatch_pause` boolean flag global; edge function respeta flag y devuelve sin tomar lock |
| Service role key expuesto en `app.service_role_key` | Sólo accesible desde `pg_cron`; usar función SECURITY DEFINER que lee el setting, nunca `grant` al cliente |

## 13 · Checklist de implementación (PR A)

```
[ ] migración 20261208_etapa4_infra_simon_envio.sql
    [ ] org_simon_credentials + RLS
    [ ] vault helpers (set_/clear_/get_)
    [ ] simon_requests columnas nuevas + check constraint
    [ ] simon_enqueue, claim_simon_request, simon_record_response
    [ ] pg_cron schedule 'simon-dispatch-tick'
[ ] supabase/functions/simon-dispatch/index.ts
[ ] supabase/functions/simon-dispatch/adapter.ts (stub)
[ ] js/services/consultorio.js: wrappers nuevos
[ ] js/modules/simon.js: botón + columnas + polling + reintentar
[ ] js/modules/simon-credenciales.js: nueva pantalla
[ ] js/router.js + js/utils/permissions.js: nueva ruta
[ ] bump 5.65.0 → 5.66.0 en version.js + sw.js + index.html
[ ] smoke tests 1-5 ejecutados con cuenta QA
[ ] PR draft con artifact de preview
```

## 14 · Decisión del usuario · siguiente paso

Dime una de:

- **"OK, implementa PR A (Etapa 4.0)"** — procedo con el checklist §13.
- **"Ajusta X en el diseño"** — edito este documento primero.
- **"Pausa todo hasta tener respuesta sobre MISPAS"** — cierro este PR de diseño y espero.
