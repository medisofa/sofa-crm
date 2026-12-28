-- YA APLICADO EN PRODUCCIÓN (2026-12-08, migración `convert_opportunity_bounds_validation_c6_etapa06`).
--
-- Hallazgo C.6 del audit SOFA-UX-2026 — Etapa 06 Fase A (gobernanza CRM).
--
-- public.convert_opportunity convierte un prospecto (lead → opportunity) en
-- un cliente (organizations.kind = 'client') y de paso inserta fee_rules.
-- Antes del fix la función:
--
--   - no validaba que la razón social fuese no-vacía (acababa insertando '' si
--     p_legal_name y v_lead.company eran vacíos)
--   - aceptaba monthly_fee NEGATIVO o absurdamente grande (p.ej. 99999999999)
--   - aceptaba success_pct fuera de [0, 100] (p.ej. 150, -50, 1000)
--   - aceptaba p_start lejísimos en el futuro
--   - normalizaba tax_id con regexp pero no verificaba longitud contra
--     formato RD (RNC=9 dígitos, cédula=11 dígitos). Un 'ASDFG' se
--     convertía en NULL y pasaba; peor, un '123' se insertaba tal cual.
--
-- Fix: añade validación temprana (antes del INSERT) para los cinco bounds:
--   - nombre no-vacío y ≤ 200 caracteres
--   - monthly_fee ∈ [0, 1000000]
--   - success_pct ∈ [0, 100]
--   - start ≤ current_date + 365 días
--   - tax_id: NULL permitido, o exactamente 9 (RNC) u 11 (cédula) dígitos
--
-- Compatibilidad: los valores que hoy pasan por la UI no deberían caer en
-- ninguno de estos errores. El propósito del fix es cortar el camino de un
-- cliente mal creado (por un admin distraído o un POST directo a la RPC).

create or replace function public.convert_opportunity(
  p_opportunity uuid,
  p_legal_name text,
  p_tax_id text,
  p_org_type text,
  p_monthly_fee numeric,
  p_success_pct numeric DEFAULT 5,
  p_start date DEFAULT CURRENT_DATE
)
 returns uuid
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare op public.opportunities; v_org uuid; v_lead public.leads; v_tax text; v_name text;
begin
  select * into op from public.opportunities where id = p_opportunity for update;
  if not found then raise exception 'Oportunidad no encontrada' using errcode = 'P0002'; end if;
  if not app.can_operator(op.operator_id, array['super_admin','admin']) then
    raise exception 'Solo Super Admin o Administrador SOFA convierte oportunidades en clientes' using errcode = '42501';
  end if;
  if op.lead_id is null then raise exception 'La oportunidad ya pertenece a un cliente existente' using errcode = '22023'; end if;
  select * into v_lead from public.leads where id = op.lead_id;
  if v_lead.converted_org_id is not null then raise exception 'Este prospecto ya fue convertido en cliente' using errcode = '23505'; end if;

  -- SEG · Etapa 06 Fase A (SOFA-UX-2026): validación de bounds.
  v_name := coalesce(nullif(trim(p_legal_name), ''), nullif(trim(v_lead.company), ''));
  if v_name is null then
    raise exception 'Falta la razón social del cliente' using errcode = '22023';
  end if;
  if length(v_name) > 200 then
    raise exception 'La razón social excede 200 caracteres' using errcode = '22023';
  end if;
  if coalesce(p_monthly_fee, 0) < 0 then
    raise exception 'La cuota mensual no puede ser negativa' using errcode = '22023';
  end if;
  if coalesce(p_monthly_fee, 0) > 1000000 then
    raise exception 'La cuota mensual excede el máximo razonable (1M)' using errcode = '22023';
  end if;
  if p_success_pct is not null and (p_success_pct < 0 or p_success_pct > 100) then
    raise exception 'El porcentaje de éxito tiene que estar entre 0 y 100 (recibido: %)', p_success_pct using errcode = '22023';
  end if;
  if p_start is not null and p_start > (current_date + interval '365 days')::date then
    raise exception 'La fecha de inicio no puede estar más de 365 días en el futuro' using errcode = '22023';
  end if;

  v_tax := nullif(regexp_replace(coalesce(p_tax_id, ''), '\D', '', 'g'), '');
  if v_tax is not null and length(v_tax) not in (9, 11) then
    raise exception 'El RNC (9 dígitos) o la cédula (11 dígitos) tienen un formato inválido' using errcode = '22023';
  end if;
  if v_tax is not null and exists (select 1 from public.organizations where operator_id = op.operator_id and tax_id = v_tax) then
    raise exception 'Ya existe un cliente con el RNC o cédula %', v_tax using errcode = '23505';
  end if;

  insert into public.organizations (kind, operator_id, legal_name, tax_id, org_type, specialty, phone, whatsapp, email, status, started_on)
  values ('client', op.operator_id, v_name, v_tax, p_org_type, v_lead.specialty,
          v_lead.phone, nullif(regexp_replace(coalesce(v_lead.whatsapp, ''), '\D', '', 'g'), ''), v_lead.email, 'incorporacion', p_start)
  returning id into v_org;
  if coalesce(p_monthly_fee, 0) > 0 then
    insert into public.fee_rules (organization_id, basis, fixed_amount, valid_during) values (v_org, 'cuota_mensual', p_monthly_fee, daterange(p_start, null));
  end if;
  if coalesce(p_success_pct, 0) > 0 then
    insert into public.fee_rules (organization_id, basis, rate, valid_during) values (v_org, 'pct_cobrado', p_success_pct, daterange(p_start, null));
  end if;
  if p_org_type = 'Médico independiente' then
    insert into public.providers (organization_id, full_name, provider_type, tax_id, specialty)
    values (v_org, v_name, 'medico', v_tax, v_lead.specialty);
  end if;
  update public.contacts set organization_id = v_org, lead_id = null where lead_id = v_lead.id;
  update public.leak_diagnostics set organization_id = v_org where lead_id = v_lead.id;
  update public.leads set converted_org_id = v_org where id = v_lead.id;
  update public.opportunities set organization_id = v_org, stage = 'contratado', probability = 95 where id = op.id;
  perform app.ensure_onboarding(v_org);
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  values (op.operator_id, v_org, 'organization', v_org, 'sistema', 'Cliente contratado desde la oportunidad del CRM · inicia la implementación (onboarding de 9 pasos)');
  return v_org;
end $function$;

comment on function public.convert_opportunity(uuid,text,text,text,numeric,numeric,date) is
'Convierte oportunidad en cliente. Valida bounds: nombre no vacío (≤200), monthly_fee ∈ [0, 1M], success_pct ∈ [0,100], start ≤ +365d, tax_id de 9 (RNC) u 11 (cédula) dígitos. Hardened en Etapa 06 Fase A del audit SOFA-UX-2026.';
