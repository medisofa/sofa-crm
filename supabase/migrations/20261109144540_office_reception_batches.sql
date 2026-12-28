-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109144540  name: office_reception_batches

-- Recepción física en oficina: cantidades declaradas, sin crear cartera ni reclamaciones.
create sequence public.office_reception_number;
create table public.office_receptions (
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  provider_id uuid references public.providers(id),
  folio text not null unique default ('ROF-' || to_char(now() at time zone 'America/Santo_Domingo','YYYY') || '-' || lpad(nextval('public.office_reception_number')::text,6,'0')),
  received_on date not null,
  service_period date,
  delivered_by text not null check(length(trim(delivered_by)) between 1 and 160),
  received_by_label text not null check(length(trim(received_by_label)) between 1 and 160),
  notes text not null default '' check(length(notes)<=2000),
  status text not null default 'recibida' check(status in ('recibida','anulada')),
  cancelled_reason text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  request_hash text not null
);
create index office_receptions_org_date on public.office_receptions(organization_id,received_on desc,id);
create index office_receptions_provider on public.office_receptions(provider_id);
create index office_receptions_creator on public.office_receptions(created_by);
create table public.office_reception_lines (
  id uuid primary key default gen_random_uuid(),
  reception_id uuid not null references public.office_receptions(id),
  ars_id uuid not null references public.ars(id),
  service_label text not null check(length(trim(service_label)) between 2 and 160),
  declared_count integer not null check(declared_count between 1 and 100000),
  declared_amount numeric(14,2) not null check(declared_amount>=0 and declared_amount<1000000000000)
);
create index office_reception_lines_header on public.office_reception_lines(reception_id);
create index office_reception_lines_ars on public.office_reception_lines(ars_id);
create table public.office_reception_claims (
  service_line_id uuid primary key references public.service_lines(id),
  reception_line_id uuid not null references public.office_reception_lines(id),
  linked_by uuid not null references auth.users(id),
  linked_at timestamptz not null default now()
);
create index office_reception_claims_item on public.office_reception_claims(reception_line_id);
create index office_reception_claims_actor on public.office_reception_claims(linked_by);
alter table public.office_receptions enable row level security;
alter table public.office_reception_lines enable row level security;
alter table public.office_reception_claims enable row level security;
create policy office_receptions_read on public.office_receptions for select to authenticated
  using(app.can(organization_id,array['super_admin','admin','operations','billing','assistant','auditor','client']));
create policy office_reception_lines_read on public.office_reception_lines for select to authenticated
  using(exists(select 1 from public.office_receptions r where r.id=reception_id));
create policy office_reception_claims_read on public.office_reception_claims for select to authenticated
  using(exists(select 1 from public.office_reception_lines l where l.id=reception_line_id));
revoke all on public.office_receptions,public.office_reception_lines,public.office_reception_claims from anon,authenticated;
grant select on public.office_receptions,public.office_reception_lines,public.office_reception_claims to authenticated;

create function app.office_reception_create(p_id uuid,p_payload jsonb) returns uuid
language plpgsql security definer set search_path='' as $fn$
declare
  v_org uuid:=(p_payload->>'organization_id')::uuid;
  v_provider uuid:=nullif(p_payload->>'provider_id','')::uuid;
  v_day date:=(p_payload->>'received_on')::date;
  v_existing public.office_receptions;
  v_line jsonb;
begin
  if auth.uid() is null or not app.can(v_org,array['super_admin','admin','operations','billing','assistant']) then
    raise exception 'Sin permiso para recibir lotes de este cliente.' using errcode='42501';
  end if;
  if not exists(select 1 from public.organizations where id=v_org and kind='client') then
    raise exception 'Seleccione un cliente válido.' using errcode='22023';
  end if;
  if p_id is null then raise exception 'Falta el identificador de recepción.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
  select * into v_existing from public.office_receptions where id=p_id;
  if found then
    if v_existing.created_by=auth.uid() and v_existing.organization_id=v_org and v_existing.request_hash=md5(p_payload::text) then return p_id; end if;
    raise exception 'La recepción ya existe. Abra el registro antes de volver a guardar.' using errcode='23505';
  end if;
  if v_day is null or v_day>(now() at time zone 'America/Santo_Domingo')::date then
    raise exception 'Indique una fecha de recepción válida, sin fechas futuras.' using errcode='22023';
  end if;
  if v_provider is not null and not exists(select 1 from public.providers where id=v_provider and organization_id=v_org and is_active) then
    raise exception 'El médico no pertenece al cliente seleccionado.' using errcode='22023';
  end if;
  if jsonb_typeof(p_payload->'lines') is distinct from 'array' then raise exception 'Agregue el detalle recibido.' using errcode='22023'; end if;
  if jsonb_array_length(p_payload->'lines') not between 1 and 100 then raise exception 'Agregue entre 1 y 100 líneas.' using errcode='22023'; end if;
  insert into public.office_receptions(id,organization_id,provider_id,received_on,service_period,delivered_by,received_by_label,notes,created_by,request_hash)
  values(p_id,v_org,v_provider,v_day,nullif(p_payload->>'service_period','')::date,trim(p_payload->>'delivered_by'),trim(p_payload->>'received_by_label'),coalesce(trim(p_payload->>'notes'),''),auth.uid(),md5(p_payload::text));
  for v_line in select value from jsonb_array_elements(p_payload->'lines') loop
    if not exists(select 1 from public.ars where id=(v_line->>'ars_id')::uuid and is_active) then
      raise exception 'Seleccione una ARS activa en cada línea.' using errcode='22023';
    end if;
    insert into public.office_reception_lines(reception_id,ars_id,service_label,declared_count,declared_amount)
    values(p_id,(v_line->>'ars_id')::uuid,trim(v_line->>'service_label'),(v_line->>'declared_count')::integer,(v_line->>'declared_amount')::numeric);
  end loop;
  insert into public.audit_log(user_id,organization_id,table_name,record_id,operation,new_values)
  values(auth.uid(),v_org,'office_receptions',p_id::text,'RECEPCION_OFICINA',jsonb_build_object('folio',(select folio from public.office_receptions where id=p_id)));
  return p_id;
end $fn$;

create function app.office_reception_assign(p_item uuid,p_claim uuid,p_remove boolean default false) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare v_item public.office_reception_lines; v_header public.office_receptions; v_claim public.service_lines; v_sub public.submissions;
begin
  select * into v_item from public.office_reception_lines where id=p_item;
  select * into v_header from public.office_receptions where id=v_item.reception_id for update;
  if auth.uid() is null or not app.can(v_header.organization_id,array['super_admin','admin','operations','billing','assistant']) then
    raise exception 'Sin permiso para conciliar esta recepción.' using errcode='42501';
  end if;
  if v_header.status<>'recibida' then raise exception 'La recepción está anulada.' using errcode='22023'; end if;
  select * into v_claim from public.service_lines where id=p_claim for update;
  select * into v_sub from public.submissions where id=v_claim.submission_id;
  if v_claim.id is null or v_claim.organization_id<>v_header.organization_id or v_sub.ars_id is distinct from v_item.ars_id
     or (v_header.provider_id is not null and v_sub.provider_id is distinct from v_header.provider_id) then
    raise exception 'La reclamación debe pertenecer al mismo cliente, médico y ARS de la recepción.' using errcode='22023';
  end if;
  if p_remove then
    delete from public.office_reception_claims where service_line_id=p_claim and reception_line_id=p_item;
    if not found then return false; end if;
  else
    if exists(select 1 from public.office_reception_claims where service_line_id=p_claim and reception_line_id=p_item) then return true; end if;
    if exists(select 1 from public.office_reception_claims where service_line_id=p_claim) then
      raise exception 'Esta reclamación ya está vinculada a otra línea o recepción.' using errcode='23505';
    end if;
    insert into public.office_reception_claims(service_line_id,reception_line_id,linked_by) values(p_claim,p_item,auth.uid());
  end if;
  insert into public.audit_log(user_id,organization_id,table_name,record_id,operation,new_values)
  values(auth.uid(),v_header.organization_id,'office_receptions',v_header.id::text,'CONCILIACION_RECEPCION',jsonb_build_object('claim_id',p_claim,'line_id',p_item,'removed',p_remove));
  return true;
end $fn$;

create function app.office_reception_cancel(p_id uuid,p_reason text) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare r public.office_receptions;
begin
  select * into r from public.office_receptions where id=p_id for update;
  if auth.uid() is null or not app.can(r.organization_id,array['super_admin','admin','operations','billing','assistant']) then
    raise exception 'Sin permiso para anular esta recepción.' using errcode='42501'; end if;
  if length(trim(coalesce(p_reason,'')))<5 then raise exception 'Justifique la anulación (mínimo 5 caracteres).' using errcode='22023'; end if;
  update public.office_receptions set status='anulada',cancelled_reason=trim(p_reason) where id=p_id;
  delete from public.office_reception_claims where reception_line_id in(select id from public.office_reception_lines where reception_id=p_id);
  insert into public.audit_log(user_id,organization_id,table_name,record_id,operation,new_values)
  values(auth.uid(),r.organization_id,'office_receptions',p_id::text,'ANULACION_RECEPCION',jsonb_build_object('reason',trim(p_reason)));
  return true;
end $fn$;

create function public.office_reception_create(p_id uuid,p_payload jsonb) returns uuid
language sql security invoker set search_path='' as $$ select app.office_reception_create(p_id,p_payload); $$;
create function public.office_reception_assign(p_item uuid,p_claim uuid,p_remove boolean default false) returns boolean
language sql security invoker set search_path='' as $$ select app.office_reception_assign(p_item,p_claim,p_remove); $$;
create function public.office_reception_cancel(p_id uuid,p_reason text) returns boolean
language sql security invoker set search_path='' as $$ select app.office_reception_cancel(p_id,p_reason); $$;
revoke all on function app.office_reception_create(uuid,jsonb),app.office_reception_assign(uuid,uuid,boolean),app.office_reception_cancel(uuid,text),public.office_reception_create(uuid,jsonb),public.office_reception_assign(uuid,uuid,boolean),public.office_reception_cancel(uuid,text) from public,anon;
grant execute on function app.office_reception_create(uuid,jsonb),app.office_reception_assign(uuid,uuid,boolean),app.office_reception_cancel(uuid,text),public.office_reception_create(uuid,jsonb),public.office_reception_assign(uuid,uuid,boolean),public.office_reception_cancel(uuid,text) to authenticated;

-- Evidencia privada; solo permite rutas de una recepción real del mismo cliente.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('office-receptions','office-receptions',false,10485760,array['application/pdf','image/jpeg','image/png','image/webp']);
create function app.office_reception_file_ok(p_path text,p_write boolean default false) returns boolean
language sql stable security invoker set search_path='' as $$
  select exists(select 1 from public.office_receptions r
    where r.id=app.try_uuid(split_part(p_path,'/',2)) and r.organization_id=app.try_uuid(split_part(p_path,'/',1))
      and (not p_write or (r.status='recibida' and app.can(r.organization_id,array['super_admin','admin','operations','billing','assistant']))));
$$;
revoke all on function app.office_reception_file_ok(text,boolean) from public,anon;
grant execute on function app.office_reception_file_ok(text,boolean) to authenticated;
create policy office_reception_files_read on storage.objects for select to authenticated
  using(bucket_id='office-receptions' and app.office_reception_file_ok(name,false));
create policy office_reception_files_insert on storage.objects for insert to authenticated
  with check(bucket_id='office-receptions' and app.office_reception_file_ok(name,true));
notify pgrst,'reload schema';
