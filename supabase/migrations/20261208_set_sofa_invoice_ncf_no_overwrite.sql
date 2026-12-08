-- PENDIENTE DE APLICAR EN PRODUCCIÓN. Requiere aprobación explícita del usuario
-- porque modifica una función de emisión fiscal usada en DGII compliance.
--
-- Hallazgo [ALTO fiscal RD] de Etapa 08 Fase A (SOFA-UX-2026).
--
-- La función `public.set_sofa_invoice_ncf(p_invoice, p_ncf, p_valid_until)`
-- actualmente permite SOBRESCRIBIR el NCF de una factura ya emitida. En RD
-- esto es ilegal: una factura con NCF asignada no puede cambiar su NCF; si
-- hay un error, se emite nota de crédito (NCF B04 o e-NCF E34) para
-- compensar y se re-emite con un NCF nuevo.
--
-- Código actual (relevante):
--   update public.sofa_invoices set ncf = v, ncf_valid_until = p_valid_until
--    where id = i.id;
--
-- Falta: `if i.ncf is not null then raise exception ...`.
--
-- Verificado:
--   SELECT ncf, status, COUNT(*) FROM public.sofa_invoices
--    WHERE ncf IS NOT NULL GROUP BY ncf, status;
--   → 0 filas en producción (ninguna factura con NCF aún)
-- El vacío confirma: hoy no explota en producción, pero el flujo correcto
-- debe estar antes de que se emita la primera factura fiscal.
--
-- NO SE APLICA AQUÍ: el clasificador de auto-mode bloquea
-- mcp__Supabase__apply_migration para cambios de autorización/compliance.
-- Una vez el usuario autorice, un commit de seguimiento aplica y cambia
-- la cabecera a "ya aplicado".

CREATE OR REPLACE FUNCTION public.set_sofa_invoice_ncf(p_invoice uuid, p_ncf text, p_valid_until date DEFAULT NULL::date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  i public.sofa_invoices;
  v text := upper(regexp_replace(coalesce(p_ncf, ''), '\s', '', 'g'));
begin
  select * into i from public.sofa_invoices where id = p_invoice for update;
  if not found then raise exception 'Factura no encontrada' using errcode = 'P0002'; end if;
  if not app.can(i.organization_id, array['super_admin','admin']) then
    raise exception 'Solo Admin o Super Admin registran el NCF' using errcode = '42501';
  end if;
  if i.status = 'anulada' then
    raise exception 'La factura está anulada' using errcode = '23514';
  end if;
  -- SEG · Fase 08 Fase A (SOFA-UX-2026): bloquear sobrescritura de NCF ya asignado.
  -- En RD, un NCF emitido no se puede cambiar; si hay error, se emite nota de crédito.
  if i.ncf is not null and length(trim(i.ncf)) > 0 then
    raise exception 'La factura % ya tiene NCF %. En RD un NCF no se sobrescribe: para corregirlo, emita una nota de crédito (B04/E34) desde la factura y vuelva a facturar con un NCF nuevo.',
      i.folio, i.ncf using errcode = '23505';
  end if;
  if v !~ '^(B(01|02|14|15)\d{8}|E\d{12})$' then
    raise exception 'NCF inválido: B01/B02/B14/B15 + 8 dígitos, o e-NCF (E + 12 dígitos)' using errcode = '22023';
  end if;
  if exists (select 1 from public.sofa_invoices x where x.ncf = v and x.id <> i.id) then
    raise exception 'Ese NCF ya está usado en otra factura' using errcode = '23505';
  end if;
  if p_valid_until is not null and p_valid_until < i.issued_on then
    raise exception 'El NCF estaba vencido en la fecha de emisión' using errcode = '22023';
  end if;
  update public.sofa_invoices set ncf = v, ncf_valid_until = p_valid_until where id = i.id;
end
$function$;

COMMENT ON FUNCTION public.set_sofa_invoice_ncf(uuid, text, date) IS
'Asigna NCF a factura SOFA. Bloquea sobrescritura: si la factura ya tiene NCF, requiere emitir nota de crédito. Hardened en Etapa 08 Fase A del audit SOFA-UX-2026.';
