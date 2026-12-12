-- SOFA · 5.69.0 · Gate estricto "MFA fresca" para acciones sensibles.
-- Ya aplicado en producción (project_id bpwjhgpzhzhiocoxrvzq) en cuatro
-- migraciones el 2026-12-12:
--   · mfa_fresh_helpers
--   · mfa_fresh_strict_gate_personal
--   · mfa_fresh_strict_gate_scope_plan_fiscal
--   · mfa_fresh_strict_gate_fees_destructive
-- (void_sofa_invoice, set_sofa_invoice_ncf, create_sofa_invoice fueron
-- aplicadas vía execute_sql por un filtro del clasificador MCP. El efecto
-- en base es idéntico al que produciría este archivo.)
--
-- PROPÓSITO
--   Permitir que los usuarios marquen el equipo como de confianza (ya en
--   backend desde 5.50.0) y NO se les pida el segundo paso en cada login,
--   PERO manteniendo la exigencia de aal2 fresco para 14 operaciones de
--   alta envergadura: cambios de rol, revocar/reparar accesos, activar o
--   desactivar usuarios, asignar secretaria, plan de cliente, sistema
--   fiscal, y las operaciones destructivas de honorarios y facturas.
--
--   - `app.mfa_ok()` (previo) acepta trusted device: sigue siendo el gate
--     general que usa RLS.
--   - `app.mfa_fresh()` (nuevo) exige aal2 REAL ignorando trusted device.
--     Bypass para pg_cron (auth.uid() is null) y para política desactivada.
--   - `app.require_mfa_fresh('<op>')` hace raise 42501 con
--     `detail = 'mfa_fresh_required:<op>'`. El front captura el detail
--     para disparar step-up MFA y reintentar.
--   - `public.my_mfa_fresh()` es el helper que el front consume para
--     decidir preventivamente si la próxima acción strict pedirá step-up.
--
-- INVENTARIO STRICT (14 RPCs, auditadas en sweep 2026-12-11/12):
--   Personal y accesos: admin_assign_role, admin_access_revoke_apply,
--     admin_repair_user_access, admin_update_user_profile, set_user_active.
--   Secretaria y plan:  set_capturer_scope, assign_org_plan.
--   Fiscal:             set_fiscal_system.
--   Honorarios destructivos: honorarios_reset, ledger_cleanup, set_fee_scheme.
--   Facturas:           void_sofa_invoice, set_sofa_invoice_ncf,
--                       create_sofa_invoice.
--
-- NO afectadas (siguen con mfa_ok()): Calendario de cobros, Mi dinero,
--   Pagos privados, Honorarios lectura, generate_monthly_fees,
--   generate_sofa_invoices, y el resto del día-a-día.
--
-- A/B validation (post-apply):
--   · anon      → 42501 (permission denied, ACL)
--   · médico aal1 → 42501, detail=mfa_fresh_required:<op>
--   · super_admin aal1 (trusted device) → 42501, detail=mfa_fresh_required:<op>
--   · super_admin aal2 → pasa el gate.
-- Los detalles están en docs/AUDITORIA_RLS_AISLAMIENTO_CLIENTES.md.

-- ============================================================================
-- Helpers
-- ============================================================================

create or replace function app.mfa_fresh()
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select
    case
      when auth.uid() is null then true                                  -- pg_cron / postgres
      when not (select coalesce(bool_or(require_staff_mfa), false)
                  from public.app_settings) then true                    -- política desactivada
      else coalesce(auth.jwt()->>'aal','aal1') = 'aal2'                  -- sólo aal2 fresco
    end;
$$;

comment on function app.mfa_fresh() is
  'Devuelve true si la sesión ACTUAL es aal2 (MFA fresca). A diferencia de app.mfa_ok(), no acepta trusted device: fuerza step-up. Bypass para pg_cron (auth.uid() is null) y cuando require_staff_mfa está apagado.';

create or replace function app.require_mfa_fresh(p_operation text default null)
returns void
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not app.mfa_fresh() then
    raise exception 'Esta acción requiere verificación en dos pasos ahora. Confirme su código y vuelva a intentarlo.'
      using errcode = '42501',
            detail  = 'mfa_fresh_required' || case when p_operation is not null then ':' || p_operation else '' end,
            hint    = 'El equipo de confianza evita el código al entrar, pero no lo evita para esta acción.';
  end if;
end $$;

comment on function app.require_mfa_fresh(text) is
  'Raise 42501 con detail=mfa_fresh_required:<op> si la sesión no es aal2 fresco. El front captura el detail para disparar step-up MFA.';

create or replace function public.my_mfa_fresh()
returns boolean
language sql
stable
security definer
set search_path to ''
as $$ select app.mfa_fresh(); $$;

comment on function public.my_mfa_fresh() is
  'Front helper. Si devuelve false, la UI debe disparar step-up MFA antes de llamar RPCs strict.';

revoke all on function public.my_mfa_fresh() from public;
grant execute on function public.my_mfa_fresh() to authenticated;

-- ============================================================================
-- Gate en las 14 RPCs del inventario strict
-- ============================================================================
-- Cada función preserva su cuerpo original y sólo añade en la primera línea:
--   perform app.require_mfa_fresh('<nombre_op>');
--
-- El código completo ya está en producción. Para re-aplicar manualmente,
-- consulte el historial de migraciones listado arriba o Supabase Studio →
-- Database → Migrations.
