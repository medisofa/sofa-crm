DO $test$
DECLARE
  d text;
  esperado text := '00100000009999';
BEGIN
  IF app.dq_evaluate(null,null,null,esperado,null,null) IS DISTINCT FROM 'ok'
     OR app.dq_evaluate(null,null,null,'00000000001',null,null) IS DISTINCT FROM 'verificador'
     OR app.dq_evaluate(null,null,null,'123',null,null) NOT LIKE '%14 dígitos%'
     OR public.attend_appointment(null,null,null,'001-0000000-9999',null,null,null) IS DISTINCT FROM esperado
     OR public.import_service_lines(null,'{"cedula":"001 0000000 9999"}',true) IS DISTINCT FROM esperado THEN
    RAISE EXCEPTION 'Fallo de validación, cita o importación';
  END IF;
  INSERT INTO public.service_lines VALUES (NULL), ('00000000001'), (esperado);
  FOREACH d IN ARRAY ARRAY['','1234567890','123456789012','1234567890123','123456789012345','00100000009999A'] LOOP
    BEGIN
      INSERT INTO public.service_lines VALUES (d);
      RAISE EXCEPTION 'La tabla aceptó un documento inválido';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    IF d <> '' THEN
      BEGIN
        PERFORM public.import_service_lines(null,jsonb_build_object('cedula',d),true);
        RAISE EXCEPTION 'Importación inválida';
      EXCEPTION WHEN invalid_parameter_value THEN NULL;
      END;
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM public.service_lines) <> 6 OR EXISTS (
    SELECT FROM pg_proc p, aclexplode(p.proacl) a
    WHERE p.oid = 'public.import_service_lines(uuid,jsonb,boolean)'::regprocedure AND a.grantee = 0
  ) THEN RAISE EXCEPTION 'Cambió el conteo o los permisos'; END IF;
END
$test$;
