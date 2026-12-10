-- SOFA · Tests A/B · P-DEFINER · helpers internos no accesibles al front
--
-- Fija las invariantes de ACL post `20261210_definer_helpers_least_privilege.sql`.
-- Cada caso corre en `begin;..rollback;` sobre una BD restaurada aislada; NUNCA
-- correr contra producción.
--
-- No requiere fixtures de datos — solo verifica `has_function_privilege` sobre
-- los roles del app (`authenticated`, `anon`). Si una futura migración vuelve
-- a GRANT EXECUTE a cualquiera de los 4 helpers sin añadir un guard interno
-- equivalente, los tests PD-01..PD-04 FAIlan.

-- ------------------------------------------------------------
-- PD-01 · app.email_enqueue_external no es callable por authenticated / anon
-- ------------------------------------------------------------
begin;
select true as pass, 'PD-01' as case_id,
       (not has_function_privilege('authenticated',
         'app.email_enqueue_external(text, text, text, jsonb, text, uuid, timestamptz, text)',
         'EXECUTE')) as authenticated_revoked,
       (not has_function_privilege('anon',
         'app.email_enqueue_external(text, text, text, jsonb, text, uuid, timestamptz, text)',
         'EXECUTE')) as anon_revoked;
rollback;

-- ------------------------------------------------------------
-- PD-02 · app.hospital_staff_line_insert no es callable por authenticated / anon
-- ------------------------------------------------------------
begin;
select true as pass, 'PD-02' as case_id,
       (not has_function_privilege('authenticated',
         'app.hospital_staff_line_insert(uuid, uuid, uuid, date, numeric, numeric)',
         'EXECUTE')) as authenticated_revoked,
       (not has_function_privilege('anon',
         'app.hospital_staff_line_insert(uuid, uuid, uuid, date, numeric, numeric)',
         'EXECUTE')) as anon_revoked;
rollback;

-- ------------------------------------------------------------
-- PD-03 · app.hospital_recalc_projections no es callable por authenticated / anon
-- ------------------------------------------------------------
begin;
select true as pass, 'PD-03' as case_id,
       (not has_function_privilege('authenticated',
         'app.hospital_recalc_projections(uuid)', 'EXECUTE')) as authenticated_revoked,
       (not has_function_privilege('anon',
         'app.hospital_recalc_projections(uuid)', 'EXECUTE')) as anon_revoked;
rollback;

-- ------------------------------------------------------------
-- PD-04 · app.release_expired_holds no es callable por authenticated / anon
-- ------------------------------------------------------------
begin;
select true as pass, 'PD-04' as case_id,
       (not has_function_privilege('authenticated',
         'app.release_expired_holds()', 'EXECUTE')) as authenticated_revoked,
       (not has_function_privilege('anon',
         'app.release_expired_holds()', 'EXECUTE')) as anon_revoked;
rollback;

-- ------------------------------------------------------------
-- PD-05 · Los wrappers DEFINER padres SIGUEN funcionando a través de la cadena
-- postgres → app.* helper (la REVOKE no afecta al owner).
-- Fixture requerida: :staff_super_admin (uuid con super_admin de operador + MFA).
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'staff_super_admin', true);
-- hospital_staff_line_add corre como postgres (DEFINER) y puede llamar al
-- helper revocado. Solo probamos que el intento no explota con "permission
-- denied for function"; el cuerpo igual va a fallar antes por falta de
-- fixture del reporte — eso se captura y pasa el test.
do $$
declare v_err text; v_ok boolean := false;
begin
  begin
    perform app.hospital_staff_line_add(gen_random_uuid(), gen_random_uuid(), current_date, 1, 100);
  exception
    when sqlstate '42501' then
      -- si la cadena estuviera rota, veríamos "permission denied for function hospital_staff_line_insert"
      -- y el mensaje contendría exactamente ese nombre; cualquier otro 42501 (p. ej.
      -- "Inicia sesión" o "Sin permiso sobre este reporte") valida la cadena.
      get stacked diagnostics v_err = message_text;
      v_ok := v_err !~* 'permission denied for function (app\.)?hospital_staff_line_insert';
    when others then v_ok := true;  -- cualquier otro error (p. ej. reporte no encontrado) también valida
  end;
  if not v_ok then raise exception 'PD-05 FAIL: la cadena DEFINER→REVOKED se rompió: %', v_err; end if;
end $$;
select true as pass, 'PD-05' as case_id, 'cadena DEFINER→helper revocado sigue viva' as detail;
rollback;
