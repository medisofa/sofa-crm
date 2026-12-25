-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   desde producción. Las 5 funciones ya están aplicadas allí; este
--                   archivo las versiona por primera vez. Comparte el guard de aborto
--                   con los snapshots previos del CORE + clínico.
--                   Parte de ETAPA 02 (#360), PR 8.2 — PLUMBING del harness QA.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 8.2 DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261226000000_core_qa_harness_plumbing_snapshot.sql
-- Fecha de captura: 2026-12-24 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 8.2)
--
-- ⚠ CAMBIO DE ALCANCE RESPECTO AL ROADMAP ORIGINAL DE #360
-- --------------------------------------------------------
-- El roadmap original planteaba PR 8.2 + 8.3 + 8.4 como "QA harness en 3
-- partes de ~40 funciones cada uno". Al extraer el inventario real vi que:
--
--   - Hay 124 funciones en schema `app` del harness QA (no ~120):
--       3 helpers `app._test_*`
--       2 funciones de plumbing `app.qa_patch`, `app.qa_run_all`
--       1 función coordinadora legacy `app.qa_run_tests()` (29 KB)
--       118 suites `app.qa_run_tests_*`
--
--   - Los DDLs individuales de las suites son ENORMES. La más grande es
--     `qa_run_tests_rendimiento` con **182 KB de SQL**. Otras suites:
--
--       qa_run_tests_expediente      137 KB
--       qa_run_tests_suscripcion     123 KB
--       qa_run_tests_calidad_dato    117 KB
--       qa_run_tests_bandeja         113 KB
--       qa_run_tests_avisos           98 KB
--       qa_run_tests_conciliacion     97 KB
--       qa_run_tests_camara           97 KB
--       qa_run_tests_blindaje_2       93 KB
--       qa_run_tests_tarifas_versiones 88 KB
--       qa_run_tests_golive           87 KB
--       qa_run_tests_planes           86 KB
--       qa_run_tests_reconsideracion  73 KB
--       qa_run_tests_blindaje_1       67 KB
--
--     Total del harness: ~3 MB de SQL.
--
--   - Un PR con 40 suites daría un archivo de 500 KB - 1 MB. GitHub no
--     renderiza diffs > 1 MB. Sería imposible de revisar.
--
-- DECISIÓN NUEVA (requiere actualizar #360):
-- ------------------------------------------
-- Este PR 8.2 versiona SOLO EL PLUMBING del harness: las 5 funciones core
-- que hacen que las 118 suites se puedan ejecutar y descubrir.
--
-- Las 118 suites individuales NO se versionan como snapshot masivo. Se
-- versionan BAJO DEMANDA cuando una suite se modifique, siguiendo el
-- patrón normal del repo (aplicada primero en prod, luego documentada).
-- Esto es coherente con CLAUDE.md §2 y con cómo ya se opera el resto del
-- schema.
--
-- Razones:
--   1. Reviewability: 500 KB - 1 MB por PR es no-reviewable.
--   2. Valor marginal: un snapshot byte-idéntico de 3 MB de código de
--      testing no sirve como referencia; nadie lo lee entero.
--   3. Patrón ya existente: toda modificación de una suite ya genera su
--      propia migración siguiendo "aplicada primero en prod".
--   4. Riesgo cero para db reset: las suites son opcionales (no bloquean
--      el schema). Faltarlas en un entorno nuevo no rompe la app, solo
--      significa que no hay tests ejecutables desde el SQL Editor hasta
--      que se añadan.
--
-- PRs 8.3 y 8.4 del roadmap de #360 QUEDAN ANULADOS. El inventario del
-- harness QA queda cubierto por este PR 8.2 (plumbing) + el patrón
-- existente para las suites. Comentar en #360.
--
-- QUÉ CAPTURA ESTE PR
-- -------------------
-- 5 funciones del plumbing (~3 KB total de DDL):
--
--   HELPERS DE TESTING (3) — simulan el contexto de ejecución:
--     1. app._test_uid() → uuid              — devuelve auth.uid()
--     2. app._test_visible_org_ids_sql()     — mock SQL de visible_org_ids
--     3. app._test_branch2() → SETOF uuid    — helper de branching staff↔client
--
--   PLUMBING EJECUTABLE (2):
--     4. app.qa_patch(regprocedure, text, text) — parchea función en runtime
--     5. app.qa_run_all() → TABLE(...)           — itera todas las suites
--
-- ============================================================================
-- 🔴 HALLAZGO DE SEGURIDAD [REVISIÓN] — grants PUBLIC en _test_* DEFINER
-- ============================================================================
--
-- `pg_proc.proacl` en producción muestra:
--
--   app._test_uid()                   grantees: ['-', 'postgres']
--   app._test_visible_org_ids_sql()   grantees: ['-', 'postgres']
--   app._test_branch2()               grantees: ['-', 'postgres']
--   app.qa_patch(...)                 grantees: ['postgres', 'service_role']
--   app.qa_run_all()                  grantees: ['postgres', 'service_role']
--
-- El grantee `'-'` en `aclexplode` significa **PUBLIC** (cualquier rol,
-- incluido `anon` y `authenticated`). Las 3 funciones `_test_*` son
-- SECURITY DEFINER con search_path = ''.
--
-- IMPACTO:
--   - `_test_uid()` es inofensiva (solo expone auth.uid() que ya es
--     público vía auth.uid() directamente).
--   - `_test_visible_org_ids_sql()` es MOCK de `visible_org_ids()` —
--     replica la misma lógica DEFINER que ya es llamable desde policies.
--     No añade exposición nueva, pero tampoco debería estar en la
--     superficie pública.
--   - `_test_branch2()` es MOCK del branch staff↔client. Expone la lista
--     de clients visibles al usuario (ya accesible vía policies). Igual
--     que arriba: no añade exposición, pero no debería ser pública.
--
-- Son mocks de testing. Deberían tener:
--   REVOKE EXECUTE ON FUNCTION app._test_uid() FROM PUBLIC;
--   REVOKE EXECUTE ON FUNCTION app._test_uid() FROM anon, authenticated;
--   GRANT  EXECUTE ON FUNCTION app._test_uid() TO service_role;
--   -- (equivalente para las otras 2)
--
-- Este snapshot informativo NO corrige la vulnerabilidad: solo la
-- versiona tal cual está en prod. Es la misma clase de finding que
-- bloqueó parte de PR #336.
--
-- PROPUESTA DE REMEDIACIÓN (a decidir):
--   Opción 1: PR correctivo inmediato (recomendado) — abre un issue
--             tipo "SEG" que ejecute el REVOKE/GRANT en prod, luego
--             crea migración con nota "ya aplicado en producción".
--   Opción 2: Cubrir en PR Pfinal de ETAPA 02 junto con otros
--             hardening de permisos.
--   Opción 3: Dejar como está — las 3 funciones son réplicas de lógica
--             ya disponible, no hay exfiltración nueva.
--
-- ============================================================================
-- HALLAZGOS MENORES
-- ============================================================================
--
-- A. 🔑 `app.qa_run_all()` tiene un check anti-ejecución desde la app:
--
--      if auth.uid() is not null then
--        raise exception '... solo se ejecuta desde el SQL Editor'
--          using errcode = '42501';
--      end if;
--
--    Patrón para "operación solo desde consola admin". Replicable.
--
-- B. 🔑 `app.qa_patch` es un META-TOOL peligroso: modifica el DDL de
--    una función en runtime con `EXECUTE replace(src, p_old, p_new)`.
--    Correctamente restringido a `postgres` + `service_role`.
--
--    Semántica:
--      - Si el fragmento nuevo ya aparece: retorna 'ya estaba' (idempotente)
--      - Si el fragmento viejo aparece 1 vez: hace el replace y retorna 'aplicado'
--      - Cualquier otro caso: raise exception con conteo
--
--    Se usa para parches idempotentes de funciones durante migraciones de
--    QA. Es el equivalente SQL-nativo de `sed -i` sobre un `pg_get_functiondef`.
--
-- C. 🔑 `_test_visible_org_ids_sql()` es el MOCK PARA PRUEBAS de
--    `app.visible_org_ids()` (versionada en PR #353). La lógica es casi
--    idéntica pero expuesta como SQL puro para que las suites puedan
--    diffear contra ella y detectar drift cuando se modifica la original.
--
--    Si alguien cambia `visible_org_ids` sin sincronizar este mock, las
--    suites QA detectan el drift. Patrón de "mock-as-test-oracle".
--
-- D. 🔑 `qa_run_all` mantiene una LISTA EXPLÍCITA de suites "legacy"
--    (`v_old text[]`) que fallan en prod porque las reglas de negocio
--    cambiaron (ej: SLA de evidencia de entrega). Esas suites todavía
--    existen pero se marcan como "correr en proyecto de pruebas". Es
--    un patrón de deprecation suave sin eliminar código.
--
-- E. 🔑 Las 118 suites `qa_run_tests_*` tienen todas la MISMA firma de
--    retorno `TABLE(n integer, resultado text, prueba text, detalle text)`
--    (con 3 excepciones legacy: `qa_run_tests_exclusion_duplicados`,
--    `qa_run_tests_hospital_progress`, `qa_run_tests_claim_progress` que
--    usan `TABLE(prueba text, resultado text, detalle text)` sin `n`).
--
--    `qa_run_all` lee ambas formas vía `coalesce(v_first->>'resultado',
--    v_first->>'result', '¿?')`.
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-24, PR 8.2 de #360) — no ejecutable en '
    'limpio todavía. Captura solo el PLUMBING del harness QA; las 118 '
    'suites qa_run_tests_* se versionan bajo demanda cuando se modifican '
    '(patrón estándar del repo, no snapshot masivo). Ver #360 para el '
    'cambio de alcance (anula PRs 8.3 y 8.4 del roadmap).';
end $$;


-- ============================================================================
-- 1. app._test_uid() → uuid
--    Mock trivial de auth.uid() para tests. Expone cero información nueva.
--    [REVISIÓN] Tiene EXECUTE a PUBLIC. Ver hallazgo mayor arriba.
-- ============================================================================
CREATE OR REPLACE FUNCTION app._test_uid()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select auth.uid() $function$;


-- ============================================================================
-- 2. app._test_visible_org_ids_sql() → SETOF uuid
--    Mock SQL puro de app.visible_org_ids() para que las suites QA puedan
--    diffear contra la implementación real y detectar drift.
--    Lógica equivalente: staff miembro con MFA + branch staff→client.
--    [REVISIÓN] Tiene EXECUTE a PUBLIC. Ver hallazgo mayor arriba.
-- ============================================================================
CREATE OR REPLACE FUNCTION app._test_visible_org_ids_sql()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select ou.organization_id
    from public.organization_users ou
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
    join public.roles r0 on r0.code = ou.role_code
   where ou.user_id = auth.uid() and ou.is_active and ou.role_code not in ('capturer', 'asistente') and (not r0.is_staff or app.mfa_ok())
  union
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = auth.uid() and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = auth.uid() and a.client_org_id = c.id) );
$function$;


-- ============================================================================
-- 3. app._test_branch2() → SETOF uuid
--    Mock del branch staff↔client del árbol visible_org_ids. Expone la
--    lista de organizations client visibles al usuario staff actual.
--    [REVISIÓN] Tiene EXECUTE a PUBLIC. Ver hallazgo mayor arriba.
-- ============================================================================
CREATE OR REPLACE FUNCTION app._test_branch2()
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select c.id
    from public.organizations c
    join public.organization_users ou on ou.organization_id = c.operator_id and ou.user_id = auth.uid() and ou.is_active
    join public.roles r    on r.code = ou.role_code and r.is_staff
    join public.profiles p on p.id = ou.user_id and p.is_active and not p.must_change_password
   where c.kind = 'client' and app.mfa_ok()
     and ( ou.role_code in ('super_admin','admin')
           or exists (select 1 from public.staff_client_access a where a.user_id = auth.uid() and a.client_org_id = c.id) );
$function$;


-- ============================================================================
-- 4. app.qa_patch(regprocedure, text, text) → text
--    META-TOOL de parcheo: lee el DDL de una función, hace replace y la
--    recrea. Idempotente (detecta "ya aplicado"). SOLO service_role +
--    postgres pueden ejecutarla.
--    SECURITY INVOKER (no DEFINER) — correcto, el caller debe tener
--    privilegios para recrear la función.
-- ============================================================================
CREATE OR REPLACE FUNCTION app.qa_patch(p_fn regprocedure, p_old text, p_new text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  src text := pg_get_functiondef(p_fn);
  n_old int := (length(src) - length(replace(src, p_old, ''))) / greatest(length(p_old), 1);
  n_new int := (length(src) - length(replace(src, p_new, ''))) / greatest(length(p_new), 1);
begin
  -- Ya aplicado (también cuando el fragmento nuevo contiene al viejo, como en los parches que agregan líneas antes)
  if n_new >= 1 and (n_old = 0 or strpos(p_new, p_old) > 0) then
    return 'ya estaba';
  elsif n_old = 1 then
    execute replace(src, p_old, p_new);
    return 'aplicado';
  end if;
  raise exception 'No se pudo parchar %: el fragmento aparece % veces (debe aparecer 1). Revise que la suite sea la de su migración original: «%»',
    p_fn, n_old, left(p_old, 120);
end $function$;


-- ============================================================================
-- 5. app.qa_run_all() → TABLE(prueba, resultado, detalle, nota)
--    Coordinador: itera TODAS las funciones `app.qa_run_tests*` sin args
--    y ejecuta cada una, capturando resultado y excepciones. Bloqueado a
--    auth.uid() IS NULL (SQL Editor exclusivo). Mantiene lista de suites
--    legacy que fallan en prod por evolución de reglas de negocio.
-- ============================================================================
CREATE OR REPLACE FUNCTION app.qa_run_all()
 RETURNS TABLE(prueba text, resultado text, detalle text, nota text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare f text; v jsonb; v_first jsonb;
  -- Pruebas anteriores a la 064: en producción fallan porque se exige evidencia de entrega para radicar (no es una falla del sistema)
  v_old text[] := array['qa_run_tests','qa_run_tests_radicaciones','qa_run_tests_bi','qa_run_tests_ecf','qa_run_tests_finanzas','qa_run_tests_delete_submission',
                        'qa_run_tests_postradicacion','qa_run_tests_radicacion_oficina','qa_run_tests_reclamaciones','qa_run_tests_expediente','qa_run_tests_import_claims',
                        'qa_run_tests_glosas_normativa','qa_run_tests_honorarios_v2','qa_run_tests_estabilizacion','qa_run_tests_reinicio','qa_run_tests_produccion',
                        'qa_run_tests_cumplimiento','qa_run_tests_guard_line_check','qa_run_tests_tarifarios','qa_run_tests_crm','qa_run_tests_comercial',
                        'qa_run_tests_habilitacion','qa_run_tests_inteligencia','qa_run_tests_consultorio','qa_run_tests_centro_modalidad','qa_run_tests_usuarios_centros',
                        'qa_run_tests_permisos_secretaria','qa_run_tests_modulos'];
begin
  if auth.uid() is not null then raise exception 'La revisión general solo se ejecuta desde el SQL Editor' using errcode = '42501'; end if;
  for f in select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'app' and p.proname like 'qa\_run\_tests%' and p.pronargs = 0 order by p.proname loop
    begin
      execute format('select jsonb_agg(to_jsonb(t)) from app.%I() t', f) into v;
      select x into v_first from jsonb_array_elements(coalesce(v, '[]'::jsonb)) x order by (x->>'n')::int nulls last limit 1;
      prueba := f;
      resultado := coalesce(v_first->>'resultado', v_first->>'result', '¿?');
      detalle := coalesce(v_first->>'prueba', v_first->>'detalle', left(v_first::text, 200));
      nota := case when f = any (v_old) and resultado <> 'TODO OK' then 'Prueba antigua: correr en un proyecto de pruebas (exige evidencia de entrega)' end;
    exception when others then
      prueba := f; resultado := 'ERROR'; detalle := left(sqlerrm, 200);
      nota := case when f = any (v_old) then 'Prueba antigua: correr en un proyecto de pruebas' end;
    end;
    return next;
  end loop;
end
$function$;


-- ============================================================================
-- Grants originales en producción (documentados, NO re-aplicados)
-- ============================================================================
--
-- En prod:
--   app._test_uid(), _test_visible_org_ids_sql(), _test_branch2():
--     GRANT EXECUTE TO PUBLIC    -- ver hallazgo [REVISIÓN]
--     GRANT EXECUTE TO postgres
--
--   app.qa_patch(regprocedure, text, text):
--     GRANT EXECUTE TO postgres
--     GRANT EXECUTE TO service_role
--
--   app.qa_run_all():
--     GRANT EXECUTE TO postgres
--     GRANT EXECUTE TO service_role
--
-- Pfinal de ETAPA 02 debe decidir si revocar PUBLIC de las `_test_*` como
-- parte del hardening general, o si abrir un PR correctivo aparte.
-- ============================================================================


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 8.2 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 63 objetos del CORE + clínico + QA
-- plumbing versionados (58 anteriores + 5 de este PR).
--
-- PRs 8.3 y 8.4 del roadmap de #360 ANULADOS por cambio de alcance.
-- Las 118 suites qa_run_tests_* se versionan bajo demanda cuando se
-- modifican, siguiendo el patrón aplicada-primero del repo.
--
-- Siguiente en #360: PR 9 — Bootstrap (handle_new_user + bootstrap_super_admin).
