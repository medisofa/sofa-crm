-- 2026-12-07 · Etapa 2 — Pre-validación administrativa al agendar.
--
-- YA APLICADA EN PRODUCCIÓN en dos pasos (sesión MCP del 2026-12-07):
--   1) etapa2_prevalidate_ars_booking · primera versión (usaba vocabulario 'active' que no
--      existe en public.provider_ars_codes.status).
--   2) etapa2_prevalidate_ars_booking_fix_status_vocab · ajuste al vocabulario real:
--      sin_codigo | en_preparacion | solicitado | pendiente_respuesta | codificado | rechazado
--      (donde "codificado" = OK y "rechazado" es la señal fuerte).
-- Este archivo refleja el estado final en producción (equivalente al paso 2). Se guarda como
-- una sola migración consolidada porque la 1ra versión nunca ejecutó lógica productiva real
-- antes del fix; no hay nada que preservar del paso intermedio.
--
-- Verificación post-aplicación (smoke de ramas con datos reales de prod):
--   CASO 1 Feliz (ARS activa + codigo codificado)        → OK
--   CASO 2 ARS inactiva (sin datos en prod)              → SKIP, rama cubierta por codigo
--   CASO 3 Sin codigo PSS con la ARS                     → OK
--   CASO 4 Tarifa inexistente en la fecha                → OK
--   CASO 5 Autorizacion requerida sin numero             → OK
--   CASO 6 Guardia de acceso (usuario sin rol en org)    → OK (errcode 42501)
--
-- Contexto de negocio:
--   Segunda piedra de la triada Agenda Inteligente → HCE firmada → Reclamación atómica.
--   Añade chequeos sincrónicos al agendar que hoy sólo se detectan al llegar la glosa:
--     1. ARS activa en el sistema.
--     2. El prestador tiene codigo PSS "codificado" con la ARS (si está en tramite, rechazado
--        o ausente, se avisa).
--     3. Si se eligió un procedure: existe tarifa vigente para esa fecha.
--     4. Si la secretaria marcó "requiere autorizacion": el numero no está vacio.
--   La elegibilidad del paciente (que exige llamada al portal ARS) sigue en
--   public.next_day_checklist() del motor de verificación día-siguiente ya existente.
--
-- Decisión de negocio clave:
--   TODOS los issues retornan severity='warn'. El RPC NUNCA bloquea el agendamiento desde la
--   capa de base de datos. La UI decide si permite proceder (lo hace siempre, por diseño) o
--   si pinta un banner rojo. Los únicos errores duros que sí bloquean son:
--     - 42501 Sin acceso a la organización (el user no pertenece ni es staff).
--     - 42501 Prestador no pertenece a la organizacion.
--     - 22023 ARS no encontrada.
--   Para la UI, lo que importa es `jsonb.issues[]` con {code, severity, message}.

create or replace function app.prevalidate_ars_booking(
  p_org                     uuid,
  p_provider                uuid,
  p_ars                     uuid,
  p_date                    date default current_date,
  p_procedure               uuid default null,
  p_requires_authorization  boolean default false,
  p_authorization_number    text default null
) returns jsonb
language plpgsql
security invoker
set search_path = public, app
as $$
declare
  v_issues       jsonb := '[]'::jsonb;
  v_ars_active   boolean;
  v_ars_name     text;
  v_code_status  text;
  v_tariff_found boolean;
  v_role         text;
begin
  v_role := app.role_for_org(p_org);
  if v_role is null and not app.is_staff(array['super_admin','admin']) then
    raise exception 'Sin acceso a esta organizacion.' using errcode = '42501';
  end if;

  if not exists (select 1 from public.providers where id = p_provider and organization_id = p_org) then
    raise exception 'Prestador no pertenece a la organizacion.' using errcode = '42501';
  end if;

  select name, is_active into v_ars_name, v_ars_active from public.ars where id = p_ars;
  if v_ars_name is null then
    raise exception 'ARS no encontrada.' using errcode = '22023';
  elsif not v_ars_active then
    v_issues := v_issues || jsonb_build_array(
      jsonb_build_object('code','ars_inactiva','severity','warn',
        'message', format('ARS "%s" esta marcada como inactiva.', v_ars_name)));
  end if;

  -- provider_ars_codes.status: codificado=OK, rechazado=warn fuerte, resto=warn en tramite.
  select status into v_code_status
    from public.provider_ars_codes
   where provider_id = p_provider and ars_id = p_ars;
  if v_code_status is null or v_code_status = 'sin_codigo' then
    v_issues := v_issues || jsonb_build_array(
      jsonb_build_object('code','sin_codigo_prestador','severity','warn',
        'message','El prestador no tiene codigo PSS registrado con esta ARS. Riesgo de glosa automatica.'));
  elsif v_code_status = 'rechazado' then
    v_issues := v_issues || jsonb_build_array(
      jsonb_build_object('code','codigo_rechazado','severity','warn',
        'message','El codigo PSS del prestador con esta ARS fue RECHAZADO. Facturacion va a glosa segura.'));
  elsif v_code_status <> 'codificado' then
    v_issues := v_issues || jsonb_build_array(
      jsonb_build_object('code','codigo_en_tramite','severity','warn',
        'message', format('El codigo PSS del prestador con esta ARS esta en estado "%s" (aun no aprobado). Riesgo de glosa.', v_code_status)));
  end if;

  if p_procedure is not null then
    select exists (
      select 1 from public.tariffs
       where ars_id = p_ars
         and procedure_id = p_procedure
         and (provider_id is null or provider_id = p_provider)
         and p_date <@ valid_during
    ) into v_tariff_found;
    if not v_tariff_found then
      v_issues := v_issues || jsonb_build_array(
        jsonb_build_object('code','sin_tarifa_vigente','severity','warn',
          'message','No hay tarifa vigente para este procedimiento con esta ARS en la fecha.'));
    end if;
  end if;

  if p_requires_authorization and coalesce(trim(p_authorization_number), '') = '' then
    v_issues := v_issues || jsonb_build_array(
      jsonb_build_object('code','autorizacion_faltante','severity','warn',
        'message','Esta cita requiere autorizacion pero no se ingreso el numero.'));
  end if;

  return jsonb_build_object(
    'checked_at', now(),
    'issues', v_issues,
    'issue_count', jsonb_array_length(v_issues),
    'has_blocking', false  -- Invariante por decision de negocio: nunca bloquea desde aqui.
  );
end;
$$;

comment on function app.prevalidate_ars_booking(uuid, uuid, uuid, date, uuid, boolean, text) is
  'Etapa 2 · Chequeos administrativos al agendar (ARS activa, codigo PSS "codificado", tarifa vigente, autorizacion). Siempre no-bloqueante: retorna issues severity=warn. La elegibilidad del paciente sigue en next_day_checklist.';

revoke all on function app.prevalidate_ars_booking(uuid, uuid, uuid, date, uuid, boolean, text) from public;
grant execute on function app.prevalidate_ars_booking(uuid, uuid, uuid, date, uuid, boolean, text) to authenticated;
