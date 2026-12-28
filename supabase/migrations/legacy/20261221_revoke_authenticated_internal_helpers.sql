-- ya aplicado en producción (2026-12-21)
--
-- Quita el grant EXECUTE … TO authenticated a 9 funciones SECURITY DEFINER que
-- no son llamadas desde JS/HTML y no tienen un chequeo de rol propio: ninguna
-- pertenece a una ruta real del frontend (ni js/*.js ni js/*.html ni
-- solicitud.html). Las que mantienen callers (tests app.qa_run_tests_*) siguen
-- funcionando porque los tests se ejecutan manualmente con el rol `postgres`
-- vía SQL directo, no con un JWT `authenticated`.
--
-- Scope: cierra un subconjunto del advisor
-- `authenticated_security_definer_function_executable` (de 553 → 544). El
-- resto son RPCs reales del frontend o helpers con callers DEFINER en
-- `public`/`app` que validan rol antes de invocarlas; esos quedan como están.
--
-- Intencional NO tocar en esta migración:
--   · portal_view / portal_appointment_action / service_request_view /
--     service_request_create / service_request_doc_register — son llamados
--     desde `solicitud.html` por sesiones `anon`, el grant `authenticated`
--     se mantiene por defensa en caso de staff autenticado visitando el
--     portal.
--   · email_queue_cancel / email_queue_retry — llamados desde
--     `js/modules/cola-correos.js` vía wrapper dinámico `act(fn, id)` que
--     mi regex inicial no detectó. Se mantienen.

begin;

revoke execute on function public.ars_contact_list(uuid, boolean) from authenticated;
comment on function public.ars_contact_list(uuid, boolean) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_contactos_ars.';

revoke execute on function public.ars_contact_log_list(uuid, uuid, text, integer) from authenticated;
comment on function public.ars_contact_log_list(uuid, uuid, text, integer) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_contactos_ars.';

revoke execute on function public.ars_contact_save(uuid, text, text, text, text, text, text, uuid) from authenticated;
comment on function public.ars_contact_save(uuid, text, text, text, text, text, text, uuid) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_contactos_ars.';

revoke execute on function public.ars_contact_set_active(uuid, boolean) from authenticated;
comment on function public.ars_contact_set_active(uuid, boolean) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_contactos_ars.';

revoke execute on function public.ars_contacts_overview() from authenticated;
comment on function public.ars_contacts_overview() is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_contactos_ars.';

revoke execute on function public.claim_duplicate_summary() from authenticated;
comment on function public.claim_duplicate_summary() is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend ni en SQL. Candidata a borrado si no se reactiva.';

revoke execute on function public.email_log_list(uuid) from authenticated;
comment on function public.email_log_list(uuid) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_avisos.';

revoke execute on function public.payment_format_delete(uuid) from authenticated;
comment on function public.payment_format_delete(uuid) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_relaciones_pago.';

revoke execute on function public.recon_check_supports(uuid) from authenticated;
comment on function public.recon_check_supports(uuid) is
  '[authenticated-revoked 2026-12-21] Sin consumidor en frontend. Solo tests app.qa_run_tests_reconsideracion.';

commit;
