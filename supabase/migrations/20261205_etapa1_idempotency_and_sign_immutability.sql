-- 2026-12-05 · Etapa 1 — Idempotencia genérica + inmutabilidad médico-legal de encuentros firmados.
--
-- YA APLICADO EN PRODUCCIÓN (sesión MCP del 2026-12-05, pegado en SQL Editor por el usuario
-- después de que `mcp__Supabase__apply_migration` se agotara por falta de UI de aprobación
-- de herramientas en el cliente móvil).
--
-- Verificación post-aplicación (consulta a information_schema + pg_catalog):
--   - tabla public.rpc_idempotency            → OK
--   - funcion app.ensure_idempotent           → OK
--   - funcion app.appointments_block_post_sign → OK
--   - trigger trg_appointments_immutable_after_sign → OK
--   - policy rpc_idempotency_read             → OK
--   - policy rpc_idempotency_block_writes     → OK
--
-- Smoke tests en vivo (script separado, también pegado en SQL Editor):
--   SMOKE1 OK · segunda llamada a app.ensure_idempotent con la misma (operation, key) lanza P0IDM.
--   SMOKE2 OK · UPDATE de patient_name, anulación de signed_at y DELETE sobre cita firmada
--               lanzan todos P0IMM.
--
-- Contexto de negocio:
--   Primera piedra de la triada Agenda Inteligente → HCE firmada → Reclamación atómica. Cubre
--   dos huecos que no existían antes como mecanismo transversal:
--     (A) Idempotencia genérica para RPCs críticas (prevaudit, firma, reclamación, aplicación
--         de pago). Antes la idempotencia estaba hardcodeada en RPCs sueltas (cada una con su
--         tabla auxiliar o su chequeo ad-hoc); un doble clic en la UI podía disparar dos
--         operaciones reales. La convención nueva es: toda RPC crítica llama a
--         app.ensure_idempotent(p_op, p_key, p_org) como PRIMERA línea, y si ya hay una
--         entrada para esa (operación, clave) la segunda llamada aborta con errcode P0IDM
--         antes de mutar nada.
--     (B) Inmutabilidad médico-legal del encuentro firmado. El HCE vive embebido en
--         public.appointments (clinical_json, signed_at, signed_by, signature_sha). Antes de
--         este trigger, un UPDATE directo contra appointments podía editar o des-firmar un
--         encuentro ya firmado (saltando sign_encounter y dejando signature_sha inconsistente
--         con el nuevo contenido). Reglamentariamente eso rompe la cadena probatoria. El
--         trigger impone que, una vez signed_at IS NOT NULL, los campos clínicos y de
--         identidad están bajo llave y toda corrección vive como adenda en
--         encounter_addendums.
--
-- Datos preexistentes:
--   Antes de aplicar: 0 citas firmadas en producción (SELECT count(*) FROM appointments
--   WHERE signed_at IS NOT NULL → 0). El trigger no bloquea ningún flujo histórico.
--
-- Qué cambia esta migración (3 bloques):
--
-- A) Tabla public.rpc_idempotency
--    - PK compuesta (operation, idempotency_key): claves conviven entre RPCs sin colisionar.
--    - Columnas de rastreo: staff_user (auth.uid()), organization_id (RLS por org), response
--      (payload opcional para que una re-ejecución devuelva el mismo resultado), created_at.
--    - RLS: SELECT para el propio staff, para miembros de la org, o para super_admin/admin
--      vía app.is_staff. Writes BLOQUEADOS para clientes: sólo el helper SECURITY DEFINER
--      inserta.
--
-- A') Helper app.ensure_idempotent(p_op, p_key, p_org, p_response)
--    - SECURITY DEFINER para sobrepasar la policy rpc_idempotency_block_writes.
--    - Inserta la tupla; en unique_violation lanza errcode custom 'P0IDM' con mensaje
--      traducido. El código de errcode P0IDM se detecta tanto en RPCs PL/pgSQL (WHEN
--      sqlstate 'P0IDM') como en los servicios JS (error.code === 'P0IDM').
--    - Convención de adopción: las RPCs críticas migran a este helper en próximas etapas.
--      Las que ya tienen su propio chequeo siguen funcionando hasta que se re-escriban.
--
-- C) Trigger app.appointments_block_post_sign + trg_appointments_immutable_after_sign
--    - BEFORE UPDATE OR DELETE sobre appointments.
--    - SECURITY INVOKER (se ejecuta con los permisos del usuario): no amplía privilegios.
--    - Fila no firmada (signed_at IS NULL) + UPDATE: pasa sin cambios.
--    - Fila firmada + UPDATE: compara OLD y NEW campo a campo. Los campos protegidos son:
--        · Clínicos: clinical_json, signature_sha, signed_at, signed_by.
--        · Identidad del paciente: patient_name, patient_doc, member_number.
--        · Financieros embebidos: payer_type, ars_id, authorization_number.
--        · Logísticos del acto médico: appointment_date, appointment_time, provider_id,
--          center_id, duration_min.
--      Si NEW difiere de OLD en cualquiera de ellos, la fila firmada rechaza el UPDATE con
--      P0IMM y hint sugiriendo adenda.
--    - Primera asignación permitida (NULL → NOT NULL) en: patient_id, service_line_id,
--      original_encounter_id, addendum_reason. Esto deja intactos los flujos administrativos
--      posteriores a la firma: link_appointment_claim asocia la service_line creada desde el
--      encuentro, y link_patients puede ligar la cita a un expediente consolidado.
--    - DELETE sobre fila firmada: siempre bloqueado con P0IMM.
--    - Dos códigos de error nuevos, estables, documentados en servicios/UI:
--        · P0IDM = "operación duplicada" (idempotencia).
--        · P0IMM = "inmutabilidad médico-legal" (encuentro firmado).

begin;

-- ------------------------------------------------------------------
-- A) Tabla de idempotencia + política RLS
-- ------------------------------------------------------------------
create table if not exists public.rpc_idempotency (
  operation        text        not null,
  idempotency_key  text        not null,
  staff_user       uuid        default auth.uid(),
  organization_id  uuid,
  response         jsonb,
  created_at       timestamptz not null default now(),
  primary key (operation, idempotency_key)
);

comment on table public.rpc_idempotency is
  'Registro de claves de idempotencia por RPC. Se adopta por RPC gradualmente desde app.ensure_idempotent.';

alter table public.rpc_idempotency enable row level security;

drop policy if exists rpc_idempotency_read on public.rpc_idempotency;
create policy rpc_idempotency_read on public.rpc_idempotency
  for select
  using (
    staff_user = auth.uid()
    or (organization_id is not null and app.role_for_org(organization_id) is not null)
    or app.is_staff(array['super_admin','admin'])
  );

drop policy if exists rpc_idempotency_block_writes on public.rpc_idempotency;
create policy rpc_idempotency_block_writes on public.rpc_idempotency
  for all using (false) with check (false);

-- ------------------------------------------------------------------
-- A') Helper que las RPCs invocan como primera línea
-- ------------------------------------------------------------------
create or replace function app.ensure_idempotent(
  p_op       text,
  p_key      text,
  p_org      uuid  default null,
  p_response jsonb default null
) returns void
language plpgsql
security definer
set search_path = public, app
as $$
begin
  if p_key is null or length(trim(p_key)) = 0 then
    return;
  end if;
  insert into public.rpc_idempotency(operation, idempotency_key, staff_user, organization_id, response)
  values (p_op, trim(p_key), auth.uid(), p_org, p_response);
exception
  when unique_violation then
    raise exception
      'Operacion duplicada: ya se registro "%" con la misma clave. Si fue un doble clic, descartelo; si no, use otra clave de idempotencia.',
      p_op
      using errcode = 'P0IDM';
end;
$$;

comment on function app.ensure_idempotent(text, text, uuid, jsonb) is
  'Reserva una clave de idempotencia para la operacion indicada. Lanza P0IDM si ya existe. Llamar como PRIMERA linea de una RPC critica.';

revoke all on function app.ensure_idempotent(text, text, uuid, jsonb) from public;
grant execute on function app.ensure_idempotent(text, text, uuid, jsonb) to authenticated;

-- ------------------------------------------------------------------
-- C) Trigger de inmutabilidad médico-legal sobre appointments firmadas
-- ------------------------------------------------------------------
create or replace function app.appointments_block_post_sign()
returns trigger
language plpgsql
security invoker
set search_path = public, app
as $$
declare
  v_changed text[] := array[]::text[];
begin
  -- DELETE: bloqueo absoluto si la fila está firmada.
  if tg_op = 'DELETE' then
    if old.signed_at is not null then
      raise exception
        'Historia clinica firmada (encuentro %, SHA %): no se puede eliminar. Registre una adenda.',
        old.id, coalesce(old.signature_sha, '-')
        using errcode = 'P0IMM';
    end if;
    return old;
  end if;

  -- UPDATE sobre fila no firmada: deja pasar.
  if old.signed_at is null then
    return new;
  end if;

  -- UPDATE sobre fila firmada: comprobar cambios en campos protegidos.
  if new.clinical_json        is distinct from old.clinical_json        then v_changed := array_append(v_changed, 'clinical_json'); end if;
  if new.signature_sha        is distinct from old.signature_sha        then v_changed := array_append(v_changed, 'signature_sha'); end if;
  if new.signed_at            is distinct from old.signed_at            then v_changed := array_append(v_changed, 'signed_at'); end if;
  if new.signed_by            is distinct from old.signed_by            then v_changed := array_append(v_changed, 'signed_by'); end if;
  if new.patient_name         is distinct from old.patient_name         then v_changed := array_append(v_changed, 'patient_name'); end if;
  if new.patient_doc          is distinct from old.patient_doc          then v_changed := array_append(v_changed, 'patient_doc'); end if;
  if new.member_number        is distinct from old.member_number        then v_changed := array_append(v_changed, 'member_number'); end if;
  if new.payer_type           is distinct from old.payer_type           then v_changed := array_append(v_changed, 'payer_type'); end if;
  if new.ars_id               is distinct from old.ars_id               then v_changed := array_append(v_changed, 'ars_id'); end if;
  if new.authorization_number is distinct from old.authorization_number then v_changed := array_append(v_changed, 'authorization_number'); end if;
  if new.appointment_date     is distinct from old.appointment_date     then v_changed := array_append(v_changed, 'appointment_date'); end if;
  if new.appointment_time     is distinct from old.appointment_time     then v_changed := array_append(v_changed, 'appointment_time'); end if;
  if new.provider_id          is distinct from old.provider_id          then v_changed := array_append(v_changed, 'provider_id'); end if;
  if new.center_id            is distinct from old.center_id            then v_changed := array_append(v_changed, 'center_id'); end if;
  if new.duration_min         is distinct from old.duration_min         then v_changed := array_append(v_changed, 'duration_min'); end if;

  -- Vínculos administrativos: permitir primera asignación (OLD NULL → NEW NOT NULL),
  -- para que link_appointment_claim y link_patients puedan actuar después de la firma.
  if new.patient_id            is distinct from old.patient_id            and old.patient_id            is not null then v_changed := array_append(v_changed, 'patient_id'); end if;
  if new.service_line_id       is distinct from old.service_line_id       and old.service_line_id       is not null then v_changed := array_append(v_changed, 'service_line_id'); end if;
  if new.original_encounter_id is distinct from old.original_encounter_id and old.original_encounter_id is not null then v_changed := array_append(v_changed, 'original_encounter_id'); end if;
  if new.addendum_reason       is distinct from old.addendum_reason       and old.addendum_reason       is not null then v_changed := array_append(v_changed, 'addendum_reason'); end if;

  if array_length(v_changed, 1) is not null then
    raise exception
      'Historia clinica firmada (encuentro %): los campos protegidos (%) no pueden modificarse. Registre una adenda en encounter_addendums.',
      old.id, array_to_string(v_changed, ', ')
      using errcode = 'P0IMM', hint = 'Si la correccion es clinica, use la RPC de adenda. Si es administrativo, pida a Soporte SOFA revision por auditoria.';
  end if;

  return new;
end;
$$;

comment on function app.appointments_block_post_sign() is
  'Trigger BEFORE UPDATE OR DELETE sobre appointments: cierra con llave los campos clinicos y de identidad cuando signed_at NOT NULL. Permite primera asignacion en vinculos administrativos.';

drop trigger if exists trg_appointments_immutable_after_sign on public.appointments;
create trigger trg_appointments_immutable_after_sign
  before update or delete on public.appointments
  for each row execute function app.appointments_block_post_sign();

commit;
