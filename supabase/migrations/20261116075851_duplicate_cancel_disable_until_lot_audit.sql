-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261116075851  name: duplicate_cancel_disable_until_lot_audit

-- SOFA · Duplicados: se deshabilita la ejecución de cancel_duplicate_line hasta resolver un defecto de diseño.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-11-16).
--
-- Motivo: una reclamación en 'anulada_duplicado' sigue perteneciendo a su lote. Al radicar el lote,
-- app.sync_claims_from_submission la pasa a 'radicada' (no está en su lista de exclusiones), y las
-- funciones y vistas que totalizan por lote la siguen contando. Se facturaría el duplicado.
-- Hoy hay 0 reclamaciones anuladas; con esto no se puede crear ninguna.
-- Para rehabilitar: grant execute on function public.cancel_duplicate_line(uuid, uuid) to authenticated;
revoke execute on function public.cancel_duplicate_line(uuid, uuid) from authenticated;
comment on function public.cancel_duplicate_line(uuid, uuid) is
  'DESHABILITADA para authenticated (2026-11-16): la reclamación anulada sigue en su lote y se radicaría. No rehabilitar sin excluir anulada_duplicado de app.sync_claims_from_submission y de los totales por lote.';
