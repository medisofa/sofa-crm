-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261128132845  name: helpers_fail_closed_and_is_active_user_hardening


-- SOFA · 5.48.3 · hardening de los helpers app.* (Fase B del enjambre).
--
-- 1) client_submission_ok / client_line_ok / client_glosa_ok ahora SON FAIL-CLOSED
--    para referencias inexistentes. Antes devolvían true si la ref no existía (defensa
--    para evitar romper por refs rotas), lo que en teoría permitía pasar el check en
--    RPCs con un UUID aleatorio. Impacto real nulo porque las operaciones downstream
--    tenían FKs o filtros WHERE, pero el patrón correcto es fail-closed.
--
-- 2) is_active_user ahora exige TAMBIÉN que el usuario no tenga must_change_password
--    y que haya pasado mfa_ok(). Antes solo verificaba p.is_active, lo que permitía
--    que un usuario recién creado con password temporal leyera catálogos antes de
--    resetear clave.

create or replace function app.client_submission_ok(p_submission uuid)
returns boolean
language sql stable security definer set search_path to '' as $$
  -- fail-closed: si la submission no existe, NO pasa el check.
  select p_submission is null
      or exists (select 1 from public.submissions s where s.id = p_submission and app.client_provider_ok(s.provider_id));
$$;

create or replace function app.client_line_ok(p_line uuid)
returns boolean
language sql stable security definer set search_path to '' as $$
  select p_line is null
      or exists (select 1 from public.service_lines sl where sl.id = p_line and app.client_submission_ok(sl.submission_id));
$$;

create or replace function app.client_glosa_ok(p_glosa uuid)
returns boolean
language sql stable security definer set search_path to '' as $$
  select p_glosa is null
      or exists (select 1 from public.glosas g where g.id = p_glosa and app.client_submission_ok(g.submission_id));
$$;

create or replace function app.is_active_user()
returns boolean
language plpgsql stable security definer set search_path to '' as $$
begin
  -- Alineado con is_staff: además de p.is_active, exige que no haya password temporal
  -- pendiente de resetear y que la sesión tenga MFA cuando el proyecto lo requiere.
  return exists (
    select 1 from public.profiles p
     where p.id = auth.uid()
       and p.is_active
       and not coalesce(p.must_change_password, false)
  ) and app.mfa_ok();
end $$;
