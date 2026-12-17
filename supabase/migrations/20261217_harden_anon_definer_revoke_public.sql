-- ============================================================================
-- seg(hardening): fix — REVOKE FROM PUBLIC en 13 funciones sensibles
-- ============================================================================
--
-- CONTEXTO
-- --------
-- La migración 20261217_harden_anon_definer_and_search_path.sql hizo
-- `revoke execute from anon` en 14 funciones DEFINER sensibles. Tras
-- aplicar descubrimos que solo 1 de 14 (`my_mfa_fresh`) perdió el
-- EXECUTE efectivo: las otras 13 tenían `grant execute to public`, y
-- en PostgreSQL `anon` es miembro implícito de `PUBLIC`, por lo que
-- un REVOKE from anon no toca el grant que viene por PUBLIC.
--
-- SOLUCIÓN
-- --------
-- `REVOKE EXECUTE FROM PUBLIC` en las 13. No afecta a los grants
-- explícitos de `authenticated`, `service_role` y `postgres` que las
-- 13 funciones ya tienen (verificado antes de aplicar). Resultado:
-- anon pierde acceso, el frontend autenticado y los backend jobs
-- siguen sin cambios.
--
-- VERIFICACIÓN POST-APPLY
-- ------------------------
--   14/14 funciones DEFINER sin anon EXECUTE                 ✅
--   14/14 funciones DEFINER con authenticated EXECUTE        ✅
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-17).
-- ============================================================================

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
