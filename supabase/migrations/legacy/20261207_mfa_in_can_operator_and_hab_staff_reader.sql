-- YA APLICADO EN PRODUCCIÓN (2026-12-08, migración `mfa_in_can_operator_and_hab_staff_reader`).
-- Modifica funciones de autorización que gobiernan 60+ policies RLS del CRM staff
-- (habilitación, intel, leads, tasks, contacts, opportunities, growth_targets,
-- plan_milestones, service_requests, storage de docs de habilitación).
--
-- Hallazgo [CRÍTICO] de Etapa 03 Fase A (SOFA-UX-2026):
--
-- app_settings.require_staff_mfa = true en producción (confirmado empíricamente).
-- Por tanto app.can y app.is_staff requieren MFA (vía app.mfa_ok() dentro de
-- app.role_for_org y app.is_staff). PERO app.can_operator y app.hab_staff_reader
-- NO verifican app.mfa_ok(). Esto permitía a un staff user con sesión AAL1 sin
-- trusted-device operar sobre:
--
--   - Habilitación: habilitation_cases, habilitation_items,
--     habilitation_case_services, habilitation_case_inspection_forms
--   - CRM interno: activities, alerts, contacts, leads, opportunities, tasks,
--     referral_partners, service_requests
--   - Inteligencia de mercado: intel_entities, intel_entity_notes, intel_guides,
--     intel_ideas, intel_items, intel_runs, intel_sources
--   - Planificación comercial: growth_targets, plan_milestones
--   - Configuración: app_settings (write), organizations (insert/update), role_menu
--   - Storage de documentos de habilitación (bucket habilitation-documents): leer
--     documentos del cliente (sofa_hab_client_docs_select) y operar sobre docs de
--     prospectos (prospect_hab_docs_* vía hab_prospect_doc_ok que a su vez llama
--     can_operator).
--
-- Fix: añade app.mfa_ok() al EXISTS en ambas funciones. Como los que pasan ya son
-- staff (join a `roles` donde `is_staff = true`), el guard aplica a todos los
-- callers de can_operator/hab_staff_reader; clientes no se ven afectados porque
-- ni siquiera entran al EXISTS.
--
-- Con require_staff_mfa = true (estado actual), esto cierra la brecha. Si el
-- setting se baja a false, mfa_ok() devuelve true y el comportamiento es idéntico
-- al anterior.
--
-- Compatibilidad: usuarios staff que ya operan normalmente lo hacen porque tienen
-- MFA activada o trusted-device (de lo contrario `app.can` ya los rechazaba en
-- el resto del CRM). No debe haber regresión para usuarios legítimos.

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
