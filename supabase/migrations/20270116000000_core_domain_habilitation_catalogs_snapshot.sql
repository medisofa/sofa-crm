-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 5 tablas catalogo de habilitacion
--                   MISPAS ya estan aplicadas alli; este archivo las
--                   versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 15a - catalogos MISPAS.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 15a DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270116000000_core_domain_habilitation_catalogs_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 15a - catalogos habilitacion MISPAS)
--
-- QUE ES ESTO
-- -----------
-- 5 CATALOGOS del dominio HABILITACION MISPAS (Ministerio de Salud
-- Publica DO - DHSES). Definen el vocabulario que el motor de casos de
-- habilitacion (PR 15b) consume: familias de servicios, catalogo de
-- servicios, requisitos, tarifas por nivel, formularios de inspeccion.
--
-- 5 TABLAS:
--   habilitation_service_families (7)       - familias de servicios
--   habilitation_services_catalog (9)       - catalogo de servicios
--   habilitation_requirements (17 activas)  - requisitos documentales
--   habilitation_fees (4)                   - tarifas por nivel
--   habilitation_inspection_forms (11)      - formularios de inspeccion
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. habilitation_requirements.applies_to tipos establecimiento DO
--
--      applies_to text[] NOT NULL DEFAULT ARRAY[
--        'Consultorio', 'Centro médico', 'Clínica', 'Laboratorio',
--        'Centro diagnóstico', 'Otro'
--      ]
--
--    6 tipos de establecimiento reconocidos por MISPAS, con TILDES
--    ('Centro médico', 'Clínica', 'Centro diagnóstico'). Default amplio
--    = aplica a todos salvo que se restrinja al crear.
--
-- B. applies_to_kind 3-flujo MISPAS (apertura/renovacion/actualizacion)
--
--      applies_to_kind text[] NOT NULL DEFAULT ARRAY[
--        'apertura', 'renovacion', 'actualizacion'
--      ]
--
--    Tres flujos oficiales de MISPAS:
--      - apertura:       primera habilitacion
--      - renovacion:     renovacion periodica
--      - actualizacion:  cambio de servicios o datos
--
-- C. folder_side (derecha/izquierda) + folder_order = carpeta fisica
--
--      folder_side text CHECK (folder_side IN ('derecha', 'izquierda'))
--      folder_order smallint
--
--    Pattern unusual: enlaza al orden FISICO en la carpeta que MISPAS
--    revisa (requisitos van en lado izquierdo o derecho, con un orden
--    dentro). Soporta UX que replica la carpeta real de archivador.
--
-- D. confirmed_with_mispas trazabilidad validacion con autoridad
--
--    Boolean que marca si el requisito fue confirmado con MISPAS
--    directamente. Permite distinguir requisitos "oficiales" vs
--    "inferidos por SOFA". Protege contra errores de interpretacion.
--
-- E. source + source_version trazabilidad normativa
--
--    Texto libre para apuntar a la norma (RD xxxx, resolucion yyy) y
--    la version de esa norma. Permite auditar "este requisito viene
--    de aqui y es de esa fecha".
--
-- F. habilitation_inspection_forms.issuer default 'DHSES'
--
--    DHSES = Direccion General de Habilitacion y Acreditacion de
--    Servicios de Salud (dependencia MISPAS). Default porque la gran
--    mayoria de forms oficiales son suyos. Permite otros emisores
--    (MISPAS central, SRS regional) sin cambiar el schema.
--
-- G. habilitation_fees PK = nivel (text) NO id
--
--    Pattern catalogo chico: la clave es el valor de negocio (nivel
--    I/II/III/IV o similar). No hay id surrogate. Tabla lookup pura.
--
-- H. habilitation_fees SELECT policy USING true
--
--      CREATE POLICY habilitation_fees_select ... USING (true)
--
--    Cualquier authenticated puede leer las tarifas sin restriccion.
--    Decision: tarifas son informacion publica para todo usuario. Pero
--    NO hay policy de INSERT/UPDATE/DELETE: write solo via DEFINER RPC.
--
-- I. habilitation_requirements metadatos rastreo
--
--    - is_critical bool: marca si es critico o puede fallar
--    - evidence_hint text: pista sobre que evidencia presentar
--    - condition_note text: condicion para que aplique
--    - applies_to_subkind text[]: sub-tipos por flujo (ej.
--      renovacion-ordinaria vs renovacion-urgente)
--
-- J. habilitation_services_catalog.typical_establishment_types
--
--    text[] con los tipos de establecimiento que tipicamente ofrecen
--    el servicio. Metadato para UX: muestra "este servicio aplica a
--    Consultorios y Clinicas" al seleccionar.
--
-- K. patron 4-policy CRUD con catalog pattern consolidado
--
--    Cada uno de los 4 catalogos (families, services, inspection_forms,
--    requirements) usa el mismo patron:
--      - SELECT TO authenticated USING (app.is_active_user())
--      - INSERT TO authenticated WITH CHECK (app.is_staff([admin+]))
--      - UPDATE TO authenticated USING+CHECK (app.is_staff([admin+]))
--      - DELETE TO authenticated USING (app.is_staff([admin+]))
--
-- L. habilitation_requirements length requirement >= 5
--
--      CHECK (length(trim(requirement)) >= 5)
--
--    Defensiva: no se permite un requisito vacio o de 1-2 caracteres.
--
-- M. habilitation_requirements gap cols 11-15 DROPPED
--
--    Patron evolucion heavy. Numeracion pg_attribute llega a 22,
--    activas 17.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 15a de #360) - no ejecutable '
    'en limpio todavia. Versiona 5 catalogos de habilitacion MISPAS. '
    'Ver hallazgos A (applies_to con tildes), B (3-flujo MISPAS), '
    'C (folder fisica derecha/izquierda) y G (PK=nivel text catalogo).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.habilitation_service_families - familias de servicios
--    Catalog pattern 4-policy (K).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_service_families (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  name        text NOT NULL,
  description text,
  sort_order  integer NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_service_families_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_service_families_code_key UNIQUE (code)
);
ALTER TABLE public.habilitation_service_families ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_sf_delete ON public.habilitation_service_families FOR DELETE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_sf_insert ON public.habilitation_service_families FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_sf_select ON public.habilitation_service_families FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY p_sf_update ON public.habilitation_service_families FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. public.habilitation_services_catalog - catalogo de servicios
--    typical_establishment_types text[] (J). Catalog pattern (K).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_services_catalog (
  id                          uuid NOT NULL DEFAULT gen_random_uuid(),
  family_id                   uuid NOT NULL,
  code                        text NOT NULL,
  name                        text NOT NULL,
  description                 text,
  typical_establishment_types text[],
  sort_order                  integer NOT NULL DEFAULT 0,
  is_active                   boolean NOT NULL DEFAULT true,
  created_at                  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_services_catalog_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_services_catalog_code_key UNIQUE (code),
  CONSTRAINT habilitation_services_catalog_family_id_fkey FOREIGN KEY (family_id) REFERENCES public.habilitation_service_families(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_svc_cat_family ON public.habilitation_services_catalog USING btree (family_id);
ALTER TABLE public.habilitation_services_catalog ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_sc_delete ON public.habilitation_services_catalog FOR DELETE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_sc_insert ON public.habilitation_services_catalog FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_sc_select ON public.habilitation_services_catalog FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY p_sc_update ON public.habilitation_services_catalog FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. public.habilitation_requirements - requisitos documentales
--    applies_to tipos DO (A). applies_to_kind 3-flujo (B). folder fisica (C).
--    confirmed_with_mispas (D). source trazabilidad (E). cols 11-15 DROPPED (M).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_requirements (
  id                    uuid NOT NULL DEFAULT gen_random_uuid(),
  code                  text NOT NULL,
  area                  text NOT NULL,
  requirement           text NOT NULL,
  evidence_hint         text,
  applies_to            text[] NOT NULL DEFAULT ARRAY['Consultorio'::text, 'Centro médico'::text, 'Clínica'::text, 'Laboratorio'::text, 'Centro diagnóstico'::text, 'Otro'::text],
  is_critical           boolean NOT NULL DEFAULT false,
  sort_order            smallint NOT NULL DEFAULT 0,
  is_active             boolean NOT NULL DEFAULT true,
  confirmed_with_mispas boolean NOT NULL DEFAULT false,
  source                text,
  source_version        text,
  folder_side           text,
  folder_order          smallint,
  condition_note        text,
  applies_to_kind       text[] NOT NULL DEFAULT ARRAY['apertura'::text, 'renovacion'::text, 'actualizacion'::text],
  applies_to_subkind    text[],
  CONSTRAINT habilitation_requirements_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_requirements_code_key UNIQUE (code),
  CONSTRAINT habilitation_requirements_folder_side_ck CHECK (((folder_side IS NULL) OR (folder_side = ANY (ARRAY['derecha'::text, 'izquierda'::text])))),
  CONSTRAINT habilitation_requirements_requirement_check CHECK ((length(TRIM(BOTH FROM requirement)) >= 5))
);
ALTER TABLE public.habilitation_requirements ENABLE ROW LEVEL SECURITY;

CREATE POLICY habilitation_requirements_delete ON public.habilitation_requirements FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY habilitation_requirements_insert ON public.habilitation_requirements FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY habilitation_requirements_select ON public.habilitation_requirements FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY habilitation_requirements_update ON public.habilitation_requirements FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 4. public.habilitation_fees - tarifas por nivel
--    PK=nivel text (G). SELECT USING true (H). Sin INSERT/UPDATE policy.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_fees (
  nivel      text NOT NULL,
  amount     numeric(12,2) NOT NULL,
  source     text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_fees_pkey PRIMARY KEY (nivel),
  CONSTRAINT habilitation_fees_amount_check CHECK ((amount >= (0)::numeric))
);
ALTER TABLE public.habilitation_fees ENABLE ROW LEVEL SECURITY;

CREATE POLICY habilitation_fees_select ON public.habilitation_fees FOR SELECT TO authenticated
  USING (true);


-- ============================================================================
-- 5. public.habilitation_inspection_forms - formularios de inspeccion
--    issuer default 'DHSES' (F). Catalog pattern (K).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_inspection_forms (
  id            uuid NOT NULL DEFAULT gen_random_uuid(),
  code          text NOT NULL,
  name          text NOT NULL,
  issuer        text NOT NULL DEFAULT 'DHSES'::text,
  version       text,
  description   text,
  reference_url text,
  is_critical   boolean NOT NULL DEFAULT false,
  sort_order    integer NOT NULL DEFAULT 0,
  is_active     boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_inspection_forms_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_inspection_forms_code_key UNIQUE (code)
);
ALTER TABLE public.habilitation_inspection_forms ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_if_delete ON public.habilitation_inspection_forms FOR DELETE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_if_insert ON public.habilitation_inspection_forms FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_if_select ON public.habilitation_inspection_forms FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY p_if_update ON public.habilitation_inspection_forms FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 15a DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 256 objetos versionados
-- (251 anteriores + 5 tablas).
--
-- Siguiente: PR 15b - casos + items de habilitacion (6 tablas: cases,
-- items, case_services, case_inspection_forms, inspection_form_services,
-- followup_log). Cierra PR 15.
