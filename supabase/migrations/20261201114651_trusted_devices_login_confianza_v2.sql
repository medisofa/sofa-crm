-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261201114651  name: trusted_devices_login_confianza_v2


-- SOFA · 5.50 · Equipo de confianza en el login (v2 corrige nombre de columna).

create table if not exists public.trusted_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  device_token_hash text not null,
  label text,
  user_agent text,
  ip_last inet,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  revoked_reason text
);

create unique index if not exists trusted_devices_user_hash_key
  on public.trusted_devices(user_id, device_token_hash);
create index if not exists trusted_devices_user_active_ix
  on public.trusted_devices(user_id)
  where revoked_at is null;
create index if not exists trusted_devices_expires_ix
  on public.trusted_devices(expires_at)
  where revoked_at is null;

alter table public.trusted_devices enable row level security;

drop policy if exists td_select_own on public.trusted_devices;
create policy td_select_own on public.trusted_devices
  for select using (user_id = auth.uid()
                  or exists (select 1 from public.organization_users ou
                             where ou.user_id = auth.uid()
                               and ou.is_active
                               and ou.role_code in ('super_admin','admin')));

drop policy if exists td_update_own on public.trusted_devices;
create policy td_update_own on public.trusted_devices
  for update using (user_id = auth.uid())
            with check (user_id = auth.uid());

-- mfa_ok() con soporte de trusted device por header
create or replace function app.mfa_ok() returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare
  v_require boolean;
  v_aal     text;
  v_token   text;
  v_hash    text;
begin
  select coalesce(bool_or(require_staff_mfa), false) into v_require from public.app_settings;
  if not v_require then return true; end if;

  v_aal := coalesce(auth.jwt()->>'aal', 'aal1');
  if v_aal = 'aal2' then return true; end if;

  begin
    v_token := current_setting('request.headers', true)::jsonb ->> 'x-sofa-trusted-device';
  exception when others then
    v_token := null;
  end;

  if v_token is null or length(v_token) < 40 then return false; end if;
  v_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');

  if exists (
    select 1 from public.trusted_devices td
     where td.user_id = auth.uid()
       and td.device_token_hash = v_hash
       and td.revoked_at is null
       and td.expires_at > now()
  ) then
    begin
      update public.trusted_devices
         set last_seen_at = now()
       where user_id = auth.uid() and device_token_hash = v_hash;
    exception when others then null; end;
    return true;
  end if;

  return false;
end $$;

-- RPCs
create or replace function public.register_trusted_device(p_label text, p_user_agent text)
returns table (id uuid, device_token text, expires_at timestamptz)
language plpgsql security definer set search_path to '' as $$
declare
  v_uid  uuid := auth.uid();
  v_aal  text := coalesce(auth.jwt()->>'aal', 'aal1');
  v_tok  text; v_hash text; v_id uuid; v_exp timestamptz;
  v_label text := nullif(trim(coalesce(p_label,'')), '');
  v_ua    text := nullif(trim(coalesce(p_user_agent,'')), '');
  v_count int;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  if v_aal <> 'aal2' then
    raise exception 'Para registrar un equipo de confianza, completa primero la verificación en dos pasos' using errcode = '42501';
  end if;

  select count(*) into v_count from public.trusted_devices
   where user_id = v_uid and revoked_at is null and expires_at > now();
  if v_count >= 10 then
    raise exception 'Ya tienes 10 equipos de confianza activos. Revoca alguno antes de añadir otro.' using errcode = '23514';
  end if;

  v_tok  := encode(extensions.gen_random_bytes(48), 'hex');
  v_hash := encode(extensions.digest(v_tok, 'sha256'), 'hex');
  v_exp  := now() + interval '60 days';

  insert into public.trusted_devices (user_id, device_token_hash, label, user_agent, expires_at)
  values (v_uid, v_hash, left(v_label, 80), left(v_ua, 300), v_exp)
  returning id into v_id;

  begin
    perform app.email_security_notice(v_uid, 'nuevo_equipo_confianza', 'device:' || v_id::text);
  exception when others then
    raise warning 'email_security_notice falló para %: %', v_uid, sqlerrm;
  end;

  return query select v_id, v_tok, v_exp;
end $$;
grant execute on function public.register_trusted_device(text, text) to authenticated;

create or replace function public.revoke_trusted_device(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  update public.trusted_devices
     set revoked_at = now(), revoked_reason = 'user_revoke'
   where id = p_id and user_id = auth.uid() and revoked_at is null;
  if not found then raise exception 'Equipo no encontrado o ya revocado' using errcode = 'P0002'; end if;
end $$;
grant execute on function public.revoke_trusted_device(uuid) to authenticated;

create or replace function public.revoke_all_my_trusted_devices(p_reason text default 'user_revoke_all')
returns integer language plpgsql security definer set search_path to '' as $$
declare v_n int;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  with upd as (
    update public.trusted_devices
       set revoked_at = now(), revoked_reason = left(coalesce(p_reason,'user_revoke_all'),60)
     where user_id = auth.uid() and revoked_at is null
    returning 1
  )
  select count(*) into v_n from upd;
  return v_n;
end $$;
grant execute on function public.revoke_all_my_trusted_devices(text) to authenticated;

create or replace function public.list_my_trusted_devices()
returns table (
  id uuid, label text, user_agent text,
  created_at timestamptz, last_seen_at timestamptz, expires_at timestamptz,
  is_current boolean, days_left int
) language plpgsql stable security definer set search_path to '' as $$
declare v_token text; v_hash text; v_current_id uuid;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  begin
    v_token := current_setting('request.headers', true)::jsonb ->> 'x-sofa-trusted-device';
  exception when others then v_token := null; end;
  if v_token is not null and length(v_token) >= 40 then
    v_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');
    select td.id into v_current_id from public.trusted_devices td
      where td.user_id = auth.uid()
        and td.device_token_hash = v_hash
        and td.revoked_at is null
      limit 1;
  end if;
  return query
  select td.id, td.label, td.user_agent,
         td.created_at, td.last_seen_at, td.expires_at,
         (td.id = v_current_id) as is_current,
         greatest(0, extract(day from (td.expires_at - now()))::int) as days_left
    from public.trusted_devices td
   where td.user_id = auth.uid()
     and td.revoked_at is null
     and td.expires_at > now()
   order by (td.id = v_current_id) desc, td.last_seen_at desc;
end $$;
grant execute on function public.list_my_trusted_devices() to authenticated;

create or replace function public.rename_trusted_device(p_id uuid, p_label text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  update public.trusted_devices
     set label = nullif(trim(coalesce(p_label,'')),'')
   where id = p_id and user_id = auth.uid() and revoked_at is null;
  if not found then raise exception 'Equipo no encontrado' using errcode = 'P0002'; end if;
end $$;
grant execute on function public.rename_trusted_device(uuid, text) to authenticated;

-- Topic + template nuevo_equipo_confianza + template_vars
insert into public.email_topics (code, label, description, default_enabled, default_frequency, frequencies, can_disable, audience, sort_order)
values ('nuevo_equipo_confianza', 'Nuevo equipo de confianza',
        'Avisa cuando se registra un nuevo equipo de confianza en tu cuenta. No se puede apagar.',
        true, 'siempre', array['siempre'], false, array['usuario'], 10)
on conflict (code) do nothing;

insert into public.email_templates (code, version, subject, body_html, body_text, is_active, note) values
  ('nuevo_equipo_confianza', 1,
   'Nuevo equipo de confianza en tu cuenta SOFA',
   $html$<h2 style="margin:0 0 8px 0;font-size:20px;color:#0b4f8a">Nuevo equipo de confianza</h2>
<p style="margin:0 0 16px 0">Hola <b>{{nombre}}</b>, se acaba de marcar un equipo como <b>de confianza</b> para tu cuenta SOFA. Por los próximos 60 días ese equipo podrá iniciar sesión sin pedir el código de verificación en dos pasos.</p>
<p style="margin:0 0 16px 0;font-size:13px;color:#5b6674">Fecha y hora: {{fecha_hora}}</p>
<p style="margin:0 0 16px 0;color:#b91c1c">Si no fuiste tú, entra a SOFA → Mi perfil → Equipos de confianza y <b>revoca</b> el equipo de inmediato. Después cambia tu contraseña y contacta al administrador.</p>$html$,
   $txt$Nuevo equipo de confianza en tu cuenta SOFA
Hola {{nombre}}, se marcó un equipo como de confianza en tu cuenta.
Fecha y hora: {{fecha_hora}}
Si no fuiste tú, entra a SOFA › Mi perfil › Equipos de confianza y revoca el equipo de inmediato.$txt$,
   true,
   'Aviso de seguridad al registrar un trusted_device. v1.')
on conflict (code, version) do nothing;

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
    when 'nuevo_equipo_confianza' then array['nombre','fecha_hora']
  end;
$$;
