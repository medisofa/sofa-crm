-- SOFA · Deuda técnica D3 · Dropear overload legacy de supply_save
-- Ya aplicada en producción (2026-12-16) via mcp__Supabase__apply_migration.
--
-- CONTEXTO
-- public.supply_save tenía dos overloads:
--   (uuid,uuid,text,text,text,numeric,boolean,uuid,boolean)                  ← legacy (9 args)
--   (uuid,uuid,text,text,text,numeric,boolean,uuid,boolean,numeric)          ← nueva con p_reorder_point
--
-- El frontend (js/modules/insumos.js línea 100) siempre llama con p_reorder_point:
--   rpc('supply_save', { ..., p_reorder_point: reorder.value === '' ? null : Number(reorder.value) })
-- Ninguna otra ruta JS o edge function invoca el overload legacy, así que es
-- código muerto que confunde al leer pg_proc.
--
-- No es un hallazgo de seguridad; ambos overloads hacían el mismo check
-- app.supply_access(p_org, 'admin'). El impacto es solo de mantenibilidad.
--
-- POST-DROP verificado:
--   SELECT ... FROM pg_proc WHERE proname='supply_save'
--     → solo queda el overload con p_reorder_point

DROP FUNCTION IF EXISTS public.supply_save(
  uuid,    -- p_org
  uuid,    -- p_id
  text,    -- p_code
  text,    -- p_name
  text,    -- p_unit
  numeric, -- p_unit_cost
  boolean, -- p_billable
  uuid,    -- p_procedure
  boolean  -- p_active
);
