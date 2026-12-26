-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 3 tablas catalogo medico ya
--                   estan aplicadas alli; este archivo las versiona por
--                   primera vez.
--                   Parte de ETAPA 02 (#360), PR 14d - catalogos medicos
--                   (cierra PR 14).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 14d DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270115000000_core_domain_medical_catalogs_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 14d - catalogos medicos)
--
-- QUE ES ESTO
-- -----------
-- 3 tablas CATALOGO MEDICO consumidas por service_lines, tariffs,
-- hospital_report_lines: procedimientos, prestadores, pacientes.
-- Cierra PR 14 completo (17 tablas de ARS + tarifas + hospitalizacion +
-- catalogos).
--
-- 3 TABLAS:
--   procedures (12 cols activas, 20+ originales) - catalogo procedimientos
--   providers (13 cols)                          - prestadores por org
--   patients (19 cols)                           - fichas administrativas
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. procedures.description con gin_trgm_ops para busqueda fuzzy
--
--      CREATE INDEX procedures_description_trgm_idx
--        ON procedures USING gin (description gin_trgm_ops)
--
--    Primera aparicion de GIN con trigrams. Permite busqueda por
--    similaridad en descripcion del procedimiento (ej. "apendic..." ->
--    "apendicectomia"). Requiere extension pg_trgm.
--
-- B. providers.tax_id regex RNC dominicano
--
--      CHECK (tax_id ~ '^(\d{9}|\d{11})$')
--
--    RNC dominicano:
--      - 9 digitos = RNC empresa
--      - 11 digitos = cedula individuo (RNC persona fisica)
--
--    Validacion DGII sin referencia a tabla externa.
--
-- C. procedures.internal_code DEFAULT '' + UNIQUE (anti-pattern o intent?)
--
--    DEFAULT ''::text con UNIQUE constraint. Si dos INSERTs omiten
--    internal_code ambos obtienen '' y el segundo falla. Patron
--    "obligar valor explicito via conflicto": el DEFAULT solo permite
--    un unico registro sin codigo, los siguientes deben proveer uno.
--    Pattern unusual pero funcional - revisar intencion en Pfinal.
--
-- D. providers PARTIAL UNIQUE user_id
--
--      CREATE UNIQUE INDEX providers_org_user_uidx
--        ON providers (organization_id, user_id) WHERE (user_id IS NOT NULL)
--
--    Un user_id solo puede vincularse a UN provider por org. Previene
--    duplicacion cuando un medico tiene multiples perfiles de provider
--    (ej. medico que es tambien centro y laboratorio).
--
-- E. providers.provider_type 4-enum
--
--    medico | centro | laboratorio | otro
--
--    Clasificacion del tipo de prestador. 'otro' permite categorias
--    especiales (ej. consultorio movil, telemedicina).
--
-- F. patients.sex 3-enum inclusivo F|M|X
--
--    F = femenino | M = masculino | X = no binario / prefiero no decir
--
--    Alineado con cedulas DO que ahora admiten 'X'.
--
-- G. patients.birth_date anti-fechas absurdas
--
--      CHECK (birth_date >= '1900-01-01' AND birth_date <= CURRENT_DATE)
--
--    Rechaza fechas pre-1900 (imposibles para paciente vivo) y fechas
--    futuras (bug de entrada o fraude de edad).
--
-- H. patients COMMENT separa admin vs clinico
--
--      COMMENT ON TABLE patients IS '22: ficha administrativa del
--        paciente por consultorio. No guarda datos clinicos.'
--
--    Decision arquitectural explicita: PII admin aqui, PHI clinico en
--    otra tabla (patient_clinical_records? historia_clinica?). Separacion
--    para HIPAA-like compliance y proteccion de datos.
--
-- I. patients 2 PARTIAL UNIQUE anti-duplicado
--
--      - WHERE doc_number IS NOT NULL: cedula unica por org
--      - WHERE member_number AND ars_id IS NOT NULL: # asegurado unico
--        por (org, ars)
--
--    Permite pacientes sin cedula (bebes, extranjeros sin NSS) y sin
--    numero de asegurado, pero cuando existen son unicos.
--
-- J. patients.global_patient_id FK para fichas cross-consultorio
--
--    Enlaza perfil admin de UNA clinica a un paciente GLOBAL en el
--    sistema. Permite que distintas clinicas tengan sus fichas admin
--    propias pero compartan la identidad del paciente.
--
-- K. patients.nss = numero seguridad social DO
--
--    Campo para numero de seguridad social dominicano (numero unico
--    del SFS). No hay regex ni unique porque puede ser null para
--    pacientes extranjeros/privados.
--
-- L. patients policy TO PUBLIC via RPC
--
--      USING app.patient_row_access(id, organization_id, created_by)
--
--    Delegacion fina a RPC. Primera vez vista con tres argumentos para
--    delegar toda la decision de visibilidad. app.patient_row_access
--    es DEFINER y evalua rol, consultorio, autor y organizacion.
--
-- M. providers.specialty_code FK a specialties (Pfinal)
--
--    Especialidad del medico separada del catalogo organico. Permite
--    usar codigos SFS dominicanos para interoperabilidad.
--
-- N. procedures gap cols 9-16 DROPPED
--
--    Patron evolucion heavy sin migracion destructiva. Numeracion
--    pg_attribute llega a 20, activas 12.
--
-- O. providers sin DELETE policy
--
--    Solo INSERT/SELECT/UPDATE. No existe policy_delete. Para borrar un
--    provider se usa is_active=false (soft delete logico). La DELETE
--    fisica queda bloqueada implicitamente.
--
-- P. procedures.family default 'Medicina y hospitalización' (ES con acento)
--
--    Default literal en espanol con tilde. Patron: catalogos con textos
--    localizados (vs codigo ASCII).
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 14d de #360) - no ejecutable '
    'en limpio todavia. Versiona 3 tablas catalogo medico (cierra PR 14 '
    'completo). Ver hallazgos A (gin trigram), B (RNC regex), H (COMMENT '
    'separa admin vs clinico) y L (policy TO PUBLIC via RPC).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;

CREATE EXTENSION IF NOT EXISTS pg_trgm;


-- ============================================================================
-- 1. public.procedures - catalogo de procedimientos
--    gin trgm search (A). internal_code DEFAULT '' + UNIQUE (C).
--    gap cols 9-16 DROPPED (N). family default localizado (P).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.procedures (
  id                uuid NOT NULL DEFAULT gen_random_uuid(),
  internal_code     text NOT NULL DEFAULT ''::text,
  description       text NOT NULL,
  family            text NOT NULL DEFAULT 'Medicina y hospitalización'::text,
  service_type_code text NOT NULL,
  is_active         boolean NOT NULL DEFAULT true,
  source_note       text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  specialty         text,
  long_description  text,
  notes             text,
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT procedures_pkey PRIMARY KEY (id),
  CONSTRAINT procedures_internal_code_key UNIQUE (internal_code),
  CONSTRAINT procedures_service_type_code_fkey FOREIGN KEY (service_type_code) REFERENCES public.service_types(code)
);
CREATE INDEX IF NOT EXISTS procedures_description_trgm_idx ON public.procedures USING gin (description gin_trgm_ops);
CREATE INDEX IF NOT EXISTS procedures_service_type_code_fk_idx ON public.procedures USING btree (service_type_code);
ALTER TABLE public.procedures ENABLE ROW LEVEL SECURITY;

CREATE POLICY procedures_delete ON public.procedures FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY procedures_insert ON public.procedures FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY procedures_select ON public.procedures FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY procedures_update ON public.procedures FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. public.providers - prestadores por org
--    RNC regex (B). PARTIAL UNIQUE user_id (D). type 4-enum (E). sin DELETE (O).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.providers (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  full_name       text NOT NULL,
  provider_type   text NOT NULL DEFAULT 'medico'::text,
  tax_id          text,
  exequatur       text,
  specialty       text,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  user_id         uuid,
  department_id   uuid,
  specialty_code  text,
  CONSTRAINT providers_pkey PRIMARY KEY (id),
  CONSTRAINT providers_id_organization_id_key UNIQUE (id, organization_id),
  CONSTRAINT providers_provider_type_check CHECK ((provider_type = ANY (ARRAY['medico'::text, 'centro'::text, 'laboratorio'::text, 'otro'::text]))),
  CONSTRAINT providers_tax_id_check CHECK ((tax_id ~ '^(\d{9}|\d{11})$'::text)),
  CONSTRAINT providers_department_id_fkey FOREIGN KEY (department_id) REFERENCES public.clinic_departments(id) ON DELETE SET NULL,
  CONSTRAINT providers_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT providers_specialty_code_fkey FOREIGN KEY (specialty_code) REFERENCES public.specialties(code),
  CONSTRAINT providers_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_providers_department_id ON public.providers USING btree (department_id);
CREATE INDEX IF NOT EXISTS idx_providers_specialty_code ON public.providers USING btree (specialty_code);
CREATE INDEX IF NOT EXISTS idx_providers_user_id ON public.providers USING btree (user_id);
CREATE INDEX IF NOT EXISTS providers_org_idx ON public.providers USING btree (organization_id);
CREATE UNIQUE INDEX IF NOT EXISTS providers_org_user_uidx ON public.providers USING btree (organization_id, user_id) WHERE (user_id IS NOT NULL);
ALTER TABLE public.providers ENABLE ROW LEVEL SECURITY;

CREATE POLICY providers_insert ON public.providers FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY providers_select ON public.providers FOR SELECT TO authenticated
  USING (((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)) OR (id IN ( SELECT app.capturer_providers() AS capturer_providers)) OR (id IN ( SELECT app.assistant_providers() AS assistant_providers))));
CREATE POLICY providers_update ON public.providers FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. public.patients - fichas administrativas (NO clinicas, hallazgo H)
--    sex 3-enum (F). birth_date range (G). 2 PARTIAL UNIQUE (I).
--    global_patient_id (J). nss (K). policy TO PUBLIC via RPC (L).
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
  CONSTRAINT patients_admin_notes_check CHECK (((admin_notes IS NULL) OR (length(admin_notes) <= 500))),
  CONSTRAINT patients_birth_date_check CHECK (((birth_date IS NULL) OR ((birth_date >= '1900-01-01'::date) AND (birth_date <= CURRENT_DATE)))),
  CONSTRAINT patients_doc_number_check CHECK (((doc_number IS NULL) OR ((length(doc_number) >= 5) AND (length(doc_number) <= 20)))),
  CONSTRAINT patients_email_check CHECK (((email IS NULL) OR (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text))),
  CONSTRAINT patients_full_name_check CHECK ((length(TRIM(BOTH FROM full_name)) >= 3)),
  CONSTRAINT patients_sex_check CHECK (((sex IS NULL) OR (sex = ANY (ARRAY['F'::text, 'M'::text, 'X'::text])))),
  CONSTRAINT patients_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT patients_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT patients_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT patients_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.ars_plans(id) ON DELETE SET NULL,
  CONSTRAINT patients_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS patients_ars_ix ON public.patients USING btree (ars_id);
CREATE UNIQUE INDEX IF NOT EXISTS patients_org_doc_uq ON public.patients USING btree (organization_id, doc_number) WHERE (doc_number IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS patients_org_member_uq ON public.patients USING btree (organization_id, ars_id, member_number) WHERE ((member_number IS NOT NULL) AND (ars_id IS NOT NULL));
CREATE INDEX IF NOT EXISTS patients_org_name_ix ON public.patients USING btree (organization_id, lower(full_name));
CREATE INDEX IF NOT EXISTS patients_plan_ix ON public.patients USING btree (plan_id) WHERE (plan_id IS NOT NULL);
ALTER TABLE public.patients ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.patients IS '22: ficha administrativa del paciente por consultorio. No guarda datos clínicos.';

CREATE POLICY patients_select ON public.patients FOR SELECT TO PUBLIC
  USING (app.patient_row_access(id, organization_id, created_by));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 14d DE ETAPA 02) - CIERRA PR 14 COMPLETO
-- ============================================================================
-- Totales acumulados tras este merge: 251 objetos versionados
-- (248 anteriores + 3 tablas).
--
-- CIERRA PR 14 COMPLETO:
--   PR 14a: 5 tablas ARS
--   PR 14b: 5 tablas motor tarifas
--   PR 14c: 4 tablas hospitalizacion
--   PR 14d: 3 tablas catalogo medico (este)
--
-- TOTAL PR 14: 17 tablas (ARS + tarifas + hospitalizacion + catalogos).
--
-- Tablas no versionadas acumuladas (Pfinal):
--   service_types, specialties, clinic_departments, health_centers,
--   organization_users (ya versionada parcialmente),
--   sofa_real_client_organizations (vista)
--
-- Siguiente: PR 15 - Habilitacion MISPAS (12 tablas) o PR 16 - Correos
-- + inbox (33 funciones).
