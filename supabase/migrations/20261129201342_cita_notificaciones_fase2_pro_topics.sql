-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129201342  name: cita_notificaciones_fase2_pro_topics


-- SOFA · Notificaciones de cita · Fase 2 Paso A: topics _pro + templates compactos + vars.
-- Destinatario: médico (usuario SOFA). Correo compacto, operacional, sin tarjeta hero.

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

-- Extender email_template_vars con los códigos _pro.
--  · Añadimos telefono_html (teléfono del paciente) y motivo_html para que el médico
--    tenga info de contacto operativa.
--  · Al ser vars nuevas, los templates existentes del paciente NO se ven afectados
--    (el motor solo reemplaza las vars que su template referencia).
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

-- Templates compactos para el médico (sin tarjeta hero; data operacional primero).
insert into public.email_templates (code, version, subject, body_html, body_text, is_active, note) values
  ('cita_agendada_pro', 1,
   'Nueva cita: {{paciente}} · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:18px;color:#0b4f8a">Nueva cita en tu agenda</h2>
<p style="margin:0 0 12px 0;color:#5b6674;font-size:13px">Hola <b>{{profesional}}</b>, se agendó una cita contigo:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:5px 0;color:#5b6674;width:30%">Paciente</td><td style="padding:5px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:5px 0;color:#5b6674">Fecha</td><td style="padding:5px 0"><b style="color:#0b4f8a">{{fecha_larga}}</b> · {{hora}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
{{telefono_html}}
{{motivo_html}}
</table>$html$,
   $txt$Nueva cita en tu agenda
Hola {{profesional}}, se agendó una cita contigo:

Paciente: {{paciente}}
Fecha: {{fecha_larga}} · {{hora}}$txt$,
   true,
   'Aviso compacto al médico (operacional). v1.'),

  ('cita_reagendada_pro', 1,
   'Cita reagendada: {{paciente}} · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:18px;color:#b45309">Cita reagendada en tu agenda</h2>
<p style="margin:0 0 12px 0;color:#5b6674;font-size:13px">Hola <b>{{profesional}}</b>, una cita contigo cambió:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:5px 0;color:#5b6674;width:30%">Paciente</td><td style="padding:5px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:5px 0;color:#5b6674">Nueva fecha</td><td style="padding:5px 0"><b style="color:#b45309">{{fecha_larga}}</b> · {{hora}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
{{telefono_html}}
{{motivo_html}}
</table>
{{cambios_html}}$html$,
   $txt$Cita reagendada en tu agenda
Hola {{profesional}}, una cita contigo cambió:

Paciente: {{paciente}}
Nueva fecha: {{fecha_larga}} · {{hora}}$txt$,
   true,
   'Aviso compacto al médico de reagendamiento. v1.'),

  ('cita_cancelada_pro', 1,
   'Cita cancelada: {{paciente}} · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:18px;color:#b91c1c">Cita cancelada en tu agenda</h2>
<p style="margin:0 0 12px 0;color:#5b6674;font-size:13px">Hola <b>{{profesional}}</b>, una cita contigo se canceló:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:5px 0;color:#5b6674;width:30%">Paciente</td><td style="padding:5px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:5px 0;color:#5b6674">Fecha cancelada</td><td style="padding:5px 0;text-decoration:line-through;color:#b91c1c">{{fecha_larga}} · {{hora}}</td></tr>
{{telefono_html}}
{{motivo_html}}
</table>$html$,
   $txt$Cita cancelada en tu agenda
Hola {{profesional}}, una cita contigo se canceló:

Paciente: {{paciente}}
Fecha cancelada: {{fecha_larga}} · {{hora}}$txt$,
   true,
   'Aviso compacto al médico de cancelación. v1.'),

  ('cita_recordatorio_pro', 1,
   'Mañana: {{paciente}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:18px;color:#0b4f8a">Recordatorio: cita mañana</h2>
<p style="margin:0 0 12px 0;color:#5b6674;font-size:13px">Hola <b>{{profesional}}</b>, mañana tienes esta cita:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:5px 0;color:#5b6674;width:30%">Paciente</td><td style="padding:5px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:5px 0;color:#5b6674">Mañana</td><td style="padding:5px 0"><b style="color:#0b4f8a">{{fecha_larga}}</b> · {{hora}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
{{telefono_html}}
{{motivo_html}}
</table>$html$,
   $txt$Recordatorio: cita mañana
Hola {{profesional}}, mañana tienes esta cita:

Paciente: {{paciente}}
Mañana: {{fecha_larga}} · {{hora}}$txt$,
   true,
   'Recordatorio compacto al médico 24h antes. v1.')
on conflict (code, version) do nothing;
