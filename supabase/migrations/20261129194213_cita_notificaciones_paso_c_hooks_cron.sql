-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129194213  name: cita_notificaciones_paso_c_hooks_cron


-- SOFA · Notificaciones de cita · Paso C: hooks en RPCs operacionales + cron 24h.
-- Las notificaciones NUNCA deben romper el guardado de una cita: todo va en EXCEPTION WHEN OTHERS.

-- 1) save_appointment_modality: detecta create vs update y dispara cita_notify al final.
create or replace function public.save_appointment_modality(
  p_id uuid, p_provider uuid, p_date date, p_time time without time zone,
  p_patient text, p_doc text, p_member text, p_phone text, p_payer text, p_ars uuid,
  p_authorization text, p_reason text, p_notes text, p_center uuid, p_duration integer,
  p_modality text, p_link text
) returns uuid language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
  v_link text := nullif(trim(coalesce(p_link, '')), '');
  v_prev public.appointments;
  v_was_update boolean := false;
  v_evento text;
begin
  if coalesce(p_modality, '') not in ('presencial', 'virtual') then
    raise exception 'Elija la modalidad: presencial o virtual.' using errcode = '22023';
  end if;
  if p_modality = 'presencial' then v_link := null; end if;
  if p_modality = 'virtual' and p_payer is distinct from 'privado' then
    raise exception 'La consulta virtual se cobra como privada: ninguna ARS la cubre. Marque «Privado».' using errcode = '22023';
  end if;
  if v_link is not null and (length(v_link) > 500 or v_link !~ '^https://[^[:space:]<>"]+$') then
    raise exception 'El enlace de la videollamada debe empezar por https:// y no llevar espacios. Cópielo completo.' using errcode = '22023';
  end if;

  -- Snapshot pre-cambio para distinguir create de reagendamiento.
  if p_id is not null then
    select * into v_prev from public.appointments where id = p_id;
    v_was_update := found;
  end if;

  v_id := public.save_appointment(p_id, p_provider, p_date, p_time, p_patient, p_doc, p_member, p_phone, p_payer, p_ars,
                                  p_authorization, p_reason, p_notes, p_center, p_duration);
  update public.appointments set modality = p_modality, virtual_link = v_link where id = v_id;

  -- Notificar al paciente. Best-effort: si falla, NO romper el guardado.
  begin
    if v_was_update then
      if v_prev.appointment_date is distinct from p_date
         or v_prev.appointment_time is distinct from p_time
         or v_prev.center_id       is distinct from p_center
         or v_prev.modality        is distinct from p_modality
         or v_prev.virtual_link    is distinct from v_link then
        v_evento := 'reagendada';
      else
        v_evento := null; -- sin cambios notificables (p.ej. solo se tocó la nota)
      end if;
    else
      v_evento := 'agendada';
    end if;

    if v_evento is not null then
      perform app.cita_notify(v_id, v_evento);
    end if;
  exception when others then
    raise warning 'Notificación de cita % falló: %', v_id, sqlerrm;
  end;

  return v_id;
end $$;

-- 2) set_appointment_status: notifica si pasa a 'cancelada' (y no lo estaba ya).
create or replace function public.set_appointment_status(
  p_id uuid, p_status text, p_note text default null
) returns void language plpgsql security definer set search_path to '' as $$
declare a public.appointments; v_prev_status text;
begin
  select * into a from public.appointments where id = p_id for update;
  if not found then raise exception 'Cita no encontrada' using errcode = 'P0002'; end if;
  if not app.appointment_access(a.provider_id, a.center_id, true) then raise exception 'Sin acceso a la agenda de este médico' using errcode = '42501'; end if;
  if p_status not in ('programada', 'confirmada', 'en_espera', 'en_consulta', 'no_asistio', 'cancelada') then
    raise exception '"Atendida" se registra al capturar la reclamación o el cobro del paciente' using errcode = '22023';
  end if;
  if a.status = 'atendida' then raise exception 'La cita ya fue atendida' using errcode = '23514'; end if;

  v_prev_status := a.status;
  update public.appointments set status = p_status, status_changed_at = now(),
         notes = coalesce(nullif(trim(coalesce(p_note, '')), ''), notes)
   where id = p_id;

  if p_status = 'cancelada' and v_prev_status is distinct from 'cancelada' then
    begin
      perform app.cita_notify(p_id, 'cancelada');
    exception when others then
      raise warning 'Notificación de cancelación de cita % falló: %', p_id, sqlerrm;
    end;
  end if;
end $$;

-- 3) Cron 24h · recordatorios de mañana. 22:00 UTC = 18:00 hora RD.
--    Idempotente: borra el job previo si existe y lo vuelve a programar.
do $$ begin
  if exists (select 1 from cron.job where jobname = 'citas-recordatorio-24h') then
    perform cron.unschedule('citas-recordatorio-24h');
  end if;
  perform cron.schedule('citas-recordatorio-24h', '0 22 * * *',
                        'select app.cita_recordatorios_hoy();');
end $$;
