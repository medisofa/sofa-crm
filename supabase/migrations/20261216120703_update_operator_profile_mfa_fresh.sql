-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216120703  name: update_operator_profile_mfa_fresh


-- SOFA · Deuda D2 · Exigir MFA-fresh en update_operator_profile
-- La RPC modifica datos bancarios de SOFA (sofa_bank_account, sofa_bank_holder,
-- sofa_bank_account_type) + razón social, RNC y términos de facturación. Por
-- paralelo con set_fee_scheme / admin_assign_role / set_sofa_invoice_ncf / ledger_cleanup,
-- un cambio en datos bancarios de cobro debe venir con MFA fresh.
-- Super admin only; sin cambio de contrato.

CREATE OR REPLACE FUNCTION public.update_operator_profile(
  p_legal_name text,
  p_trade_name text,
  p_tax_id text,
  p_address text,
  p_city text,
  p_phone text,
  p_email text,
  p_bank_name text DEFAULT NULL::text,
  p_bank_account_type text DEFAULT NULL::text,
  p_bank_account text DEFAULT NULL::text,
  p_bank_holder text DEFAULT NULL::text,
  p_terms text DEFAULT NULL::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare v_op uuid;
begin
  if not app.is_staff(array['super_admin']) then raise exception 'Solo el Super Admin edita los datos fiscales de SOFA' using errcode = '42501'; end if;
  -- NUEVO (2026-12-16, D2): editar datos bancarios y fiscales de SOFA exige MFA fresh,
  -- paralelo a set_fee_scheme / admin_assign_role.
  perform app.require_mfa_fresh('update_operator_profile');
  if length(trim(coalesce(p_legal_name, ''))) < 3 then raise exception 'Indique la razón social' using errcode = '22023'; end if;
  if nullif(trim(coalesce(p_tax_id, '')), '') is not null and regexp_replace(p_tax_id, '\D', '', 'g') !~ '^(\d{9}|\d{11})$' then
    raise exception 'RNC inválido: 9 dígitos (RNC) u 11 (cédula)' using errcode = '22023';
  end if;
  if nullif(trim(coalesce(p_bank_account, '')), '') is not null and regexp_replace(p_bank_account, '[\s-]', '', 'g') !~ '^\d{6,20}$' then
    raise exception 'Número de cuenta inválido (solo dígitos, 6 a 20)' using errcode = '22023';
  end if;
  select id into v_op from public.organizations where kind = 'operator' order by created_at limit 1;
  if v_op is null then raise exception 'No existe la organización operadora SOFA' using errcode = 'P0002'; end if;
  update public.organizations set legal_name = trim(p_legal_name), trade_name = nullif(trim(coalesce(p_trade_name, '')), ''),
         tax_id = nullif(regexp_replace(coalesce(p_tax_id, ''), '\D', '', 'g'), ''), address = nullif(trim(coalesce(p_address, '')), ''),
         city = nullif(trim(coalesce(p_city, '')), ''), phone = nullif(trim(coalesce(p_phone, '')), ''), email = nullif(trim(coalesce(p_email, '')), '')
   where id = v_op;
  update public.app_settings set sofa_bank_name = nullif(trim(coalesce(p_bank_name, '')), ''), sofa_bank_account_type = nullif(trim(coalesce(p_bank_account_type, '')), ''),
         sofa_bank_account = nullif(regexp_replace(coalesce(p_bank_account, ''), '\s', '', 'g'), ''), sofa_bank_holder = nullif(trim(coalesce(p_bank_holder, '')), ''),
         sofa_invoice_terms = coalesce(nullif(trim(coalesce(p_terms, '')), ''), sofa_invoice_terms)
   where operator_id = v_op;
end $function$;
