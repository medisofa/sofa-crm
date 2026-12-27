-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129192529  name: cita_notificaciones_paso_a_topics_templates_v2


-- SOFA · Notificaciones de cita · Paso A: topics + templates + email_template_vars.
-- Aplicada directo (INSERT) porque email_template_save tiene guard de Super Admin que no corre en DDL.

-- 1) Topics operacionales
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

-- 2) email_template_vars extendido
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

-- 3) Templates (INSERT directo, versión 1 activa cada uno)
insert into public.email_templates (code, version, subject, body_html, body_text, is_active, note) values
  ('cita_agendada', 1,
   'Cita agendada · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:20px;color:#0b4f8a">Cita agendada</h2>
<p style="margin:0 0 16px 0">Hola <b>{{paciente}}</b>, confirmamos tu cita:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#eaf2fb;border-radius:8px;margin:16px 0">
<tr><td align="center" style="padding:20px 8px">
<div style="font-size:12px;color:#5b6674;text-transform:uppercase;letter-spacing:1px">Fecha y hora</div>
<div style="font-size:22px;font-weight:bold;color:#0b4f8a;margin-top:8px">{{fecha_larga}}</div>
<div style="font-size:18px;color:#0b4f8a;margin-top:4px">{{hora}}</div>
</td></tr></table>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:6px 0;color:#5b6674;width:35%">Paciente</td><td style="padding:6px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:6px 0;color:#5b6674">Profesional</td><td style="padding:6px 0">{{profesional}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
</table>
{{contacto_html}}$html$,
   $txt$Cita agendada
Hola {{paciente}}, confirmamos tu cita.
Fecha y hora: {{fecha_larga}} · {{hora}}
Profesional: {{profesional}}$txt$,
   true,
   'Confirmación inicial de cita. v1.'),

  ('cita_reagendada', 1,
   'Cita reagendada · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:20px;color:#b45309">Cita reagendada</h2>
<p style="margin:0 0 16px 0">Hola <b>{{paciente}}</b>, tu cita cambió. Los nuevos datos son:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#fef6e7;border-radius:8px;margin:16px 0">
<tr><td align="center" style="padding:20px 8px">
<div style="font-size:12px;color:#5b6674;text-transform:uppercase;letter-spacing:1px">Nueva fecha y hora</div>
<div style="font-size:22px;font-weight:bold;color:#b45309;margin-top:8px">{{fecha_larga}}</div>
<div style="font-size:18px;color:#b45309;margin-top:4px">{{hora}}</div>
</td></tr></table>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:6px 0;color:#5b6674;width:35%">Paciente</td><td style="padding:6px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:6px 0;color:#5b6674">Profesional</td><td style="padding:6px 0">{{profesional}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
</table>
{{cambios_html}}
{{contacto_html}}$html$,
   $txt$Cita reagendada
Hola {{paciente}}, los nuevos datos son:
Nueva fecha y hora: {{fecha_larga}} · {{hora}}
Profesional: {{profesional}}$txt$,
   true,
   'Aviso de reagendamiento. v1.'),

  ('cita_cancelada', 1,
   'Cita cancelada · {{fecha_larga}} · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:20px;color:#b91c1c">Cita cancelada</h2>
<p style="margin:0 0 16px 0">Hola <b>{{paciente}}</b>, tu cita fue cancelada.</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#fdecec;border-radius:8px;margin:16px 0">
<tr><td align="center" style="padding:20px 8px">
<div style="font-size:12px;color:#5b6674;text-transform:uppercase;letter-spacing:1px">Fecha y hora cancelada</div>
<div style="font-size:20px;color:#b91c1c;margin-top:8px;text-decoration:line-through">{{fecha_larga}}</div>
<div style="font-size:16px;color:#b91c1c;margin-top:4px;text-decoration:line-through">{{hora}}</div>
</td></tr></table>
<p style="margin:16px 0">Profesional: <b>{{profesional}}</b></p>
<p style="margin:16px 0">Si deseas volver a agendar, contáctanos por los datos abajo.</p>
{{contacto_html}}$html$,
   $txt$Cita cancelada
Hola {{paciente}}, tu cita del {{fecha_larga}} a las {{hora}} con {{profesional}} fue cancelada.$txt$,
   true,
   'Aviso de cancelación. v1.'),

  ('cita_recordatorio', 1,
   'Recordatorio: tu cita es mañana · {{hora}}',
   $html$<h2 style="margin:0 0 8px 0;font-size:20px;color:#0b4f8a">Recordatorio de cita</h2>
<p style="margin:0 0 16px 0">Hola <b>{{paciente}}</b>, te recordamos tu cita de mañana:</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#eaf2fb;border-radius:8px;margin:16px 0">
<tr><td align="center" style="padding:20px 8px">
<div style="font-size:12px;color:#5b6674;text-transform:uppercase;letter-spacing:1px">Mañana</div>
<div style="font-size:22px;font-weight:bold;color:#0b4f8a;margin-top:8px">{{fecha_larga}}</div>
<div style="font-size:18px;color:#0b4f8a;margin-top:4px">{{hora}}</div>
</td></tr></table>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">
<tr><td style="padding:6px 0;color:#5b6674;width:35%">Paciente</td><td style="padding:6px 0"><b>{{paciente}}</b></td></tr>
<tr><td style="padding:6px 0;color:#5b6674">Profesional</td><td style="padding:6px 0">{{profesional}}</td></tr>
{{ubicacion_html}}
{{ars_html}}
</table>
{{contacto_html}}$html$,
   $txt$Recordatorio de cita
Hola {{paciente}}, te recordamos tu cita de mañana:
{{fecha_larga}} · {{hora}}
Profesional: {{profesional}}$txt$,
   true,
   'Recordatorio 24h antes. v1.')
on conflict (code, version) do nothing;
