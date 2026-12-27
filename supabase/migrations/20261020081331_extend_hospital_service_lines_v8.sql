-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261020081331  name: extend_hospital_service_lines_v8

alter table public.hospital_report_lines
  add column if not exists center_id uuid references public.health_centers(id),
  add column if not exists service_line_id uuid references public.service_lines(id),
  add column if not exists review_status text not null default 'reported',
  add column if not exists repeat_authorized boolean not null default false,
  add column if not exists repeat_reason text;
alter table public.hospital_report_lines
  add constraint hospital_lines_review_status_chk check (review_status in ('reported','in_review','validated','rejected','converted')),
  add constraint hospital_lines_repeat_reason_chk check (repeat_authorized = false or nullif(btrim(repeat_reason),'') is not null);
create unique index if not exists hospital_lines_distinct_service_day_uq
 on public.hospital_report_lines(report_id,service_date,procedure_id)
 where repeat_authorized = false;
create unique index if not exists hospital_lines_service_line_link_uq
 on public.hospital_report_lines(service_line_id)
 where service_line_id is not null;
create index if not exists hospital_lines_center_date_idx
 on public.hospital_report_lines(center_id,service_date);
