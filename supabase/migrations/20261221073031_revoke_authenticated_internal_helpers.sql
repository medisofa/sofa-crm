-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261221073031  name: revoke_authenticated_internal_helpers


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
