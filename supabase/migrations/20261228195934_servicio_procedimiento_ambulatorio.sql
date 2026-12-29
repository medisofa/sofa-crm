-- Ya aplicado en producción (Supabase apply_migration 2026-12-28).
SET LOCAL lock_timeout = '3s';
DO $migration$
DECLARE
  old_rule text;
BEGIN
  SELECT pg_get_constraintdef(oid) INTO STRICT old_rule
  FROM pg_constraint WHERE conrelid = 'public.service_lines'::regclass
    AND conname = 'service_lines_care_mode_chk' AND convalidated;
  IF old_rule <> $old$CHECK (((care_mode IS NULL) OR (care_mode = ANY (ARRAY['ambulatorio'::text, 'emergencia'::text, 'internamiento'::text, 'consultorio'::text, 'hospitalizacion'::text, 'cirugia'::text, 'uci'::text]))))$old$ THEN
    RAISE EXCEPTION 'Revisar los servicios vigentes antes de ampliar la restricción';
  END IF;
  INSERT INTO public.care_modes(code,label,base_mode,sort_order,legacy)
    VALUES ('procedimiento','Procedimiento','ambulatorio',6,false);
  ALTER TABLE public.service_lines DROP CONSTRAINT service_lines_care_mode_chk,
    ADD CONSTRAINT service_lines_care_mode_chk CHECK (care_mode IS NULL OR care_mode IN
    ('ambulatorio','emergencia','internamiento','consultorio','hospitalizacion','cirugia','uci','procedimiento')) NOT VALID;
END
$migration$;
