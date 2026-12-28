-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110232826  name: claim_duplicate_request_status_batch

create or replace function app.claim_duplicate_resolution_request_statuses(p_ids uuid[])
returns table(line_a uuid,line_b uuid,status text)
language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicie sesión para consultar solicitudes.' using errcode='42501';end if;
 if p_ids is null or cardinality(p_ids)=0 then return;end if;
 return query select r.line_a,r.line_b,r.status from app.claim_duplicate_resolution_requests r
 where r.line_a=any(p_ids) and r.line_b=any(p_ids)
 and app.can(r.organization_id,array['super_admin','admin','operations','billing']);
end $fn$;
revoke all on function app.claim_duplicate_resolution_request_statuses(uuid[]) from public,anon;
grant execute on function app.claim_duplicate_resolution_request_statuses(uuid[]) to authenticated;
create or replace function public.claim_duplicate_resolution_request_statuses(p_ids uuid[])
returns table(line_a uuid,line_b uuid,status text)
language sql stable security invoker set search_path='' as $fn$select * from app.claim_duplicate_resolution_request_statuses(p_ids);$fn$;
revoke all on function public.claim_duplicate_resolution_request_statuses(uuid[]) from public,anon;
grant execute on function public.claim_duplicate_resolution_request_statuses(uuid[]) to authenticated;
