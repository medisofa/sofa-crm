-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030092458  name: revoke_anon_exec_new_functions_v2

revoke execute on function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text, text, uuid) from anon;
revoke execute on function public.habilitation_cases_for_lead(uuid) from anon;
revoke execute on function public.patient_payment_add(uuid, uuid, text, text, numeric, text, date, uuid, text) from anon;
revoke execute on function public.patient_payment_void(uuid, text) from anon;
revoke execute on function public.patient_payments_board(uuid) from anon;
revoke execute on function public.set_assistant_permissions(uuid, uuid, boolean, boolean, boolean) from anon;
revoke execute on function public.set_capturer_payments(uuid, uuid, boolean) from anon;
revoke execute on function public.supply_movement_add(uuid, uuid, text, numeric, date, text, text) from anon;
revoke execute on function public.supply_save(uuid, uuid, text, text, text, numeric, boolean, uuid, boolean, numeric) from anon;
