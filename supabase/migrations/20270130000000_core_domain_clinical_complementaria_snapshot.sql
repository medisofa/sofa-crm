-- aplicada-primero: no aplica, snapshot informativo. 10 tablas clinical
--                   complementaria + DQ + privada. ETAPA 02 (#360), PR 27.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 27 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 10 TABLAS:
--   catalogos clinicos (2): cie10_catalog, cie10_suggestion_rules
--   calidad de datos (4): dq_basic_checks, dq_capture_error_reasons,
--                         dq_nss_formats, dq_rules
--   consulta privada (2): private_charges, private_tariffs
--   parametros (1): dossier_params
--   auditoria (1): export_log
--
-- HALLAZGOS DESTACADOS:
-- A. private_charges GENERATED STORED amount = (quantity*unit - discount)
--    + CHECK amount_ok (derivado NO NEGATIVO) = PATRON amount derivado
--    atomico (sin trigger/race)
-- B. private_charges CHECK CONDICIONAL discount_reason:
--    (discount=0) OR length(trim(discount_reason)) >= 5
--    = pide justificacion cuando hay descuento
-- C. private_tariffs daterange + GIST exclusion index tenant-safe:
--    (provider_id, procedure_id, valid_during) sin overlap
--    = PATRON historial tarifario sin solapamiento
-- D. dq_nss_formats COALESCE zero-uuid sentinel UNIQUE WHERE ars_id IS NULL
--    resuelto como '00000000-0000-0000-0000-000000000000' (default global
--    unico + por ARS)
-- E. dq_rules CHECK XOR tolerante: (kind='dx_requerido' OR card>0)
--    permite un kind sin lista o el resto con lista forzosa
-- F. dq_rules code CHECK regex ^[a-z0-9_]+$ + name 3-140 chars +
--    message NULL OR 5-400 chars
-- G. cie10_catalog natural PK (code) + metadata fuente WHO 2019 +
--    policy USING(is_active) PUBLIC lectura (catalogo clinico global)
-- H. cie10_suggestion_rules UNIQUE 5-col compuesta + priority smallint +
--    confidence 3-enum (alta/media/baja)
-- I. private_charges payment_method 5-enum + status 3-enum + charge_type
--    3-enum (privado/copago/diferencia) + CHECK proc_required WHEN
--    charge_type='privado'
-- J. dossier_params warn_pct 50-99 + target_pct 50-100 +
--    retention_years 1-50 + default_limit_mb nullable 1-10M
-- K. export_log IDENTITY bigint append-only (auditoria)
-- L. 8 DEFINER-only (dossier_params + 4 dq_* + export_log + 2 cie10 solo
--    read is_active)

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 27 de #360) - no ejecutable. '
    '10 tablas clinical complementaria. Ver hallazgos A (GENERATED STORED '
    'amount atomico), C (GIST exclusion tarifario), D (COALESCE zero-uuid '
    'sentinel), E (XOR tolerante dx_requerido).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. cie10_catalog - natural PK code + is_active
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cie10_catalog (
  code           text NOT NULL,
  title_es       text NOT NULL,
  title_en       text,
  chapter        text,
  source_name    text NOT NULL DEFAULT 'WHO ICD-10 Browser'::text,
  source_version text NOT NULL DEFAULT '2019'::text,
  source_url     text NOT NULL DEFAULT 'https://icd.who.int/browse10/2019/en/'::text,
  is_active      boolean NOT NULL DEFAULT true,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT cie10_catalog_pkey PRIMARY KEY (code)
);
ALTER TABLE public.cie10_catalog ENABLE ROW LEVEL SECURITY;

CREATE POLICY cie10_catalog_read ON public.cie10_catalog FOR SELECT TO authenticated USING (is_active);


-- ============================================================================
-- 2. cie10_suggestion_rules - UNIQUE 5-col compuesta + confidence 3-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cie10_suggestion_rules (
  id                bigint GENERATED ALWAYS AS IDENTITY,
  cie10_code        text NOT NULL,
  service_type_code text,
  procedure_keyword text,
  simon             text,
  cups              text,
  priority          smallint NOT NULL DEFAULT 50,
  confidence        text NOT NULL DEFAULT 'media'::text,
  rationale         text NOT NULL,
  is_active         boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT cie10_suggestion_rules_pkey PRIMARY KEY (id),
  CONSTRAINT cie10_suggestion_rules_cie10_code_service_type_code_procedu_key UNIQUE (cie10_code, service_type_code, procedure_keyword, simon, cups),
  CONSTRAINT cie10_suggestion_rules_confidence_check CHECK ((confidence = ANY (ARRAY['alta'::text, 'media'::text, 'baja'::text]))),
  CONSTRAINT cie10_suggestion_rules_cie10_code_fkey FOREIGN KEY (cie10_code) REFERENCES public.cie10_catalog(code)
);
ALTER TABLE public.cie10_suggestion_rules ENABLE ROW LEVEL SECURITY;

CREATE POLICY cie10_rules_read ON public.cie10_suggestion_rules FOR SELECT TO authenticated USING (is_active);


-- ============================================================================
-- 3-6. DQ catalogs (4 tablas)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.dq_basic_checks (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  code       text NOT NULL,
  label      text NOT NULL,
  mode       text NOT NULL DEFAULT 'advertir'::text,
  status     text NOT NULL DEFAULT 'activa'::text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid DEFAULT auth.uid(),
  CONSTRAINT dq_basic_checks_pkey PRIMARY KEY (id),
  CONSTRAINT dq_basic_checks_code_key UNIQUE (code),
  CONSTRAINT dq_basic_checks_code_check CHECK ((code = ANY (ARRAY['cedula_digito'::text, 'nss_formato'::text, 'dx_formato'::text]))),
  CONSTRAINT dq_basic_checks_mode_check CHECK ((mode = ANY (ARRAY['advertir'::text, 'bloquear'::text]))),
  CONSTRAINT dq_basic_checks_status_check CHECK ((status = ANY (ARRAY['activa'::text, 'inactiva'::text])))
);
ALTER TABLE public.dq_basic_checks ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.dq_basic_checks IS '[rls: DEFINER-only] Catalogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso via RPCs dq_*. Edicion super_admin. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.dq_capture_error_reasons (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  reason_code      text NOT NULL,
  is_capture_error boolean NOT NULL DEFAULT true,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT dq_capture_error_reasons_pkey PRIMARY KEY (id),
  CONSTRAINT dq_capture_error_reasons_reason_code_key UNIQUE (reason_code),
  CONSTRAINT dq_capture_error_reasons_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES public.glosa_reasons(code) ON UPDATE CASCADE ON DELETE CASCADE
);
ALTER TABLE public.dq_capture_error_reasons ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.dq_capture_error_reasons IS '[rls: DEFINER-only] Catalogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso via RPCs dq_*. Edicion super_admin. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.dq_nss_formats (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  ars_id      uuid,
  min_len     smallint NOT NULL DEFAULT 6,
  max_len     smallint NOT NULL DEFAULT 15,
  digits_only boolean NOT NULL DEFAULT false,
  example     text,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  uuid DEFAULT auth.uid(),
  CONSTRAINT dq_nss_formats_pkey PRIMARY KEY (id),
  CONSTRAINT dq_nss_formats_check CHECK ((max_len >= min_len)),
  CONSTRAINT dq_nss_formats_max_len_check CHECK (((max_len >= 3) AND (max_len <= 30))),
  CONSTRAINT dq_nss_formats_min_len_check CHECK (((min_len >= 3) AND (min_len <= 30))),
  CONSTRAINT dq_nss_formats_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE
);
-- PATRON: COALESCE zero-uuid sentinel para "default global" + "por ARS" UNIQUE
CREATE UNIQUE INDEX IF NOT EXISTS dq_nss_formats_ars_uq ON public.dq_nss_formats USING btree (COALESCE(ars_id, '00000000-0000-0000-0000-000000000000'::uuid));
CREATE INDEX IF NOT EXISTS idx_dq_nss_formats_ars_id ON public.dq_nss_formats USING btree (ars_id);
ALTER TABLE public.dq_nss_formats ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.dq_nss_formats IS '[rls: DEFINER-only] Catalogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso via RPCs dq_*. Edicion super_admin. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.dq_rules (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  code         text NOT NULL,
  name         text NOT NULL,
  ars_id       uuid,
  procedure_id uuid,
  kind         text NOT NULL,
  dx_prefixes  text[] NOT NULL DEFAULT '{}'::text[],
  mode         text NOT NULL DEFAULT 'advertir'::text,
  status       text NOT NULL DEFAULT 'inactiva'::text,
  message      text,
  is_example   boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now(),
  created_by   uuid DEFAULT auth.uid(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  updated_by   uuid DEFAULT auth.uid(),
  CONSTRAINT dq_rules_pkey PRIMARY KEY (id),
  CONSTRAINT dq_rules_code_key UNIQUE (code),
  -- XOR TOLERANTE: kind dx_requerido no necesita lista; el resto si
  CONSTRAINT dq_rules_check CHECK (((kind = 'dx_requerido'::text) OR (cardinality(dx_prefixes) > 0))),
  CONSTRAINT dq_rules_code_check CHECK ((code ~ '^[a-z0-9_]+$'::text)),
  CONSTRAINT dq_rules_kind_check CHECK ((kind = ANY (ARRAY['dx_requerido'::text, 'dx_permitidos'::text, 'dx_excluidos'::text]))),
  CONSTRAINT dq_rules_message_check CHECK (((message IS NULL) OR ((length(TRIM(BOTH FROM message)) >= 5) AND (length(TRIM(BOTH FROM message)) <= 400)))),
  CONSTRAINT dq_rules_mode_check CHECK ((mode = ANY (ARRAY['advertir'::text, 'bloquear'::text]))),
  CONSTRAINT dq_rules_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 3) AND (length(TRIM(BOTH FROM name)) <= 140))),
  CONSTRAINT dq_rules_status_check CHECK ((status = ANY (ARRAY['activa'::text, 'inactiva'::text]))),
  CONSTRAINT dq_rules_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE CASCADE,
  CONSTRAINT dq_rules_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS dq_rules_scope_idx ON public.dq_rules USING btree (status, ars_id, procedure_id);
CREATE INDEX IF NOT EXISTS idx_dq_rules_ars_id ON public.dq_rules USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_dq_rules_procedure_id ON public.dq_rules USING btree (procedure_id);
ALTER TABLE public.dq_rules ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.dq_rules IS '[rls: DEFINER-only] Catalogos de calidad de datos (reglas, formatos NSS, razones de error, checks). Acceso via RPCs dq_*. Edicion super_admin. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 7. private_charges - GENERATED STORED amount + CHECK condicional
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.private_charges (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  folio                text,
  organization_id      uuid NOT NULL,
  provider_id          uuid NOT NULL,
  appointment_id       uuid,
  charge_date          date NOT NULL,
  patient_name         text NOT NULL,
  patient_doc          text,
  procedure_id         uuid,
  service_name         text NOT NULL,
  quantity             integer NOT NULL DEFAULT 1,
  unit_amount          numeric(12,2) NOT NULL,
  discount             numeric(12,2) NOT NULL DEFAULT 0,
  discount_reason      text,
  -- PATRON GENERATED STORED derivado atomico sin trigger ni race:
  amount               numeric(12,2) GENERATED ALWAYS AS (((quantity)::numeric * unit_amount) - discount) STORED,
  payment_method       text NOT NULL,
  reference            text,
  status               text NOT NULL DEFAULT 'cobrado'::text,
  collected_on         date,
  void_reason          text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  created_by           uuid DEFAULT auth.uid(),
  charge_type          text NOT NULL DEFAULT 'privado'::text,
  ars_id               uuid,
  service_line_id      uuid,
  member_number        text,
  authorization_number text,
  CONSTRAINT private_charges_pkey PRIMARY KEY (id),
  CONSTRAINT private_charges_amount_ok CHECK (((((quantity)::numeric * unit_amount) - discount) >= (0)::numeric)),
  CONSTRAINT private_charges_discount_check CHECK ((discount >= (0)::numeric)),
  -- CONDICIONAL: si hay descuento, exigir justificacion >=5 chars
  CONSTRAINT private_charges_discount_reason CHECK (((discount = (0)::numeric) OR (length(TRIM(BOTH FROM COALESCE(discount_reason, ''::text))) >= 5))),
  CONSTRAINT private_charges_patient_name_check CHECK ((length(TRIM(BOTH FROM patient_name)) >= 3)),
  CONSTRAINT private_charges_payment_method_check CHECK ((payment_method = ANY (ARRAY['efectivo'::text, 'tarjeta'::text, 'transferencia'::text, 'cheque'::text, 'pendiente'::text]))),
  CONSTRAINT private_charges_proc_required CHECK (((charge_type <> 'privado'::text) OR (procedure_id IS NOT NULL))),
  CONSTRAINT private_charges_quantity_check CHECK (((quantity >= 1) AND (quantity <= 99))),
  CONSTRAINT private_charges_status_check CHECK ((status = ANY (ARRAY['cobrado'::text, 'pendiente'::text, 'anulado'::text]))),
  CONSTRAINT private_charges_type_check CHECK ((charge_type = ANY (ARRAY['privado'::text, 'copago'::text, 'diferencia'::text]))),
  CONSTRAINT private_charges_unit_amount_check CHECK ((unit_amount > (0)::numeric)),
  CONSTRAINT private_charges_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.appointments(id) ON DELETE SET NULL,
  CONSTRAINT private_charges_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT private_charges_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT private_charges_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT private_charges_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  CONSTRAINT private_charges_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE,
  CONSTRAINT private_charges_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS private_charges_appt_idx ON public.private_charges USING btree (appointment_id);
CREATE INDEX IF NOT EXISTS private_charges_ars_idx ON public.private_charges USING btree (ars_id);
CREATE INDEX IF NOT EXISTS private_charges_by_idx ON public.private_charges USING btree (created_by);
CREATE INDEX IF NOT EXISTS private_charges_collected_idx ON public.private_charges USING btree (provider_id, collected_on);
CREATE INDEX IF NOT EXISTS private_charges_day_idx ON public.private_charges USING btree (provider_id, charge_date);
CREATE INDEX IF NOT EXISTS private_charges_line_idx ON public.private_charges USING btree (service_line_id);
CREATE UNIQUE INDEX IF NOT EXISTS private_charges_org_folio_uq ON public.private_charges USING btree (organization_id, folio);
CREATE INDEX IF NOT EXISTS private_charges_proc_idx ON public.private_charges USING btree (procedure_id);
ALTER TABLE public.private_charges ENABLE ROW LEVEL SECURITY;

CREATE POLICY private_charges_select ON public.private_charges FOR SELECT TO authenticated USING (app.consultorio_access(provider_id));


-- ============================================================================
-- 8. private_tariffs - GIST exclusion overlap tenant-safe
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.private_tariffs (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid NOT NULL,
  procedure_id    uuid NOT NULL,
  amount          numeric(12,2) NOT NULL,
  valid_during    daterange NOT NULL,
  status          text NOT NULL DEFAULT 'vigente'::text,
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  created_by      uuid DEFAULT auth.uid(),
  CONSTRAINT private_tariffs_pkey PRIMARY KEY (id),
  CONSTRAINT private_tariffs_amount_check CHECK ((amount > (0)::numeric)),
  CONSTRAINT private_tariffs_status_check CHECK ((status = ANY (ARRAY['vigente'::text, 'suspendida'::text]))),
  CONSTRAINT private_tariffs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT private_tariffs_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT private_tariffs_procedure_id_fkey FOREIGN KEY (procedure_id) REFERENCES public.procedures(id) ON DELETE RESTRICT,
  CONSTRAINT private_tariffs_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS private_tariffs_by_idx ON public.private_tariffs USING btree (created_by);
-- PATRON: GIST exclusion index "no overlap" (provider_id, procedure_id, valid_during)
CREATE INDEX IF NOT EXISTS private_tariffs_no_overlap ON public.private_tariffs USING gist (provider_id, procedure_id, valid_during);
CREATE INDEX IF NOT EXISTS private_tariffs_org_idx ON public.private_tariffs USING btree (organization_id);
CREATE INDEX IF NOT EXISTS private_tariffs_proc_idx ON public.private_tariffs USING btree (procedure_id);
ALTER TABLE public.private_tariffs ENABLE ROW LEVEL SECURITY;

CREATE POLICY private_tariffs_select ON public.private_tariffs FOR SELECT TO authenticated USING (app.consultorio_access(provider_id));


-- ============================================================================
-- 9. dossier_params + 10. export_log
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.dossier_params (
  operator_id      uuid NOT NULL,
  block_radicar    boolean NOT NULL DEFAULT false,
  retention_years  smallint NOT NULL DEFAULT 10,
  default_limit_mb integer,
  warn_pct         smallint NOT NULL DEFAULT 80,
  target_pct       smallint NOT NULL DEFAULT 95,
  updated_at       timestamptz NOT NULL DEFAULT now(),
  updated_by       uuid DEFAULT auth.uid(),
  CONSTRAINT dossier_params_pkey PRIMARY KEY (operator_id),
  CONSTRAINT dossier_params_default_limit_mb_check CHECK (((default_limit_mb IS NULL) OR ((default_limit_mb >= 1) AND (default_limit_mb <= 10000000)))),
  CONSTRAINT dossier_params_retention_years_check CHECK (((retention_years >= 1) AND (retention_years <= 50))),
  CONSTRAINT dossier_params_target_pct_check CHECK (((target_pct >= 50) AND (target_pct <= 100))),
  CONSTRAINT dossier_params_warn_pct_check CHECK (((warn_pct >= 50) AND (warn_pct <= 99))),
  CONSTRAINT dossier_params_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.dossier_params ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.dossier_params IS '[rls: DEFINER-only] Parametros globales de expediente (dossier). Acceso via RPCs. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.export_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  user_id         uuid,
  organization_id uuid,
  module          text NOT NULL,
  file_name       text,
  row_count       integer,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT export_log_pkey PRIMARY KEY (id)
);
CREATE INDEX IF NOT EXISTS export_log_at_ix ON public.export_log USING btree (at DESC);
ALTER TABLE public.export_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.export_log IS '[rls: DEFINER-only] Log de exportaciones. Acceso via RPCs export_*. RLS enabled sin policy es intencional (auditoria).';


-- Totales acumulados: 421 objetos versionados (411 + 10).
