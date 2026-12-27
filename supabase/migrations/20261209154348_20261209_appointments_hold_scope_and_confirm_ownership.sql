-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209154348  name: 20261209_appointments_hold_scope_and_confirm_ownership


-- P2 — cierra huecos en hold/confirm/release de citas
-- Autorizado explícitamente por el usuario en la sesión 2026-12-09.
-- P2.1 [CRÍTICO]: hold_appointment_slot ahora exige scope sobre (provider, center)
-- P2.2 [CRÍTICO]: confirm_held_appointment exige titular o delegación explícita
-- P2.3 [SUGERIDO]: release_held_slot alineado con el modelo de delegación

create or replace function public.hold_appointment_slot(
  p_provider uuid, p_center uuid, p_date date, p_time time,
  p_duration_min integer default 30,
  p_patient_name text default null, p_patient_doc text default null, p_phone text default null,
  p_payer text default 'ars', p_ars uuid default null,
  p_ttl_seconds integer default 900
) returns table(hold_id uuid, hold_until timestamptz, hold_status text)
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
  if not app.appointment_can_book(p_provider, p_center) then
    raise exception 'No tiene permisos para reservar en este prestador o centro'
      using errcode='42501';
  end if;
  select organization_id into v_org from public.profiles where id = p_provider;
  if v_org is null then
    raise exception 'El prestador no tiene organización asociada' using errcode='22023';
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
end $$;

create or replace function public.confirm_held_appointment(
  p_hold_id uuid,
  p_patient_name text default null, p_patient_doc text default null,
  p_phone text default null, p_authorization text default null, p_reason text default null
) returns void language plpgsql security definer set search_path to '' as $$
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
end $$;

create or replace function public.release_held_slot(p_hold_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare a public.appointments;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  select * into a from public.appointments where id = p_hold_id for update;
  if not found or a.status <> 'held' then return; end if;
  if a.held_by is distinct from auth.uid()
     and coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role'
     and not app.appointment_can_book(a.provider_id, a.center_id) then
    raise exception 'Solo el titular, el servicio o alguien con delegación explícita puede liberarlo'
      using errcode='42501';
  end if;
  delete from public.appointments where id = p_hold_id and status = 'held';
end $$;

comment on function public.hold_appointment_slot(uuid, uuid, date, time, integer, text, text, text, text, uuid, integer) is
  'Reserva temporal (hold). Exige app.appointment_can_book(p_provider, p_center) para evitar escritura cross-org (P2.1, 2026-12-09).';
comment on function public.confirm_held_appointment(uuid, text, text, text, text, text) is
  'Promueve hold a programada. Exige que auth.uid() sea held_by o app.appointment_can_book sobre (provider,center) (P2.2, 2026-12-09).';
comment on function public.release_held_slot(uuid) is
  'Libera un hold. Permitido al titular, al service_role, o a quien tenga app.appointment_can_book (P2.3, 2026-12-09).';
