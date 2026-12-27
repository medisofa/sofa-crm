-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129192804  name: cita_notificaciones_paso_b_funciones


-- SOFA · Notificaciones de cita · Paso B: funciones helper.

-- 1) app.email_vars_cita(p_appointment uuid)
--    Construye el jsonb de variables para los templates cita_*.
create or replace function app.email_vars_cita(p_appointment uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  a public.appointments;
  v_profesional text; v_centro_name text; v_centro_addr text; v_centro_phone text;
  v_org public.organizations; v_hc public.health_centers;
  v_ars_name text;
  v_ubicacion_html text; v_ars_html text; v_contacto_html text;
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

  return jsonb_build_object(
    'paciente',       a.patient_name,
    'profesional',    v_profesional,
    'fecha_larga',    v_fecha_larga,
    'hora',           v_hora,
    'ubicacion_html', v_ubicacion_html,
    'ars_html',       v_ars_html,
    'contacto_html',  v_contacto_html,
    'cambios_html',   ''
  );
end $$;

-- 2) app.email_enqueue_external: envía a un destinatario sin cuenta SOFA (paciente).
--    Gemelo de app.email_enqueue pero con destinatario por email directo; operacional, sin preferencias.
create or replace function app.email_enqueue_external(
  p_email text,
  p_name  text,
  p_topic text,
  p_vars  jsonb,
  p_dedupe text default null,
  p_org    uuid default null,
  p_when   timestamptz default null
) returns uuid language plpgsql security definer set search_path to '' as $$
declare
  t public.email_topics; r record; v_id uuid; v_provider text;
begin
  select * into t from public.email_topics x where x.code = p_topic;
  if not found then
    raise exception 'El aviso «%» no existe en el catálogo.', p_topic using errcode = '22023';
  end if;

  if p_email is null or p_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then
    return null;
  end if;

  select * into r from app.email_render(p_topic, coalesce(p_vars,'{}'::jsonb), null, null);

  select coalesce((select provider from public.email_settings order by operator_id nulls last limit 1), 'simulado') into v_provider;

  insert into public.email_queue (
    operator_id, organization_id, topic, template_code, template_version,
    recipient_id, recipient_email, recipient_name, subject, body_html, body_text,
    max_attempts, scheduled_for, dedupe_key,
    is_critical, track_opens, open_token, provider
  ) values (
    null, p_org, p_topic, p_topic, r.r_version,
    null, lower(trim(p_email)), nullif(trim(coalesce(p_name,'')), ''),
    r.r_subject, r.r_html, r.r_text,
    3, coalesce(p_when, now()), p_dedupe,
    true, false, gen_random_uuid(), v_provider
  )
  on conflict (dedupe_key) do nothing
  returning id into v_id;

  if v_id is not null then
    insert into public.email_log (queue_id, event, detail)
    values (v_id, 'encolado', left('Aviso externo ' || p_topic || ' · plantilla v' || r.r_version, 500));
  end if;
  return v_id;
end $$;

-- 3) app.cita_notify: orquesta el envío de un evento de cita al paciente.
--    Fase 1: solo paciente. El médico se añade en una iteración posterior con templates _pro.
create or replace function app.cita_notify(p_appointment uuid, p_evento text, p_when timestamptz default null)
returns void language plpgsql security definer set search_path to '' as $$
declare
  a public.appointments;
  v_patient_email text;
  v_vars jsonb;
  v_topic text;
  v_dedupe text;
begin
  if p_evento not in ('agendada','reagendada','cancelada','recordatorio') then
    raise exception 'Evento de cita inválido: %', p_evento using errcode = '22023';
  end if;
  v_topic := 'cita_' || p_evento;

  select * into a from public.appointments where id = p_appointment;
  if not found then return; end if;

  if a.patient_id is not null then
    select email into v_patient_email from public.patients where id = a.patient_id;
  end if;

  if v_patient_email is null then return; end if;

  v_vars := app.email_vars_cita(p_appointment);
  if v_vars is null then return; end if;

  v_dedupe := 'cita:' || p_appointment::text || ':' || p_evento || ':p';
  perform app.email_enqueue_external(v_patient_email, a.patient_name, v_topic, v_vars, v_dedupe, a.organization_id, p_when);
end $$;

-- 4) app.cita_recordatorios_hoy: recorre las citas de mañana y encola el recordatorio.
create or replace function app.cita_recordatorios_hoy()
returns integer language plpgsql security definer set search_path to '' as $$
declare r record; n int := 0; v_target date := current_date + 1;
begin
  for r in
    select id from public.appointments
     where appointment_date = v_target
       and status in ('programada','confirmada')
     order by appointment_time nulls last
  loop
    perform app.cita_notify(r.id, 'recordatorio');
    n := n + 1;
  end loop;
  return n;
end $$;
