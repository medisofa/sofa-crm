-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261111075343  name: operational_workspace_read_models

create or replace function app.claim_authorization_history(p_line uuid)
returns table(changed_at timestamptz,actor_name text,old_number text,new_number text,reason text)
language plpgsql stable security definer set search_path='' as $fn$
declare v_org uuid;
begin
 if auth.uid() is null or not app.is_active_user() or exists(select 1 from public.support_view_active()) then
  raise exception 'Consulte el historial con un perfil administrativo fuera del modo soporte.' using errcode='42501';end if;
 select l.organization_id into v_org from public.service_lines l where l.id=p_line;
 if v_org is null or not app.can(v_org,array['super_admin','admin']) then
  raise exception 'Reclamación no disponible o sin permiso para consultar su historial.' using errcode='42501';end if;
 return query select a.occurred_at,coalesce(p.full_name,'Usuario'),a.old_values->>'authorization_number',a.new_values->>'authorization_number',a.new_values->>'reason'
 from public.audit_log a left join public.profiles p on p.id=a.user_id
 where a.organization_id=v_org and a.table_name='service_lines' and a.record_id=p_line::text and a.operation='CORRECCION_AUTORIZACION_ADMIN'
 order by a.occurred_at desc,a.id desc limit 100;
end $fn$;
revoke all on function app.claim_authorization_history(uuid) from public,anon;
grant execute on function app.claim_authorization_history(uuid) to authenticated;
create or replace function public.claim_authorization_history(p_line uuid)
returns table(changed_at timestamptz,actor_name text,old_number text,new_number text,reason text)
language sql stable security invoker set search_path='' as $fn$select * from app.claim_authorization_history(p_line);$fn$;
revoke all on function public.claim_authorization_history(uuid) from public,anon;
grant execute on function public.claim_authorization_history(uuid) to authenticated;

create or replace function app.bank_workspace_claims(p_org uuid,p_payment uuid default null,p_search text default null)
returns table(line_id uuid,folio text,submission_id uuid,submission_folio text,authorization_number text,service_name text,claimed numeric,applied numeric,balance numeric)
language plpgsql stable security definer set search_path='' as $fn$
declare v_q text:=nullif(btrim(p_search),'');
begin
 if auth.uid() is null or not app.is_active_user() then raise exception 'Inicie sesión para consultar la conciliación.' using errcode='42501';end if;
 perform app.bank_require(p_org,false);
 if p_payment is not null and not exists(select 1 from public.payments p where p.id=p_payment and p.organization_id=p_org) then
  raise exception 'Pago no disponible en el cliente seleccionado.' using errcode='42501';end if;
 if v_q is not null and length(v_q) not between 3 and 100 then raise exception 'Busque al menos tres caracteres de la autorización o el folio (máximo 100).' using errcode='22023';end if;
 if p_payment is null and v_q is null then return;end if;
 return query
 select c.id,c.folio,c.submission_id,c.submission_folio,c.authorization_number,c.service_name,c.claimed::numeric,
 coalesce((select sum(pl.amount) from public.payment_line_allocations pl where pl.service_line_id=c.id and pl.organization_id=p_org and pl.superseded_at is null and (p_payment is null or pl.payment_id=p_payment)),0)::numeric,
 c.balance::numeric
 from public.v_claims c
 where c.organization_id=p_org
 and (p_payment is null or exists(select 1 from public.payment_line_allocations pl where pl.service_line_id=c.id and pl.organization_id=p_org and pl.payment_id=p_payment and pl.superseded_at is null))
 and (v_q is null or position(lower(v_q) in lower(coalesce(c.authorization_number,'')))>0 or position(lower(v_q) in lower(coalesce(c.folio,'')))>0)
 order by c.service_date desc,c.folio limit 100;
end $fn$;
revoke all on function app.bank_workspace_claims(uuid,uuid,text) from public,anon;
grant execute on function app.bank_workspace_claims(uuid,uuid,text) to authenticated;
create or replace function public.bank_workspace_claims(p_org uuid,p_payment uuid default null,p_search text default null)
returns table(line_id uuid,folio text,submission_id uuid,submission_folio text,authorization_number text,service_name text,claimed numeric,applied numeric,balance numeric)
language sql stable security invoker set search_path='' as $fn$select * from app.bank_workspace_claims(p_org,p_payment,p_search);$fn$;
revoke all on function public.bank_workspace_claims(uuid,uuid,text) from public,anon;
grant execute on function public.bank_workspace_claims(uuid,uuid,text) to authenticated;
