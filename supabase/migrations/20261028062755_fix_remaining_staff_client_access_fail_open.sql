-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028062755  name: fix_remaining_staff_client_access_fail_open

-- SOFA · Mismo hueco "abierto por defecto" encontrado en otras dos funciones que
-- también dependían de staff_client_access: email_user_orgs() (qué organizaciones
-- ve el equipo en los resúmenes por correo) e inbox_user_sees() (qué bandeja ve
-- el personal). Se quita la rama "not exists(...) = todo visible" en ambas.

CREATE OR REPLACE FUNCTION app.email_user_orgs(p_user uuid, p_scope text)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select ou.organization_id
    from public.organization_users ou
    join public.organizations o on o.id = ou.organization_id and o.kind = 'client' and o.status <> 'inactivo'
    join public.profiles p on p.id = ou.user_id and p.is_active
   where ou.user_id = p_user and ou.is_active and ou.role_code = 'client'
  union
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = p_user and ou.is_active
         and ou.role_code in ('super_admin', 'admin', 'operations', 'billing', 'glosas')
    join public.profiles p on p.id = ou.user_id and p.is_active
   where p_scope = 'equipo' and c.kind = 'client' and c.status <> 'inactivo'
     and (ou.role_code in ('super_admin', 'admin')
          or exists (select 1 from public.staff_client_access a where a.user_id = p_user and a.client_org_id = c.id));
$function$;

CREATE OR REPLACE FUNCTION app.inbox_user_sees(p_user uuid, p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.staff_client_access a where a.user_id = p_user and a.client_org_id = p_org)
      or exists (select 1 from public.organization_users ou join public.organizations o on o.id = ou.organization_id and o.kind = 'operator'
                  where ou.user_id = p_user and ou.is_active and ou.role_code in ('super_admin','admin'));
$function$;
