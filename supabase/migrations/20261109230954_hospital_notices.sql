-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230954  name: hospital_notices

-- Aviso interno una vez por reporte/estado, en la misma transacción del envío.
create table app.hospital_report_notices(report_id uuid not null references public.hospital_reports(id) on delete cascade,status text not null check(status='enviado'),created_at timestamptz not null default now(),primary key(report_id,status));
alter table app.hospital_report_notices enable row level security;
revoke all on app.hospital_report_notices from public,anon,authenticated;
create function app.hospital_report_notify_staff() returns trigger language plpgsql security definer set search_path='' as $f$
declare v_org uuid;v_operator uuid;v_insert uuid;
begin
 insert into app.hospital_report_notices(report_id,status) values(new.id,'enviado') on conflict do nothing returning report_id into v_insert;
 if v_insert is null then return new;end if;
 select hc.organization_id,o.operator_id into v_org,v_operator from public.health_centers hc join public.organizations o on o.id=hc.organization_id where hc.id=new.center_id;
 insert into public.notifications(user_id,title,body,link)
 select distinct ou.user_id,'Reporte de hospitalización recibido','Hay un reporte enviado para revisar en Hospitalización.','#/hospitalizacion/'||new.id::text
 from public.organization_users ou join public.profiles p on p.id=ou.user_id and p.is_active and not p.must_change_password
 where ou.organization_id=v_operator and ou.is_active and ou.role_code in('super_admin','admin','operations','billing')
 and (ou.role_code in('super_admin','admin') or exists(select 1 from public.staff_client_access sc where sc.user_id=ou.user_id and sc.client_org_id=v_org));
 return new;
end $f$;
revoke all on function app.hospital_report_notify_staff() from public,anon,authenticated;
create trigger hospital_report_staff_notice after update of status on public.hospital_reports for each row when(new.status='enviado' and old.status is distinct from new.status) execute function app.hospital_report_notify_staff();


notify pgrst,'reload schema';
