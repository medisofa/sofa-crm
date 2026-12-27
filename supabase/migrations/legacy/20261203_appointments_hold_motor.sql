-- SOFA · 5.54 · Motor de reserva temporal (hold) para la Agenda.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (agenda_hold_motor + agenda_hold_motor_rpcs)
-- Este archivo deja constancia en el repo por si hay que recrear el entorno.
--
-- Qué resuelve:
--   Dos usuarios pueden tocar el mismo cupo al mismo tiempo desde la Agenda
--   (recepción y médico, dos recepciones en centros con turnos simultáneos)
--   y SOFA no tenía cómo arbitrar quién gana. El motor reserva el cupo con
--   un TTL corto (default 15 min, ≤ 1 h), de modo que la UI pueda pedir
--   los datos del paciente sin perder el slot, y lo libera solo si el
--   usuario nunca confirma o lo cede explícitamente.
--
-- Cómo funciona:
--   - appointments.held_until (timestamptz): hasta cuándo vive el hold.
--   - appointments.held_by (uuid → auth.users): quién lo bloqueó.
--   - hold_appointment_slot(...): SELECT FOR UPDATE SKIP LOCKED sobre las
--       citas vivas del mismo médico+fecha para serializar, valida
--       solapamiento con el mismo médico y con el mismo consultorio
--       (centro), inserta una fila con status='held' y devuelve id y TTL.
--   - confirm_held_appointment(hold_id, ...): promueve el hold a
--       status='programada' (idempotente si ya lo está) y dispara
--       app.cita_notify() para reutilizar los correos existentes.
--   - release_held_slot(hold_id): el propio dueño del hold lo cede si
--       cierra el diálogo sin confirmar.
--   - app.release_expired_holds(): barre holds con held_until <= now().
--   - cron.job 'agenda-release-expired-holds' a '* * * * *'.
--
-- Zero breaking changes: las filas 'programada'/'confirmada'/'cancelada'
-- siguen funcionando igual; el estado 'held' solo lo introduce este RPC.
-- Los módulos actuales de Agenda ignoran filas con held_until > now() que
-- no sean suyas si así lo deciden (ver appointments-service.js), y el
-- cron limpia las que expiren.

alter table public.appointments add column if not exists held_until timestamptz;
alter table public.appointments add column if not exists held_by uuid references auth.users(id);
create index if not exists appointments_held_until_ix on public.appointments(held_until)
  where held_until is not null;

create or replace function public.hold_appointment_slot(
  p_provider uuid,
  p_center uuid,
  p_date date,
  p_time time without time zone,
  p_duration_min integer default 30,
  p_patient_name text default null,
  p_patient_doc text default null,
  p_phone text default null,
  p_payer text default 'ars',
  p_ars uuid default null,
  p_ttl_seconds integer default 900
) returns table (hold_id uuid, hold_until timestamptz, hold_status text)
language plpgsql security definer set search_path to '' as $$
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
  select organization_id into v_org from public.profiles where id = p_provider;
  if v_org is null then
    raise exception 'El prestador no tiene organización asociada' using errcode='22023';
  end if;
  v_end := p_time + make_interval(mins => greatest(5, p_duration_min));
  perform 1 from public.appointments
    where provider_id = p_provider
      and appointment_date = p_date
      and status in ('held','programada','confirmada','en_espera','en_consulta')
      and (held_until is null or held_until > now())
    for update skip locked;
  select count(*) into v_conflicts from public.appointments a
    where a.provider_id = p_provider
      and a.appointment_date = p_date
      and a.status in ('held','programada','confirmada','en_espera','en_consulta')
      and (a.held_until is null or a.held_until > now())
      and a.appointment_time is not null
      and a.appointment_time < v_end
      and (a.appointment_time + make_interval(mins => coalesce(a.duration_min, 30))) > p_time;
  if v_conflicts > 0 then
    raise exception 'La franja solapa con otra cita del médico' using errcode='23P01';
  end if;
  if p_center is not null then
    select count(*) into v_conflicts from public.appointments a
      where a.center_id = p_center
        and a.provider_id <> p_provider
        and a.appointment_date = p_date
        and a.status in ('held','programada','confirmada','en_espera','en_consulta')
        and (a.held_until is null or a.held_until > now())
        and a.appointment_time is not null
        and a.appointment_time < v_end
        and (a.appointment_time + make_interval(mins => coalesce(a.duration_min, 30))) > p_time;
    if v_conflicts > 0 then
      raise exception 'El consultorio ya está ocupado en esa franja' using errcode='23P01';
    end if;
  end if;
  insert into public.appointments (
    organization_id, provider_id, center_id,
    appointment_date, appointment_time, duration_min,
    patient_name, patient_doc, phone,
    payer_type, ars_id,
    status, held_until, held_by,
    modality, created_by
  ) values (
    v_org, p_provider, p_center,
    p_date, p_time, greatest(5, p_duration_min),
    coalesce(nullif(trim(p_patient_name),''), 'Reserva temporal'), p_patient_doc, p_phone,
    coalesce(p_payer, 'ars'), p_ars,
    'held', v_until, v_uid,
    'presencial', v_uid
  ) returning appointments.id into v_id;
  return query select v_id, v_until, 'held'::text;
end $$;

grant execute on function public.hold_appointment_slot(uuid, uuid, date, time without time zone, integer, text, text, text, text, uuid, integer) to authenticated;

create or replace function public.confirm_held_appointment(
  p_hold_id uuid,
  p_patient_name text default null,
  p_patient_doc text default null,
  p_phone text default null,
  p_authorization text default null,
  p_reason text default null
) returns void language plpgsql security definer set search_path to '' as $$
declare a public.appointments;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  select * into a from public.appointments where id = p_hold_id for update;
  if not found then raise exception 'Hold no encontrado' using errcode='P0002'; end if;
  if a.status = 'programada' then return; end if;
  if a.status <> 'held' then
    raise exception 'El cupo no está en estado hold (estado actual: %)', a.status using errcode='22023';
  end if;
  if a.held_until is not null and a.held_until <= now() then
    raise exception 'El hold expiró. Vuelva a reservar.' using errcode='22023';
  end if;
  update public.appointments set
    status = 'programada',
    held_until = null,
    patient_name = coalesce(nullif(trim(p_patient_name),''), a.patient_name),
    patient_doc = coalesce(p_patient_doc, a.patient_doc),
    phone = coalesce(p_phone, a.phone),
    authorization_number = coalesce(nullif(trim(coalesce(p_authorization,'')),''), a.authorization_number),
    reason = coalesce(nullif(trim(coalesce(p_reason,'')),''), a.reason),
    status_changed_at = now()
  where id = p_hold_id;
  begin
    perform app.cita_notify(p_hold_id, 'agendada');
  exception when others then
    raise warning 'cita_notify tras confirm_held falló: %', sqlerrm;
  end;
end $$;

grant execute on function public.confirm_held_appointment(uuid, text, text, text, text, text) to authenticated;

create or replace function public.release_held_slot(p_hold_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  delete from public.appointments
   where id = p_hold_id
     and status = 'held'
     and (held_by = auth.uid() or coalesce(current_setting('request.jwt.claim.role', true), '') = 'service_role');
end $$;

grant execute on function public.release_held_slot(uuid) to authenticated;

create or replace function app.release_expired_holds()
returns integer language plpgsql security definer set search_path to '' as $$
declare v_n int;
begin
  with d as (
    delete from public.appointments
     where status = 'held' and held_until is not null and held_until <= now()
    returning 1
  )
  select count(*) into v_n from d;
  return v_n;
end $$;

do $$ begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron no disponible: schedule ''agenda-release-expired-holds'' salteado (prod ya lo tiene aplicado; este guard es para entornos locales/CI)';
  else
    if exists (select 1 from cron.job where jobname = 'agenda-release-expired-holds') then
      perform cron.unschedule('agenda-release-expired-holds');
    end if;
    perform cron.schedule('agenda-release-expired-holds', '* * * * *',
                          'select app.release_expired_holds();');
  end if;
end $$;
