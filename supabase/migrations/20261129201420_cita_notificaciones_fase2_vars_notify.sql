-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129201420  name: cita_notificaciones_fase2_vars_notify


-- SOFA · Notificaciones de cita · Fase 2 Paso B+C.

-- B) Ampliar email_vars_cita con telefono_html (paciente) y motivo_html.
--    Añadir vars al jsonb no rompe templates existentes (motor solo reemplaza
--    las vars que su propio template referencia).
create or replace function app.email_vars_cita(p_appointment uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  a public.appointments;
  v_profesional text; v_centro_name text; v_centro_addr text; v_centro_phone text;
  v_org public.organizations; v_hc public.health_centers;
  v_ars_name text;
  v_ubicacion_html text; v_ars_html text; v_contacto_html text;
  v_telefono_html text; v_motivo_html text;
  v_fecha_larga text; v_hora text;
  v_months text[] := array['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'];
  v_dows text[] := array['domingo','lunes','martes','miércoles','jueves','viernes','sábado'];
begin
  select * into a from public.appointments where id = p_appointment;
  if not found then return null; end if;

  select full_name into v_profesional from public.profiles where id = a.provider_id;
  v_profesional := coalesce(v_profesional, 'Profesional');

  if a.center_id is not null then
    select * into v_hc from public.health_centers where id = a.center_id;
    v_centro_name := v_hc.name;
    v_centro_addr := nullif(trim(coalesce(v_hc.address,'')
                        || case when v_hc.city is not null then ', ' || v_hc.city else '' end), '');
    v_centro_phone := v_hc.phone;
  end if;

  select * into v_org from public.organizations where id = a.organization_id;
  if v_centro_addr is null then
    v_centro_addr := nullif(trim(coalesce(v_org.address,'')
                         || case when v_org.city is not null then ', ' || v_org.city else '' end), '');
  end if;
  if v_centro_phone is null then v_centro_phone := v_org.phone; end if;
  if v_centro_name  is null then v_centro_name  := coalesce(v_org.trade_name, v_org.legal_name); end if;

  v_fecha_larga := v_dows[extract(dow from a.appointment_date)::int + 1]
                   || ' ' || extract(day from a.appointment_date)::int
                   || ' de ' || v_months[extract(month from a.appointment_date)::int];

  if a.appointment_time is not null then
    v_hora := to_char(a.appointment_time, 'HH12:MI') || ' ' || lower(trim(to_char(a.appointment_time, 'AM')));
    v_hora := replace(v_hora, 'am', 'a.m.');
    v_hora := replace(v_hora, 'pm', 'p.m.');
  else
    v_hora := 'hora por confirmar';
  end if;

  if a.modality = 'virtual' and a.virtual_link is not null then
    v_ubicacion_html :=
      '<tr><td style="padding:6px 0;color:#5b6674">Modalidad</td><td style="padding:6px 0">Virtual</td></tr>'
      || '<tr><td style="padding:6px 0;color:#5b6674">Enlace</td><td style="padding:6px 0"><a href="'
      || app.email_esc(a.virtual_link) || '" style="color:#0b4f8a">Abrir videollamada</a></td></tr>';
  else
    v_ubicacion_html :=
      case when v_centro_name is not null then
        '<tr><td style="padding:6px 0;color:#5b6674">Lugar</td><td style="padding:6px 0">'
        || app.email_esc(v_centro_name) || '</td></tr>'
      else '' end
      || case when v_centro_addr is not null then
        '<tr><td style="padding:6px 0;color:#5b6674">Dirección</td><td style="padding:6px 0">'
        || app.email_esc(v_centro_addr) || '</td></tr>'
      else '' end;
  end if;

  if a.ars_id is not null and a.payer_type = 'ars' then
    select name into v_ars_name from public.ars where id = a.ars_id;
    v_ars_html := '<tr><td style="padding:6px 0;color:#5b6674">ARS</td><td style="padding:6px 0">'
      || app.email_esc(coalesce(v_ars_name,''))
      || case when a.authorization_number is not null then ' · Nº Auth: ' || app.email_esc(a.authorization_number) else '' end
      || '</td></tr>';
  else
    v_ars_html := '';
  end if;

  if v_centro_phone is not null then
    v_contacto_html := '<p style="margin:16px 0;color:#5b6674;font-size:13px">Si no puedes asistir o necesitas reagendar, llámanos al <a href="tel:'
                       || app.email_esc(v_centro_phone) || '" style="color:#0b4f8a">'
                       || app.email_esc(v_centro_phone) || '</a>.</p>';
  else
    v_contacto_html := '';
  end if;

  -- NUEVAS (Fase 2): teléfono del paciente y motivo de la cita para el médico.
  if a.phone is not null and length(trim(a.phone)) > 0 then
    v_telefono_html := '<tr><td style="padding:5px 0;color:#5b6674">Teléfono paciente</td><td style="padding:5px 0"><a href="tel:'
                       || app.email_esc(a.phone) || '" style="color:#0b4f8a">' || app.email_esc(a.phone) || '</a></td></tr>';
  else
    v_telefono_html := '';
  end if;

  if a.reason is not null and length(trim(a.reason)) > 0 then
    v_motivo_html := '<tr><td style="padding:5px 0;color:#5b6674;vertical-align:top">Motivo</td><td style="padding:5px 0">'
                     || app.email_esc(a.reason) || '</td></tr>';
  else
    v_motivo_html := '';
  end if;

  return jsonb_build_object(
    'paciente',       a.patient_name,
    'profesional',    v_profesional,
    'fecha_larga',    v_fecha_larga,
    'hora',           v_hora,
    'ubicacion_html', v_ubicacion_html,
    'ars_html',       v_ars_html,
    'contacto_html',  v_contacto_html,
    'telefono_html',  v_telefono_html,
    'motivo_html',    v_motivo_html,
    'cambios_html',   ''
  );
end $$;

-- C) cita_notify ahora encola al paciente externo (como antes) Y al médico via
--    app.email_enqueue con topic _pro. Si cualquiera de los dos falla internamente
--    (sin email, usuario inactivo, etc.) el otro sigue.
create or replace function app.cita_notify(p_appointment uuid, p_evento text, p_when timestamptz default null)
returns void language plpgsql security definer set search_path to '' as $$
declare
  a public.appointments;
  v_patient_email text;
  v_vars jsonb;
  v_topic_ext text;
  v_topic_pro text;
  v_dedupe_ext text;
  v_dedupe_pro text;
begin
  if p_evento not in ('agendada','reagendada','cancelada','recordatorio') then
    raise exception 'Evento de cita inválido: %', p_evento using errcode = '22023';
  end if;
  v_topic_ext := 'cita_' || p_evento;
  v_topic_pro := 'cita_' || p_evento || '_pro';

  select * into a from public.appointments where id = p_appointment;
  if not found then return; end if;

  v_vars := app.email_vars_cita(p_appointment);
  if v_vars is null then return; end if;

  -- Paciente externo (si tiene patient_id ligado y email).
  if a.patient_id is not null then
    select email into v_patient_email from public.patients where id = a.patient_id;
  end if;

  if v_patient_email is not null then
    v_dedupe_ext := 'cita:' || p_appointment::text || ':' || p_evento || ':p';
    begin
      perform app.email_enqueue_external(v_patient_email, a.patient_name, v_topic_ext, v_vars, v_dedupe_ext, a.organization_id, p_when);
    exception when others then
      raise warning 'cita_notify paciente (%, %): %', p_appointment, p_evento, sqlerrm;
    end;
  end if;

  -- Médico (usuario SOFA). email_enqueue valida email, perfil activo y preferencia del topic.
  v_dedupe_pro := 'cita:' || p_appointment::text || ':' || p_evento || ':m';
  begin
    perform app.email_enqueue(a.provider_id, v_topic_pro, v_vars, v_dedupe_pro, a.organization_id, p_when);
  exception when others then
    raise warning 'cita_notify médico (%, %): %', p_appointment, p_evento, sqlerrm;
  end;
end $$;
