-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209131105  name: assistant_scopes_can_hc_default_false


-- P0 · aprobación de acceso clínico: el asistente recién asignado NO hereda
-- acceso a historia clínica por default. Debe ser autorizado explícitamente
-- por el médico desde «Mis asistentes» (public.set_consult_assistant_permissions).
--
-- Cambio: assistant_scopes.can_hc  default true  →  default false
-- Afecta: INSERTs futuros vía set_assistant_scope() (la RPC de alta no pasa can_hc).
-- No altera filas existentes.
-- Reversible: alter column can_hc set default true;

alter table public.assistant_scopes
  alter column can_hc set default false;
