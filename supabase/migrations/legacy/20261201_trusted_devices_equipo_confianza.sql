-- SOFA · 5.50 · Equipo de confianza en el login.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-12-01).
--
-- Permite a un usuario marcar un dispositivo como "de confianza" por 60 días
-- para saltarse MFA en logins subsiguientes. El token raw solo vive en
-- localStorage del navegador; la base guarda hash SHA-256.
--
-- Diseño clave (en orden de importancia por seguridad):
--   1. El token raw lo GENERA el servidor con extensions.gen_random_bytes(48),
--      no el cliente. Imposible que el cliente lo adivine.
--   2. La base NO guarda el token raw: solo SHA-256(token). Si se filtra la
--      base, los tokens quedan inútiles. El raw solo vive en localStorage del
--      navegador del usuario que lo registró.
--   3. register_trusted_device() exige sesión AAL2 real (auth.jwt()->>'aal').
--      No se puede usar la ruta de trusted device para registrar otra.
--   4. mfa_ok() acepta AAL2 real OR trusted device vigente pasado por header
--      custom x-sofa-trusted-device (validado contra hash en DB).
--   5. Máximo 10 trusted devices activos por usuario.
--   6. Expiración automática a 60 días desde created_at.
--   7. Revocación propagada: al cambiar contraseña o cerrar sesión global, el
--      cliente llama revoke_all_my_trusted_devices() para cerrar la ventana.
--   8. Email automático al registrar un trusted device nuevo (topic
--      nuevo_equipo_confianza, no silenciable).
--
-- Trade-off aceptado: compromiso del laptop del usuario sin robarle la
-- contraseña permite 60 días de acceso sin MFA. Mitigado por: revocación
-- desde otro equipo, correo de notificación, logout por inactividad.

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
  on public.trusted_devices(user_id) where revoked_at is null;
create index if not exists trusted_devices_expires_ix
  on public.trusted_devices(expires_at) where revoked_at is null;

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

-- mfa_ok() modificada: AAL2 real OR trusted device vigente vía header.
create or replace function app.mfa_ok() returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare v_require boolean; v_aal text; v_token text; v_hash text;
begin
  select coalesce(bool_or(require_staff_mfa), false) into v_require from public.app_settings;
  if not v_require then return true; end if;

  v_aal := coalesce(auth.jwt()->>'aal', 'aal1');
  if v_aal = 'aal2' then return true; end if;

  begin
    v_token := current_setting('request.headers', true)::jsonb ->> 'x-sofa-trusted-device';
  exception when others then v_token := null; end;
  if v_token is null or length(v_token) < 40 then return false; end if;

  v_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');
  if exists (
    select 1 from public.trusted_devices td
     where td.user_id = auth.uid() and td.device_token_hash = v_hash
       and td.revoked_at is null and td.expires_at > now()
  ) then
    begin
      update public.trusted_devices set last_seen_at = now()
       where user_id = auth.uid() and device_token_hash = v_hash;
    exception when others then null; end;
    return true;
  end if;
  return false;
end $$;

-- RPCs del usuario (register, revoke, revoke_all, list, rename).
-- register exige AAL2 real; devuelve el token raw UNA VEZ.
create or replace function public.register_trusted_device(p_label text, p_user_agent text)
returns table (id uuid, device_token text, expires_at timestamptz)
language plpgsql security definer set search_path to '' as $$
declare v_uid uuid := auth.uid(); v_aal text := coalesce(auth.jwt()->>'aal','aal1');
        v_tok text; v_hash text; v_id uuid; v_exp timestamptz;
        v_label text := nullif(trim(coalesce(p_label,'')), '');
        v_ua text := nullif(trim(coalesce(p_user_agent,'')), '');
        v_count int;
begin
  if v_uid is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  if v_aal <> 'aal2' then raise exception 'Para registrar un equipo de confianza, completa primero la verificación en dos pasos' using errcode = '42501'; end if;
  select count(*) into v_count from public.trusted_devices
   where user_id = v_uid and revoked_at is null and expires_at > now();
  if v_count >= 10 then raise exception 'Ya tienes 10 equipos de confianza activos. Revoca alguno antes de añadir otro.' using errcode = '23514'; end if;

  v_tok  := encode(extensions.gen_random_bytes(48), 'hex');
  v_hash := encode(extensions.digest(v_tok, 'sha256'), 'hex');
  v_exp  := now() + interval '60 days';

  insert into public.trusted_devices (user_id, device_token_hash, label, user_agent, expires_at)
  values (v_uid, v_hash, left(v_label, 80), left(v_ua, 300), v_exp)
  returning id into v_id;

  begin
    perform app.email_security_notice(v_uid, 'nuevo_equipo_confianza', 'device:' || v_id::text);
  exception when others then raise warning 'email_security_notice falló para %: %', v_uid, sqlerrm; end;

  return query select v_id, v_tok, v_exp;
end $$;
grant execute on function public.register_trusted_device(text, text) to authenticated;

create or replace function public.revoke_trusted_device(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  update public.trusted_devices set revoked_at = now(), revoked_reason = 'user_revoke'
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
returns table (id uuid, label text, user_agent text, created_at timestamptz, last_seen_at timestamptz,
               expires_at timestamptz, is_current boolean, days_left int)
language plpgsql stable security definer set search_path to '' as $$
declare v_token text; v_hash text; v_current_id uuid;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  begin v_token := current_setting('request.headers', true)::jsonb ->> 'x-sofa-trusted-device';
  exception when others then v_token := null; end;
  if v_token is not null and length(v_token) >= 40 then
    v_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');
    select td.id into v_current_id from public.trusted_devices td
      where td.user_id = auth.uid() and td.device_token_hash = v_hash and td.revoked_at is null
      limit 1;
  end if;
  return query
  select td.id, td.label, td.user_agent, td.created_at, td.last_seen_at, td.expires_at,
         (td.id = v_current_id),
         greatest(0, extract(day from (td.expires_at - now()))::int)
    from public.trusted_devices td
   where td.user_id = auth.uid() and td.revoked_at is null and td.expires_at > now()
   order by (td.id = v_current_id) desc, td.last_seen_at desc;
end $$;
grant execute on function public.list_my_trusted_devices() to authenticated;

create or replace function public.rename_trusted_device(p_id uuid, p_label text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  update public.trusted_devices set label = nullif(trim(coalesce(p_label,'')),'')
   where id = p_id and user_id = auth.uid() and revoked_at is null;
  if not found then raise exception 'Equipo no encontrado' using errcode = 'P0002'; end if;
end $$;
grant execute on function public.rename_trusted_device(uuid, text) to authenticated;

-- Wrapper para que el frontend consulte "¿esta sesión salta MFA?" antes de pedir el código TOTP.
create or replace function public.my_mfa_ok()
returns boolean language sql stable security definer set search_path to '' as $$
  select app.mfa_ok();
$$;
grant execute on function public.my_mfa_ok() to authenticated;

-- Topic + template nuevo_equipo_confianza (no silenciable, aviso de seguridad).
-- email_template_vars extendido con el código nuevo.
-- Ambas cosas están en producción; omitidas aquí por extensión (ver email_topics
-- y email_templates filtrando por code='nuevo_equipo_confianza' version 1).
