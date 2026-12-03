-- SOFA · 5.60.1 · Fix: ncf_duplicates fallaba silenciosamente por "id" ambiguo.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (ncf_duplicates_fix_ambiguous_id).
--
-- Problema: la migración 20261203_submission_annul_ncf_duplicado.sql
-- redefinió ncf_duplicates con RETURNS TABLE(id uuid, ...). Dentro del
-- cuerpo, el SELECT INTO usaba "where id = p_submission", que PL/pgSQL
-- interpretaba como ambiguo entre la columna submissions.id y la
-- variable OUT "id" del RETURNS TABLE, lanzando:
--
--   42702: column reference "id" is ambiguous
--
-- El frontend llama ncf_duplicates dentro de un try/catch con catch {}
-- vacío (para no bloquear al usuario si el lookup falla), así que el
-- panel de duplicados quedaba vacío y el usuario no veía qué otro lote
-- usaba el mismo e-NCF. Al enviar, set_submission_ecf sí detectaba el
-- duplicado (ese no tenía el bug porque no usa RETURNS TABLE) y
-- rechazaba con "Ese e-NCF ya está usado en otro lote del cliente" sin
-- alternativa visible.
--
-- Fix mínimo: calificar el SELECT INTO como "from public.submissions
-- sub where sub.id = p_submission". El resto del cuerpo ya calificaba
-- todos los x.* correctamente.

create or replace function public.ncf_duplicates(p_submission uuid, p_ncf text)
 returns table(id uuid, folio text, ncf text, status text, status_label text, ars_name text, invoice_date date, created_at timestamp with time zone, ecf_dgii_status text, ecf_signed_on date)
 language plpgsql stable security definer set search_path to '' as $$
declare s public.submissions; v text := upper(regexp_replace(coalesce(p_ncf, ''), '\s', '', 'g'));
begin
  select * into s from public.submissions sub where sub.id = p_submission;
  if not found then raise exception 'Lote no encontrado' using errcode = 'P0002'; end if;
  if coalesce(app.role_for_org(s.organization_id), '') not in ('super_admin','admin') then
    raise exception 'Solo la Administración de SOFA consulta duplicados de e-NCF' using errcode = '42501';
  end if;
  if v !~ '^E\d{12}$' then return; end if;
  return query
    select x.id, x.folio, x.ncf, x.status,
           coalesce(ss.name, x.status) as status_label,
           a.name as ars_name,
           x.invoice_date, x.created_at,
           x.ecf_dgii_status, x.ecf_signed_on
      from public.submissions x
      left join public.submission_statuses ss on ss.code = x.status
      left join public.ars a on a.id = x.ars_id
     where x.organization_id = s.organization_id
       and x.ncf = v
       and x.id <> s.id
       and x.status <> 'anulada'
     order by x.created_at desc
     limit 10;
end $$;
