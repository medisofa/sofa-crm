-- ============================================================================
-- seg(hardening): revoke anon en 14 DEFINER sensibles + fijar search_path en 24
-- ============================================================================
--
-- CONTEXTO
-- --------
-- Auditoría DEFINER tras PR #322. Dos advisors abiertos en producción:
--
--   * `anon_security_definer_function_executable` (24 findings)
--   * `function_search_path_mutable`             (24 findings)
--
-- PARTE A — 14 funciones SECURITY DEFINER que anon puede ejecutar
-- ---------------------------------------------------------------
-- 10 de las 24 son portal público con token (p_token / p_hold_id) y se
-- dejan intactas: `portal_view`, `portal_appointment_action`,
-- `service_request_view`, `service_request_doc_register`,
-- `service_request_create`, `client_document_portal_context`,
-- `client_document_ars_options`, `hold_appointment_slot`,
-- `confirm_held_appointment`, `release_held_slot`.
--
-- Las 14 de abajo requieren sesión autenticada (verificado leyendo cada
-- body: todas delegan a `auth.uid()` directa o a helpers que la consultan
-- vía `app.mfa_*`, `app.can`, `app.role_for_org`, `app.capturer_any`).
-- Que anon tenga EXECUTE es accidental y amplía la superficie: aunque la
-- función rechace la llamada, el error puede filtrar información (tabla
-- consultada, estructura del error, timing). REVOKE anon cierra ese
-- vector sin romper el flujo normal (el frontend siempre llama como
-- `authenticated`).
--
-- PARTE B — 24 funciones INVOKER sin search_path fijo
-- ----------------------------------------------------
-- El advisor marca funciones sin `SET search_path` en proconfig. Las 24
-- aquí son INVOKER (no DEFINER), riesgo bajo de search_path hijack pero
-- el fix es trivial y cierra el warning. Cubre el caso raro de un caller
-- con `search_path` envenenado (`malicioso, public`).
--
-- Decisión: `SET search_path = pg_catalog, public, app` uniforme en lugar
-- de `''`. Motivo: 16 de las 24 referencian tablas sin prefijo
-- (`from submissions`, `from claims`, etc.). Usar `''` obligaría a
-- reescribir cada body (regresión potencial). `pg_catalog, public, app`:
--   * mantiene la funcionalidad existente (todas las refs resuelven),
--   * cierra el hijack (pg_catalog siempre primero),
--   * pasa el advisor (cualquier search_path fijo lo satisface).
--
-- NIVEL DE RIESGO
-- ---------------
-- Parte A: bajo. REVOKE a anon de funciones que requieren JWT no cambia
--   comportamiento del frontend. Si alguna integración externa estuviese
--   llamando estas RPCs como anon, hoy ya estaría recibiendo 42501
--   (permiso denegado) en las validaciones internas.
--
-- Parte B: muy bajo. `ALTER FUNCTION ... SET search_path` solo setea el
--   contexto al inicio de la ejecución; no cambia el plan ni el output.
--
-- Estado: PENDIENTE DE APLICAR.
-- ============================================================================

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- ===== Parte A: REVOKE EXECUTE FROM anon (14 funciones DEFINER) =====

revoke execute on function public.annul_submission(uuid, text, boolean) from anon;
revoke execute on function public.append_to_signed_encounter(uuid, jsonb, text, text) from anon;
revoke execute on function public.sign_encounter(uuid, jsonb) from anon;
revoke execute on function public.sign_encounter_and_queue(uuid, jsonb, text) from anon;
revoke execute on function public.my_mfa_fresh() from anon;
revoke execute on function public.my_mfa_ok() from anon;
revoke execute on function public.list_my_trusted_devices() from anon;
revoke execute on function public.register_trusted_device(text, text) from anon;
revoke execute on function public.rename_trusted_device(uuid, text) from anon;
revoke execute on function public.revoke_trusted_device(uuid) from anon;
revoke execute on function public.revoke_all_my_trusted_devices(text) from anon;
revoke execute on function public.ncf_duplicates(uuid, text) from anon;
revoke execute on function public.link_client_document_ars(uuid, uuid) from anon;
revoke execute on function public.review_client_document(uuid, text, text) from anon;

-- ===== Parte B: SET search_path en 24 funciones INVOKER =====

-- B.1 app.* (3)
alter function app.claim_progress(text, numeric, numeric) set search_path = pg_catalog, public, app;
alter function app.hospital_report_stage_floor(text) set search_path = pg_catalog, public, app;
alter function app.hospital_report_progress(uuid) set search_path = pg_catalog, public, app;

-- B.2 triggers / toggles billing (3)
alter function public.simon_requests_touch() set search_path = pg_catalog, public, app;
alter function public.set_billing_channel_via_clinica(uuid) set search_path = pg_catalog, public, app;
alter function public.revert_billing_channel_to_directo(uuid) set search_path = pg_catalog, public, app;

-- B.3 encounters immutability (2)
alter function app.enforce_signed_encounter_immutability() set search_path = pg_catalog, public, app;
alter function app.block_delete_signed_encounter() set search_path = pg_catalog, public, app;

-- B.4 QA (1)
alter function app.qa_run_tests_cierre_fase_a() set search_path = pg_catalog, public, app;

-- B.5 dashboards / KPIs (6)
alter function public.claim_status_counts(boolean) set search_path = pg_catalog, public, app;
alter function public.submission_summary_kpis(boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_summary_kpis(boolean) set search_path = pg_catalog, public, app;
alter function public.task_bucket_counts(uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_pareto_by_reason(boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_pareto_by_ars(boolean) set search_path = pg_catalog, public, app;

-- B.6 ARS / clients reconciliation (2)
alter function public.ars_reconciliation_agg(boolean) set search_path = pg_catalog, public, app;
alter function public.clients_open_balance(boolean) set search_path = pg_catalog, public, app;

-- B.7 BI aggregates (7)
alter function public.bi_events_by_month_kind(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_events_by_ars_kind(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_collection_days_by_ars(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_open_balance_by_ars(uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_open_balance_by_client(uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_service_mix_agg(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_glosa_pareto_agg(uuid, uuid, boolean) set search_path = pg_catalog, public, app;

commit;
