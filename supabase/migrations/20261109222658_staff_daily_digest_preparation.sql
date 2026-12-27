-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109222658  name: staff_daily_digest_preparation

-- Preparación de resumen staff; NO envía WhatsApp ni activa cron.
-- Requiere revisión y aplicación por el agente raíz. No publicar este SQL en el repositorio web.
create table app.staff_daily_digest_preferences (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 phone text,
 local_time time not null default '07:00',
 timezone text not null default 'America/Santo_Domingo' check (timezone='America/Santo_Domingo'),
 preparation_enabled boolean not null default false,
 provider_status text not null default 'pending_business_connection' check (provider_status='pending_business_connection'),
 updated_at timestamptz not null default now(),
 updated_by uuid references public.profiles(id),
 check (phone is null or phone ~ '^1[0-9]{10}$' or phone ~ '^[1-9][0-9]{10,14}$')
);
alter table app.staff_daily_digest_preferences enable row level security;
revoke all on app.staff_daily_digest_preferences from public,anon,authenticated;
create table app.staff_daily_digest_prepared (
 user_id uuid not null references public.profiles(id) on delete cascade,
 local_date date not null,
 summary jsonb not null,
 prepared_at timestamptz not null default now(),
 status text not null default 'prepared' check (status='prepared'),
 primary key(user_id,local_date)
);
alter table app.staff_daily_digest_prepared enable row level security;
revoke all on app.staff_daily_digest_prepared from public,anon,authenticated;

-- Privado: fecha explícita para cron, alcance basado en membresías y asignaciones reales.
create function app.staff_daily_digest_data(p_user uuid,p_day date) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare v jsonb; v_super boolean;
begin
 if p_user is null or not exists (
  select 1 from public.profiles p join public.organization_users ou on ou.user_id=p.id
   join public.organizations o on o.id=ou.organization_id and o.kind='operator'
  where p.id=p_user and p.is_active and not p.must_change_password and ou.is_active
   and ou.role_code in ('super_admin','admin','operations','billing')
 ) then raise exception 'Resumen disponible solo para personal autorizado de la bandeja.' using errcode='42501';end if;
 select exists(select 1 from public.organization_users ou join public.organizations o on o.id=ou.organization_id and o.kind='operator'
  where ou.user_id=p_user and ou.is_active and ou.role_code in ('super_admin','admin','operations')) into v_super;
 with visible as (
  select t.* from app.inbox_tasks(p_day) t
  where t.organization_id in (select id from public.sofa_real_client_organizations)
   and exists (
    select 1 from public.organization_users ou join public.organizations o on o.id=ou.organization_id and o.kind='operator'
    where ou.user_id=p_user and ou.is_active and ou.organization_id=t.operator_id
     and ou.role_code in ('super_admin','admin','operations','billing')
     and (ou.role_code in ('super_admin','admin') or exists(select 1 from public.staff_client_access a where a.user_id=p_user and a.client_org_id=t.organization_id))
     and (ou.role_code in ('super_admin','admin','operations') or t.assignee_id=p_user)
   )
 ), types as (
  select code,label,ord from app.inbox_types()
 )
 select jsonb_build_object('date',p_day,'timezone','America/Santo_Domingo','scope',case when v_super then 'equipo_visible' else 'asignadas' end,
  'totals',(select jsonb_build_object('total',count(*),'overdue',count(*) filter(where days_late>0),'high',count(*) filter(where priority='alta'),'unassigned',count(*) filter(where assignee_id is null)) from visible),
  'counts',(select jsonb_agg(jsonb_build_object('type',ty.code,'total',coalesce(v.n,0),'overdue',coalesce(v.late,0)) order by ty.ord)
    from types ty left join(select task_type,count(*) n,count(*) filter(where days_late>0) late from visible group by task_type) v on v.task_type=ty.code)
 ) into v;
 return v;
end $fn$;
revoke all on function app.staff_daily_digest_data(uuid,date) from public,anon,authenticated;

create function app.my_daily_digest_settings() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare p app.staff_daily_digest_preferences;v_phone text;v_prepared timestamptz;
begin
 if auth.uid() is null or app.inbox_role() is null then raise exception 'Sin acceso al resumen de la bandeja.' using errcode='42501';end if;
 select * into p from app.staff_daily_digest_preferences where user_id=auth.uid();
 if found then v_phone:=p.phone;else select nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),'') into v_phone from public.profiles where id=auth.uid();end if;
 if length(v_phone)=10 then v_phone:='1'||v_phone;end if;
 select prepared_at into v_prepared from app.staff_daily_digest_prepared where user_id=auth.uid() and local_date=(now() at time zone 'America/Santo_Domingo')::date;
 return jsonb_build_object('phone',v_phone,'local_time',to_char(coalesce(p.local_time,'07:00'::time),'HH24:MI'),'timezone','America/Santo_Domingo',
  'preparation_enabled',coalesce(p.preparation_enabled,false),'automatic_sending_enabled',false,'provider_status','pending_business_connection','prepared_at',v_prepared);
end $fn$;
revoke all on function app.my_daily_digest_settings() from public,anon;
grant execute on function app.my_daily_digest_settings() to authenticated;
create function public.my_daily_digest_settings() returns jsonb language sql security invoker set search_path='' as $$select app.my_daily_digest_settings();$$;
revoke all on function public.my_daily_digest_settings() from public,anon;
grant execute on function public.my_daily_digest_settings() to authenticated;

create function app.set_daily_digest_settings(p_phone text,p_local_time text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare v_phone text:=nullif(regexp_replace(coalesce(p_phone,''),'[^0-9]','','g'),'');v_time time;
begin
 if auth.uid() is null or app.inbox_role() is null then raise exception 'Sin permiso para configurar este resumen.' using errcode='42501';end if;
 if length(v_phone)=10 then v_phone:='1'||v_phone;end if;
 if v_phone is not null and v_phone !~ '^[1-9][0-9]{10,14}$' then raise exception 'Indique un teléfono válido con código de país.' using errcode='22023';end if;
 if coalesce(p_local_time,'') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Indique una hora válida.' using errcode='22023';end if;
 v_time:=p_local_time::time;
 insert into app.staff_daily_digest_preferences(user_id,phone,local_time,updated_by)
  values(auth.uid(),v_phone,v_time,auth.uid())
 on conflict(user_id) do update set phone=excluded.phone,local_time=excluded.local_time,updated_at=now(),updated_by=auth.uid();
 -- No cambia preparación, no habilita un proveedor, no manda ni marca enviado.
 return app.my_daily_digest_settings();
end $fn$;
revoke all on function app.set_daily_digest_settings(text,text) from public,anon;
grant execute on function app.set_daily_digest_settings(text,text) to authenticated;
create function public.set_daily_digest_settings(p_phone text,p_local_time text) returns jsonb language sql security invoker set search_path='' as $$select app.set_daily_digest_settings(p_phone,p_local_time);$$;
revoke all on function public.set_daily_digest_settings(text,text) from public,anon;
grant execute on function public.set_daily_digest_settings(text,text) to authenticated;

create function app.my_daily_digest_preview() returns jsonb language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or app.inbox_role() is null then raise exception 'Sin acceso al resumen de la bandeja.' using errcode='42501';end if;
 return app.staff_daily_digest_data(auth.uid(),(now() at time zone 'America/Santo_Domingo')::date);
end $fn$;
revoke all on function app.my_daily_digest_preview() from public,anon;
grant execute on function app.my_daily_digest_preview() to authenticated;
create function public.my_daily_digest_preview() returns jsonb language sql security invoker set search_path='' as $$select app.my_daily_digest_preview();$$;
revoke all on function public.my_daily_digest_preview() from public,anon;
grant execute on function public.my_daily_digest_preview() to authenticated;

-- Cron interno: solo prepara una instantánea y notificación interna. Jamás una llamada HTTP.
create function app.prepare_staff_daily_digests(p_now timestamptz default now()) returns integer
language plpgsql security definer set search_path='' as $fn$
declare p record;v_day date:=(p_now at time zone 'America/Santo_Domingo')::date;v_time time:=(p_now at time zone 'America/Santo_Domingo')::time;v_data jsonb;v_n integer;v_total integer:=0;
begin
 for p in select pref.* from app.staff_daily_digest_preferences pref join public.profiles pr on pr.id=pref.user_id
  where pref.preparation_enabled and pref.local_time<=v_time and pr.is_active and not pr.must_change_password
   and exists(select 1 from public.organization_users ou join public.organizations o on o.id=ou.organization_id and o.kind='operator'
    where ou.user_id=pref.user_id and ou.is_active and ou.role_code in ('super_admin','admin','operations','billing'))
 loop
  -- Evitar preparar o notificar por duplicado si dos ejecuciones se solapan.
  if exists(select 1 from app.staff_daily_digest_prepared where user_id=p.user_id and local_date=v_day) then continue;end if;
  v_data:=app.staff_daily_digest_data(p.user_id,v_day);
  insert into app.staff_daily_digest_prepared(user_id,local_date,summary,prepared_at) values(p.user_id,v_day,v_data,p_now) on conflict do nothing;
  get diagnostics v_n=row_count;
  if v_n=1 then
   insert into public.notifications(user_id,title,body,link)
    values(p.user_id,'Resumen diario de pendientes preparado',format('%s pendientes · %s vencidos. Envío automático por WhatsApp pendiente de conectar WhatsApp Business.',v_data#>>'{totals,total}',v_data#>>'{totals,overdue}'),'#/mi-bandeja');
   v_total:=v_total+1;
  end if;
 end loop;
 return v_total;
end $fn$;
revoke all on function app.prepare_staff_daily_digests(timestamptz) from public,anon,authenticated;
notify pgrst,'reload schema';
