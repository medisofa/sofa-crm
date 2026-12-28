-- SOFA · 5.49 · Notificaciones de cita por correo (paciente).
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-11-29).
--
-- Diseño:
--   · Reutiliza el motor existente de correos transaccionales (public.email_templates,
--     public.email_queue, app.email_render, app.email_enqueue, edge function enviar-correos).
--   · Solo paciente en Fase 1. Para el médico, Fase 2 con topics `_pro` compactos.
--   · Estados de cita operacionales: `cancelada` (con -a), no `cancelado`.
--   · Dominio del remitente: se activa cuando CORREO_REMITENTE + RESEND_API_KEY
--     + CORREO_ENVIO_REAL_HABILITADO=true estén configurados como secretos de la
--     edge function. Mientras no, el proveedor queda en "simulado" y la cola se
--     procesa sin enviar correo real (los registros quedan trazables en email_log).
--
-- Partes de esta migración:
--   A) 4 topics + 4 templates v1 activos + email_template_vars extendido.
--   B) app.email_vars_cita (jsonb con vars del template, incluye bloques _html
--      condicionales de ubicación/ARS/contacto).
--     app.email_enqueue_external (gemelo de email_enqueue para destinatarios sin
--      cuenta SOFA; operacional, is_critical=true, sin preferencias ni tracking).
--     app.cita_notify (orquesta el encolado por evento; dedupe por appointment+
--      evento+destinatario).
--     app.cita_recordatorios_hoy (encola recordatorio para citas de mañana en
--      estado programada/confirmada).
--   B2) Parámetro opcional p_footer_override en app.email_render (aditivo, no
--      rompe los 5 callers existentes). Usado por email_enqueue_external para que
--      el footer diga algo coherente al paciente externo.
--   C) Hooks en save_appointment_modality (agendada/reagendada) y en
--      set_appointment_status (cancelada), ambos envueltos en EXCEPTION WHEN OTHERS
--      para que la notificación nunca rompa el guardado.
--   Cron) cron.schedule('citas-recordatorio-24h', '0 22 * * *', ...) → 18:00 RD.

-- =============================================================================
-- Parte A · Topics + templates + email_template_vars
-- =============================================================================

insert into public.email_topics (code, label, description, default_enabled, default_frequency, frequencies, can_disable, audience, sort_order)
values
  ('cita_agendada',     'Cita agendada',        'Confirma al paciente y al profesional una cita recién agendada.',
     true, 'siempre', array['siempre'], true, array['paciente','medico'], 20),
  ('cita_reagendada',   'Cita reagendada',      'Avisa cuando cambia fecha, hora, centro, modalidad o enlace.',
     true, 'siempre', array['siempre'], true, array['paciente','medico'], 21),
  ('cita_cancelada',    'Cita cancelada',       'Avisa cuando una cita pasa a estado cancelada.',
     true, 'siempre', array['siempre'], true, array['paciente','medico'], 22),
  ('cita_recordatorio', 'Recordatorio de cita', 'Recordatorio automático el día antes de la cita.',
     true, 'solo_proxima', array['solo_proxima','nunca'], true, array['paciente','medico'], 23)
on conflict (code) do nothing;

create or replace function app.email_template_vars(p_code text)
returns text[] language sql immutable set search_path to '' as $$
  select case p_code
    when 'seguridad'          then array['nombre','evento','fecha_hora']
    when 'glosas_por_vencer'  then array['nombre','n_glosas','monto_glosado','proximo_vencimiento','dias_aviso','detalle_html','detalle_text']
    when 'pago_recibido'      then array['nombre','n_pagos','monto_total','arss','detalle_html','detalle_text']
    when 'resumen_semanal'    then array['nombre','periodo','n_radicadas','monto_radicado','n_pagos','monto_pagado','n_glosas_nuevas','monto_glosas_nuevas','n_glosas_abiertas','n_glosas_por_vencer']
    when 'agenda_diaria'      then array['nombre','fecha','n_citas','n_sin_confirmar','primera','ultima']
    when 'cita_agendada'      then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','contacto_html']
    when 'cita_reagendada'    then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','contacto_html','cambios_html']
    when 'cita_cancelada'     then array['paciente','profesional','fecha_larga','hora','contacto_html']
    when 'cita_recordatorio'  then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','contacto_html']
  end;
$$;

-- Los 4 templates se insertaron directo en email_templates (ver aplicación en
-- producción: public.email_templates filtrando por code in ('cita_agendada',
-- 'cita_reagendada','cita_cancelada','cita_recordatorio') version 1 is_active=true).
-- Los HTMLs completos están versionados en la tabla; su contenido vive ahí como
-- datos editables por Super Admin vía email_template_save, no en este archivo.

-- =============================================================================
-- Parte B · Funciones helper
-- =============================================================================

-- app.email_vars_cita: construye el jsonb de variables de la cita para el render.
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

-- app.email_enqueue_external: envía a un destinatario externo (paciente sin cuenta).
--   Marca el aviso como operacional (is_critical=true), sin tracking ni preferencias.
--   Usa footer apto para paciente externo (no "Mis avisos" ni "aviso de seguridad").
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
  t public.email_topics; r record; v_id uuid; v_provider text; v_footer text;
begin
  select * into t from public.email_topics x where x.code = p_topic;
  if not found then
    raise exception 'El aviso «%» no existe en el catálogo.', p_topic using errcode = '22023';
  end if;

  if p_email is null or p_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' then
    return null;
  end if;

  v_footer := 'Recibes este correo porque se agendó una cita contigo. Si necesitas reagendar o cancelar, usa el teléfono de contacto que aparece arriba. Este aviso lo envía SOFA en nombre de tu profesional; no respondas a esta dirección.';

  select * into r from app.email_render(p_topic, coalesce(p_vars,'{}'::jsonb), null, null, v_footer);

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

-- app.cita_notify: orquesta el envío de un evento de cita al paciente externo.
-- Fase 2 añadirá `_pro` (médico) sin tocar esta firma.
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

-- app.cita_recordatorios_hoy: encola recordatorio para citas de mañana activas.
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

-- =============================================================================
-- Parte B2 · Parámetro opcional de footer en app.email_render
-- =============================================================================

create or replace function app.email_render(
  p_code text,
  p_vars jsonb,
  p_version integer default null,
  p_pixel   uuid    default null,
  p_footer_override text default null
)
returns table(r_version integer, r_subject text, r_html text, r_text text)
language plpgsql stable security definer set search_path to '' as $$
declare
  t public.email_templates; k text; v text;
  v_subject text; v_inner text; v_text text; v_crit boolean; v_footer text; v_pix text := '';
begin
  select * into t from public.email_templates x
    where x.code = p_code and ((p_version is null and x.is_active) or x.version = p_version)
    order by x.version desc limit 1;
  if not found then
    raise exception 'No hay plantilla activa para el aviso «%». Pida al Super Admin que active una versión.', p_code using errcode = 'P0002';
  end if;
  v_subject := t.subject; v_inner := t.body_html; v_text := t.body_text;

  foreach k in array coalesce(app.email_template_vars(p_code), array[]::text[]) loop
    v := coalesce(p_vars ->> k, '');
    v_inner   := replace(v_inner,   '{{' || k || '}}', case when k like '%\_html' then v else app.email_esc(v) end);
    v_subject := replace(v_subject, '{{' || k || '}}', regexp_replace(v, '[\r\n\t]+', ' ', 'g'));
    v_text    := replace(v_text,    '{{' || k || '}}', v);
  end loop;
  v_subject := left(trim(regexp_replace(v_subject, '[\r\n\t]+', ' ', 'g')), 200);

  select not can_disable into v_crit from public.email_topics where code = p_code;

  if p_footer_override is not null then
    v_footer := p_footer_override;
  else
    v_footer := case when coalesce(v_crit, false)
      then 'Este es un aviso de seguridad de su cuenta y no se puede apagar. Si no reconoce la actividad, avise a SOFA de inmediato.'
      else 'Recibe este aviso porque lo activó en SOFA. Para cambiar qué recibe y cada cuánto, entre a SOFA › Mis avisos. Este correo solo trae conteos y montos: nunca datos de pacientes.' end;
  end if;

  if p_pixel is not null then v_pix := '<!--sofa-pixel:' || p_pixel::text || '-->'; end if;

  return query select t.version, v_subject,
    '<!doctype html><html lang="es"><head><meta charset="utf-8"><title>' || app.email_esc(v_subject) || '</title></head><body style="margin:0;background:#f3f5f8;font-family:Arial,Helvetica,sans-serif;color:#1d2733">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#ffffff;border-radius:8px">'
    || '<tr><td style="background:#0b4f8a;color:#ffffff;padding:16px 24px;font-size:18px;font-weight:bold">SOFA · Soluciones de Facturación Médica</td></tr>'
    || '<tr><td style="padding:24px;line-height:1.5;font-size:15px">' || v_inner || '</td></tr>'
    || '<tr><td style="padding:16px 24px;font-size:12px;color:#5b6674;border-top:1px solid #e3e8ef">' || app.email_esc(v_footer) || '</td></tr></table></td></tr></table>' || v_pix || '</body></html>',
    v_text || E'\n\n--\n' || v_footer;
end $$;

-- =============================================================================
-- Parte C · Hooks en RPCs operacionales + cron 24h
-- =============================================================================

-- save_appointment_modality: dispara agendada (INSERT) o reagendada (cambia
-- fecha/hora/centro/modalidad/link). Un error de notificación NO rompe el guardado.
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

  if p_id is not null then
    select * into v_prev from public.appointments where id = p_id;
    v_was_update := found;
  end if;

  v_id := public.save_appointment(p_id, p_provider, p_date, p_time, p_patient, p_doc, p_member, p_phone, p_payer, p_ars,
                                  p_authorization, p_reason, p_notes, p_center, p_duration);
  update public.appointments set modality = p_modality, virtual_link = v_link where id = v_id;

  begin
    if v_was_update then
      if v_prev.appointment_date is distinct from p_date
         or v_prev.appointment_time is distinct from p_time
         or v_prev.center_id       is distinct from p_center
         or v_prev.modality        is distinct from p_modality
         or v_prev.virtual_link    is distinct from v_link then
        v_evento := 'reagendada';
      else
        v_evento := null;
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

-- set_appointment_status: notifica solo cuando pasa a 'cancelada' (y no lo estaba).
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

-- Cron 22:00 UTC = 18:00 RD. Idempotente.
do $$ begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron no disponible: schedule ''citas-recordatorio-24h'' salteado (prod ya lo tiene aplicado; este guard es para entornos locales/CI)';
  else
    if exists (select 1 from cron.job where jobname = 'citas-recordatorio-24h') then
      perform cron.unschedule('citas-recordatorio-24h');
    end if;
    perform cron.schedule('citas-recordatorio-24h', '0 22 * * *',
                          'select app.cita_recordatorios_hoy();');
  end if;
end $$;
