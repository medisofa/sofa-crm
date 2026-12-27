-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216101950  name: clinical_set_mode_require_at_least_one_linked_provider


-- SOFA · Follow-up a PR #317 (clinical_set_mode: require linked providers)
-- Cierra edge case D: org con 0 providers activos pasaba la guarda y permitía
-- entrar a mode='activa'. Si luego se crea un provider activo sin user_id,
-- clinical_patient_ok cae en su rama fallback "sin provider con user_id -> pass free".
-- Este follow-up exige: al menos 1 medico activo vinculado a user_id para activar.

CREATE OR REPLACE FUNCTION public.clinical_set_mode(
  p_org uuid,
  p_mode text,
  p_require_mfa boolean DEFAULT NULL::boolean,
  p_legal_ack text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare v_old text := app.clinical_mode(p_org); v_unlinked int;
begin
  -- clinica_propio (256)
  if not (not app.client_limited(p_org)) then
    raise exception 'En una clínica este reporte lo ve el director, porque reúne a todos los médicos. Pídale el dato a la dirección de la clínica.' using errcode = '42501';
  end if;
  if not app.is_staff(array['super_admin']) then
    raise exception 'Solo el Super Admin cambia el modo de la historia clínica.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.organizations where id = p_org and kind = 'client') then
    raise exception 'Elija un consultorio cliente de SOFA.' using errcode = '22023';
  end if;
  if p_mode not in ('desactivada','prueba','activa') then
    raise exception 'Modo no válido. Use desactivada, prueba o activa.' using errcode = '22023';
  end if;
  if p_mode = 'activa' and length(trim(coalesce(nullif(trim(p_legal_ack), ''), (select legal_ack from public.clinical_settings where organization_id = p_org), ''))) < 30 then
    raise exception 'Para activar con pacientes reales escriba la constancia de revisión legal (quién revisó, fecha y documento; mínimo 30 caracteres).' using errcode = '22023';
  end if;
  -- NUEVO (2026-12-15): activar con pacientes reales exige que TODOS los médicos activos estén enlazados
  -- a su user. Si no, app.clinical_patient_ok cae en su rama fallback "sin provider con user_id → pass free"
  -- y cualquier médico de la org vería la HC de todos los pacientes reales.
  -- NUEVO (2026-12-16, follow-up): adicionalmente exigir al menos 1 médico activo vinculado. Sin
  -- médico-ancla el escenario "0 activos" también cae en la rama fallback. Se cierra el hueco antes
  -- de recibirlo.
  if p_mode = 'activa' then
    select count(*) into v_unlinked
      from public.providers p
     where p.organization_id = p_org and coalesce(p.is_active, true) and p.user_id is null;
    if v_unlinked > 0 then
      raise exception 'Antes de activar la historia clínica con pacientes reales, cada médico activo del consultorio debe tener su usuario SOFA vinculado a su ficha de médico. Hay % médico(s) sin usuario enlazado. Vaya a Médicos → Enlazar usuario y vuelva a intentarlo.', v_unlinked using errcode = '42501';
    end if;
    if not exists (
      select 1 from public.providers p
       where p.organization_id = p_org
         and coalesce(p.is_active, true)
         and p.user_id is not null
    ) then
      raise exception 'Para activar con pacientes reales el consultorio necesita al menos un médico activo vinculado a su usuario SOFA. Si el médico aún no tiene usuario, créelo en Administración → Crear usuario y vuelva a intentarlo.' using errcode = '42501';
    end if;
  end if;
  if p_mode = 'desactivada' and exists (select 1 from public.clinical_notes where organization_id = p_org) then
    raise exception 'El consultorio ya tiene notas clínicas: no se puede desactivar (se perdería el acceso del médico). Si dejó SOFA, cambie su estado a inactivo y la historia queda en solo lectura.' using errcode = '42501';
  end if;
  insert into public.clinical_settings (organization_id, mode, require_mfa, legal_ack, set_by, set_at)
  values (p_org, p_mode, coalesce(p_require_mfa, false), nullif(trim(coalesce(p_legal_ack, '')), ''), auth.uid(), now())
  on conflict (organization_id) do update set mode = excluded.mode,
     require_mfa = coalesce(p_require_mfa, public.clinical_settings.require_mfa),
     legal_ack = coalesce(excluded.legal_ack, public.clinical_settings.legal_ack), set_by = excluded.set_by, set_at = excluded.set_at;
  perform app.clinical_log(p_org, null, null, 'modo', format('%s → %s%s', v_old, p_mode, case when p_require_mfa then ' · MFA obligatorio' else '' end));
  return public.clinical_status(p_org);
end $function$;
