-- 2026-12-15 — Barrida Expediente clínico (SEG): activar HCE con 'activa' exige providers vinculados.
--
-- Contexto
--   `app.clinical_patient_ok(p_org, p_patient)` tiene una rama fallback:
--       when not exists (select 1 from public.providers x
--                        where x.organization_id = p_org and x.user_id is not null) then true
--   Esta rama se diseñó para el período de setup inicial de una org cliente (antes de que el admin SOFA
--   enlace el user del médico con su ficha de médico), de modo que el médico ya puede entrar aunque el
--   provider aún no esté vinculado. Mientras la org está en `clinical_mode in ('desactivada','prueba')`
--   el impacto es cero: en 'desactivada' no hay HCE; en 'prueba' los datos son sintéticos.
--
--   PROBLEMA detectado durante la barrida:
--     Si una org se activa con `clinical_mode='activa'` dejando algún provider activo sin `user_id`,
--     la rama fallback se dispara con pacientes REALES y cualquier user con `clinical_role` no null
--     en esa org (cliente médico, asistente con can_hc, o super_admin con break_glass vigente)
--     verá la historia clínica de TODOS los pacientes de la org, sin pasar por el filtro de
--     relación médico↔paciente.
--
--   En producción al momento de la verificación:
--     - Equilibrium: mode='prueba', 1 provider sin user_id, 1 paciente sintético → rama fallback
--       activa, pero sin riesgo real por ser prueba.
--     - QA PR75: mode='activa', 1 provider CON user_id → no se dispara la rama.
--     - Ninguna otra org con HCE.
--
-- Cambio
--   Se añade una guarda al cambio de modo: `clinical_set_mode(p_org, 'activa', ...)` falla con 42501
--   si existe algún provider activo en la org sin `user_id` enlazado. Mensaje de UX explicando el
--   camino de remediación (Médicos → Enlazar usuario).
--
--   Se preserva verbatim el resto del cuerpo original de `public.clinical_set_mode` para no tocar
--   la lógica de legal_ack, audit, inserción en clinical_settings, llamada a clinical_log, ni la
--   guarda existente contra desactivar una org con notas.
--
--   Se declara `v_unlinked int` junto con `v_old text`.
--   La guarda vive en el camino p_mode='activa', justo después de la validación de legal_ack y antes
--   de la validación de desactivación, de modo que un cambio a 'prueba' o 'desactivada' queda intacto.
--
-- Scope de la guarda
--   - Solo afecta la transición de modo `activa`. El modo 'prueba' sigue abriéndose como antes, lo
--     que preserva la UX de onboarding.
--   - No modifica `clinical_patient_ok` directamente, por lo que no cambia el runtime de lectura /
--     escritura de HCE en orgs que ya están activas con providers vinculados.
--
-- Verificación en producción (2026-12-15)
--   1. Super Admin aal2 intenta `clinical_set_mode(Equilibrium, 'activa', false, legal_ack válido)`
--      → 42501 "Hay 1 médico(s) sin usuario enlazado. Vaya a Médicos → Enlazar usuario."
--   2. Super Admin aal2 ejecuta `clinical_set_mode(Equilibrium, 'prueba', false, null)`
--      → OK (retorna el status actualizado). No regresión en el flujo `prueba`.
--   3. Body original restaurado verbatim desde `pg_get_functiondef` antes de añadir la guarda, para
--      evitar regresión (caso roto en la barrida de Radicaciones al reescribir desde el header).
--
-- CLAUDE.md §2 — ya aplicado en producción vía `mcp__Supabase__execute_sql`. Este archivo deja el
-- repositorio alineado con el estado real de la base, para que cualquier replay desde cero llegue a
-- la misma definición.
--
-- Reversión (no recomendada):
--   -- reemplazar con la versión previa (sin el bloque v_unlinked); la definición original se puede
--   -- reconstruir del migration 20261029_* / 20261103_* que creó clinical_set_mode. Si el repo se
--   -- limpia, basta con borrar el bloque marcado "NUEVO (2026-12-15)".

create or replace function public.clinical_set_mode(p_org uuid, p_mode text, p_require_mfa boolean default null::boolean, p_legal_ack text default null::text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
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
  if p_mode = 'activa' then
    select count(*) into v_unlinked
      from public.providers p
     where p.organization_id = p_org and coalesce(p.is_active, true) and p.user_id is null;
    if v_unlinked > 0 then
      raise exception 'Antes de activar la historia clínica con pacientes reales, cada médico activo del consultorio debe tener su usuario SOFA vinculado a su ficha de médico. Hay % médico(s) sin usuario enlazado. Vaya a Médicos → Enlazar usuario y vuelva a intentarlo.', v_unlinked using errcode = '42501';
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
