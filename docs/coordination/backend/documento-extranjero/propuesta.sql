-- Propuesta pendiente de revisión. Ejecutar completa y una sola vez.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL search_path = pg_catalog, public;

-- Conservar las reglas de negocio, permisos y configuración de cada función.
-- Si cambió cualquier fragmento esperado, abortar la transacción completa.
DO $patch$
DECLARE
  item record;
  ddl text;
  target regprocedure;
BEGIN
  IF (SELECT pg_get_constraintdef(oid) FROM pg_constraint
      WHERE conrelid = 'public.service_lines'::regclass AND conname = 'service_lines_patient_doc_check')
      IS DISTINCT FROM $old$CHECK (((patient_doc IS NULL) OR (patient_doc ~ '^\d{11}$'::text)))$old$ THEN
    RAISE EXCEPTION 'Restricción de documento desconocida. Revisar antes de continuar.';
  END IF;
  FOR item IN SELECT * FROM (VALUES
    ('app.dq_evaluate(uuid,uuid,text,text,text,uuid)',
     $s$if v_doc !~ '^[0-9]{11}$' then$s$,
     $s$if v_doc !~ '^([0-9]{11}|[0-9]{14})$' then$s$),
    ('app.dq_evaluate(uuid,uuid,text,text,text,uuid)',
     $s$La cédula «%s» debe tener 11 números (tiene %s). Revísela contra la cédula del paciente; si el paciente no tiene cédula (menor de edad o extranjero), deje la casilla vacía y anote el documento en Observaciones.$s$,
     $s$El documento «%s» tiene %s caracteres. Se requieren 11 dígitos para la cédula dominicana o 14 dígitos para el documento extranjero.$s$),
    ('app.dq_evaluate(uuid,uuid,text,text,text,uuid)',
     $s$if found and not app.cedula_valida(v_doc) then$s$,
     $s$if found and length(v_doc) = 11 and not app.cedula_valida(v_doc) then$s$),
    ('public.import_service_lines(uuid,jsonb,boolean)',
     $s$v_doc := nullif(regexp_replace(coalesce(r->>'cedula', ''), '\D', '', 'g'), '');$s$,
     $s$v_doc := nullif(regexp_replace(coalesce(r->>'cedula', ''), '[\s-]', '', 'g'), '');$s$),
    ('public.import_service_lines(uuid,jsonb,boolean)',
     $s$if v_doc is not null and length(v_doc) <> 11 then raise exception 'Cédula del afiliado inválida (11 dígitos)'$s$,
     $s$if v_doc is not null and v_doc !~ '^([0-9]{11}|[0-9]{14})$' then raise exception 'Documento inválido. Se requieren 11 o 14 dígitos.'$s$),
    ('public.attend_appointment(uuid,uuid,numeric,text,uuid,text,text)',
     $s$v_doc := regexp_replace(coalesce(a.patient_doc, ''), '\D', '', 'g');$s$,
     $s$v_doc := regexp_replace(coalesce(a.patient_doc, ''), '[\s-]', '', 'g');$s$),
    ('public.attend_appointment(uuid,uuid,numeric,text,uuid,text,text)',
     $s$if length(v_doc) <> 11 then v_doc := null; end if;$s$,
     $s$if v_doc !~ '^([0-9]{11}|[0-9]{14})$' then v_doc := null; end if;$s$)
  ) AS patches(signature, before_text, after_text)
  LOOP
    target := item.signature::regprocedure;
    ddl := pg_get_functiondef(target);
    IF array_length(string_to_array(ddl, item.before_text), 1) IS DISTINCT FROM 2 THEN
      RAISE EXCEPTION 'Definición inesperada en %. Revisar antes de continuar.', target;
    END IF;
    EXECUTE replace(ddl, item.before_text, item.after_text);
  END LOOP;
END
$patch$;

ALTER TABLE public.service_lines
  ADD CONSTRAINT service_lines_patient_doc_format
  CHECK (patient_doc IS NULL OR patient_doc ~ '^([0-9]{11}|[0-9]{14})$') NOT VALID;
ALTER TABLE public.service_lines DROP CONSTRAINT service_lines_patient_doc_check;
ALTER TABLE public.service_lines RENAME CONSTRAINT service_lines_patient_doc_format TO service_lines_patient_doc_check;
COMMIT;
