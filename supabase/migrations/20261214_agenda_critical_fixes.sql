-- 5.70.0 · Fixes críticos de módulo Agenda · barrida de seguridad
-- Nota: ya aplicado en producción (mcp__Supabase__execute_sql, 2026-12-14).
--
-- CONTEXTO DE LA BARRIDA
--
-- Auditoría A/B sobre los 30 RPCs públicos de services/consultorio.js
-- agrupados en 6 bloques (lectura agenda, mutación cita, booking slot,
-- dinero, firma clínica, config/scopes). La barrida confirmó que todos
-- los gates de cross-org y MFA del PR #314 funcionan como se espera.
--
-- Se encontraron, sin embargo, dos defectos CRÍTICOS en el código de
-- producción:
--
--  1) sign_encounter / sign_encounter_and_queue / append_to_signed_encounter
--     comparaban appointments.provider_id (UUID de providers.id) contra
--     auth.uid() (UUID de auth.users). providers.id NUNCA coincide con
--     auth.users.id — el vínculo real es providers.user_id. El efecto era
--     que NADIE podía firmar un encuentro clínico. Evidencia empírica:
--     total_signed=0 en toda la historia de appointments. Ni el médico
--     dueño del provider lograba firmar: en una llamada de prueba con el
--     user_id real del provider, el gate rechazaba con 42501. Secundario:
--     ambas funciones apuntaban a public.digest(…) cuando pgcrypto vive en
--     el schema extensions, lo que habría provocado 42883 tras arreglar el
--     gate principal.
--
--  2) hold_appointment_slot leía organization_id de public.profiles, donde
--     esa columna NO EXISTE. Toda llamada retornaba 42703. Confirmado un
--     hit real en postgres_logs el 2026-12-11 19:45 UTC: alguien intentó
--     reservar cupo desde el modal "+ Nueva cita" (agenda.js:235) y falló.
--     Al corregir provider → providers, se descubrió una tercera rotura:
--     la check-constraint appointments_status_check nunca incluyó 'held',
--     así que incluso con el INSERT correcto la fila se rechazaba.
--
-- Además se corrigen y reafirman cuatro puntos menores de la misma
-- barrida:
--
--  - prevalidate_ars_booking vivía solo en el schema app. El frontend lo
--    llamaba vía rpc('prevalidate_ars_booking', …) sin prefijo, dependiendo
--    de que el toggle "Exposed schemas" de Supabase incluyera app. Para no
--    atar el contrato a una config que no vive en Git, se añade un wrapper
--    en public que delega al de app.
--
--  - set_assistant_center (cambia el centro de una asistente clínica) no
--    estaba en el inventario MFA-fresh del PR #314. El inventario cubría
--    set_capturer_scope (secretaria de capturas ARS) pero no la asistente
--    clínica. El pedido original del usuario — "asignación de centro
--    médico, secretaria" — aplica a ambos roles. Se añade el gate
--    require_mfa_fresh('set_assistant_center').
--
--  - release_held_slot usaba current_setting('request.jwt.claim.role',
--    true), ruta antigua de PostgREST. El nuevo contrato (desde v10) es
--    current_setting('request.jwt.claims', true)::jsonb->>'role'. El bug
--    era deny-by-default (seguro) pero impedía que service_role hiciera
--    cleanup de holds caducados, que era el intent original.
--
--  - confirm_held_appointment confiaba sólo en held_by = auth.uid() sin
--    re-evaluar app.appointment_access. Caso edge: un usuario crea un
--    hold, cambia de org, confirma más tarde. Defensa en profundidad:
--    se re-evalúa appointment_access tras el check de titular.
--
--  - void_private_charge encadenaba primero el check de clínica compartida
--    (client_provider_ok) y después el cross-org (consultorio_access). El
--    cross-org terminaba recibiendo el mensaje "En una clínica cada médico
--    maneja solo lo suyo…" cuando no es un escenario de clínica. Se
--    reordena: primero consultorio_access, luego client_provider_ok.
--
-- Severidad de seguridad: baja (ambos críticos son fail-closed, no fuga).
-- Severidad operativa: alta (firma clínica y hold rotos desde deploy).

-- =============================================================================
-- 1) FIX CRÍTICO · firma clínica
-- =============================================================================

CREATE OR REPLACE FUNCTION public.sign_encounter(p_appointment uuid, p_clinical jsonb)
 RETURNS TABLE(appointment_id uuid, signed_at timestamptz, signature_sha text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_sha text;
  v_now timestamptz := now();
  a public.appointments;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_appointment is null then raise exception 'appointment_id requerido' using errcode='22023'; end if;
  if p_clinical is null or jsonb_typeof(p_clinical) <> 'object' then
    raise exception 'clinical_json debe ser un objeto JSONB' using errcode='22023';
  end if;
  select * into a from public.appointments where id = p_appointment for update;
  if not found then raise exception 'Encuentro no encontrado' using errcode='P0002'; end if;
  -- Antes (roto): if a.provider_id <> v_uid …  (providers.id NUNCA = auth.users.id)
  -- Correcto: comparar contra providers.user_id.
  if not exists (select 1 from public.providers where id = a.provider_id and user_id = v_uid) then
    raise exception 'Solo el médico asignado puede firmar el encuentro' using errcode='42501';
  end if;
  if a.signed_at is not null then
    return query select a.id, a.signed_at, a.signature_sha;
    return;
  end if;
  -- pgcrypto vive en extensions, no en public.
  v_sha := encode(extensions.digest(a.id::text || '|' || v_uid::text || '|' || v_now::text || '|' || p_clinical::text, 'sha256'), 'hex');
  update public.appointments set
    clinical_json  = p_clinical,
    signature_sha  = v_sha,
    signed_at      = v_now,
    signed_by      = v_uid,
    status_changed_at = v_now
  where id = p_appointment;
  return query select p_appointment, v_now, v_sha;
end $function$;

CREATE OR REPLACE FUNCTION public.append_to_signed_encounter(p_original uuid, p_clinical jsonb, p_reason text, p_idempotency_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_addendum_id uuid;
  v_now timestamptz := now();
  v_sha text;
  orig public.appointments;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_reason is null or length(trim(p_reason)) < 10 then
    raise exception 'El motivo del addendum requiere al menos 10 caracteres' using errcode='22023';
  end if;
  if p_clinical is null or jsonb_typeof(p_clinical) <> 'object' then
    raise exception 'clinical_json debe ser un objeto JSONB' using errcode='22023';
  end if;
  select * into orig from public.appointments where id = p_original;
  if not found then raise exception 'Encuentro original no encontrado' using errcode='P0002'; end if;
  if orig.signed_at is null then raise exception 'El encuentro original no esta firmado; no se puede adenda' using errcode='22023'; end if;
  -- Mismo fix que sign_encounter: comparar contra providers.user_id.
  if not exists (select 1 from public.providers where id = orig.provider_id and user_id = v_uid) then
    raise exception 'Solo el medico duenio del encuentro puede agregar addendum' using errcode='42501';
  end if;

  v_org := orig.organization_id;

  if p_idempotency_key is not null then
    perform app.ensure_idempotent('append_to_signed_encounter', p_idempotency_key, v_org);
  end if;

  v_addendum_id := gen_random_uuid();
  v_sha := encode(extensions.digest(v_addendum_id::text || '|' || v_uid::text || '|' || v_now::text || '|' || p_clinical::text, 'sha256'), 'hex');

  insert into public.appointments (
    id, organization_id, provider_id, patient_name, patient_doc, member_number, phone, payer_type, ars_id,
    authorization_number, appointment_date, appointment_time, center_id, duration_min, status,
    clinical_json, signature_sha, signed_at, signed_by, created_by,
    original_encounter_id, addendum_reason
  ) values (
    v_addendum_id, v_org, orig.provider_id, orig.patient_name, orig.patient_doc, orig.member_number, orig.phone, orig.payer_type, orig.ars_id,
    orig.authorization_number, orig.appointment_date, orig.appointment_time, orig.center_id, orig.duration_min, 'atendida',
    p_clinical, v_sha, v_now, v_uid, v_uid,
    p_original, trim(p_reason)
  );

  return jsonb_build_object(
    'addendum_id', v_addendum_id,
    'original_encounter_id', p_original,
    'signed_at', v_now,
    'signature_sha', v_sha
  );
end $function$;

-- sign_encounter_and_queue delega en sign_encounter para la validación de
-- gate: al corregir sign_encounter, sign_encounter_and_queue también funciona.

-- =============================================================================
-- 2) FIX CRÍTICO · booking slot (hold_appointment_slot + constraint)
-- =============================================================================

ALTER TABLE public.appointments
  DROP CONSTRAINT appointments_status_check,
  ADD  CONSTRAINT appointments_status_check CHECK (status IN (
    'held','programada','confirmada','en_espera','en_consulta','atendida','no_asistio','cancelada'
  ));

CREATE OR REPLACE FUNCTION public.hold_appointment_slot(
  p_provider uuid, p_center uuid, p_date date, p_time time without time zone,
  p_duration_min integer DEFAULT 30, p_patient_name text DEFAULT NULL::text,
  p_patient_doc text DEFAULT NULL::text, p_phone text DEFAULT NULL::text,
  p_payer text DEFAULT 'ars'::text, p_ars uuid DEFAULT NULL::uuid,
  p_ttl_seconds integer DEFAULT 900)
 RETURNS TABLE(hold_id uuid, hold_until timestamptz, hold_status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_end time;
  v_id uuid;
  v_until timestamptz := now() + make_interval(secs => greatest(60, least(p_ttl_seconds, 3600)));
  v_conflicts int;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_provider is null or p_date is null or p_time is null then
    raise exception 'Datos requeridos: médico, fecha, hora' using errcode='22023';
  end if;
  if not app.appointment_can_book(p_provider, p_center) then
    raise exception 'No tiene permisos para reservar en este prestador o centro' using errcode='42501';
  end if;
  -- Antes (roto): select organization_id from public.profiles — columna que no existe.
  -- Correcto: public.providers.
  select organization_id into v_org from public.providers where id = p_provider;
  if v_org is null then
    raise exception 'El prestador no existe o está inactivo' using errcode='22023';
  end if;
  v_end := p_time + make_interval(mins => greatest(5, p_duration_min));
  perform 1 from public.appointments
    where provider_id = p_provider and appointment_date = p_date
      and status in ('held','programada','confirmada','en_espera','en_consulta')
      and (held_until is null or held_until > now())
    for update skip locked;
  select count(*) into v_conflicts from public.appointments a
    where a.provider_id = p_provider and a.appointment_date = p_date
      and a.status in ('held','programada','confirmada','en_espera','en_consulta')
      and (a.held_until is null or a.held_until > now())
      and a.appointment_time is not null
      and a.appointment_time < v_end
      and (a.appointment_time + make_interval(mins => coalesce(a.duration_min,30))) > p_time;
  if v_conflicts > 0 then
    raise exception 'La franja solapa con otra cita del médico' using errcode='23P01';
  end if;
  if p_center is not null then
    select count(*) into v_conflicts from public.appointments a
      where a.center_id = p_center and a.provider_id <> p_provider
        and a.appointment_date = p_date
        and a.status in ('held','programada','confirmada','en_espera','en_consulta')
        and (a.held_until is null or a.held_until > now())
        and a.appointment_time is not null
        and a.appointment_time < v_end
        and (a.appointment_time + make_interval(mins => coalesce(a.duration_min,30))) > p_time;
    if v_conflicts > 0 then
      raise exception 'El consultorio ya está ocupado en esa franja' using errcode='23P01';
    end if;
  end if;
  insert into public.appointments (
    organization_id, provider_id, center_id,
    appointment_date, appointment_time, duration_min,
    patient_name, patient_doc, phone, payer_type, ars_id,
    status, held_until, held_by, modality, created_by
  ) values (
    v_org, p_provider, p_center, p_date, p_time, greatest(5, p_duration_min),
    coalesce(nullif(trim(p_patient_name),''), 'Reserva temporal'), p_patient_doc, p_phone,
    coalesce(p_payer, 'ars'), p_ars,
    'held', v_until, v_uid, 'presencial', v_uid
  ) returning appointments.id into v_id;
  return query select v_id, v_until, 'held'::text;
end $function$;

-- =============================================================================
-- 3) WRAPPER public.prevalidate_ars_booking · no depender del toggle de dashboard
-- =============================================================================

CREATE OR REPLACE FUNCTION public.prevalidate_ars_booking(
  p_org uuid, p_provider uuid, p_ars uuid,
  p_date date DEFAULT CURRENT_DATE,
  p_procedure uuid DEFAULT NULL,
  p_requires_authorization boolean DEFAULT false,
  p_authorization_number text DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path TO 'public','app'
AS $$
  SELECT app.prevalidate_ars_booking(p_org, p_provider, p_ars, p_date, p_procedure, p_requires_authorization, p_authorization_number);
$$;

GRANT EXECUTE ON FUNCTION public.prevalidate_ars_booking(uuid,uuid,uuid,date,uuid,boolean,text) TO authenticated;

-- =============================================================================
-- 4) INVENTARIO MFA-fresh · añadir set_assistant_center (asistente clínica)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.set_assistant_center(p_user uuid, p_provider uuid, p_center uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_org uuid;
begin
  if not app.client_provider_ok(p_provider) then
    raise exception 'En una clínica cada médico maneja solo lo suyo. Pida al director de la clínica que haga este cambio.' using errcode = '42501';
  end if;
  select organization_id into v_org from public.providers where id = p_provider;
  if v_org is null then raise exception 'El médico no existe. Elija un médico de la lista.' using errcode = 'P0002'; end if;
  if not app.can(v_org, array['super_admin','admin','client']) then
    raise exception 'Solo el médico o el Administrador pueden cambiar el centro de la secretaria.' using errcode = '42501';
  end if;
  -- 5.70.0 · MFA-fresh para asignación de centro a asistente clínica.
  -- Complementa set_capturer_scope (capturas ARS), ya incluido en 5.69.0.
  perform app.require_mfa_fresh('set_assistant_center');
  if p_center is not null and not exists (select 1 from public.provider_centers pc join public.health_centers hc on hc.id = pc.center_id
                                           where pc.provider_id = p_provider and pc.center_id = p_center and hc.organization_id = v_org) then
    raise exception 'El médico no atiende en ese centro. Elija uno de sus centros.' using errcode = '22023';
  end if;
  update public.capturer_scopes set center_id = p_center where user_id = p_user and provider_id = p_provider;
  if not found then raise exception 'Esa secretaria no está asignada a este médico. Asígnela primero desde Usuarios.' using errcode = 'P0002'; end if;
end $function$;

-- =============================================================================
-- 5) release_held_slot · usar claim API nueva de PostgREST
-- =============================================================================

CREATE OR REPLACE FUNCTION public.release_held_slot(p_hold_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments;
begin
  -- Antes (roto): current_setting('request.jwt.claim.role', true) — ruta antigua.
  -- Correcto: current_setting('request.jwt.claims', true)::jsonb->>'role'.
  if auth.uid() is null
     and coalesce((current_setting('request.jwt.claims', true)::jsonb)->>'role', '') <> 'service_role' then
    raise exception 'Sesión requerida' using errcode='42501';
  end if;
  select * into a from public.appointments where id = p_hold_id for update;
  if not found or a.status <> 'held' then return; end if;
  if a.held_by is distinct from auth.uid()
     and coalesce((current_setting('request.jwt.claims', true)::jsonb)->>'role', '') <> 'service_role'
     and not app.appointment_can_book(a.provider_id, a.center_id) then
    raise exception 'Solo el titular, el servicio o alguien con delegación explícita puede liberarlo'
      using errcode='42501';
  end if;
  delete from public.appointments where id = p_hold_id and status = 'held';
end $function$;

-- =============================================================================
-- 6) confirm_held_appointment · defensa en profundidad (re-eval appointment_access)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.confirm_held_appointment(
  p_hold_id uuid,
  p_patient_name text DEFAULT NULL::text,
  p_patient_doc text DEFAULT NULL::text,
  p_phone text DEFAULT NULL::text,
  p_authorization text DEFAULT NULL::text,
  p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.appointments;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  select * into a from public.appointments where id = p_hold_id for update;
  if not found then raise exception 'Hold no encontrado' using errcode='P0002'; end if;
  if a.held_by is distinct from auth.uid()
     and not app.appointment_can_book(a.provider_id, a.center_id) then
    raise exception 'Solo el titular de la reserva o alguien con delegación explícita puede confirmarla'
      using errcode='42501';
  end if;
  -- Defensa en profundidad: aunque el titular haya creado el hold, en el
  -- momento de confirmar debe seguir teniendo acceso vigente a la agenda
  -- (caso edge: titular cambió de org entre hold y confirm).
  if not app.appointment_access(a.provider_id, a.center_id, true) then
    raise exception 'Sin acceso a la agenda de este médico' using errcode='42501';
  end if;
  if a.status = 'programada' then return; end if;
  if a.status <> 'held' then
    raise exception 'El cupo no está en estado hold (estado actual: %)', a.status using errcode='22023';
  end if;
  if a.held_until is not null and a.held_until <= now() then
    raise exception 'El hold expiró. Vuelva a reservar.' using errcode='22023';
  end if;
  update public.appointments set
    status = 'programada', held_until = null,
    patient_name = coalesce(nullif(trim(p_patient_name),''), a.patient_name),
    patient_doc = coalesce(p_patient_doc, a.patient_doc),
    phone = coalesce(p_phone, a.phone),
    authorization_number = coalesce(nullif(trim(coalesce(p_authorization,'')),''), a.authorization_number),
    reason = coalesce(nullif(trim(coalesce(p_reason,'')),''), a.reason),
    status_changed_at = now()
  where id = p_hold_id;
  begin perform app.cita_notify(p_hold_id, 'agendada');
  exception when others then raise warning 'cita_notify tras confirm_held falló: %', sqlerrm;
  end;
end $function$;

-- =============================================================================
-- 7) void_private_charge · reordenar gates (cross-org primero, clínica después)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.void_private_charge(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.private_charges;
begin
  select * into c from public.private_charges where id = p_id for update;
  if not found then raise exception 'Cobro no encontrado' using errcode = 'P0002'; end if;
  -- (1) Cross-org / role: consultorio_access resuelve org desde la row.
  if not app.consultorio_access(c.provider_id, true) then
    raise exception 'Sin acceso a la caja de este médico' using errcode = '42501';
  end if;
  -- (2) Clínica compartida: en una clínica con varios médicos, el no-dueño
  -- del provider no puede anular ajeno aunque pertenezca a la misma org.
  if not app.client_provider_ok(c.provider_id) then
    raise exception 'En una clínica cada médico maneja solo lo suyo. Pida al director de la clínica que haga este cambio.' using errcode = '42501';
  end if;
  if c.status = 'anulado' then raise exception 'El cobro ya está anulado' using errcode = '23514'; end if;
  if c.status = 'cobrado' and coalesce(app.role_for_org(c.organization_id), '') not in ('super_admin', 'admin', 'client') then
    raise exception 'Un cobro ya cobrado solo lo anula el médico o la administración. Pídale al médico que lo anule (quedará en el cuadre del día como anulación).' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Indique el motivo de la anulación (mínimo 10 caracteres)' using errcode = '22023'; end if;
  if app.day_closed(c.provider_id, coalesce(c.collected_on, c.charge_date)) then raise exception 'Ese día ya está cuadrado: el médico o un administrador deben reabrirlo para anular' using errcode = '23514'; end if;
  update public.private_charges set status = 'anulado', void_reason = trim(p_reason) where id = p_id;
  update public.appointments set status = 'en_espera', private_charge_id = null, status_changed_at = now() where private_charge_id = p_id;
end $function$;
