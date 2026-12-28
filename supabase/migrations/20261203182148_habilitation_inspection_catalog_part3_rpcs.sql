-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261203182148  name: habilitation_inspection_catalog_part3_rpcs

-- Vistas
create or replace view public.v_habilitation_services_catalog
with (security_invoker = true) as
select s.id, s.code, s.name, s.description, s.typical_establishment_types, s.sort_order, s.is_active,
       f.id as family_id, f.code as family_code, f.name as family_name, f.sort_order as family_sort,
       (select count(*) from public.habilitation_inspection_form_services x where x.service_id = s.id) as form_count
  from public.habilitation_services_catalog s
  join public.habilitation_service_families f on f.id = s.family_id;

create or replace view public.v_habilitation_case_services
with (security_invoker = true) as
select cs.id as case_service_id, cs.case_id, cs.notes, cs.added_at,
       s.id as service_id, s.code as service_code, s.name as service_name,
       f.id as family_id, f.code as family_code, f.name as family_name, f.sort_order as family_sort,
       s.sort_order as service_sort
  from public.habilitation_case_services cs
  join public.habilitation_services_catalog s on s.id = cs.service_id
  join public.habilitation_service_families f on f.id = s.family_id;

create or replace view public.v_habilitation_case_forms
with (security_invoker = true) as
select cif.id as case_form_id, cif.case_id, cif.status, cif.notes, cif.added_at, cif.updated_at,
       cif.document_id, d.file_name as document_name, d.size_bytes as document_size,
       f.id as form_id, f.code as form_code, f.name as form_name, f.issuer, f.is_critical, f.description, f.sort_order
  from public.habilitation_case_inspection_forms cif
  join public.habilitation_inspection_forms f on f.id = cif.form_id
  left join public.documents d on d.id = cif.document_id;

-- RPCs
-- Fijar los servicios del caso (reemplaza el set completo; añade y quita en una sola llamada)
create or replace function public.set_case_services(p_case uuid, p_service_ids uuid[])
returns int
language plpgsql security invoker set search_path to '' as $$
declare v_count int;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if not exists (select 1 from public.habilitation_cases c where c.id = p_case) then
    raise exception 'Caso no encontrado o sin acceso' using errcode='P0002';
  end if;
  delete from public.habilitation_case_services where case_id = p_case
    and (p_service_ids is null or service_id <> all (p_service_ids));
  if p_service_ids is not null and array_length(p_service_ids, 1) > 0 then
    insert into public.habilitation_case_services (case_id, service_id)
    select p_case, unnest(p_service_ids)
    on conflict (case_id, service_id) do nothing;
  end if;
  select count(*) into v_count from public.habilitation_case_services where case_id = p_case;
  return v_count;
end $$;
grant execute on function public.set_case_services(uuid, uuid[]) to authenticated;

-- Sugerir formularios: devuelve los formularios aplicables a los servicios del
-- caso que todavía NO están vinculados al caso.
create or replace function public.suggest_inspection_forms_for_case(p_case uuid)
returns table(form_id uuid, form_code text, form_name text, issuer text, description text, is_critical boolean,
              matched_services text, matched_count int)
language sql stable security invoker set search_path to '' as $$
  with case_svcs as (
    select cs.service_id from public.habilitation_case_services cs where cs.case_id = p_case
  ),
  forms_matching as (
    select ifs.form_id, string_agg(sc.name, ', ' order by sc.name) as matched_services, count(*) as matched_count
      from public.habilitation_inspection_form_services ifs
      join case_svcs cs on cs.service_id = ifs.service_id
      join public.habilitation_services_catalog sc on sc.id = ifs.service_id
     group by ifs.form_id
  )
  select f.id, f.code, f.name, f.issuer, f.description, f.is_critical,
         fm.matched_services, fm.matched_count::int
    from public.habilitation_inspection_forms f
    join forms_matching fm on fm.form_id = f.id
   where f.is_active = true
     and not exists (select 1 from public.habilitation_case_inspection_forms cif where cif.case_id = p_case and cif.form_id = f.id)
   order by f.is_critical desc, fm.matched_count desc, f.sort_order;
$$;
grant execute on function public.suggest_inspection_forms_for_case(uuid) to authenticated;

-- Añadir un formulario al caso (idempotente)
create or replace function public.add_inspection_form_to_case(p_case uuid, p_form uuid, p_notes text default null)
returns uuid
language plpgsql security invoker set search_path to '' as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  insert into public.habilitation_case_inspection_forms (case_id, form_id, notes)
  values (p_case, p_form, p_notes)
  on conflict (case_id, form_id) do update set notes = coalesce(excluded.notes, public.habilitation_case_inspection_forms.notes)
  returning id into v_id;
  return v_id;
end $$;
grant execute on function public.add_inspection_form_to_case(uuid, uuid, text) to authenticated;

-- Cambiar estado / notas / evidencia de un formulario del caso
create or replace function public.set_case_form_status(p_case_form uuid, p_status text, p_notes text default null, p_document_id uuid default null)
returns void
language plpgsql security invoker set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  if p_status is null or p_status not in ('pendiente','en_proceso','completado','aprobado','observaciones') then
    raise exception 'Estado inválido: %', p_status using errcode='22023';
  end if;
  update public.habilitation_case_inspection_forms
     set status = p_status,
         notes = coalesce(p_notes, notes),
         document_id = coalesce(p_document_id, document_id)
   where id = p_case_form;
  if not found then raise exception 'Formulario del caso no encontrado o sin permiso' using errcode='P0002'; end if;
end $$;
grant execute on function public.set_case_form_status(uuid, text, text, uuid) to authenticated;

-- Eliminar un formulario del caso
create or replace function public.remove_case_inspection_form(p_case_form uuid)
returns void
language plpgsql security invoker set search_path to '' as $$
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode='42501'; end if;
  delete from public.habilitation_case_inspection_forms where id = p_case_form;
  if not found then raise exception 'Formulario del caso no encontrado o sin permiso' using errcode='P0002'; end if;
end $$;
grant execute on function public.remove_case_inspection_form(uuid) to authenticated;
