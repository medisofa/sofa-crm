-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261120204710  name: agenda_diaria_medico_258b

create or replace function app.email_template_vars(p_code text)
returns text[] language sql immutable set search_path to '' as $function$
  select case p_code
    when 'seguridad' then array['nombre','evento','fecha_hora']
    when 'glosas_por_vencer' then array['nombre','n_glosas','monto_glosado','proximo_vencimiento','dias_aviso','detalle_html','detalle_text']
    when 'pago_recibido' then array['nombre','n_pagos','monto_total','arss','detalle_html','detalle_text']
    when 'resumen_semanal' then array['nombre','periodo','n_radicadas','monto_radicado','n_pagos','monto_pagado','n_glosas_nuevas','monto_glosas_nuevas','n_glosas_abiertas','n_glosas_por_vencer']
    when 'agenda_diaria' then array['nombre','fecha','n_citas','n_sin_confirmar','primera','ultima']
  end;
$function$;

update public.email_templates set
  subject = 'SOFA · Su agenda de {{fecha}}: {{n_citas}} citas',
  body_html = '<h2 style="margin:0 0 12px">Su agenda de {{fecha}}</h2><p>Hola, {{nombre}}.</p><ul style="padding-left:18px"><li>Citas: <strong>{{n_citas}}</strong></li><li>Sin confirmar todavía: <strong>{{n_sin_confirmar}}</strong></li><li>Primera cita: <strong>{{primera}}</strong> · última: <strong>{{ultima}}</strong></li></ul><p>Entre a SOFA › Agenda para ver el detalle o mover una cita.</p>',
  body_text = E'Su agenda de {{fecha}}\n\nHola, {{nombre}}.\n- Citas: {{n_citas}}\n- Sin confirmar todavía: {{n_sin_confirmar}}\n- Primera cita: {{primera}} · última: {{ultima}}\n\nEntre a SOFA › Agenda para ver el detalle o mover una cita.',
  note = 'Versión inicial (258b): solo conteos y horas, sin datos de pacientes'
 where code = 'agenda_diaria' and version = 1;

do $$ declare d text; begin
  d := pg_get_functiondef('public.generate_doctor_agendas(date)'::regprocedure);
  if position('n_sin_confirmar' in d) = 0 then
    d := replace(d, $r$jsonb_build_object('nombre', r.full_name, 'fecha', to_char(v_date, 'DD/MM/YYYY'), 'agenda', v_text)$r$,
      $r$(select jsonb_build_object('nombre', r.full_name, 'fecha', to_char(v_date, 'DD/MM/YYYY'),
                'n_citas', count(*), 'n_sin_confirmar', count(*) filter (where a.status = 'programada'),
                'primera', coalesce(to_char(min(a.appointment_time), 'HH24:MI'), '—'), 'ultima', coalesce(to_char(max(a.appointment_time), 'HH24:MI'), '—'))
            from public.appointments a where a.provider_id = r.provider_id and a.appointment_date = v_date and a.status not in ('cancelada','no_asistio'))$r$);
    if position('n_sin_confirmar' in d) = 0 then raise exception 'No se pudo ajustar generate_doctor_agendas'; end if;
    execute d;
  end if;
end $$;
