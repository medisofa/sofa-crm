-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261211232105  name: mfa_fresh_helpers


-- SOFA · 5.69.0 · "Confiar en este equipo" + step-up para acciones sensibles.
-- Introduce app.mfa_fresh() — gate estricto que exige aal2 REAL (ignora trusted
-- device). Complementa app.mfa_ok() (que sí acepta trusted device). Lo usan las
-- RPCs del inventario strict: altas/bajas y roles de personal, asignación de
-- secretaria, plan de cliente, sistema fiscal, y las acciones destructivas de
-- honorarios/facturas. El resto del día-a-día sigue usando mfa_ok().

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

-- Helper para que el front pregunte preventivamente (antes de intentar la acción)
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
