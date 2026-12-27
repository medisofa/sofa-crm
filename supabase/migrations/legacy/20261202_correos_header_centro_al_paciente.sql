-- SOFA · 5.51 · Encabezado del centro médico en correos al paciente.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-12-02).
--
-- Hoy el chrome común del motor dice "SOFA · Soluciones de Facturación Médica".
-- Para avisos al paciente externo mejor que diga el nombre del centro (con un
-- subtítulo "Facturación con SOFA" que mantiene la marca presente sin tapar
-- al proveedor real del servicio). Para los correos al staff SOFA (glosas,
-- pagos, resúmenes, seguridad) sigue igual: ellos sí reconocen "SOFA".
--
-- Cambio puramente aditivo:
--   · app.email_render ahora acepta p_header_override text default null.
--     Si viene null, el chrome común del motor queda idéntico.
--   · app.email_enqueue_external acepta y pasa p_header_override.
--   · app.cita_notify computa el header del centro (name de health_centers
--     o trade_name/legal_name de organizations como fallback) y lo pasa al
--     email_enqueue_external del paciente. El médico sigue recibiendo el
--     correo con header "SOFA ·" vía app.email_enqueue (sin cambio).
--
-- Fix adicional: drop de las sobrecargas huérfanas de email_render(5 args)
-- y email_enqueue_external(7 args) que quedaron al añadir el nuevo parámetro.
-- Las nuevas signatures son superset con defaults null, compatibles hacia atrás.

-- 1) email_render con p_header_override aditivo.
create or replace function app.email_render(
  p_code text,
  p_vars jsonb,
  p_version integer default null,
  p_pixel   uuid    default null,
  p_footer_override text default null,
  p_header_override text default null
)
returns table(r_version integer, r_subject text, r_html text, r_text text)
language plpgsql stable security definer set search_path to '' as $$
declare
  t public.email_templates; k text; v text;
  v_subject text; v_inner text; v_text text; v_crit boolean; v_footer text;
  v_header_html text; v_pix text := '';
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

  if p_header_override is not null and length(trim(p_header_override)) > 0 then
    v_header_html := p_header_override;
  else
    v_header_html := 'SOFA · Soluciones de Facturación Médica';
  end if;

  if p_pixel is not null then v_pix := '<!--sofa-pixel:' || p_pixel::text || '-->'; end if;

  return query select t.version, v_subject,
    '<!doctype html><html lang="es"><head><meta charset="utf-8"><title>' || app.email_esc(v_subject) || '</title></head><body style="margin:0;background:#f3f5f8;font-family:Arial,Helvetica,sans-serif;color:#1d2733">'
    || '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px 12px"><table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#ffffff;border-radius:8px">'
    || '<tr><td style="background:#0b4f8a;color:#ffffff;padding:16px 24px;font-size:18px;font-weight:bold">' || v_header_html || '</td></tr>'
    || '<tr><td style="padding:24px;line-height:1.5;font-size:15px">' || v_inner || '</td></tr>'
    || '<tr><td style="padding:16px 24px;font-size:12px;color:#5b6674;border-top:1px solid #e3e8ef">' || app.email_esc(v_footer) || '</td></tr></table></td></tr></table>' || v_pix || '</body></html>',
    v_text || E'\n\n--\n' || v_footer;
end $$;

-- 2) email_enqueue_external acepta y propaga p_header_override.
create or replace function app.email_enqueue_external(
  p_email text,
  p_name  text,
  p_topic text,
  p_vars  jsonb,
  p_dedupe text default null,
  p_org    uuid default null,
  p_when   timestamptz default null,
  p_header_override text default null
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

  select * into r from app.email_render(p_topic, coalesce(p_vars,'{}'::jsonb), null, null, v_footer, p_header_override);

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

-- 3) cita_notify computa header del centro y lo pasa SOLO al paciente.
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
  v_centro_name text;
  v_header_html text;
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

  -- Header del centro para el paciente: nombre del centro + "Facturación con SOFA".
  if a.center_id is not null then
    select name into v_centro_name from public.health_centers where id = a.center_id;
  end if;
  if v_centro_name is null then
    select coalesce(trade_name, legal_name) into v_centro_name from public.organizations where id = a.organization_id;
  end if;
  if v_centro_name is null then v_centro_name := 'Tu consultorio'; end if;
  v_header_html := app.email_esc(v_centro_name)
                 || '<div style="font-size:11px;font-weight:normal;opacity:0.8;margin-top:2px;letter-spacing:0.3px">Facturación con SOFA</div>';

  if a.patient_id is not null then
    select email into v_patient_email from public.patients where id = a.patient_id;
  end if;

  if v_patient_email is not null then
    v_dedupe_ext := 'cita:' || p_appointment::text || ':' || p_evento || ':p';
    begin
      perform app.email_enqueue_external(v_patient_email, a.patient_name, v_topic_ext, v_vars,
                                         v_dedupe_ext, a.organization_id, p_when, v_header_html);
    exception when others then
      raise warning 'cita_notify paciente (%, %): %', p_appointment, p_evento, sqlerrm;
    end;
  end if;

  -- Médico: email_enqueue sin header_override, sigue con "SOFA · Soluciones...".
  v_dedupe_pro := 'cita:' || p_appointment::text || ':' || p_evento || ':m';
  begin
    perform app.email_enqueue(a.provider_id, v_topic_pro, v_vars, v_dedupe_pro, a.organization_id, p_when);
  exception when others then
    raise warning 'cita_notify médico (%, %): %', p_appointment, p_evento, sqlerrm;
  end;
end $$;

-- Drop de las sobrecargas huérfanas que quedaron al añadir el nuevo parámetro.
-- Las nuevas (6 y 8 args) son superset compatibles hacia atrás.
drop function if exists app.email_render(text, jsonb, integer, uuid, text);
drop function if exists app.email_enqueue_external(text, text, text, jsonb, text, uuid, timestamptz);
