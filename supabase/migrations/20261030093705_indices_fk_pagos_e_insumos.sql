-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030093705  name: indices_fk_pagos_e_insumos

-- Hallazgo del auditor de rendimiento: faltan índices cubriendo claves foráneas en las tablas
-- nuevas de esta sesión (patient_payments, supply_movements). Sin estos, un borrado o anulación
-- que dispare una verificación de integridad referencial por estas columnas hace table scan.
create index if not exists patient_payments_patient_idx on public.patient_payments(patient_id);
create index if not exists patient_payments_voided_by_idx on public.patient_payments(voided_by);
create index if not exists patient_payments_created_by_idx on public.patient_payments(created_by);
create index if not exists supply_movements_supply_idx on public.supply_movements(supply_id);
create index if not exists supply_movements_created_by_idx on public.supply_movements(created_by);
