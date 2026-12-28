-- SOFA · 5.50 · Notificaciones de cita Fase 2: avisos al médico.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-11-30).
--
-- Diseño:
--   · Templates compactos tipo "operacional" para el médico (él tiene 20 citas
--     al día, no necesita la tarjeta hero de fecha). Data primero.
--   · El médico es usuario SOFA (appointments.provider_id → profiles.id →
--     auth.users), así que usamos app.email_enqueue (no email_enqueue_external)
--     y respetamos sus preferencias (si el médico silencia el topic, no recibe).
--   · El Super Admin puede editar los templates vía email_template_save; aquí
--     insertamos solo la primera versión activa.
--
-- Partes:
--   A) 4 topics _pro + 4 templates compactos + email_template_vars extendido.
--   B) Ampliar app.email_vars_cita con telefono_html (paciente) y motivo_html.
--      Vars adicionales no rompen templates existentes al paciente.
--   C) Actualizar app.cita_notify para encolar también al médico (ambos envíos
--      en bloques EXCEPTION separados: si uno falla el otro sigue).
--   Fix) Drop de la sobrecarga vieja de app.email_render(text, jsonb, integer,
--     uuid) que quedó huérfana al añadir p_footer_override en el PR #224.
--     La versión actual de 5 args es superset compatible hacia atrás.

-- =============================================================================
-- Parte A · Topics _pro + templates compactos + vars extendidas
-- =============================================================================

insert into public.email_topics (code, label, description, default_enabled, default_frequency, frequencies, can_disable, audience, sort_order)
values
  ('cita_agendada_pro',     'Cita agendada (al médico)',     'Aviso al médico cuando se agenda una nueva cita en su agenda.',
     true, 'siempre', array['siempre'], true, array['medico'], 30),
  ('cita_reagendada_pro',   'Cita reagendada (al médico)',   'Aviso al médico cuando cambia una cita suya (fecha, hora, centro, modalidad o enlace).',
     true, 'siempre', array['siempre'], true, array['medico'], 31),
  ('cita_cancelada_pro',    'Cita cancelada (al médico)',    'Aviso al médico cuando una cita suya pasa a cancelada.',
     true, 'siempre', array['siempre'], true, array['medico'], 32),
  ('cita_recordatorio_pro', 'Recordatorio de cita (al médico)', 'Resumen diario al médico de las citas de mañana.',
     true, 'solo_proxima', array['solo_proxima','nunca'], true, array['medico'], 33)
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
    when 'cita_agendada_pro'     then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','telefono_html','motivo_html']
    when 'cita_reagendada_pro'   then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','telefono_html','motivo_html','cambios_html']
    when 'cita_cancelada_pro'    then array['paciente','profesional','fecha_larga','hora','telefono_html','motivo_html']
    when 'cita_recordatorio_pro' then array['paciente','profesional','fecha_larga','hora','ubicacion_html','ars_html','telefono_html','motivo_html']
  end;
$$;

-- Los 4 templates _pro se insertaron directo en email_templates con version 1
-- is_active=true (patrón del PR #224). Son compactos: sin tarjeta hero, data
-- operacional primero (paciente, fecha, lugar, teléfono, motivo).

-- =============================================================================
-- Fix · sobrecarga huérfana de app.email_render
-- =============================================================================

drop function if exists app.email_render(text, jsonb, integer, uuid);

-- =============================================================================
-- Parte B · Variables nuevas en app.email_vars_cita
-- =============================================================================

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

  -- Fase 2 · vars para el médico.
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

-- =============================================================================
-- Parte C · cita_notify ahora encola al paciente Y al médico
-- =============================================================================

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
