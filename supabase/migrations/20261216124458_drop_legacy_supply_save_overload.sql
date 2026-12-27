-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216124458  name: drop_legacy_supply_save_overload


-- SOFA · Deuda técnica D3 · Dropear overload legacy de supply_save
-- El frontend (js/modules/insumos.js) siempre llama con p_reorder_point.
-- El overload de 9 args sin p_reorder_point no es alcanzable; mantenerlo
-- confunde al que lee pg_proc y oculta el contrato real.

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
