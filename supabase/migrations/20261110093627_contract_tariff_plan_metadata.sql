-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110093627  name: contract_tariff_plan_metadata

create or replace view public.v_contract_tariffs with(security_invoker=true) as
select t.id,t.organization_id,o.legal_name as client_name,t.provider_id,pr.full_name as provider_name,t.ars_id,a.name as ars_name,t.procedure_id,p.internal_code,p.description as service_name,p.service_type_code,
 (select string_agg(c.code,' · ') from public.procedure_codes c where c.procedure_id=p.id and c.code_system='SIMON') as simon,
 (select string_agg(c.code,' · ') from public.procedure_codes c where c.procedure_id=p.id and c.code_system='CUPS') as cups,
 t.amount,t.currency,lower(t.valid_during) as valid_from,upper(t.valid_during)-1 as valid_to,t.valid_during @> current_date as is_current,t.status,t.contract_ref,t.ars_service_code,t.notes,t.source,t.created_at,t.created_by,t.updated_at,t.updated_by,
 (select count(*) from public.service_lines l where l.tariff_id=t.id) as claims,t.plan_id,ap.name as plan_name
from public.tariffs t join public.providers pr on pr.id=t.provider_id left join public.organizations o on o.id=t.organization_id join public.ars a on a.id=t.ars_id join public.procedures p on p.id=t.procedure_id left join public.ars_plans ap on ap.id=t.plan_id
where t.provider_id is not null;
notify pgrst,'reload schema';
