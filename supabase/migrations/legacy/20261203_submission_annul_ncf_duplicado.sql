-- SOFA · 5.60 · Anular radicación para resolver conflicto de e-NCF duplicado.
--
-- YA APLICADO EN PRODUCCIÓN (bpwjhgpzhzhiocoxrvzq) · 2026-12-03 vía
--   mcp__Supabase__apply_migration (submission_annul_para_resolver_ncf_duplicado).
--
-- Problema real: dos radicaciones del mismo cliente apuntan al mismo e-NCF
-- porque recepción duplicó una captura o emitió el e-CF en la equivocada.
-- Hoy el guardado de e-CF se rechaza con "Ese e-NCF ya está usado en otro
-- lote del cliente" y no hay salida en SOFA; había que borrar manualmente
-- desde Studio, perdiendo la trazabilidad. Este cambio da la salida
-- controlada con auditoría completa.
--
-- Diseño:
--   - Estado nuevo 'anulada' (is_terminal=true). No deriva de pagos/glosas;
--     se asigna con el RPC annul_submission.
--   - Transiciones: pre-radicada (borrador, recibida, en_depuracion,
--     pendiente_documentos, lista_para_radicar) → anulada con roles
--     [super_admin, admin, billing]. Desde radicada → anulada solo con
--     [super_admin, admin] (según decisión de negocio registrada en PR).
--   - Motivo obligatorio ≥10 caracteres para pre-radicada, ≥30 para
--     radicada. Confirmación doble (p_confirm_radicada=true) obligatoria
--     cuando el estado inicial es radicada.
--   - set_submission_ecf y ncf_duplicates excluyen 'anulada' de la
--     verificación de duplicados: al anular la conflictiva, el lookup la
--     olvida y el guardado del nuevo e-CF deja de rechazarse.
--   - La auditoría va por la misma vía que change_submission_status
--     (set_config('app.status_change','on') + comment), para que aparezca
--     en el status_log con "Anulada: <motivo>".

insert into public.submission_statuses(code, name, sort_order, is_pre_submission, is_terminal, is_derived)
  values ('anulada', 'Anulada', 13, false, true, false)
  on conflict (code) do nothing;

insert into public.submission_transitions(from_code, to_code, allowed_roles) values
  ('borrador',             'anulada', array['super_admin','admin','billing']),
  ('recibida',             'anulada', array['super_admin','admin','billing']),
  ('en_depuracion',        'anulada', array['super_admin','admin','billing']),
  ('pendiente_documentos', 'anulada', array['super_admin','admin','billing']),
  ('lista_para_radicar',   'anulada', array['super_admin','admin','billing']),
  ('radicada',             'anulada', array['super_admin','admin'])
  on conflict do nothing;

create or replace function public.annul_submission(
  p_submission uuid,
  p_reason text,
  p_confirm_radicada boolean default false
) returns text
language plpgsql security definer set search_path to '' as $$
declare s public.submissions; tr public.submission_transitions; v_role text; v_min_reason int := 10;
begin
  if auth.uid() is null then raise exception 'Sesión requerida' using errcode = '42501'; end if;
  select * into s from public.submissions where id = p_submission for update;
  if not found then raise exception 'Radicación no encontrada' using errcode = 'P0002'; end if;
  if s.status = 'anulada' then return 'anulada'; end if;
  v_role := app.role_for_org(s.organization_id);
  if v_role is null then raise exception 'Sin acceso a esta radicación' using errcode = '42501'; end if;
  select * into tr from public.submission_transitions where from_code = s.status and to_code = 'anulada';
  if not found then
    raise exception 'La radicación está en estado "%" y no puede anularse. Si ya fue auditada, rechazada o cerrada, emita nota de crédito en lugar de anular.', s.status
      using errcode = '22023';
  end if;
  if not (v_role = any (tr.allowed_roles)) then
    raise exception 'Su rol (%) no puede anular una radicación en estado %', v_role, s.status using errcode = '42501';
  end if;
  if s.status = 'radicada' then
    v_min_reason := 30;
    if not coalesce(p_confirm_radicada, false) then
      raise exception 'La radicación ya fue radicada ante la ARS: marque la confirmación doble para anularla' using errcode = '23514';
    end if;
  end if;
  if p_reason is null or length(trim(p_reason)) < v_min_reason then
    raise exception 'Indique el motivo de la anulación (mínimo % caracteres)', v_min_reason using errcode = '22023';
  end if;
  perform set_config('app.status_change', 'on', true);
  perform set_config('app.status_comment', 'Anulada: ' || trim(p_reason), true);
  perform set_config('app.status_override', '', true);
  update public.submissions set status = 'anulada' where id = s.id;
  perform set_config('app.status_change', '', true);
  perform set_config('app.status_comment', '', true);
  return 'anulada';
end $$;

grant execute on function public.annul_submission(uuid, text, boolean) to authenticated;

create or replace function public.set_submission_ecf(
  p_submission uuid, p_ncf text, p_security_code text, p_signed_on date, p_dgii_status text
) returns void language plpgsql security definer as $$
declare s public.submissions; v text := upper(regexp_replace(coalesce(p_ncf, ''), '\s', '', 'g')); c text := upper(trim(coalesce(p_security_code, '')));
begin
  select * into s from public.submissions where id = p_submission for update;
  if not found then raise exception 'Radicación no encontrada' using errcode = 'P0002'; end if;
  if coalesce(app.role_for_org(s.organization_id), '') not in ('super_admin','admin') then raise exception 'Solo la Administración de SOFA registra el e-CF del lote' using errcode = '42501'; end if;
  if s.status in ('radicada','en_auditoria_ars','glosada','pagada_parcial','pagada','rechazada','cerrada','anulada') then raise exception 'El lote ya fue radicado o anulado: su comprobante no se cambia' using errcode = '23514'; end if;
  if v !~ '^E\d{12}$' then raise exception 'e-NCF inválido: use E + 12 dígitos (ej. E31 crédito fiscal, E45 gubernamental)' using errcode = '22023'; end if;
  if c !~ '^[A-Z0-9]{6}$' then raise exception 'El código de seguridad del e-CF tiene 6 caracteres (letras y números)' using errcode = '22023'; end if;
  if p_signed_on is null or p_signed_on > current_date then raise exception 'Fecha de firma inválida (no futura)' using errcode = '22023'; end if;
  if p_dgii_status not in ('en_proceso','aceptado','aceptado_condicional','rechazado') then raise exception 'Estado DGII inválido' using errcode = '22023'; end if;
  if exists (select 1 from public.submissions x where x.organization_id = s.organization_id and x.ncf = v and x.id <> s.id and x.status <> 'anulada') then raise exception 'Ese e-NCF ya está usado en otro lote del cliente' using errcode = '23505'; end if;
  perform set_config('app.status_change', 'on', true);
  perform set_config('app.ecf_change', 'on', true);
  update public.submissions set ncf = v, ecf_security_code = c, ecf_signed_on = p_signed_on, ecf_dgii_status = p_dgii_status, ecf_checked_on = current_date where id = s.id;
  perform set_config('app.status_change', '', true);
  perform set_config('app.ecf_change', '', true);
end $$;

create or replace function public.ncf_duplicates(p_submission uuid, p_ncf text)
 returns table(id uuid, folio text, ncf text, status text, status_label text, ars_name text, invoice_date date, created_at timestamp with time zone, ecf_dgii_status text, ecf_signed_on date)
 language plpgsql stable security definer set search_path to '' as $$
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
