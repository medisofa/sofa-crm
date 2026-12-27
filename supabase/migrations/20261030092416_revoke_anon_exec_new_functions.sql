-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030092416  name: revoke_anon_exec_new_functions

-- Higiene de permisos (igual que la limpieza previa "corrige permisos de anon en funciones
-- nuevas"): estas funciones de hoy quedaron con EXECUTE abierto a PUBLIC/anon por default de
-- Postgres. Cada una ya valida auth.uid()/el rol internamente, así que un anónimo solo recibe un
-- rechazo limpio (no es una fuga de datos), pero no deben quedar ejecutables sin sesión.
revoke execute on function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text, text, uuid) from public;
revoke execute on function public.habilitation_cases_for_lead(uuid) from public;
revoke execute on function public.patient_payment_add(uuid, uuid, text, text, numeric, text, date, uuid, text) from public;
revoke execute on function public.patient_payment_void(uuid, text) from public;
revoke execute on function public.patient_payments_board(uuid) from public;
revoke execute on function app.payments_read_ok(uuid) from public;
revoke execute on function app.payments_write_ok(uuid) from public;
revoke execute on function public.set_assistant_permissions(uuid, uuid, boolean, boolean, boolean) from public;
revoke execute on function public.set_capturer_payments(uuid, uuid, boolean) from public;
revoke execute on function public.supply_movement_add(uuid, uuid, text, numeric, date, text, text) from public;
revoke execute on function public.supply_save(uuid, uuid, text, text, text, numeric, boolean, uuid, boolean, numeric) from public;

grant execute on function public.create_habilitation_case(text, text, uuid, uuid, text, numeric, date, text, text, uuid) to authenticated;
grant execute on function public.habilitation_cases_for_lead(uuid) to authenticated;
grant execute on function public.patient_payment_add(uuid, uuid, text, text, numeric, text, date, uuid, text) to authenticated;
grant execute on function public.patient_payment_void(uuid, text) to authenticated;
grant execute on function public.patient_payments_board(uuid) to authenticated;
grant execute on function app.payments_read_ok(uuid) to authenticated;
grant execute on function app.payments_write_ok(uuid) to authenticated;
grant execute on function public.set_assistant_permissions(uuid, uuid, boolean, boolean, boolean) to authenticated;
grant execute on function public.set_capturer_payments(uuid, uuid, boolean) to authenticated;
grant execute on function public.supply_movement_add(uuid, uuid, text, numeric, date, text, text) to authenticated;
grant execute on function public.supply_save(uuid, uuid, text, text, text, numeric, boolean, uuid, boolean, numeric) to authenticated;
