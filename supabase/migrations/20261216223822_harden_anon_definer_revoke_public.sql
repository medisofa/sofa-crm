-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261216223822  name: harden_anon_definer_revoke_public


-- PR #331 fix: REVOKE FROM PUBLIC en las 13 funciones que tenían grant implícito a anon
-- vía PUBLIC. El REVOKE FROM anon original no sacó nada en 13/14 porque anon hereda
-- de PUBLIC. Las funciones tienen grants explícitos a authenticated/service_role,
-- así que REVOKE FROM PUBLIC solo quita el bypass de anon.

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

revoke execute on function public.annul_submission(uuid, text, boolean) from public;
revoke execute on function public.append_to_signed_encounter(uuid, jsonb, text, text) from public;
revoke execute on function public.sign_encounter(uuid, jsonb) from public;
revoke execute on function public.sign_encounter_and_queue(uuid, jsonb, text) from public;
revoke execute on function public.my_mfa_ok() from public;
revoke execute on function public.list_my_trusted_devices() from public;
revoke execute on function public.register_trusted_device(text, text) from public;
revoke execute on function public.rename_trusted_device(uuid, text) from public;
revoke execute on function public.revoke_trusted_device(uuid) from public;
revoke execute on function public.revoke_all_my_trusted_devices(text) from public;
revoke execute on function public.ncf_duplicates(uuid, text) from public;
revoke execute on function public.link_client_document_ars(uuid, uuid) from public;
revoke execute on function public.review_client_document(uuid, text, text) from public;

commit;
