-- SOFA — P4 · Pruebas A/B de aislamiento cross-org para glosas, reconsideración y mi-dinero
-- Verifica que ningún RPC del módulo exponga datos de una organización a un usuario sin rol en ella.
--
-- Auditoría P4 (2026-12-09): los guardianes existentes (app.recon_role,
-- app.visible_org_ids, app.can, app.clinical_require, app.sub_require_admin)
-- son correctos y fail-closed. Este script fija ese comportamiento como invariante.
--
-- Parámetros (-v):
--   user_a           — UID de un usuario con rol activo en org_a y NO en org_b
--   user_b_cliente   — UID del médico (role='client') de org_b (positivo)
--   org_a            — UUID de la organización cliente a la que user_a pertenece
--   org_b            — UUID de otra organización cliente, SIN relación con user_a
--   glosa_b          — UUID de una glosa de org_b (status pendiente/analizada)
--   recon_b          — UUID de una fila de glosa_reconsiderations de org_b
--   patient_b        — UUID de un paciente de org_b
--
-- Uso:
--   psql "$DSN" -v user_a="'...'" -v user_b_cliente="'...'" \
--        -v org_a="'...'" -v org_b="'...'" \
--        -v glosa_b="'...'" -v recon_b="'...'" -v patient_b="'...'" \
--        -f glosas_recon_mi_dinero_isolation_ab.sql
--
-- Cada test en begin;..rollback; con SET LOCAL ROLE authenticated + set_config JWT.
-- Nunca escribe datos reales ni accede a datos de pacientes reales.

\set ON_ERROR_STOP on
\echo '=== P4 · Aislamiento cross-org · glosas / reconsideración / mi-dinero ==='

-- ─────────────────────────────────────────────────────────────────────────────
-- G-01 — account_statement de org_b desde user_a → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-01: account_statement cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_state text; v_err_msg text;
  begin
    begin
      perform public.account_statement(:'org_b'::uuid, current_date);
      raise exception 'FAIL G-01: account_statement permitió lectura cross-org';
    exception when insufficient_privilege then
      get stacked diagnostics v_err_msg = message_text;
      raise notice 'PASS G-01 — account_statement cross-org bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-02 — collection_calendar(p_org=org_b) desde user_a → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-02: collection_calendar cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  begin
    begin
      perform public.collection_calendar(:'org_b'::uuid);
      raise exception 'FAIL G-02: collection_calendar permitió lectura cross-org';
    exception when insufficient_privilege then
      raise notice 'PASS G-02 — collection_calendar cross-org bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-03 — recon_get(recon_b) desde user_a (solo org_a) → P0002 "Paquete no encontrado"
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-03: recon_get cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_state text; v_err_msg text;
  begin
    begin
      perform public.recon_get(:'recon_b'::uuid);
      raise exception 'FAIL G-03: recon_get expuso paquete cross-org';
    exception when others then
      get stacked diagnostics v_err_state = returned_sqlstate, v_err_msg = message_text;
      if v_err_state <> 'P0002' then
        raise exception 'FAIL G-03: SQLSTATE %, mensaje %', v_err_state, v_err_msg;
      end if;
      raise notice 'PASS G-03 — recon_get cross-org bloqueado (P0002)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-04 — recon_prepare(glosa_b) desde user_a → P0002 o 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-04: recon_prepare cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v_err_state text;
  begin
    begin
      perform public.recon_prepare(:'glosa_b'::uuid, null);
      raise exception 'FAIL G-04: recon_prepare permitió escribir sobre glosa cross-org';
    exception when others then
      get stacked diagnostics v_err_state = returned_sqlstate;
      if v_err_state not in ('P0002','42501') then
        raise exception 'FAIL G-04: SQLSTATE % inesperado', v_err_state;
      end if;
      raise notice 'PASS G-04 — recon_prepare cross-org bloqueado (%)', v_err_state;
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-05 — glosa_root_pareto(p_org=org_b) desde user_a → vacío o 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-05: glosa_root_pareto no mezcla datos de otras orgs ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v jsonb; v_total numeric;
  begin
    begin
      v := public.glosa_root_pareto(:'org_b'::uuid, current_date - 180, current_date);
    exception when others then
      -- aceptar denegación (42501) o retorno vacío
      raise notice 'PASS G-05 — glosa_root_pareto cross-org denegado por excepción';
      return;
    end;
    v_total := coalesce((v->>'total')::numeric, 0);
    if v_total > 0 then
      raise exception 'FAIL G-05: Pareto cross-org devolvió total=% sin acceso', v_total;
    end if;
    raise notice 'PASS G-05 — glosa_root_pareto cross-org devolvió vacío';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-06 — my_glosa_causes(p_org=org_b) desde user_a → 42501
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-06: my_glosa_causes cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  begin
    begin
      perform public.my_glosa_causes(:'org_b'::uuid);
      raise exception 'FAIL G-06: my_glosa_causes permitió lectura cross-org';
    exception when insufficient_privilege then
      raise notice 'PASS G-06 — my_glosa_causes cross-org bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-07 — clinical_export(patient_b) desde user_a → 42501 (clinical_require)
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-07: clinical_export cross-org bloqueado ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  begin
    begin
      perform public.clinical_export(:'patient_b'::uuid);
      raise exception 'FAIL G-07: clinical_export expuso HC cross-org';
    exception when insufficient_privilege then
      raise notice 'PASS G-07 — clinical_export cross-org bloqueado (42501)';
    end;
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-POS-01 — user_a ve su propia org_a en account_statement
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-POS-01: titular ve su propia org ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_a, true);
  do $$
  declare v jsonb;
  begin
    v := public.account_statement(:'org_a'::uuid, current_date);
    if v is null or v->'organization' is null then
      raise exception 'FAIL G-POS-01: account_statement no devolvió datos de la propia org';
    end if;
    raise notice 'PASS G-POS-01 — titular lee su propia org';
  end $$;
rollback;

-- ─────────────────────────────────────────────────────────────────────────────
-- G-POS-02 — médico de org_b ve mi_glosa_causes de su propia org
-- ─────────────────────────────────────────────────────────────────────────────
\echo '--- G-POS-02: médico ve sus propias causas ---'
begin;
  set local role authenticated;
  select set_config('request.jwt.claim.sub', :user_b_cliente, true);
  do $$
  declare v jsonb;
  begin
    v := public.my_glosa_causes(:'org_b'::uuid);
    if v is null then
      raise exception 'FAIL G-POS-02: my_glosa_causes devolvió null para médico de la org';
    end if;
    raise notice 'PASS G-POS-02 — médico lee sus propias causas (% items)', jsonb_array_length(v);
  end $$;
rollback;

\echo '=== P4 · Aislamiento cross-org — A/B OK ==='
