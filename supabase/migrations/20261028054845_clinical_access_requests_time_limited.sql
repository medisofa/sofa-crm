-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028054845  name: clinical_access_requests_time_limited

-- SOFA · Acceso a historia clínica con autorización previa y tiempo limitado.
-- Ya existía clinical_emergency_access (otorga el rol "emergencia", solo lectura,
-- por un tiempo) pero sin ninguna función que la llenara: nadie podía usarla.
-- Se agrega el flujo completo: el Super Admin SOLICITA, el médico del consultorio
-- APRUEBA o RECHAZA, y si aprueba se crea el acceso por la duración elegida
-- (5, 15, 30 o 60 minutos; 15 por defecto), que vence solo. Todo queda en la
-- misma bitácora de historia clínica que ya existe (clinical_access_log, con
-- cadena de hashes), igual que el resto de accesos clínicos.

create table if not exists public.clinical_access_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  requested_by uuid not null references public.profiles(id),
  duration_minutes int not null check (duration_minutes in (5, 15, 30, 60)),
  reason text not null,
  status text not null default 'pendiente' check (status in ('pendiente', 'aprobado', 'rechazado', 'caducado')),
  requested_at timestamptz not null default now(),
  responded_at timestamptz,
  responded_by uuid references public.profiles(id)
);
comment on table public.clinical_access_requests is 'Solicitudes del Super Admin para ver la historia clínica de un consultorio por tiempo limitado, sujetas a aprobación del médico.';

alter table public.clinical_access_requests enable row level security;
-- Sin políticas directas: solo se lee/escribe a través de las funciones de abajo (mismo patrón que clinical_emergency_access).

create or replace function public.clinical_access_request(p_org uuid, p_minutes int, p_reason text)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_id uuid; v_reason text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin solicita acceso a la historia clínica.' using errcode = '42501';
  end if;
  if app.clinical_mode(p_org) = 'desactivada' then
    raise exception 'La historia clínica no está activada en este consultorio.' using errcode = '42501';
  end if;
  if p_minutes not in (5, 15, 30, 60) then raise exception 'Duración inválida.' using errcode = '22023'; end if;
  v_reason := left(coalesce(nullif(trim(p_reason), ''), 'Sin motivo indicado'), 300);
  -- Caduca cualquier solicitud pendiente anterior de este Super Admin a este consultorio (no se acumulan)
  update public.clinical_access_requests set status = 'caducado'
   where organization_id = p_org and requested_by = auth.uid() and status = 'pendiente';
  insert into public.clinical_access_requests (organization_id, requested_by, duration_minutes, reason)
  values (p_org, auth.uid(), p_minutes, v_reason) returning id into v_id;
  perform app.clinical_log(p_org, null, null, 'solicitud_acceso', format('%s min · %s', p_minutes, v_reason));
  return v_id;
end $function$;

-- El médico (o el propio Super Admin que preguntó) consulta el estado de las solicitudes del consultorio
create or replace function public.clinical_access_pending(p_org uuid)
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to ''
as $function$
begin
  if not coalesce(app.role_for_org(p_org) = 'client' or app.is_staff(array['super_admin']), false) then
    raise exception 'Solo el médico del consultorio o el Super Admin consultan estas solicitudes.' using errcode = '42501';
  end if;
  update public.clinical_access_requests set status = 'caducado'
   where organization_id = p_org and status = 'pendiente' and requested_at < now() - interval '30 minutes';
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', r.id, 'requested_by', pr.full_name, 'duration_minutes', r.duration_minutes, 'reason', r.reason,
      'status', r.status, 'requested_at', r.requested_at,
      'expires_at', (select e.expires_at from public.clinical_emergency_access e
                      where e.user_id = r.requested_by and e.organization_id = r.organization_id
                        and e.granted_at >= r.requested_at order by e.granted_at desc limit 1))
    order by r.requested_at desc)
    from (select * from public.clinical_access_requests where organization_id = p_org order by requested_at desc limit 20) r
    left join public.profiles pr on pr.id = r.requested_by), '[]'::jsonb);
end $function$;

create or replace function public.clinical_access_respond(p_request uuid, p_approve boolean)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_org uuid; v_user uuid; v_minutes int; v_status text;
begin
  select organization_id, requested_by, duration_minutes, status into v_org, v_user, v_minutes, v_status
    from public.clinical_access_requests where id = p_request;
  if v_org is null then raise exception 'La solicitud no existe.' using errcode = '22023'; end if;
  if app.role_for_org(v_org) <> 'client' then
    raise exception 'Solo el médico del consultorio aprueba o rechaza esta solicitud.' using errcode = '42501';
  end if;
  if v_status <> 'pendiente' then raise exception 'Esta solicitud ya no está pendiente.' using errcode = '22023'; end if;
  update public.clinical_access_requests
     set status = case when p_approve then 'aprobado' else 'rechazado' end, responded_at = now(), responded_by = auth.uid()
   where id = p_request;
  if p_approve then
    insert into public.clinical_emergency_access (user_id, organization_id, reason, expires_at)
    values (v_user, v_org, 'Autorizado por el médico (solicitud ' || p_request || ')', now() + make_interval(mins => v_minutes));
  end if;
  perform app.clinical_log(v_org, null, null, case when p_approve then 'autorizacion_acceso' else 'rechazo_acceso' end,
    format('%s min, por %s', v_minutes, (select full_name from public.profiles where id = auth.uid())));
end $function$;
