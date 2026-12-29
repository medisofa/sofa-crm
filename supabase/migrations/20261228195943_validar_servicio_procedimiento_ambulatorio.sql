-- Ya aplicado en producción (Supabase apply_migration 2026-12-28).
SET LOCAL lock_timeout = '3s';
ALTER TABLE public.service_lines VALIDATE CONSTRAINT service_lines_care_mode_chk;
