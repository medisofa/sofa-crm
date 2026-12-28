-- Segundo paso separado para evitar mantener un bloqueo exclusivo durante el recorrido.
ALTER TABLE public.service_lines VALIDATE CONSTRAINT service_lines_patient_doc_check;
