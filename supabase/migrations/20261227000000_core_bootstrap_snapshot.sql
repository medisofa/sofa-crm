-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   y pg_get_triggerdef desde producción. Los 3 objetos ya están
--                   aplicados allí; este archivo los versiona por primera vez.
--                   Comparte el guard de aborto con los snapshots previos.
--                   Parte de ETAPA 02 (#360), PR 9 — Bootstrap mínimo.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 9 DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261227000000_core_bootstrap_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 9 — Bootstrap mínimo)
--
-- QUÉ ES ESTO
-- -----------
-- 3 objetos que, SIN ellos, un entorno nuevo con `supabase db reset` queda
-- inoperable desde el primer signup:
--
--   1. app.handle_new_user() → trigger
--      Función trigger que crea un perfil al insertar en auth.users.
--
--   2. ON TRIGGER auth.users AFTER INSERT → app.handle_new_user()
--      Ata la función anterior a cada nuevo usuario de Auth.
--      SIN ESTE TRIGGER, los usuarios creados en Supabase Auth quedan
--      huérfanos: nunca tienen fila en public.profiles y la app rompe en
--      cualquier policy que haga `JOIN public.profiles`.
--
--   3. app.bootstrap_super_admin(p_email text, p_full_name text DEFAULT NULL)
--      One-shot ejecutable desde SQL Editor que convierte a un usuario en
--      Super Admin de la organización operadora. Sin esto, un entorno nuevo
--      no tiene forma de crear el primer super_admin (loop: para crear al
--      super_admin hay que ser super_admin).
--
-- Con este merge, el ciclo de bootstrap queda cerrado:
--   1. `supabase db reset` arma schema
--   2. Operador crea usuario en Supabase Auth → handle_new_user crea profile
--   3. Operador abre SQL Editor y ejecuta
--      `select app.bootstrap_super_admin('me@sofa.com')` → upgrade a super_admin
--   4. Sistema queda operable
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔴 DEPENDENCIA NO VERSIONADA — seed de la organización operadora
--
--    bootstrap_super_admin busca `public.organizations WHERE kind = 'operator'
--    ORDER BY created_at LIMIT 1`. Si no hay ninguna fila operator, lanza:
--
--      "No existe la organización operadora. Ejecute 005_seed_catalogs.sql"
--
--    Esa migración `005_seed_catalogs.sql` NO está en este repo. Tampoco
--    está versionada en nuestros snapshots. Un entorno nuevo tras el merge
--    de este PR seguirá sin poder ejecutar bootstrap_super_admin porque no
--    tendrá fila operator.
--
--    PROPUESTA: en Pfinal de ETAPA 02, incluir un seed mínimo (idempotente)
--    de la organización operator "SOFA" + los roles del CORE. Alternativa:
--    exigir que el operador haga `INSERT INTO organizations ... kind='operator'`
--    antes del bootstrap.
--
-- B. 🔑 PATRÓN "SQL Editor exclusivo" compartido con qa_run_all
--
--    bootstrap_super_admin hace:
--
--      if auth.uid() is not null then
--        raise exception 'Esta función solo se ejecuta desde el SQL Editor
--                         de Supabase' using errcode = '42501';
--      end if;
--
--    Es el mismo patrón que `app.qa_run_all()` (ver PR 8.2 #363). Operaciones
--    sensibles que solo deben correr desde la consola admin se escudan con
--    este check. Patrón replicable.
--
-- C. 🔑 FALLBACK de full_name
--
--    handle_new_user lee `raw_user_meta_data->>'full_name'`; si está vacío
--    o null, usa `split_part(email, '@', 1)` como fallback. Garantiza que
--    public.profiles.full_name siempre tiene valor (NOT NULL en el schema).
--
-- D. 🔑 IDEMPOTENCIA en ambas funciones
--
--    - handle_new_user: `ON CONFLICT (id) DO NOTHING` — si corre dos veces
--      para el mismo auth.users.id, no falla y no sobrescribe.
--    - bootstrap_super_admin: `ON CONFLICT ... DO UPDATE` en profiles (reset
--      is_active=true) y en organization_users (fuerza role_code='super_admin',
--      is_active=true). Permite re-correr para "reactivar" un super_admin
--      que fue deshabilitado.
--
-- E. 🔑 bootstrap_super_admin NO crea el usuario de auth.users
--
--    Si el usuario no existe aún en auth.users (pre-signup), la función
--    lanza:
--
--      "No existe el usuario %. Créelo primero en Authentication > Users"
--        using errcode = 'P0002';
--
--    Flujo correcto: (a) crear usuario en Supabase Auth UI o CLI, (b) el
--    trigger crea su profile, (c) bootstrap_super_admin lo upgrade a
--    super_admin.
--
-- F. 🔑 TRIGGER ES AFTER INSERT (no BEFORE)
--
--    Esto significa que la fila en auth.users ya existe cuando corre el
--    insert en profiles. Si profiles tuviese un FK → auth.users ON DELETE,
--    no habría problema. Comprobé en PR #356: profiles.id tiene FK a
--    auth.users con ON DELETE CASCADE. Coherente.
--
-- G. 🔑 ERRCODES correctos y en español
--
--    42501 = insufficient_privilege — correcto para "solo SQL Editor"
--    P0002 = no_data_found — correcto para "usuario no existe"
--
--    Patrón consistente con clinical_require y qa_run_all.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 9 de #360) — no ejecutable en '
    'limpio todavía. Además requiere el seed de la organización operator '
    '(005_seed_catalogs.sql no versionada) para que bootstrap_super_admin '
    'funcione. Ver #360 y hallazgo A del archivo para el plan.';
end $$;


-- ============================================================================
-- 1. app.handle_new_user() → trigger function
--    Crea automáticamente public.profiles al insertar en auth.users.
-- ============================================================================
CREATE OR REPLACE FUNCTION app.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.profiles (id, full_name)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'full_name',''), split_part(coalesce(new.email,''),'@',1)))
  on conflict (id) do nothing;
  return new;
end $function$;


-- ============================================================================
-- 2. Trigger auth.users AFTER INSERT → app.handle_new_user()
--    Ata la función anterior al ciclo de vida de auth.users.
--
--    Nota de despliegue: los CREATE TRIGGER no son idempotentes con
--    CREATE OR REPLACE. Usamos DROP IF EXISTS + CREATE para idempotencia.
-- ============================================================================
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION app.handle_new_user();


-- ============================================================================
-- 3. app.bootstrap_super_admin(text, text) → text
--    One-shot para crear el primer super_admin del operator SOFA.
--    Bloqueado a auth.uid() IS NULL (SQL Editor exclusivo).
-- ============================================================================
CREATE OR REPLACE FUNCTION app.bootstrap_super_admin(p_email text, p_full_name text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid; v_op uuid;
begin
  if auth.uid() is not null then
    raise exception 'Esta función solo se ejecuta desde el SQL Editor de Supabase' using errcode = '42501';
  end if;
  select id into v_user from auth.users where lower(email) = lower(trim(p_email));
  if v_user is null then
    raise exception 'No existe el usuario %. Créelo primero en Authentication > Users', p_email using errcode = 'P0002';
  end if;
  select id into v_op from public.organizations where kind = 'operator' order by created_at limit 1;
  if v_op is null then raise exception 'No existe la organización operadora. Ejecute 005_seed_catalogs.sql' using errcode = 'P0002'; end if;
  insert into public.profiles (id, full_name) values (v_user, coalesce(p_full_name, split_part(p_email,'@',1)))
  on conflict (id) do update set full_name = coalesce(p_full_name, public.profiles.full_name), is_active = true;
  insert into public.organization_users (organization_id, user_id, role_code) values (v_op, v_user, 'super_admin')
  on conflict (organization_id, user_id) do update set role_code = 'super_admin', is_active = true;
  return format('Listo: %s es Super Admin de SOFA', p_email);
end $function$;


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 9 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 66 objetos del CORE + clínico + QA
-- plumbing + bootstrap versionados (63 anteriores + 3 de este PR).
--
-- Dependencia aún no versionada: seed de la organización operator. Sin él,
-- bootstrap_super_admin falla con "No existe la organización operadora".
-- Decidir en Pfinal: (a) incluir seed mínimo idempotente, (b) exigir manual.
--
-- Siguiente en #360: PR 10.1 — referenciales (claim_statuses, claim_locations,
-- submission_statuses, ars, ars_plans) — 5 tablas.
