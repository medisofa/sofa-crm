-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129192942  name: cita_notificaciones_paso_b2_footer_override


-- Paso B2: footer override en app.email_render, usado por email_enqueue_external.
-- Cambio aditivo: nuevo parámetro con default null, no afecta callers existentes.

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

-- Actualizar email_enqueue_external para pasar el footer apto para pacientes.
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
