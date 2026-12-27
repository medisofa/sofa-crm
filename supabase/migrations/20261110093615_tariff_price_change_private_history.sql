-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110093615  name: tariff_price_change_private_history

-- Historial privado de ajustes: nunca sustituye importes de reclamaciones.
create table app.tariff_price_changes(
 id uuid primary key default gen_random_uuid(),old_tariff_id uuid not null references public.tariffs(id),new_tariff_id uuid not null references public.tariffs(id),
 effective_on date not null,old_amount numeric not null,new_amount numeric not null,currency text not null,reason text not null,changed_by uuid references public.profiles(id),created_at timestamptz not null default now()
);
alter table app.tariff_price_changes enable row level security;
revoke all on app.tariff_price_changes from public,anon,authenticated;
create function app.change_tariff_price_core(p_tariff uuid,p_amount numeric,p_effective date,p_reason text,p_actor uuid)
returns uuid language plpgsql security invoker set search_path='' as $f$
declare t public.tariffs;v_id uuid;v_end date;v_today date:=(now() at time zone 'America/Santo_Domingo')::date;
begin
 if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'Indique un precio mayor que cero, con un máximo de dos decimales.' using errcode='22023';end if;
 if p_effective is null or p_effective<v_today then raise exception 'La fecha del nuevo precio debe ser hoy o posterior.' using errcode='22023';end if;
 if length(trim(coalesce(p_reason,''))) not between 10 and 1000 then raise exception 'Indique un motivo de entre 10 y 1000 caracteres.' using errcode='22023';end if;
 select * into t from public.tariffs where id=p_tariff for update;
 if t.id is null or t.status<>'vigente' or not(t.valid_during @> p_effective) then raise exception 'La tarifa seleccionada no está vigente en esa fecha. Actualice la lista y seleccione la tarifa correspondiente.' using errcode='23514';end if;
 if t.amount=p_amount then return t.id;end if;
 if p_effective<=lower(t.valid_during) then raise exception 'Para conservar el historial, el nuevo precio debe iniciar después de la fecha de inicio de la tarifa actual.' using errcode='23514';end if;
 if exists(select 1 from public.service_lines l where l.tariff_id=t.id and l.service_date>=p_effective) then raise exception 'Existen reclamaciones que ya usan esta tarifa en esa fecha o después. Elija una fecha posterior para conservarlas.' using errcode='23514';end if;
 v_end:=upper(t.valid_during);
 update public.tariffs set valid_during=daterange(lower(t.valid_during),p_effective,'[)'),updated_by=p_actor where id=t.id;
 insert into public.tariffs(ars_id,plan_id,organization_id,provider_id,procedure_id,amount,valid_during,source,currency,status,contract_ref,ars_service_code,notes,created_by,updated_by)
 values(t.ars_id,t.plan_id,t.organization_id,t.provider_id,t.procedure_id,p_amount,daterange(p_effective,v_end,'[)'), 'Cambio de precio',t.currency,t.status,t.contract_ref,t.ars_service_code,'Cambio de precio: '||trim(p_reason),p_actor,p_actor)
 returning id into v_id;
 insert into app.tariff_price_changes(old_tariff_id,new_tariff_id,effective_on,old_amount,new_amount,currency,reason,changed_by)
 values(t.id,v_id,p_effective,t.amount,p_amount,t.currency,trim(p_reason),p_actor);
 return v_id;
end $f$;
revoke all on function app.change_tariff_price_core(uuid,numeric,date,text,uuid) from public,anon,authenticated;
