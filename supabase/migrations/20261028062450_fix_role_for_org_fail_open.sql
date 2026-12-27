-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028062450  name: fix_role_for_org_fail_open

-- SOFA · app.role_for_org() tenía el mismo "abierto por defecto" que ya se corrigió
-- en app.can_orgs() y app.visible_org_ids(): un miembro de staff (is_staff) sin
-- ninguna fila en staff_client_access recibía el rol delegado en CUALQUIER cliente,
-- en vez de en ninguno. role_for_org() es la base de app.can(), app.clinical_role(),
-- app.patient_access() y otras funciones de permisos sobre datos reales (no solo
-- el menú), así que este hueco era más serio que el del selector de organización.

CREATE OR REPLACE FUNCTION app.role_for_org(p_org uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid := auth.uid(); v_r text;
begin
  select ou.role_code into v_r
    from public.organization_users ou
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
    join public.roles r0 on r0.code = ou.role_code
   where ou.organization_id = p_org and ou.user_id = v_uid and ou.is_active and (not r0.is_staff or app.mfa_ok());
  if v_r is not null then return v_r; end if;
  select ou.role_code into v_r
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = v_uid and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where c.id = p_org and c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = v_uid and a.client_org_id = c.id) );
  return v_r;
end $function$;
