-- MODEL ONLY: not the production schema, real policies, JWT verification or a migration.
-- Run only in a disposable, network-isolated DB named sofa_clinical_synthetic.
-- All objects and data are rolled back. Identifiers are intentionally synthetic.
\set ON_ERROR_STOP on
begin;
do $$ begin
  if current_database() <> 'sofa_clinical_synthetic' or inet_server_addr() is not null then
    raise exception 'Run only in the isolated synthetic database over a local socket';
  end if;
end $$;
create schema sofa_synthetic_clinical;
create table sofa_synthetic_clinical.appointments (
  id integer primary key, org_id text not null, provider_id text not null,
  clinical_json jsonb not null
);
insert into sofa_synthetic_clinical.appointments values
  (1, 'A', 'doctor-a', '{"synthetic":true}'),
  (2, 'B', 'doctor-b', '{"synthetic":true}');
alter table sofa_synthetic_clinical.appointments enable row level security;
create policy appointment_admin on sofa_synthetic_clinical.appointments for select to authenticated
using (org_id = current_setting('sofa_test.org', true));
grant usage on schema sofa_synthetic_clinical to authenticated;
grant select (id, org_id, provider_id) on sofa_synthetic_clinical.appointments to authenticated;
-- The owner is privileged; this restrictive view is a model, not a proposed
-- deployment. Authenticated cannot alter its session claims in a trusted API.
create view sofa_synthetic_clinical.clinical_view with (security_barrier = true) as
select id, clinical_json from sofa_synthetic_clinical.appointments
where org_id = current_setting('sofa_test.org', true)
  and provider_id = current_setting('sofa_test.subject', true)
  and current_setting('sofa_test.role', true) = 'doctor';
grant select on sofa_synthetic_clinical.clinical_view to authenticated;

set local role authenticated;
select set_config('sofa_test.org', 'A', true), set_config('sofa_test.subject', 'secretary-a', true), set_config('sofa_test.role', 'secretary', true);
do $$ begin
  if (select count(*) from sofa_synthetic_clinical.appointments) <> 1 then raise exception 'secretary administrative positive control failed'; end if;
  if (select count(*) from sofa_synthetic_clinical.clinical_view) <> 0 then raise exception 'secretary clinical view leak'; end if;
  begin
    perform clinical_json from sofa_synthetic_clinical.appointments;
    raise exception 'direct clinical column unexpectedly allowed';
  exception when insufficient_privilege then null; end;
  begin
    perform * from sofa_synthetic_clinical.appointments;
    raise exception 'wildcard unexpectedly allowed';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('sofa_test.subject', 'doctor-a', true), set_config('sofa_test.role', 'doctor', true);
do $$ begin
  if (select count(*) from sofa_synthetic_clinical.clinical_view where id = 1) <> 1 then raise exception 'doctor positive control failed'; end if;
  if (select count(*) from sofa_synthetic_clinical.clinical_view where id = 2) <> 0 then raise exception 'cross-org leak'; end if;
end $$;
select set_config('sofa_test.subject', 'doctor-b', true);
do $$ begin
  if (select count(*) from sofa_synthetic_clinical.clinical_view) <> 0 then raise exception 'other doctor leak'; end if;
end $$;
reset role;
rollback;
\echo 'Synthetic PostgreSQL access model passed; no Supabase JWT or production policy was tested.'
