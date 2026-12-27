-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261129194343  name: ncf_duplicates_lookup


-- SOFA · RPC para identificar lotes con el mismo e-NCF dentro del cliente.
-- Permite que el diálogo "Factura electrónica (e-CF) del lote" muestre exactamente
-- qué lote(s) ya tienen el NCF, en lugar de solo decir "ya está usado".

create or replace function public.ncf_duplicates(p_submission uuid, p_ncf text)
returns table (
  id uuid,
  folio text,
  ncf text,
  status text,
  status_label text,
  ars_name text,
  invoice_date date,
  created_at timestamptz,
  ecf_dgii_status text,
  ecf_signed_on date
) language plpgsql stable security definer set search_path to '' as $$
declare s public.submissions; v text := upper(regexp_replace(coalesce(p_ncf, ''), '\s', '', 'g'));
begin
  select * into s from public.submissions where id = p_submission;
  if not found then raise exception 'Lote no encontrado' using errcode = 'P0002'; end if;
  if coalesce(app.role_for_org(s.organization_id), '') not in ('super_admin','admin') then
    raise exception 'Solo la Administración de SOFA consulta duplicados de e-NCF' using errcode = '42501';
  end if;
  if v !~ '^E\d{12}$' then return; end if;

  return query
    select x.id, x.folio, x.ncf, x.status,
           coalesce(ss.label, x.status) as status_label,
           a.name as ars_name,
           x.invoice_date, x.created_at,
           x.ecf_dgii_status, x.ecf_signed_on
      from public.submissions x
      left join public.submission_statuses ss on ss.code = x.status
      left join public.ars a on a.id = x.ars_id
     where x.organization_id = s.organization_id
       and x.ncf = v
       and x.id <> s.id
     order by x.created_at desc
     limit 10;
end $$;

grant execute on function public.ncf_duplicates(uuid, text) to authenticated;
