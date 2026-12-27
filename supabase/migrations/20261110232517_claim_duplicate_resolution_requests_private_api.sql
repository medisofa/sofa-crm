-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110232517  name: claim_duplicate_resolution_requests_private_api

-- Private deployment artifact. Do not publish business SQL in the public repository.
create table if not exists app.claim_duplicate_resolution_requests (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 line_a uuid not null, line_b uuid not null,
 keep_line uuid not null, exclude_line uuid not null,
 submission_id uuid not null,
 reason text not null check(length(btrim(reason)) between 10 and 1000),
 status text not null default 'pendiente' check(status='pendiente'),
 created_by uuid not null, created_at timestamptz not null default now(),
 constraint duplicate_request_order check(line_a<line_b),
 constraint duplicate_request_selection check(keep_line<>exclude_line and keep_line in(line_a,line_b) and exclude_line in(line_a,line_b)),
 constraint duplicate_request_pair unique(line_a,line_b)
);
alter table app.claim_duplicate_resolution_requests enable row level security;
revoke all on app.claim_duplicate_resolution_requests from public,anon,authenticated;

create or replace function app.request_claim_duplicate_exclusion(p_line_a uuid,p_line_b uuid,p_keep_line uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare v_org uuid;v_other uuid;v_submission uuid;v_submission_status text;v_status text;v_row app.claim_duplicate_resolution_requests;v_candidate record;v_a uuid:=least(p_line_a,p_line_b);v_b uuid:=greatest(p_line_a,p_line_b);
begin
 if auth.uid() is null or not app.is_active_user() or exists(select 1 from public.support_view_active()) then
  raise exception 'Inicie sesión con un perfil autorizado y salga del modo soporte.' using errcode='42501';end if;
 if p_line_a is null or p_line_b is null or p_line_a=p_line_b or p_keep_line is null or p_keep_line not in(p_line_a,p_line_b) then
  raise exception 'Seleccione dos reclamaciones distintas y cuál se conserva.' using errcode='22023';end if;
 if length(btrim(coalesce(p_reason,''))) not between 10 and 1000 then
  raise exception 'Indique motivo y evidencia de entre 10 y 1000 caracteres.' using errcode='22023';end if;
 v_other:=case when p_keep_line=p_line_a then p_line_b else p_line_a end;
 select a.organization_id,b.submission_id,sb.status,b.claim_status into v_org,v_submission,v_submission_status,v_status
 from public.service_lines a join public.submissions sa on sa.id=a.submission_id
 join public.service_lines b on b.id=v_other and b.organization_id=a.organization_id
 join public.submissions sb on sb.id=b.submission_id and sb.ars_id=sa.ars_id
 where a.id=p_keep_line;
 if v_org is null or not app.can(v_org,array['super_admin','admin','operations','billing']) then
  raise exception 'Reclamaciones no disponibles o sin permiso para gestionar este par.' using errcode='42501';end if;
 select * into v_candidate from public.claim_duplicate_candidates(array[p_keep_line],null) where line_id=p_keep_line and other_line_id=v_other limit 1;
 if v_candidate.line_id is null or not v_candidate.blocks_radicacion or v_candidate.review_decision is distinct from 'duplicado_confirmado' then
  raise exception 'Compruebe el par y registre primero la decisión Duplicado confirmado.' using errcode='22023';end if;
 if v_submission_status<>'borrador' or v_status not in('pendiente_configuracion','capturada','pendiente_retiro','retirada','en_validacion','con_inconsistencia','validada','lista_para_radicar') then
  raise exception 'La reclamación propuesta debe pertenecer a un lote en borrador y no haber sido radicada.' using errcode='22023';end if;
 insert into app.claim_duplicate_resolution_requests(organization_id,line_a,line_b,keep_line,exclude_line,submission_id,reason,created_by)
 values(v_org,v_a,v_b,p_keep_line,v_other,v_submission,btrim(p_reason),auth.uid())
 on conflict(line_a,line_b) do nothing returning * into v_row;
 if v_row.id is null then
  select * into v_row from app.claim_duplicate_resolution_requests where line_a=v_a and line_b=v_b;
  if v_row.keep_line<>p_keep_line then raise exception 'Ya existe una solicitud para este par con otra selección. Consulte la solicitud registrada.' using errcode='22023';end if;
 else
  insert into public.audit_log(user_id,organization_id,table_name,record_id,operation,new_values)
  values(auth.uid(),v_org,'claim_duplicate_resolution_requests',v_row.id::text,'SOLICITUD_EXCLUSION_DUPLICADO',
   jsonb_build_object('line_a',v_a,'line_b',v_b,'keep_line',p_keep_line,'exclude_line',v_other,'reason',btrim(p_reason),'status','pendiente'));
 end if;
 return jsonb_build_object('id',v_row.id,'line_a',v_row.line_a,'line_b',v_row.line_b,'keep_line',v_row.keep_line,'exclude_line',v_row.exclude_line,'submission_id',v_row.submission_id,'reason',v_row.reason,'created_at',v_row.created_at,'status',v_row.status);
end $fn$;
revoke all on function app.request_claim_duplicate_exclusion(uuid,uuid,uuid,text) from public,anon;
grant execute on function app.request_claim_duplicate_exclusion(uuid,uuid,uuid,text) to authenticated;

create or replace function app.list_claim_duplicate_resolution_requests(p_line_a uuid,p_line_b uuid)
returns table(id uuid,line_a uuid,line_b uuid,keep_line uuid,exclude_line uuid,submission_id uuid,reason text,created_at timestamptz,status text)
language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicie sesión para consultar la solicitud.' using errcode='42501';end if;
 return query select r.id,r.line_a,r.line_b,r.keep_line,r.exclude_line,r.submission_id,r.reason,r.created_at,r.status
 from app.claim_duplicate_resolution_requests r
 where r.line_a=least(p_line_a,p_line_b) and r.line_b=greatest(p_line_a,p_line_b)
 and app.can(r.organization_id,array['super_admin','admin','operations','billing']);
end $fn$;
revoke all on function app.list_claim_duplicate_resolution_requests(uuid,uuid) from public,anon;
grant execute on function app.list_claim_duplicate_resolution_requests(uuid,uuid) to authenticated;

create or replace function public.request_claim_duplicate_exclusion(p_line_a uuid,p_line_b uuid,p_keep_line uuid,p_reason text)
returns jsonb language sql security invoker set search_path='' as $fn$select app.request_claim_duplicate_exclusion(p_line_a,p_line_b,p_keep_line,p_reason);$fn$;
revoke all on function public.request_claim_duplicate_exclusion(uuid,uuid,uuid,text) from public,anon;
grant execute on function public.request_claim_duplicate_exclusion(uuid,uuid,uuid,text) to authenticated;
create or replace function public.list_claim_duplicate_resolution_requests(p_line_a uuid,p_line_b uuid)
returns table(id uuid,line_a uuid,line_b uuid,keep_line uuid,exclude_line uuid,submission_id uuid,reason text,created_at timestamptz,status text)
language sql stable security invoker set search_path='' as $fn$select * from app.list_claim_duplicate_resolution_requests(p_line_a,p_line_b);$fn$;
revoke all on function public.list_claim_duplicate_resolution_requests(uuid,uuid) from public,anon;
grant execute on function public.list_claim_duplicate_resolution_requests(uuid,uuid) to authenticated;
