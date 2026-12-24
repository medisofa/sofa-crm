-- aplicada-primero: no aplica, snapshot informativo capturado con pg_get_functiondef
--                   y pg_catalog desde producción. Los 19 objetos ya están aplicados
--                   allí; este archivo los versiona por primera vez. Comparte el
--                   guard de aborto con los snapshots previos del CORE.
--                   Parte de ETAPA 02 (nuevo trayecto de #360), PR 8.1 del roadmap.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 8.1, PRIMER PASO DE ETAPA 02) — NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20261225000000_core_clinical_complete_snapshot.sql
-- Fecha de captura: 2026-12-24 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 8.1 — primer paso del nuevo trayecto)
-- Precede:
--   ETAPA 01 completa (#346 cerrado, 6 PRs fusionados, 39 objetos del CORE)
--
-- POSICIÓN: primer paso de ETAPA 02 (#360). Completa el CORE clínico que
-- quedó parcialmente versionado en PR 3.3.b (#358), cuando las 2 tablas
-- clinical_* fueron versionadas pero sus funciones de autorización no.
--
-- CORRECCIÓN A MI HALLAZGO DE PR 3.3.b (#358)
-- -------------------------------------------
-- En #358 reporté que las policies DEFINER-only de clinical_settings y
-- clinical_emergency_access requerían "app.can_clinical()" no versionada.
-- Al extraer vi que NO existe esa función. Lo que realmente hay es:
--
--   - app.clinical_require(uuid, bool, uuid) — guard principal para RPCs
--   - app.clinical_role(uuid)                — resuelve rol del usuario
--   - app.clinical_mode(uuid)                — mode activo/prueba/desactivada
--   - app.clinical_mfa_ok(uuid)              — exige aal2 cuando toca
--
-- La función app.can_clinical() era una inferencia mía del comentario de
-- tabla. La realidad es un guard más fino que: (1) revisa mode activo,
-- (2) resuelve rol clínico, (3) valida relación médico-paciente,
-- (4) exige MFA aal2 cuando el consultorio lo requiere, (5) bloquea
-- escritura en organizaciones no activas.
--
-- QUÉ CAPTURA
-- -----------
-- 19 objetos:
--   HELPERS (2):
--     1. app.sha256(text) → text                  — SHA-256 hex (audit chain)
--     2. app.iso_ts(timestamptz) → text           — formato ISO-8601 UTC
--
--   CLINICAL AUTH HELPERS (2):
--     3. app.client_limited(uuid) → bool          — client con providers > 1
--     4. app.patient_row_access(uuid,uuid,uuid)   — row-level access de patients
--
--   VAULT CRYPTO (3):
--     5. app.clinical_key() → text                — llave desde vault
--     6. app.clinical_enc(jsonb) → bytea          — cifrado pgp_sym
--     7. app.clinical_dec(bytea) → jsonb          — descifrado pgp_sym
--
--   SETTINGS LOOKUP (2):
--     8. app.clinical_mode(uuid) → text           — activa/prueba/desactivada
--     9. app.clinical_mfa_ok(uuid) → bool         — aal2 cuando toca
--
--   RBAC CLÍNICO (3):
--    10. app.clinical_role(uuid) → text           — medico/asistente/emergencia
--    11. app.clinical_patient_ok(uuid,uuid) bool  — relación médico-paciente
--    12. app.clinical_require(uuid,bool,uuid)     — GUARD PRINCIPAL
--
--   AUDIT LOG (2):
--    13. app.clinical_log(...)                    — insert en clinical_access_log
--    14. app.clinical_log_chain()                 — trigger hash-chain (SEG-19)
--
--   INTEGRITY TRIGGERS (3):
--    15. app.clinical_forbid_change()             — bloquea UPDATE/DELETE
--    16. app.clinical_note_guard()                — nota firmada inmutable
--    17. app.clinical_import_batch_guard()        — lote de import inmutable
--
--   CONTENT VALIDATION (2):
--    18. app.clinical_order_validate(text, jsonb) — órdenes receta/estudio/ref
--    19. app.clinical_validate(text, jsonb, bool) — nota contra plantilla
--
--   TABLE (1):
--    20. public.patients (19 cols, 5 FKs, 6 checks, 6 indexes, 1 policy)
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCIÓN
-- ============================================================================
--
-- A. 🔑 PATRÓN HASH-CHAIN del audit log (SEG-19)
--
--    clinical_log_chain es un trigger BEFORE INSERT ON clinical_access_log
--    que arma una cadena hash-linkeada:
--
--      - pg_advisory_xact_lock para serializar inserts
--      - nextval(sequence) DENTRO del candado (id = orden de la cadena)
--      - prev_hash = hash de la fila anterior (o "0"×64 si es la primera)
--      - hash = sha256(prev_hash | iso_ts | user | org | patient | note |
--                       action | detail)
--
--    Esto detecta modificaciones del log a posteriori: si cualquiera borra
--    o cambia una fila, las siguientes no verifican. Es inmutable por
--    diseño criptográfico.
--
-- B. 🔑 LLAVE EN VAULT (vault.decrypted_secrets)
--
--    clinical_key() lee 'sofa_clinical_key_v1' desde el Vault de Supabase.
--    Ese schema está gestionado por Supabase y NO se versiona aquí.
--
--    Los secretos del Vault NO viajan en migraciones — un entorno nuevo
--    necesita que el Super Admin cree la llave manualmente (documentar
--    en el runbook de bootstrap en ETAPA 02 PR 9).
--
-- C. 🔑 MODELO DE ROL CLÍNICO EN 3 CASOS
--
--    clinical_role() retorna:
--      - 'medico'      si el usuario es client del consultorio
--      - 'asistente'   si es asistente del consultorio Y assistant_scopes
--                       tiene can_hc=true para él
--      - 'emergencia'  si es super_admin Y hay fila en
--                       clinical_emergency_access vigente
--      - null          cualquier otro caso (sin acceso)
--
--    'emergencia' es break-glass con TTL (expires_at).
--
-- D. 🔑 MODELO DE "CLIENT LIMITADO"
--
--    client_limited(org) = true cuando:
--      - El usuario es client del org
--      - El org tiene MÁS de un provider activo
--      - El usuario NO tiene flag sees_all_providers
--
--    Si es true, patient_row_access filtra por relación efectiva
--    (patient_created_by o appointments/service_lines con un provider
--    enlazado al usuario). Si es false, ve todos los pacientes del org.
--
-- E. 🔑 POLICY SOBRE PATIENTS ES PERMISSIVE (no restrictive)
--
--    patients_select usa app.patient_row_access y aplica a TODOS los
--    DB roles (roles=null). auth.uid() dentro de la función cierra a anon.
--
--    No hay policies INSERT/UPDATE/DELETE — las escrituras pasan por RPCs
--    definidas en el dominio (patient_create, patient_update) que harán
--    sus propias validaciones. Documentar en ETAPA 02 cuando se versionen.
--
-- F. 🔴 5 TABLAS NUEVAS referenciadas (no versionadas aquí):
--
--      public.providers           → patient_row_access, clinical_patient_ok,
--                                   client_limited (PR 10.2 ETAPA 02)
--      public.appointments        → patient_row_access, clinical_patient_ok
--                                   (PR 10.2 ETAPA 02)
--      public.clinical_notes      → clinical_patient_ok, clinical_note_guard
--                                   (PR futuro de clinical content)
--      public.clinical_access_log → clinical_log, clinical_log_chain
--                                   (PR futuro de clinical content)
--      public.clinical_templates  → clinical_validate
--                                   (PR futuro de clinical content)
--
--    Además, patients tiene FKs a `ars` y `ars_plans` (PR 10.1 ETAPA 02).
--
-- G. 🔑 MENSAJES DE ERROR EN ESPAÑOL con códigos de error apropiados:
--
--      42501 = insufficient_privilege (bloqueos de acceso)
--      22023 = invalid_parameter_value (validación de contenido)
--      55000 = object_not_in_prerequisite_state (llave no instalada)
--
--    Los textos están orientados al usuario final del consultorio, no
--    al desarrollador. Patrón a mantener en RPCs clínicas futuras.
--
-- H. 🔑 patients COMENTARIO explícito: "22: ficha administrativa del
--    paciente por consultorio. No guarda datos clínicos."
--
--    Esto reafirma la separación: datos administrativos en patients (bajo
--    RLS normal), datos clínicos en clinical_notes/clinical_orders (DEFINER
--    only vía clinical_require).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removerá en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-24, PR 8.1 de #360) — no ejecutable en '
    'limpio todavía. Requiere 5 tablas nuevas (providers, appointments, '
    'clinical_notes, clinical_access_log, clinical_templates), llave en '
    'Vault, y las 594 funciones app.* restantes de ETAPA 02.';
end $$;


-- ============================================================================
-- 1. app.sha256(text) — SHA-256 hex
-- ============================================================================
CREATE OR REPLACE FUNCTION app.sha256(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select encode(extensions.digest(convert_to(coalesce(p, ''), 'UTF8'), 'sha256'), 'hex');
$function$;


-- ============================================================================
-- 2. app.iso_ts(timestamptz) — formato ISO-8601 UTC con microsegundos
-- ============================================================================
CREATE OR REPLACE FUNCTION app.iso_ts(p timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select to_char(p at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"');
$function$;


-- ============================================================================
-- 3. app.client_limited(uuid) — client con providers > 1 sin sees_all
-- ============================================================================
CREATE OR REPLACE FUNCTION app.client_limited(p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(app.role_for_org(p_org), '') = 'client'
     and (select count(*) from public.providers p where p.organization_id = p_org and p.is_active) > 1
     and not exists (select 1 from public.organization_users ou
                      where ou.organization_id = p_org and ou.user_id = auth.uid() and ou.is_active and ou.sees_all_providers);
$function$;


-- ============================================================================
-- 4. app.patient_row_access(uuid, uuid, uuid) — RLS de patients
-- ============================================================================
CREATE OR REPLACE FUNCTION app.patient_row_access(p_patient uuid, p_org uuid, p_created_by uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select app.patient_access(p_org) and (
       not app.client_limited(p_org)
    or p_created_by = auth.uid()
    or exists (select 1 from public.appointments a join public.providers p on p.id = a.provider_id
                where a.patient_id = p_patient and p.user_id = auth.uid())
    or exists (select 1 from public.service_lines sl join public.submissions s on s.id = sl.submission_id
                 join public.providers p on p.id = s.provider_id
                where sl.patient_id = p_patient and p.user_id = auth.uid()));
$function$;


-- ============================================================================
-- 5. app.clinical_key() — llave del Vault
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_key()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select decrypted_secret from vault.decrypted_secrets where name = 'sofa_clinical_key_v1' limit 1;
$function$;


-- ============================================================================
-- 6. app.clinical_enc(jsonb) → bytea — cifrado simétrico
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_enc(p jsonb)
 RETURNS bytea
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text := app.clinical_key();
begin
  if k is null then raise exception 'Falta la llave clínica en el Vault. Avise al Super Admin (migración 110).' using errcode = '55000'; end if;
  return extensions.pgp_sym_encrypt(coalesce(p, '{}'::jsonb)::text, k, 'cipher-algo=aes256, compress-algo=1');
end
$function$;


-- ============================================================================
-- 7. app.clinical_dec(bytea) → jsonb — descifrado
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_dec(p bytea)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text := app.clinical_key();
begin
  if p is null then return null; end if;
  if k is null then raise exception 'Falta la llave clínica en el Vault. Avise al Super Admin (migración 110).' using errcode = '55000'; end if;
  return extensions.pgp_sym_decrypt(p, k)::jsonb;
end
$function$;


-- ============================================================================
-- 8. app.clinical_mode(uuid) — mode de clinical_settings
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_mode(p_org uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select mode from public.clinical_settings where organization_id = p_org), 'desactivada');
$function$;


-- ============================================================================
-- 9. app.clinical_mfa_ok(uuid) — aal2 cuando toca
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_mfa_ok(p_org uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select not s.require_mfa from public.clinical_settings s where s.organization_id = p_org), true)
         or coalesce(auth.jwt()->>'aal', 'aal1') = 'aal2';
$function$;


-- ============================================================================
-- 10. app.clinical_role(uuid) → medico/asistente/emergencia/null
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_role(p_org uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when p_org is null or auth.uid() is null then null
    when app.clinical_mode(p_org) = 'desactivada' then null
    when app.role_for_org(p_org) = 'client' then 'medico'
    when app.role_for_org(p_org) = 'asistente' and exists (
           select 1 from public.assistant_scopes a
            where a.user_id = auth.uid() and a.organization_id = p_org and a.can_hc) then 'asistente'
    when app.is_staff(array['super_admin']) and exists (
           select 1 from public.clinical_emergency_access e
            where e.user_id = auth.uid() and e.organization_id = p_org and e.expires_at > now()) then 'emergencia'
    else null end;
$function$;


-- ============================================================================
-- 11. app.clinical_patient_ok(uuid, uuid) — relación médico-paciente
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_patient_ok(p_org uuid, p_patient uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when p_org is null then false
    -- consultorio de un solo médico (nadie enlazado): se mantiene el comportamiento de siempre
    when not exists (select 1 from public.providers x where x.organization_id = p_org and x.user_id is not null) then true
    -- el acceso de emergencia (Super Admin) no pasa por la relación médico–paciente
    when app.clinical_role(p_org) is distinct from 'medico' then true
    when p_patient is null then false
    else exists (select 1 from public.patients pa where pa.id = p_patient and pa.organization_id = p_org)
         and ( exists (select 1 from public.providers pr
                        where pr.organization_id = p_org and pr.user_id = auth.uid()
                          and ( exists (select 1 from public.appointments a where a.patient_id = p_patient and a.provider_id = pr.id)
                             or exists (select 1 from public.clinical_notes n where n.patient_id = p_patient and n.provider_id = pr.id) ) )
               or exists (select 1 from public.clinical_notes n where n.patient_id = p_patient and n.author_id = auth.uid()) )
  end;
$function$;


-- ============================================================================
-- 12. app.clinical_require(uuid, bool, uuid) — GUARD PRINCIPAL de RPCs
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_require(p_org uuid, p_write boolean DEFAULT false, p_patient uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_role text; v_set public.clinical_settings; v_status text;
begin
  if app.clinical_mode(p_org) = 'desactivada' then
    raise exception 'La historia clínica no está activada en este consultorio. El Super Admin la activa en Configuración › Historia clínica: control.' using errcode = '42501';
  end if;
  v_role := app.clinical_role(p_org);
  if v_role is null then
    raise exception 'Sin acceso a la historia clínica: solo el médico del consultorio o su asistente de consulta autorizado la consultan. La Secretaria y el personal de SOFA no ven datos clínicos.' using errcode = '42501';
  end if;
  if p_patient is not null and not app.clinical_patient_ok(p_org, p_patient) then
    raise exception 'Solo el médico que atiende a este paciente consulta su historia clínica. Si lo atiende usted, pida al Administrador de SOFA que enlace su usuario con su ficha de médico (Médicos › Enlazar usuario).' using errcode = '42501';
  end if;
  select * into v_set from public.clinical_settings where organization_id = p_org;
  if v_set.require_mfa and coalesce(auth.jwt()->>'aal', 'aal1') <> 'aal2' then
    raise exception 'Este consultorio exige verificación en dos pasos para la historia clínica. Actívela en Mi cuenta › Seguridad y vuelva a entrar.' using errcode = '42501';
  end if;
  if p_write then
    if v_role not in ('medico', 'asistente') then
      raise exception 'El acceso de emergencia es solo de lectura. Las notas las escribe el médico del consultorio o su asistente de consulta autorizado.' using errcode = '42501';
    end if;
    select status into v_status from public.organizations where id = p_org;
    if v_status not in ('activo', 'incorporacion') then
      raise exception 'El consultorio está % en SOFA: su historia clínica queda conservada en solo lectura. Para una copia use «Exportar».', v_status using errcode = '42501';
    end if;
  end if;
  return v_role;
end
$function$;


-- ============================================================================
-- 13. app.clinical_log(uuid, uuid, uuid, text, text) — logger
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_log(p_org uuid, p_patient uuid, p_note uuid, p_action text, p_detail text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into public.clinical_access_log (user_id, organization_id, patient_id, note_id, action, detail, prev_hash, hash)
  values (auth.uid(), p_org, p_patient, p_note, p_action, left(p_detail, 500), '', '');
$function$;


-- ============================================================================
-- 14. app.clinical_log_chain() — trigger BEFORE INSERT ON clinical_access_log
--     Cadena hash-linkeada (SEG-19). Ver hallazgo A.
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_log_chain()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_prev text; v_seq regclass := pg_get_serial_sequence('public.clinical_access_log', 'id')::regclass;
begin
  perform pg_advisory_xact_lock(hashtext('sofa_clinical_access_log'));
  -- SEG-19: el número se asigna DENTRO del candado, así el orden por id es siempre el orden de la cadena
  new.id := nextval(v_seq);
  select hash into v_prev from public.clinical_access_log order by id desc limit 1;
  new.at := clock_timestamp();
  new.prev_hash := coalesce(v_prev, repeat('0', 64));
  new.hash := app.sha256(concat_ws('|', new.prev_hash, app.iso_ts(new.at), new.user_id::text, new.organization_id::text, new.patient_id::text,
                                   new.note_id::text, new.action, new.detail));
  return new;
end
$function$;


-- ============================================================================
-- 15. app.clinical_forbid_change() — trigger bloquea UPDATE/DELETE
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_forbid_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  raise exception 'Registro clínico protegido: % no se modifica ni se borra (salvaguarda de integridad). Para corregir una nota firmada agregue una adenda.', tg_table_name
    using errcode = '42501';
end
$function$;


-- ============================================================================
-- 16. app.clinical_note_guard() — trigger nota firmada inmutable
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_note_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'DELETE' then
    if old.status = 'firmada' then raise exception 'La nota firmada no se borra. Si hay un error, agregue una adenda.' using errcode = '42501'; end if;
    return old;
  end if;
  if old.status = 'firmada' then
    raise exception 'La nota firmada no se modifica. Para corregirla agregue una adenda.' using errcode = '42501';
  end if;
  if new.organization_id <> old.organization_id or new.patient_id <> old.patient_id or new.author_id <> old.author_id then
    raise exception 'No se puede mover la nota a otro paciente, consultorio o autor.' using errcode = '42501';
  end if;
  return new;
end
$function$;


-- ============================================================================
-- 17. app.clinical_import_batch_guard() — trigger lote inmutable (salvo counters)
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_import_batch_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' and old.notes_created = 0 and old.patients_created = 0
     and (new.id, new.organization_id, new.source_system, new.file_name, new.rows_total, new.by_user, new.at)
         is not distinct from (old.id, old.organization_id, old.source_system, old.file_name, old.rows_total, old.by_user, old.at) then
    return new;
  end if;
  raise exception 'Registro clínico protegido: el lote de importación no se modifica ni se borra.' using errcode = '42501';
end
$function$;


-- ============================================================================
-- 18. app.clinical_order_validate(text, jsonb) — órdenes receta/estudio/ref
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_order_validate(p_kind text, p_c jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare it jsonb;
begin
  if p_c is null or jsonb_typeof(p_c) <> 'object' or length(p_c::text) > 20000 then
    raise exception 'La orden llegó vacía o es demasiado larga. Revise y vuelva a intentar.' using errcode = '22023';
  end if;
  if p_kind = 'referimiento' then
    if length(trim(coalesce(p_c->>'especialidad', ''))) < 3 or length(trim(coalesce(p_c->>'motivo', ''))) < 5 then
      raise exception 'El referimiento necesita la especialidad y el motivo.' using errcode = '22023';
    end if;
    return;
  end if;
  if jsonb_typeof(p_c->'items') <> 'array' or jsonb_array_length(p_c->'items') = 0 then
    raise exception 'Agregue al menos un %.', case p_kind when 'receta' then 'medicamento' else 'estudio' end using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_c->'items') loop
    if p_kind = 'receta' then
      if length(trim(coalesce(it->>'medicamento', ''))) < 2 or length(trim(coalesce(it->>'dosis', ''))) < 1 or length(trim(coalesce(it->>'frecuencia', ''))) < 2 then
        raise exception 'Cada medicamento necesita nombre, dosis y frecuencia.' using errcode = '22023';
      end if;
    elsif length(trim(coalesce(it->>'estudio', ''))) < 2 then
      raise exception 'Escriba el nombre de cada estudio.' using errcode = '22023';
    end if;
  end loop;
end
$function$;


-- ============================================================================
-- 19. app.clinical_validate(text, jsonb, bool) — nota contra plantilla
-- ============================================================================
CREATE OR REPLACE FUNCTION app.clinical_validate(p_template text, p_content jsonb, p_strict boolean)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare f jsonb; v text; t public.clinical_templates; dx text;
begin
  select * into t from public.clinical_templates where code = p_template and is_active;
  if not found then raise exception 'Plantilla clínica desconocida. Elija una de la lista.' using errcode = '22023'; end if;
  if p_content is null or jsonb_typeof(p_content) <> 'object' then
    raise exception 'El contenido de la nota llegó vacío. Recargue la página e intente de nuevo.' using errcode = '22023';
  end if;
  if length(p_content::text) > 60000 then
    raise exception 'La nota es demasiado larga (máximo unos 60 000 caracteres). Divida la información o adjunte un documento.' using errcode = '22023';
  end if;
  for f in select * from jsonb_array_elements(t.fields) loop
    v := nullif(trim(coalesce(p_content->>(f->>'key'), '')), '');
    if p_strict and coalesce((f->>'required')::boolean, false) and v is null then
      raise exception 'Falta «%». Complete los campos obligatorios antes de firmar.', f->>'label' using errcode = '22023';
    end if;
    if v is not null and f->>'type' = 'number' and v !~ '^-?\d+(\.\d+)?$' then
      raise exception '«%» debe ser un número (use punto para decimales).', f->>'label' using errcode = '22023';
    end if;
    if v is not null and f->>'type' = 'cie10' then
      foreach dx in array regexp_split_to_array(upper(v), '\s*[,;]\s*') loop
        if dx <> '' and dx !~ '^[A-Z][0-9]{2}(\.[0-9A-Z]{1,4})?$' then
          raise exception 'El código CIE-10 «%» no es válido. Use el formato A00 o A00.0, separados por coma.', dx using errcode = '22023';
        end if;
      end loop;
    end if;
  end loop;
end
$function$;


-- ============================================================================
-- 20. public.patients  (19 cols, 6 checks, 5 FKs, 6 indexes, 1 policy)
--     Ficha administrativa; NO guarda datos clínicos.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.patients (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id   uuid NOT NULL,
  full_name         text NOT NULL,
  doc_number        text,
  birth_date        date,
  sex               text,
  phone             text,
  email             text,
  ars_id            uuid,
  member_number     text,
  admin_notes       text,
  is_active         boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  created_by        uuid,
  updated_at        timestamptz NOT NULL DEFAULT now(),
  updated_by        uuid,
  plan_id           uuid,
  global_patient_id uuid,
  nss               text,
  CONSTRAINT patients_pkey PRIMARY KEY (id),
  CONSTRAINT patients_admin_notes_check CHECK ((admin_notes IS NULL) OR (length(admin_notes) <= 500)),
  CONSTRAINT patients_birth_date_check CHECK ((birth_date IS NULL) OR ((birth_date >= '1900-01-01'::date) AND (birth_date <= CURRENT_DATE))),
  CONSTRAINT patients_doc_number_check CHECK ((doc_number IS NULL) OR ((length(doc_number) >= 5) AND (length(doc_number) <= 20))),
  CONSTRAINT patients_email_check CHECK ((email IS NULL) OR (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text)),
  CONSTRAINT patients_full_name_check CHECK (length(TRIM(BOTH FROM full_name)) >= 3),
  CONSTRAINT patients_sex_check CHECK ((sex IS NULL) OR (sex = ANY (ARRAY['F'::text, 'M'::text, 'X'::text]))),
  CONSTRAINT patients_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patients_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT patients_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);

COMMENT ON TABLE public.patients IS
  '22: ficha administrativa del paciente por consultorio. No guarda datos clínicos.';

-- FKs a tablas aún NO versionadas (PR 10.1 de #360):
ALTER TABLE public.patients
  ADD CONSTRAINT patients_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  ADD CONSTRAINT patients_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS patients_org_doc_uq ON public.patients USING btree (organization_id, doc_number) WHERE (doc_number IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS patients_org_member_uq ON public.patients USING btree (organization_id, ars_id, member_number) WHERE ((member_number IS NOT NULL) AND (ars_id IS NOT NULL));
CREATE INDEX IF NOT EXISTS patients_org_name_ix ON public.patients USING btree (organization_id, lower(full_name));
CREATE INDEX IF NOT EXISTS patients_ars_ix ON public.patients USING btree (ars_id);
CREATE INDEX IF NOT EXISTS patients_plan_ix ON public.patients USING btree (plan_id) WHERE (plan_id IS NOT NULL);

ALTER TABLE public.patients ENABLE ROW LEVEL SECURITY;

-- roles=NULL: policy aplica a todos los DB roles; auth.uid() dentro cierra anon
CREATE POLICY patients_select ON public.patients FOR SELECT
  USING (app.patient_row_access(id, organization_id, created_by));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 8.1 DE ETAPA 02)
-- ============================================================================
-- Primer paso de ETAPA 02 completado. El CORE clínico de SOFA queda
-- versionado:
--
--   19 funciones app.* (clinical autorización + crypto + audit + validation)
--   1 tabla public.patients
--
-- Con las 2 tablas DEFINER-only de PR 3.3.b (#358), el ciclo está cerrado:
-- clinical_settings/clinical_emergency_access + clinical_require/_role/_mode
-- forman ahora un paquete coherente.
--
-- Totales acumulados: 58 objetos del CORE + clínico versionados.
-- Sigue en #360: PR 8.2 (QA harness parte 1, ~40 funciones qa_run_tests_*).
