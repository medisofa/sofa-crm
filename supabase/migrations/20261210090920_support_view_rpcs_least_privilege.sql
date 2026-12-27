-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261210090920  name: support_view_rpcs_least_privilege

-- P-SUPPORT: endurecer ACL de los RPCs de "Ver como" (menor privilegio).
-- Las 6 RPCs tenian EXECUTE granteado a public/anon aunque su guardian interno
-- (app.is_staff + auth.uid()) las protege. Defensa en profundidad: aunque hoy
-- un anon las invoque fallen con raise exception, si una futura migracion
-- rompe el guardian la ACL salvaguarda. Patron identico a P-DEFINER.
--
-- support_view_end ya estaba bien configurado (solo authenticated).

revoke execute on function public.support_view_start(uuid, uuid, integer, text) from public, authenticated, anon;
grant  execute on function public.support_view_start(uuid, uuid, integer, text) to authenticated;

revoke execute on function public.support_view_approve(uuid) from public, authenticated, anon;
grant  execute on function public.support_view_approve(uuid) to authenticated;

revoke execute on function public.support_view_deny(uuid, text) from public, authenticated, anon;
grant  execute on function public.support_view_deny(uuid, text) to authenticated;

revoke execute on function public.support_view_active() from public, authenticated, anon;
grant  execute on function public.support_view_active() to authenticated;

revoke execute on function public.support_view_pending_for_me() from public, authenticated, anon;
grant  execute on function public.support_view_pending_for_me() to authenticated;

revoke execute on function public.support_view_sessions_about_me() from public, authenticated, anon;
grant  execute on function public.support_view_sessions_about_me() to authenticated;

comment on function public.support_view_start(uuid, uuid, integer, text) is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated; guardian interno limita a super_admin.';
comment on function public.support_view_approve(uuid) is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated; guardian interno limita al target_user.';
comment on function public.support_view_deny(uuid, text) is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated; guardian interno limita al target_user.';
comment on function public.support_view_active() is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated.';
comment on function public.support_view_pending_for_me() is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated; filtra por auth.uid().';
comment on function public.support_view_sessions_about_me() is
  'P-SUPPORT 2026-12-10: ACL least-privilege. EXECUTE solo a authenticated; filtra por auth.uid().';
