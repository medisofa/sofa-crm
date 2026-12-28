-- Solo para una base desechable VACÍA. Dobles mínimos de las tres funciones.
CREATE SCHEMA app;
CREATE TABLE public.service_lines(patient_doc text CONSTRAINT service_lines_patient_doc_check
  CHECK (patient_doc IS NULL OR patient_doc ~ '^\d{11}$'));
INSERT INTO public.service_lines VALUES ('00000000001'), (NULL);
CREATE FUNCTION app.cedula_valida(text) RETURNS boolean LANGUAGE sql AS 'SELECT false';
CREATE FUNCTION app.dq_evaluate(uuid,uuid,text,text,text,uuid) RETURNS text LANGUAGE plpgsql AS $$
declare v_doc text := $4;
begin
 if v_doc !~ '^[0-9]{11}$' then
   return format('La cédula «%s» debe tener 11 números (tiene %s). Revísela contra la cédula del paciente; si el paciente no tiene cédula (menor de edad o extranjero), deje la casilla vacía y anote el documento en Observaciones.',v_doc,length(v_doc));
 end if;
 perform 1;
 if found and not app.cedula_valida(v_doc) then return 'verificador'; end if;
 return 'ok';
end $$;
CREATE FUNCTION public.import_service_lines(uuid,jsonb,boolean) RETURNS text LANGUAGE plpgsql AS $$
declare v_doc text; r jsonb := $2;
begin
 v_doc := nullif(regexp_replace(coalesce(r->>'cedula', ''), '\D', '', 'g'), '');
 if v_doc is not null and length(v_doc) <> 11 then raise exception 'Cédula del afiliado inválida (11 dígitos)' using errcode = '22023'; end if;
 insert into public.service_lines values(v_doc);
 return v_doc;
end $$;
CREATE FUNCTION public.attend_appointment(uuid,uuid,numeric,text,uuid,text,text) RETURNS text LANGUAGE plpgsql AS $$
declare a record; v_doc text;
begin
 select $4 as patient_doc into a;
 v_doc := regexp_replace(coalesce(a.patient_doc, ''), '\D', '', 'g');
 if length(v_doc) <> 11 then v_doc := null; end if;
 return v_doc;
end $$;
REVOKE EXECUTE ON FUNCTION public.import_service_lines(uuid,jsonb,boolean) FROM PUBLIC;
