-- SOFA · Deuda D1 · operator_id + ownership check en marketing_activities
-- Ya aplicada en producción (2026-12-16) via mcp__Supabase__apply_migration.
--
-- CONTEXTO
-- marketing_activities tenía RLS enabled pero 0 policies → acceso solo via DEFINER
-- marketing_activity_save. La RPC validaba is_staff(['super_admin','admin','operations'])
-- pero NO validaba que p_id/p_lead/p_org pertenecieran al operator del actor. En un
-- futuro con 2+ operators, un admin del operator A podría editar/insertar actividades
-- del B. Hoy hay 1 solo operator en producción y la tabla estaba vacía → deuda teórica
-- que valía la pena cerrar antes de recibirla.
--
-- CAMBIOS
-- 1) Añadir columna operator_id uuid NOT NULL REFERENCES organizations(id)
--    (preflight verifica que la tabla sigue vacía antes de aplicar NOT NULL).
-- 2) Añadir índice idx_marketing_activities_operator (para RLS/queries futuras).
-- 3) marketing_activity_save ahora:
--      - Lee v_op := app.intake_operator() después de is_staff.
--      - En INSERT, setea operator_id := v_op.
--      - En UPDATE, filtra `where id = p_id AND operator_id = v_op` → P0002 si no
--        pertenece al operator del actor.
--      - Si p_lead viene, exige leads.operator_id = v_op.
--      - Si p_org viene, exige organizations.operator_id = v_op.
--
-- VERIFICACIÓN A/B (BEGIN/ROLLBACK)
--   A) cliente no-staff → 42501 (is_staff bloquea)
--   B) super admin INSERT básico → operator_id auto-poblado al operator único
--   C) super admin + p_org válido del operator → OK
--   D) super admin + p_org cuyo operator_id es NULL (el operator SOFA mismo) → 22023
--   E) UPDATE con id inexistente → P0002 "Actividad no encontrada"

DO $$
BEGIN
  IF (SELECT count(*) FROM public.marketing_activities) <> 0 THEN
    RAISE EXCEPTION 'marketing_activities ya no está vacía. Añadir backfill antes de NOT NULL.' USING errcode = '22023';
  END IF;
END $$;

ALTER TABLE public.marketing_activities
  ADD COLUMN operator_id uuid NOT NULL
    REFERENCES public.organizations(id) ON DELETE RESTRICT;

CREATE INDEX idx_marketing_activities_operator
  ON public.marketing_activities(operator_id);

CREATE OR REPLACE FUNCTION public.marketing_activity_save(
  p_id bigint DEFAULT NULL::bigint,
  p_activity_date date DEFAULT CURRENT_DATE,
  p_channel text DEFAULT 'otro'::text,
  p_kind text DEFAULT 'otro'::text,
  p_lead uuid DEFAULT NULL::uuid,
  p_org uuid DEFAULT NULL::uuid,
  p_subject text DEFAULT NULL::text,
  p_outcome text DEFAULT 'pendiente'::text,
  p_notes text DEFAULT NULL::text
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare v_actor uuid := auth.uid(); v_name text; v_id bigint; v_op uuid;
begin
  if not app.is_staff(array['super_admin','admin','operations']) then
    raise exception 'Sin acceso al módulo de mercadeo.' using errcode = '42501';
  end if;
  if coalesce(trim(p_subject), '') = '' then
    raise exception 'Escriba un asunto breve de la actividad.' using errcode = '22023';
  end if;
  -- NUEVO (2026-12-16, D1): atar cada actividad al operator del actor y validar ownership
  -- cross-operator en INSERT y UPDATE.
  v_op := app.intake_operator();
  if v_op is null then
    raise exception 'Tu usuario no pertenece al equipo de SOFA.' using errcode = '42501';
  end if;
  if p_lead is not null and not exists (
    select 1 from public.leads where id = p_lead and operator_id = v_op
  ) then
    raise exception 'El prospecto no pertenece a tu equipo.' using errcode = '22023';
  end if;
  if p_org is not null and not exists (
    select 1 from public.organizations where id = p_org and operator_id = v_op
  ) then
    raise exception 'El cliente no pertenece a tu equipo.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_actor;
  if p_id is null then
    insert into public.marketing_activities
      (operator_id, activity_date, channel, kind, lead_id, organization_id, subject, outcome, notes, actor_id, actor_name_cached)
    values (v_op, coalesce(p_activity_date, current_date), p_channel, p_kind, p_lead, p_org,
       trim(p_subject), coalesce(p_outcome, 'pendiente'), nullif(trim(coalesce(p_notes, '')), ''),
       v_actor, v_name)
    returning id into v_id;
  else
    update public.marketing_activities set
      activity_date = coalesce(p_activity_date, activity_date),
      channel = coalesce(p_channel, channel), kind = coalesce(p_kind, kind),
      lead_id = p_lead, organization_id = p_org,
      subject = coalesce(trim(p_subject), subject),
      outcome = coalesce(p_outcome, outcome),
      notes = nullif(trim(coalesce(p_notes, '')), '')
      where id = p_id and operator_id = v_op returning id into v_id;
    if v_id is null then raise exception 'Actividad no encontrada.' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end $function$;
