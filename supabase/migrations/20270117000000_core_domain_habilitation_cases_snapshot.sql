-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 6 tablas del motor de casos de
--                   habilitacion ya estan aplicadas alli; este archivo
--                   las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 15b - casos
--                   habilitacion (cierra PR 15).
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 15b DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270117000000_core_domain_habilitation_cases_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 15b - casos habilitacion)
--
-- QUE ES ESTO
-- -----------
-- 6 tablas del MOTOR DE CASOS de habilitacion MISPAS. Cada caso
-- (apertura/renovacion/actualizacion) recorre el workflow 7-stage
-- hasta quedar habilitado o cancelado, con requisitos (items),
-- servicios, formularios de inspeccion y alertas de renovacion.
--
-- 6 TABLAS:
--   habilitation_cases (27)                    - caso de habilitacion
--   habilitation_items (18)                    - checklist por caso
--   habilitation_case_services (6)             - servicios del caso
--   habilitation_case_inspection_forms (9)     - forms de inspeccion
--   habilitation_inspection_form_services (2)  - junction catalog<->catalog
--   habilitation_followup_log (5)              - alertas renovacion
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. habilitation_cases.stage 7-enum workflow habilitacion
--
--      stage = ANY (ARRAY[
--        'diagnostico', 'correccion', 'ensamblaje', 'depositado',
--        'inspeccion', 'habilitado', 'cancelado'
--      ])
--
--    Workflow oficial MISPAS:
--      - diagnostico:  evaluacion inicial de requisitos
--      - correccion:   el cliente subsana faltantes
--      - ensamblaje:   SOFA arma la carpeta fisica
--      - depositado:   entregado en DHSES, esperando inspeccion
--      - inspeccion:   DHSES inspecciona el establecimiento
--      - habilitado:   licencia emitida (estado terminal exitoso)
--      - cancelado:    proceso abortado (estado terminal fallido)
--
-- B. habilitation_cases dualidad operator vs organization
--
--      operator_id     -> organizations (SOFA gestor del caso)
--      organization_id -> organizations (cliente SOFA, nullable)
--
--    SOFA gestiona casos de clientes propios (org=operator) y de
--    terceros (operator=SOFA, organization=cliente externo o null).
--    Patron consolidado con otros dominios del PR.
--
-- C. renewal_of_case_id self-FK cadena de renovaciones
--
--      renewal_of_case_id uuid REFERENCES habilitation_cases(id)
--      renewal_seq integer NOT NULL DEFAULT 1
--
--    Cada renovacion apunta al caso anterior. renewal_seq cuenta la
--    posicion en la cadena (1=original, 2=primera renovacion, ...).
--    Permite ver historial completo de habilitaciones del mismo
--    establecimiento.
--
-- D. items.status 5-enum semaforo visual
--
--      status = ANY (ARRAY[
--        'pendiente', 'verde', 'amarillo', 'rojo', 'no_aplica'
--      ])
--
--    Semaforo de UX: verde=OK, amarillo=en revision, rojo=problema,
--    no_aplica=no corresponde al caso. Default 'pendiente' al crear.
--
-- E. items client_* workflow cliente sube evidencia
--
--      client_note, client_submitted_at, client_submitted_by,
--      client_storage_path, client_file_name
--
--    Flujo cliente autogestionado: el cliente puede subir evidencia
--    (archivo a storage) directamente sin interaccion con SOFA. SOFA
--    revisa y acepta o resetea.
--
-- F. items sofa_reset_note cuando SOFA rechaza
--
--      sofa_reset_note text
--
--    Cuando SOFA rechaza la evidencia del cliente, deja la razon
--    aqui. UX muestra al cliente para que corrija. Transparencia.
--
-- G. items.requirement text libre coexiste con requirement_id FK
--
--      requirement_id uuid REFERENCES habilitation_requirements(id)
--      requirement    text
--
--    Patron escape: si el requisito esta en catalogo (requirement_id),
--    se referencia. Si es custom para este caso, se escribe libre en
--    `requirement`. PARTIAL UNIQUE (case_id, requirement_id) WHERE
--    NOT NULL permite requisitos custom duplicados pero no de catalogo.
--
-- H. case_inspection_forms.status 5-enum workflow interno
--
--      status = ANY (ARRAY[
--        'pendiente', 'en_proceso', 'completado', 'aprobado',
--        'observaciones'
--      ])
--
--    Un form puede estar: no iniciado, en progreso, completado por SOFA
--    (sin inspeccion aun), aprobado por DHSES, o con observaciones
--    (requiere correccion). Independiente del stage general del caso.
--
-- I. inspection_form_services junction catalog<->catalog
--
--      form_id uuid, service_id uuid,
--      PRIMARY KEY (form_id, service_id)
--
--    Tabla puente SIN id surrogate (PK compuesta). Dice que formularios
--    aplican a cuales servicios. Catalog pattern (SELECT active_user,
--    writes staff admin+).
--
-- J. followup_log PK compuesta (case, kind, date) dedupe de alertas
--
--      PRIMARY KEY (case_id, kind, ref_date)
--      kind = ANY (ARRAY['licencia_90', 'licencia_30', 'pss'])
--
--    3 tipos de alerta de renovacion:
--      - licencia_90: 90 dias antes de vencer licencia
--      - licencia_30: 30 dias antes de vencer licencia
--      - pss:         alerta PSS (codigo prestador salud SeNaSa)
--
--    PK compuesta garantiza una sola alerta por (caso, tipo, dia). Al
--    disparar la misma alerta otra vez, CONFLICT no inserta.
--
-- K. followup_log DEFINER-only
--
--    RLS enabled sin policies = acceso solo via RPC habilitation_
--    followup_*. SOFA opera las alertas internamente.
--
-- L. stage_changed_at auditoria transiciones
--
--    Timestamp que se actualiza cada vez que stage cambia. Permite
--    reportes de SLA por stage (cuanto tardo cada caso en cada
--    estado).
--
-- M. dgha_file_number + license_* trazabilidad oficial
--
--      dgha_file_number text          - # expediente en DHSES
--      license_number text            - # licencia emitida
--      license_valid_until date       - vigencia licencia
--      pss_code text                  - codigo PSS (prestador SeNaSa)
--
--    Metadatos oficiales que SOFA captura del tramite MISPAS para
--    referencia externa y futura renovacion.
--
-- N. establishment_type con tildes DO
--
--    CHECK con 6 valores identicos al applies_to de requirements:
--    Consultorio, Centro medico, Clinica, Laboratorio, Centro
--    diagnostico, Otro.
--
-- O. policies con EXISTS en parent (casos-items)
--
--    Items, case_services, case_inspection_forms delegan la autorizacion
--    al caso parent via EXISTS (SELECT 1 FROM habilitation_cases c
--    WHERE c.id = X.case_id AND app.can_operator(c.operator_id, ...)).
--    Patron consolidado para "lineas de un documento maestro".
--
-- P. target_date en cases (apertura: deadline deseado por cliente)
--
-- Q. owner_id default auth.uid() = quien crea el caso es el owner
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 15b de #360) - no ejecutable '
    'en limpio todavia. Versiona 6 tablas del motor de casos de '
    'habilitacion MISPAS. Cierra PR 15. Ver hallazgos A (7-stage '
    'workflow), C (cadena renovaciones), D (semaforo visual), '
    'E (workflow cliente) y J (PK compuesta dedupe alertas).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.habilitation_cases - caso de habilitacion
--    stage 7-enum (A). operator vs organization (B). renewal chain (C).
--    license_* trazabilidad (M). establishment_type con tildes (N).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_cases (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id         uuid NOT NULL,
  organization_id     uuid,
  lead_id             uuid,
  folio               text,
  establishment_name  text NOT NULL,
  establishment_type  text NOT NULL,
  fee_amount          numeric(14,2) NOT NULL DEFAULT 0,
  stage               text NOT NULL DEFAULT 'diagnostico'::text,
  opened_on           date NOT NULL DEFAULT CURRENT_DATE,
  closed_on           date,
  notes               text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  case_kind           text NOT NULL DEFAULT 'apertura'::text,
  target_date         date,
  dgha_file_number    text,
  submitted_on        date,
  inspection_on       date,
  license_number      text,
  license_valid_until date,
  pss_code            text,
  owner_id            uuid DEFAULT auth.uid(),
  stage_changed_at    timestamptz NOT NULL DEFAULT now(),
  case_subkind        text,
  renewal_of_case_id  uuid,
  renewal_seq         integer NOT NULL DEFAULT 1,
  CONSTRAINT habilitation_cases_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_cases_operator_id_folio_key UNIQUE (operator_id, folio),
  CONSTRAINT habilitation_cases_establishment_type_check CHECK ((establishment_type = ANY (ARRAY['Consultorio'::text, 'Centro médico'::text, 'Clínica'::text, 'Laboratorio'::text, 'Centro diagnóstico'::text, 'Otro'::text]))),
  CONSTRAINT habilitation_cases_fee_amount_check CHECK ((fee_amount >= (0)::numeric)),
  CONSTRAINT habilitation_cases_kind_chk CHECK ((case_kind = ANY (ARRAY['apertura'::text, 'renovacion'::text, 'actualizacion'::text]))),
  CONSTRAINT habilitation_cases_stage_check CHECK ((stage = ANY (ARRAY['diagnostico'::text, 'correccion'::text, 'ensamblaje'::text, 'depositado'::text, 'inspeccion'::text, 'habilitado'::text, 'cancelado'::text]))),
  CONSTRAINT habilitation_cases_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE SET NULL,
  CONSTRAINT habilitation_cases_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT habilitation_cases_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE SET NULL,
  CONSTRAINT habilitation_cases_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id),
  CONSTRAINT habilitation_cases_renewal_of_case_id_fkey FOREIGN KEY (renewal_of_case_id) REFERENCES public.habilitation_cases(id)
);
CREATE INDEX IF NOT EXISTS habilitation_cases_lead_id_fk_idx ON public.habilitation_cases USING btree (lead_id);
CREATE INDEX IF NOT EXISTS habilitation_cases_op_idx ON public.habilitation_cases USING btree (operator_id, stage);
CREATE INDEX IF NOT EXISTS habilitation_cases_organization_id_fk_idx ON public.habilitation_cases USING btree (organization_id);
CREATE INDEX IF NOT EXISTS habilitation_cases_owner_id_fk_idx ON public.habilitation_cases USING btree (owner_id);
CREATE INDEX IF NOT EXISTS habilitation_cases_renewal_of_idx ON public.habilitation_cases USING btree (renewal_of_case_id);
ALTER TABLE public.habilitation_cases ENABLE ROW LEVEL SECURITY;

CREATE POLICY habilitation_cases_insert ON public.habilitation_cases FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY habilitation_cases_select ON public.habilitation_cases FOR SELECT TO authenticated
  USING ((app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]) OR (organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids))));
CREATE POLICY habilitation_cases_update ON public.habilitation_cases FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 2. public.habilitation_items - checklist por caso
--    status 5-enum semaforo (D). client_* workflow (E). sofa_reset_note (F).
--    requirement text libre + FK (G). policies EXISTS parent (O).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_items (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  case_id             uuid NOT NULL,
  area                text NOT NULL,
  status              text NOT NULL DEFAULT 'pendiente'::text,
  notes               text,
  updated_at          timestamptz NOT NULL DEFAULT now(),
  requirement_id      uuid,
  requirement         text,
  is_critical         boolean NOT NULL DEFAULT false,
  due_on              date,
  document_id         uuid,
  sort_order          smallint NOT NULL DEFAULT 0,
  client_note         text,
  client_submitted_at timestamptz,
  client_submitted_by uuid,
  client_storage_path text,
  client_file_name    text,
  sofa_reset_note     text,
  CONSTRAINT habilitation_items_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_items_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'verde'::text, 'amarillo'::text, 'rojo'::text, 'no_aplica'::text]))),
  CONSTRAINT habilitation_items_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.habilitation_cases(id) ON DELETE CASCADE,
  CONSTRAINT habilitation_items_client_submitted_by_fkey FOREIGN KEY (client_submitted_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT habilitation_items_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT habilitation_items_requirement_id_fkey FOREIGN KEY (requirement_id) REFERENCES public.habilitation_requirements(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS habilitation_items_case_idx ON public.habilitation_items USING btree (case_id);
CREATE UNIQUE INDEX IF NOT EXISTS habilitation_items_case_req_uq ON public.habilitation_items USING btree (case_id, requirement_id) WHERE (requirement_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS habilitation_items_document_id_fk_idx ON public.habilitation_items USING btree (document_id);
CREATE INDEX IF NOT EXISTS habilitation_items_requirement_id_fk_idx ON public.habilitation_items USING btree (requirement_id);
ALTER TABLE public.habilitation_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY habilitation_items_insert ON public.habilitation_items FOR INSERT TO authenticated
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_items.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));
CREATE POLICY habilitation_items_select ON public.habilitation_items FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE (c.id = habilitation_items.case_id))));
CREATE POLICY habilitation_items_update ON public.habilitation_items FOR UPDATE TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_items.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))))
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_items.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));


-- ============================================================================
-- 3. public.habilitation_case_services - servicios del caso (junction)
--    UNIQUE (case, service). 4 policies EXISTS parent.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_case_services (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  case_id    uuid NOT NULL,
  service_id uuid NOT NULL,
  notes      text,
  added_by   uuid DEFAULT auth.uid(),
  added_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_case_services_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_case_services_case_id_service_id_key UNIQUE (case_id, service_id),
  CONSTRAINT habilitation_case_services_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.habilitation_cases(id) ON DELETE CASCADE,
  CONSTRAINT habilitation_case_services_service_id_fkey FOREIGN KEY (service_id) REFERENCES public.habilitation_services_catalog(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_case_services_case ON public.habilitation_case_services USING btree (case_id);
CREATE INDEX IF NOT EXISTS idx_habilitation_case_services_service_id ON public.habilitation_case_services USING btree (service_id);
ALTER TABLE public.habilitation_case_services ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_cs_delete ON public.habilitation_case_services FOR DELETE TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_services.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));
CREATE POLICY p_cs_insert ON public.habilitation_case_services FOR INSERT TO authenticated
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_services.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));
CREATE POLICY p_cs_select ON public.habilitation_case_services FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE (c.id = habilitation_case_services.case_id))));
CREATE POLICY p_cs_update ON public.habilitation_case_services FOR UPDATE TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_services.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))))
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_services.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));


-- ============================================================================
-- 4. public.habilitation_case_inspection_forms - forms del caso
--    status 5-enum workflow interno (H). UNIQUE (case, form).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_case_inspection_forms (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  case_id     uuid NOT NULL,
  form_id     uuid NOT NULL,
  status      text NOT NULL DEFAULT 'pendiente'::text,
  notes       text,
  document_id uuid,
  added_by    uuid DEFAULT auth.uid(),
  added_at    timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_case_inspection_forms_pkey PRIMARY KEY (id),
  CONSTRAINT habilitation_case_inspection_forms_case_id_form_id_key UNIQUE (case_id, form_id),
  CONSTRAINT habilitation_case_inspection_forms_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'en_proceso'::text, 'completado'::text, 'aprobado'::text, 'observaciones'::text]))),
  CONSTRAINT habilitation_case_inspection_forms_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.habilitation_cases(id) ON DELETE CASCADE,
  CONSTRAINT habilitation_case_inspection_forms_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT habilitation_case_inspection_forms_form_id_fkey FOREIGN KEY (form_id) REFERENCES public.habilitation_inspection_forms(id) ON DELETE RESTRICT
);
CREATE INDEX IF NOT EXISTS idx_case_forms_case ON public.habilitation_case_inspection_forms USING btree (case_id);
CREATE INDEX IF NOT EXISTS idx_habilitation_case_inspection_forms_document_id ON public.habilitation_case_inspection_forms USING btree (document_id);
CREATE INDEX IF NOT EXISTS idx_habilitation_case_inspection_forms_form_id ON public.habilitation_case_inspection_forms USING btree (form_id);
ALTER TABLE public.habilitation_case_inspection_forms ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_cif_delete ON public.habilitation_case_inspection_forms FOR DELETE TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_inspection_forms.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));
CREATE POLICY p_cif_insert ON public.habilitation_case_inspection_forms FOR INSERT TO authenticated
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_inspection_forms.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));
CREATE POLICY p_cif_select ON public.habilitation_case_inspection_forms FOR SELECT TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE (c.id = habilitation_case_inspection_forms.case_id))));
CREATE POLICY p_cif_update ON public.habilitation_case_inspection_forms FOR UPDATE TO authenticated
  USING ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_inspection_forms.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))))
  WITH CHECK ((EXISTS ( SELECT 1
   FROM public.habilitation_cases c
  WHERE ((c.id = habilitation_case_inspection_forms.case_id) AND app.can_operator(c.operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])))));


-- ============================================================================
-- 5. public.habilitation_inspection_form_services - junction catalog<->catalog
--    PK compuesta sin id (I). Catalog pattern 4-policy.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_inspection_form_services (
  form_id    uuid NOT NULL,
  service_id uuid NOT NULL,
  CONSTRAINT habilitation_inspection_form_services_pkey PRIMARY KEY (form_id, service_id),
  CONSTRAINT habilitation_inspection_form_services_form_id_fkey FOREIGN KEY (form_id) REFERENCES public.habilitation_inspection_forms(id) ON DELETE CASCADE,
  CONSTRAINT habilitation_inspection_form_services_service_id_fkey FOREIGN KEY (service_id) REFERENCES public.habilitation_services_catalog(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_ifs_service ON public.habilitation_inspection_form_services USING btree (service_id);
ALTER TABLE public.habilitation_inspection_form_services ENABLE ROW LEVEL SECURITY;

CREATE POLICY p_ifs_delete ON public.habilitation_inspection_form_services FOR DELETE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_ifs_insert ON public.habilitation_inspection_form_services FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY p_ifs_select ON public.habilitation_inspection_form_services FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY p_ifs_update ON public.habilitation_inspection_form_services FOR UPDATE TO authenticated
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 6. public.habilitation_followup_log - alertas de renovacion
--    DEFINER-only (K). PK compuesta dedupe (J). kind 3-enum.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.habilitation_followup_log (
  case_id  uuid NOT NULL,
  kind     text NOT NULL,
  ref_date date NOT NULL,
  task_id  uuid,
  at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT habilitation_followup_log_pkey PRIMARY KEY (case_id, kind, ref_date),
  CONSTRAINT habilitation_followup_log_kind_check CHECK ((kind = ANY (ARRAY['licencia_90'::text, 'licencia_30'::text, 'pss'::text]))),
  CONSTRAINT habilitation_followup_log_case_id_fkey FOREIGN KEY (case_id) REFERENCES public.habilitation_cases(id) ON DELETE CASCADE
);
ALTER TABLE public.habilitation_followup_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.habilitation_followup_log IS '[rls: DEFINER-only] Log de seguimientos de habilitacion. Acceso via RPC habilitation_followup_*. RLS enabled sin policy es intencional.';


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 15b DE ETAPA 02) - CIERRA PR 15 COMPLETO
-- ============================================================================
-- Totales acumulados tras este merge: 262 objetos versionados
-- (256 anteriores + 6 tablas).
--
-- CIERRA PR 15 COMPLETO:
--   PR 15a: 5 catalogos (families, services, requirements, fees, forms)
--   PR 15b: 6 casos (cases, items, case_services, case_inspection_forms,
--                    inspection_form_services, followup_log)
--
-- TOTAL PR 15: 11 tablas (dominio habilitacion MISPAS completo).
--
-- Siguiente: PR 16 - correos + inbox (33 funciones) o PR 17 - dominios
-- menores.
