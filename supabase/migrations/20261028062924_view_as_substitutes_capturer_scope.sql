-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028062924  name: view_as_substitutes_capturer_scope

-- SOFA · "Ver como secretaria": a diferencia del médico (cuyo alcance es por
-- organización, ya visible para el Super Admin), el de la secretaria depende de
-- capturer_scopes.user_id = su propio usuario. Sin esto, "ver como secretaria"
-- mostraría una pantalla vacía (no lo que ella realmente ve). Se agrega
-- app.view_as_user(): devuelve el usuario observado si hay una sesión de "Ver
-- como" activa y dirigida a una persona concreta; si no, el usuario real de
-- siempre. Solo se usa donde el alcance depende de la identidad exacta
-- (capturer_scopes); el resto de la app sigue usando auth.uid() tal cual.

alter table public.support_view_sessions add column if not exists target_user_id uuid references public.profiles(id);

create or replace function public.support_view_start(p_org uuid, p_target_user uuid default null)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_id uuid; v_kind text; v_role text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede usar "Ver como"' using errcode = '42501';
  end if;
  select kind into v_kind from public.organizations where id = p_org;
  if v_kind is distinct from 'client' then raise exception 'Solo se puede "ver como" una organización cliente' using errcode = '22023'; end if;
  if p_target_user is not null then
    select role_code into v_role from public.organization_users
     where user_id = p_target_user and organization_id = p_org and is_active;
    if v_role is null or v_role not in ('client','capturer') then
      raise exception 'Esa persona no tiene un acceso activo de Médico o Secretaria en este consultorio' using errcode = '22023';
    end if;
  end if;
  insert into public.support_view_sessions (actor_id, target_org_id, target_user_id) values (auth.uid(), p_org, p_target_user) returning id into v_id;
  return v_id;
end $function$;

create or replace function app.view_as_user()
 returns uuid
 language sql
 stable
 security definer
 set search_path to ''
as $function$
  select coalesce(
    (select s.target_user_id from public.support_view_sessions s
      where s.actor_id = auth.uid() and s.ended_at is null and s.target_user_id is not null
      order by s.started_at desc limit 1),
    auth.uid());
$function$;

CREATE OR REPLACE FUNCTION app.capturer_providers()
 RETURNS SETOF uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return query
  select cs.provider_id from public.capturer_scopes cs
    join public.organization_users ou on ou.user_id = cs.user_id and ou.organization_id = cs.organization_id and ou.role_code = 'capturer' and ou.is_active
    join public.profiles p on p.id = cs.user_id and p.is_active
   where cs.user_id = app.view_as_user();
end $function$;

CREATE OR REPLACE FUNCTION app.capturer_org_ids()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct cs.organization_id from public.capturer_scopes cs where cs.user_id = app.view_as_user() and cs.provider_id in (select app.capturer_providers())
$function$;

CREATE OR REPLACE FUNCTION app.capturer_can(p_provider uuid, p_perm text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when not app.is_capturer_only(p_provider) then true
         else exists (select 1 from public.capturer_scopes cs
                       where cs.user_id = app.view_as_user() and cs.provider_id = p_provider
                         and case p_perm when 'book' then cs.can_book when 'whatsapp' then cs.can_whatsapp else false end) end;
$function$;

CREATE OR REPLACE FUNCTION app.patient_access(p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.can(p_org, array['super_admin','admin','client'])
      or exists (select 1 from public.capturer_scopes cs where cs.user_id = app.view_as_user() and cs.organization_id = p_org);
$function$;
