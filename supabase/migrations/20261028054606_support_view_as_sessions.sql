-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028054606  name: support_view_as_sessions

-- SOFA · "Ver como" (modo soporte, solo lectura): el Super Admin puede ver las
-- pantallas de un cliente para dar seguimiento, sin poder guardar cambios.
-- Auditoría SOLO interna de SOFA (nadie del cliente la ve): no es la bitácora
-- de historia clínica ni ninguna pantalla visible al cliente.

create table if not exists public.support_view_sessions (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references public.profiles(id),
  target_org_id uuid not null references public.organizations(id),
  started_at timestamptz not null default now(),
  ended_at timestamptz
);
comment on table public.support_view_sessions is 'Auditoría interna de SOFA: cuándo un Super Admin vio la pantalla de un cliente en modo soporte. No se expone al cliente.';

alter table public.support_view_sessions enable row level security;

-- Solo Super Admin lee y escribe esta tabla; nadie más (ni Admin, ni el propio cliente) la ve.
drop policy if exists support_view_sessions_all on public.support_view_sessions;
create policy support_view_sessions_all on public.support_view_sessions for all
  using (app.is_staff(array['super_admin']))
  with check (app.is_staff(array['super_admin']) and actor_id = auth.uid());

create or replace function public.support_view_start(p_org uuid)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_id uuid; v_kind text;
begin
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin puede usar "Ver como"' using errcode = '42501';
  end if;
  select kind into v_kind from public.organizations where id = p_org;
  if v_kind is distinct from 'client' then raise exception 'Solo se puede "ver como" una organización cliente' using errcode = '22023'; end if;
  insert into public.support_view_sessions (actor_id, target_org_id) values (auth.uid(), p_org) returning id into v_id;
  return v_id;
end $function$;

create or replace function public.support_view_end(p_session uuid)
 returns void
 language sql
 security definer
 set search_path to ''
as $function$
  update public.support_view_sessions set ended_at = now()
   where id = p_session and actor_id = auth.uid() and ended_at is null;
$function$;
