-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216215746  name: harden_anon_definer_and_search_path


-- PR #331: hardening DEFINER sensibles + fijar search_path en 24 INVOKER

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- Parte A: REVOKE EXECUTE FROM anon (14 funciones DEFINER)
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

-- Parte B: SET search_path en 24 funciones INVOKER
alter function app.claim_progress(text, numeric, numeric) set search_path = pg_catalog, public, app;
alter function app.hospital_report_stage_floor(text) set search_path = pg_catalog, public, app;
alter function app.hospital_report_progress(uuid) set search_path = pg_catalog, public, app;
alter function public.simon_requests_touch() set search_path = pg_catalog, public, app;
alter function public.set_billing_channel_via_clinica(uuid) set search_path = pg_catalog, public, app;
alter function public.revert_billing_channel_to_directo(uuid) set search_path = pg_catalog, public, app;
alter function app.enforce_signed_encounter_immutability() set search_path = pg_catalog, public, app;
alter function app.block_delete_signed_encounter() set search_path = pg_catalog, public, app;
alter function app.qa_run_tests_cierre_fase_a() set search_path = pg_catalog, public, app;
alter function public.claim_status_counts(boolean) set search_path = pg_catalog, public, app;
alter function public.submission_summary_kpis(boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_summary_kpis(boolean) set search_path = pg_catalog, public, app;
alter function public.task_bucket_counts(uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_pareto_by_reason(boolean) set search_path = pg_catalog, public, app;
alter function public.glosa_pareto_by_ars(boolean) set search_path = pg_catalog, public, app;
alter function public.ars_reconciliation_agg(boolean) set search_path = pg_catalog, public, app;
alter function public.clients_open_balance(boolean) set search_path = pg_catalog, public, app;
alter function public.bi_events_by_month_kind(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_events_by_ars_kind(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_collection_days_by_ars(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_open_balance_by_ars(uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_open_balance_by_client(uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_service_mix_agg(date, date, uuid, uuid, boolean) set search_path = pg_catalog, public, app;
alter function public.bi_glosa_pareto_agg(uuid, uuid, boolean) set search_path = pg_catalog, public, app;

commit;
