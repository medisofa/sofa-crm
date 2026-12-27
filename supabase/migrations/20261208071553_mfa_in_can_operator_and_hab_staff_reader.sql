-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208071553  name: mfa_in_can_operator_and_hab_staff_reader

CREATE OR REPLACE FUNCTION app.can_operator(p_operator uuid, p_roles text[] DEFAULT NULL::text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.organization_users ou
      join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
      join public.roles r on r.code = ou.role_code and r.is_staff
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
     where ou.organization_id = p_operator and ou.user_id = auth.uid() and ou.is_active
       and (p_roles is null or ou.role_code = any (p_roles))
       and app.mfa_ok());
$function$;

CREATE OR REPLACE FUNCTION app.hab_staff_reader()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.organization_users ou
      join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
     where ou.user_id = auth.uid() and ou.is_active
       and ou.role_code in ('assistant','operations','admin','super_admin','auditor','billing','glosas')
       and app.mfa_ok());
$function$;

COMMENT ON FUNCTION app.can_operator(uuid, text[]) IS
'Autoriza a un staff user operar sobre un operator_id. Requiere MFA cuando require_staff_mfa está activo (igual que app.can/app.is_staff). Fix de Etapa 03 Fase A.';
COMMENT ON FUNCTION app.hab_staff_reader() IS
'Autoriza a staff a leer docs de habilitación del cliente. Requiere MFA cuando require_staff_mfa está activo. Fix de Etapa 03 Fase A.';
