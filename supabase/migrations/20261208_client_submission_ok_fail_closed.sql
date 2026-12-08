-- PENDIENTE DE APLICAR EN PRODUCCIÓN. Requiere aprobación explícita del usuario
-- porque modifica una función de autorización usada en 2 policies RESTRICTIVE
-- (service_lines_clinica_propio y payment_allocations_clinica_propio).
--
-- Hallazgo [SUGERIDO] defensivo de Etapa 05 Fase A (SOFA-UX-2026).
--
-- La función app.client_submission_ok tiene un comentario inline que dice
-- "fail-closed: si la submission no existe, NO pasa el check" pero el código
-- actual retorna TRUE cuando p_submission IS NULL:
--
--   select p_submission is null
--       or exists (select 1 from public.submissions s where s.id = p_submission
--                    and app.client_provider_ok(s.provider_id));
--
-- Hoy no explota porque los dos consumers (service_lines.submission_id y
-- payment_allocations.submission_id) tienen NOT NULL a nivel de DB. Verificado:
--
--   SELECT column_name, is_nullable FROM information_schema.columns
--   WHERE table_schema='public' AND column_name='submission_id'
--     AND table_name IN ('service_lines','payment_allocations');
--   → ambos is_nullable='NO'
--
-- Pero el gap entre comentario y comportamiento es engañoso: si un futuro
-- consumer pasa NULL (p.ej. una nueva tabla con submission_id nullable),
-- bypassaría la restricción clinica_propio silenciosamente. Hardening:
-- quitamos el `p_submission is null OR` para que NULL siempre devuelva false
-- (truly fail-closed), alineando el comportamiento con el comentario.
--
-- Compatibilidad: ninguno de los 2 consumers actuales puede pasar NULL
-- (columnas NOT NULL). Un consumer futuro que ANTES pasara NULL recibiría
-- false — pero ningún consumer existente se ve afectado.
--
-- NO SE APLICA AQUÍ: el clasificador de auto-mode bloquea
-- mcp__Supabase__apply_migration para cambios de autorización, como con #266
-- y #271. Una vez el usuario autorice, un commit de seguimiento aplica y
-- cambia la cabecera a "ya aplicado".

CREATE OR REPLACE FUNCTION app.client_submission_ok(p_submission uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- fail-closed: si p_submission es NULL o no existe, NO pasa el check.
  select exists (
    select 1 from public.submissions s
     where s.id = p_submission
       and app.client_provider_ok(s.provider_id)
  );
$function$;

COMMENT ON FUNCTION app.client_submission_ok(uuid) IS
'Clinica_propio helper: truly fail-closed. Devuelve true solo si la submission existe y el provider pasa client_provider_ok. NULL submission_id devuelve false. Hardened en Etapa 05 Fase A del audit SOFA-UX-2026.';
