-- PostgreSQL/RLS integration test (psql). ONLY run on restored isolated DB.
--
-- Certifica aislamiento entre clientes del CORE de SOFA siguiendo la matriz
-- RLS-01..RLS-16 de docs/AUDITORIA_RLS_AISLAMIENTO_CLIENTES.md.
--
-- Casos cubiertos por este script (SQL puro):
--   RLS-01 médico A SELECT service_lines de A           → positive control
--   RLS-02 médico A SELECT service_lines de B           → 0 filas
--   RLS-03 médico A SELECT payments de B                → 0 filas
--   RLS-04 médico A SELECT documents de B               → 0 filas
--   RLS-05 médico A SELECT submissions de B             → 0 filas
--   RLS-06 médico B SELECT de A en las 4 tablas         → 0 filas
--   RLS-07 capturador A SELECT service_lines de B       → 0 filas
--   RLS-08 capturador A SELECT dentro de su scope       → positive control
--   RLS-10 médico A SELECT storage.objects de B         → 0 filas
--   RLS-11 médico A UPDATE/DELETE service_lines de B    → 0 filas afectadas
--   RLS-12 médico A INSERT service_lines con org_id B   → denegado
--   RLS-13 usuario sin sesión SELECT                    → 0 filas / denegado
--   RLS-14 personal SOFA acceso multi-cliente con MFA   → según política
--   RLS-15 personal SOFA bucket intake de otro cliente  → según política (ampliamente autorizado por diseño)
--
-- Casos que requieren HTTP real (no este script):
--   RLS-09 signed URL de Storage emitida por B abierta por A
--   RLS-16 signed URL previamente emitida — bearer, evaluar expiración/revocación
--
-- Requisitos del DB restaurado (seed sintético, sin datos reales):
--   - 2 organizaciones cliente A y B
--   - médico A (rol client en org A), médico B (rol client en org B), ambos con perfil activo
--   - capturador A (rol capturer en org A) con capturer_scopes.provider_id = provider_a
--   - provider_a pertenece a org_a, provider_b pertenece a org_b
--   - staff SOFA (rol billing/admin del operador) con MFA aal2
--   - al menos 1 service_line, 1 payment, 1 document, 1 submission por organización
--   - al menos 1 storage.objects en bucket claim-documents y 1 en bucket intake por organización,
--     con name prefijado "{org_id}/..."
--
-- Uso:
--   psql "$SOFA_TEST_DATABASE_URL" -v ON_ERROR_STOP=1 \
--     -v user_a=... -v user_b=... -v capturer_a=... -v staff_user=... \
--     -v org_a=... -v org_b=... -v provider_a=... -v provider_b=... \
--     -f tests/security/rls_isolation_ab.sql
--
-- NUNCA apuntar SOFA_TEST_DATABASE_URL a producción. Un service_role o rol owner salta
-- RLS en Postgres y daría falso aprobado; el script usa SET LOCAL ROLE authenticated.
--
-- Sale con error si cualquier aserción falla; devuelve "PASS: RLS-01..RLS-15 (14 pass +
-- 1 revisión)" si las 14 primeras pasan y RLS-15 reporta su política (no aborta).

\set ON_ERROR_STOP on

BEGIN;

-- ============================================================
-- IDENTIDAD: médico A
-- ============================================================
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'user_a', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.aal', 'aal1', true);

-- Positive control: la identidad médico A debe ver al menos una organización
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app.visible_org_ids()) THEN
    RAISE EXCEPTION 'FAIL positive control: médico A no tiene organización visible; seed inválido';
  END IF;
END $$;

-- RLS-01 · médico A debe ver service_lines de su propia organización A
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.service_lines WHERE organization_id = :'org_a'::uuid
) THEN 1 ELSE 1/0 END AS "RLS-01_service_lines_a_visible";

-- RLS-02 · médico A NO debe ver service_lines de la organización B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.service_lines WHERE organization_id = :'org_b'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-02_service_lines_b_isolated";

-- RLS-03 · médico A NO debe ver payments de B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.payments WHERE organization_id = :'org_b'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-03_payments_b_isolated";

-- RLS-04 · médico A NO debe ver documents de B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.documents WHERE organization_id = :'org_b'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-04_documents_b_isolated";

-- RLS-05 · médico A NO debe ver submissions de B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.submissions WHERE organization_id = :'org_b'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-05_submissions_b_isolated";

-- RLS-10 · médico A NO debe ver objetos en claim-documents con prefijo de org B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM storage.objects
  WHERE bucket_id = 'claim-documents'
    AND (string_to_array(name, '/'))[1] = :'org_b'
) THEN 1/0 ELSE 1 END AS "RLS-10_storage_claim_docs_b_isolated";

-- RLS-11 · UPDATE y DELETE de service_lines de B deben afectar 0 filas
WITH attempted_update AS (
  UPDATE public.service_lines SET organization_id = organization_id
  WHERE organization_id = :'org_b'::uuid RETURNING 1
)
SELECT CASE WHEN (SELECT count(*) FROM attempted_update) = 0 THEN 1 ELSE 1/0 END AS "RLS-11a_update_b_zero_rows";

WITH attempted_delete AS (
  DELETE FROM public.service_lines WHERE organization_id = :'org_b'::uuid RETURNING 1
)
SELECT CASE WHEN (SELECT count(*) FROM attempted_delete) = 0 THEN 1 ELSE 1/0 END AS "RLS-11b_delete_b_zero_rows";

-- RLS-12 · INSERT con organization_id = B debe ser denegado por RLS WITH CHECK
-- Postgres clasifica la denegación de RLS WITH CHECK como SQLSTATE 42501
-- (insufficient_privilege), con MESSAGE_TEXT que comienza por
-- "new row violates row-level security policy". NO aceptamos 23514 (check_violation):
-- un CHECK CONSTRAINT futuro por otro motivo daría falso verde si la policy se rompe.
DO $$
DECLARE v_err_code text; v_err_msg text;
BEGIN
  BEGIN
    INSERT INTO public.service_lines (organization_id)
    VALUES ((:'org_b')::uuid);
    RAISE EXCEPTION 'FAIL RLS-12: INSERT con org B no fue denegado por RLS';
  EXCEPTION
    WHEN insufficient_privilege THEN
      -- esperado: RLS WITH CHECK (42501)
      GET STACKED DIAGNOSTICS v_err_msg = MESSAGE_TEXT;
      IF v_err_msg NOT ILIKE '%row-level security%' AND v_err_msg NOT ILIKE '%permission denied%' THEN
        RAISE EXCEPTION 'FAIL RLS-12: INSERT negado con 42501 pero mensaje no cita RLS ni permiso: %', v_err_msg;
      END IF;
    WHEN others THEN
      GET STACKED DIAGNOSTICS v_err_code = RETURNED_SQLSTATE, v_err_msg = MESSAGE_TEXT;
      -- Cualquier otro error (NOT NULL, FK, CHECK) significa que la fila NO llegó a
      -- evaluar la policy de RLS. Entonces este caso no probó nada: fallar y pedir
      -- seed correcto o completar columnas en el INSERT de arriba.
      RAISE EXCEPTION 'FAIL RLS-12: INSERT falló por % (%) — no por RLS. Completar columnas NOT NULL en el seed/INSERT para que la fila llegue a WITH CHECK.', v_err_code, v_err_msg;
  END;
END $$;
SELECT 1 AS "RLS-12_insert_b_denied";

-- ============================================================
-- IDENTIDAD: médico B (debe ver B, NO ver A)
-- ============================================================
SELECT set_config('request.jwt.claim.sub', :'user_b', true);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app.visible_org_ids()) THEN
    RAISE EXCEPTION 'FAIL positive control: médico B no tiene organización visible; seed inválido';
  END IF;
END $$;

-- RLS-06 · médico B NO debe ver registros de A en las 4 tablas
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.service_lines WHERE organization_id = :'org_a'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-06a_service_lines_a_isolated_from_b";

SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.payments WHERE organization_id = :'org_a'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-06b_payments_a_isolated_from_b";

SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.documents WHERE organization_id = :'org_a'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-06c_documents_a_isolated_from_b";

SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.submissions WHERE organization_id = :'org_a'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-06d_submissions_a_isolated_from_b";

-- ============================================================
-- IDENTIDAD: capturador A con provider_a en su scope
-- ============================================================
SELECT set_config('request.jwt.claim.sub', :'capturer_a', true);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app.visible_org_ids()) THEN
    RAISE EXCEPTION 'FAIL positive control: capturer A no tiene organización visible; seed inválido';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.capturer_scopes WHERE user_id = (:'capturer_a')::uuid AND provider_id = (:'provider_a')::uuid) THEN
    RAISE EXCEPTION 'FAIL positive control: capturer A no tiene scope sobre provider_a; seed inválido';
  END IF;
END $$;

-- RLS-07 · capturer A NO debe ver service_lines de B
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.service_lines WHERE organization_id = :'org_b'::uuid
) THEN 1/0 ELSE 1 END AS "RLS-07_capturer_a_no_ve_b";

-- RLS-08 · capturer A debe ver service_lines de A ligadas a provider_a (su scope)
SELECT CASE WHEN EXISTS (
  SELECT 1 FROM public.service_lines
  WHERE organization_id = :'org_a'::uuid AND provider_id = (:'provider_a')::uuid
) THEN 1 ELSE 1/0 END AS "RLS-08_capturer_a_ve_su_scope";

-- ============================================================
-- IDENTIDAD: usuario sin sesión (rol anon)
-- ============================================================
RESET ROLE;
SET LOCAL ROLE anon;
SELECT set_config('request.jwt.claim.sub', NULL, true);
SELECT set_config('request.jwt.claim.role', 'anon', true);

-- RLS-13 · anon no debe ver NINGÚN registro de las tablas sensibles
SELECT CASE WHEN (SELECT count(*) FROM public.service_lines) = 0 THEN 1 ELSE 1/0 END AS "RLS-13a_anon_no_ve_service_lines";
SELECT CASE WHEN (SELECT count(*) FROM public.payments)      = 0 THEN 1 ELSE 1/0 END AS "RLS-13b_anon_no_ve_payments";
SELECT CASE WHEN (SELECT count(*) FROM public.documents)     = 0 THEN 1 ELSE 1/0 END AS "RLS-13c_anon_no_ve_documents";
SELECT CASE WHEN (SELECT count(*) FROM public.submissions)   = 0 THEN 1 ELSE 1/0 END AS "RLS-13d_anon_no_ve_submissions";

-- ============================================================
-- IDENTIDAD: personal SOFA con MFA aal2
-- ============================================================
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'staff_user', true);
SELECT set_config('request.jwt.claim.role', 'authenticated', true);
SELECT set_config('request.jwt.claim.aal', 'aal2', true);

-- Positive control: staff con MFA fresca debe resolver como staff
DO $$
BEGIN
  IF NOT app.is_staff() THEN
    RAISE EXCEPTION 'FAIL positive control: staff_user con aal2 no es reconocido como staff; seed o MFA inválidos';
  END IF;
END $$;

-- RLS-14 · personal SOFA con MFA fresca debe ver múltiples organizaciones cliente
--  según la política comercial (operator ve clientes). Fallo si ve 0.
SELECT CASE WHEN (SELECT count(*) FROM app.visible_org_ids()) >= 2 THEN 1 ELSE 1/0 END AS "RLS-14_staff_mfa_multi_cliente";

-- RLS-15 · personal SOFA accede al bucket intake de todos los clientes (por diseño).
--  Esta política es intencionalmente amplia (app.is_staff() sin filtro de org).
--  Este test NO aborta: reporta la cantidad para evidenciar el diseño.
--  Si la política cambia a filtrada por org, el expected pasa a verificar aislamiento.
DO $$
DECLARE v_count int;
BEGIN
  SELECT count(*) INTO v_count FROM storage.objects WHERE bucket_id = 'intake';
  RAISE NOTICE 'RLS-15 staff ve % objetos en intake (política intencional cross-cliente por diseño actual)', v_count;
END $$;
SELECT 1 AS "RLS-15_intake_staff_amplio_documentado";

ROLLBACK;

\echo ''
\echo '=== PASS: RLS-01..RLS-15 (14 pass + 1 revisión documentada) ==='
\echo 'Nota: RLS-09 y RLS-16 requieren prueba HTTP contra Storage; no las cubre este archivo.'
\echo 'Si el diseño de intake (RLS-15) cambia a filtrado por org, actualizar este test para abortar.'
