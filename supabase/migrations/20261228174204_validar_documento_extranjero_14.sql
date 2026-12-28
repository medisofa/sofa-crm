-- Ya aplicado en producción (Supabase apply_migration 2026-12-28).
SET LOCAL lock_timeout = '3s';
-- Segundo paso separado para evitar mantener un bloqueo exclusivo durante el recorrido.
ALTER TABLE public.service_lines VALIDATE CONSTRAINT service_lines_patient_doc_check;
