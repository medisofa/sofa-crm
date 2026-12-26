-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. 16 tablas del CRM COMERCIAL ya estan
--                   aplicadas alli. Parte de ETAPA 02 (#360), PR 23.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 23 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 16 TABLAS del CRM COMERCIAL (leads → opportunities → service_requests →
-- contacts + partners + growth + marketing + commercial_documents):
--
--   leads (17)                      - pipeline entrada
--   lead_users (5)                  - share lead con usuarios (PK comp)
--   opportunities (17)              - stage 11-enum pipeline deal
--   contacts (15)                   - XOR org/lead + email regex
--   referral_partners (8)           - commission 0-50 + type 4-enum
--   growth_targets (8)              - metric 3-enum + mix_pct 0-100
--   success_cases (13)              - casos marketing (DEFINER-only)
--   commercial_documents (14)       - documentos firmados + template
--   intake_service_defs (6)         - catalogo servicios solicitud
--   service_types (3)               - catalogo PK=code
--   service_requests (25)           - portal publico token+folio+upload_key
--   service_request_ars (2)         - N:M (DEFINER-only token portal)
--   service_request_events (7)      - audit publico (DEFINER-only)
--   service_request_services (2)    - N:M (DEFINER-only token portal)
--   marketing_activities (14)       - channel 8-enum + kind 8-enum
--   marketing_materials (11)        - channel 7-enum + status 5-enum
--
-- HALLAZGOS DESTACADOS:
-- A. opportunities.stage 11-enum (pipeline funnel largo):
--    prospecto/contactado/reunion/evaluacion/propuesta/negociacion/
--    acuerdo/contratado/implementacion/cliente/perdido
-- B. opportunities CHECK (stage='perdido' => lost_reason NOT NULL)
--    CHECK (lead_id IS NOT NULL OR organization_id IS NOT NULL) = al menos 1
-- C. contacts CHECK (num_nonnulls(organization_id, lead_id) = 1) = XOR
--    contact_role 5-enum (medico/secretaria/administrador/contador/otro)
--    email CHECK regex (^[^@\s]+@[^@\s]+\.[^@\s]+$)
-- D. service_requests portal publico: token_hash UNIQUE + upload_key UNIQUE
--    + folio UNIQUE, status 7-enum workflow, applicant_kind 4-enum,
--    phone CHECK regex >= 10 digitos solo
-- E. 3 tablas N:M + eventos DEFINER-only (portal publico token-gated):
--    service_request_ars, service_request_services, service_request_events
-- F. leads.source 7-enum specifico (Instagram/WhatsApp Business/Referido
--    contador/Charla sociedad medica/Red existente/Cliente actual/Otro)
--    - identificado manualmente por canal, no enum generico
-- G. referral_partners.commission_rate CHECK 0-50 bounded (realista)
-- H. growth_targets.metric 3-enum (mrr/clientes/diagnosticos)
--    mix_billing_pct CHECK 0-100 + CHECK (ends_on > starts_on)
-- I. commercial_documents.status 5-enum workflow firma
--    (generado/enviado/entregado/firmado/anulado), signed_document_id FK
-- J. marketing_* channel 7/8-enum + kind 8-enum + outcome 6-enum granular
-- K. 4 tablas DEFINER-only (service_request_* + success_cases)
-- L. 3 sequences implicitas (marketing_activities, marketing_materials)
--
-- ============================================================================

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 23 de #360) - no ejecutable. '
    '16 tablas CRM comercial. Ver hallazgos A (11-enum stage pipeline), '
    'B (XOR constraints), D (portal token + 3 UNIQUE), F (source 7-enum '
    'especifico DO), K (4 DEFINER-only portal publico).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;

-- Sequences implicitas
CREATE SEQUENCE IF NOT EXISTS public.marketing_activities_id_seq;
CREATE SEQUENCE IF NOT EXISTS public.marketing_materials_id_seq;


-- ============================================================================
-- 1. public.referral_partners (fundacional, referenciado por leads)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.referral_partners (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  full_name       text NOT NULL,
  partner_type    text NOT NULL DEFAULT 'Contador'::text,
  phone           text,
  commission_rate numeric(5,2) NOT NULL DEFAULT 10,
  is_active       boolean NOT NULL DEFAULT true,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT referral_partners_pkey PRIMARY KEY (id),
  CONSTRAINT referral_partners_commission_rate_check CHECK (((commission_rate >= (0)::numeric) AND (commission_rate <= (50)::numeric))),
  CONSTRAINT referral_partners_partner_type_check CHECK ((partner_type = ANY (ARRAY['Contador'::text, 'Administrador de centro'::text, 'Médico'::text, 'Otro'::text]))),
  CONSTRAINT referral_partners_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS referral_partners_operator_id_fk_idx ON public.referral_partners USING btree (operator_id);
ALTER TABLE public.referral_partners ENABLE ROW LEVEL SECURITY;

CREATE POLICY referral_partners_insert ON public.referral_partners FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY referral_partners_select ON public.referral_partners FOR SELECT TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY referral_partners_update ON public.referral_partners FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. public.leads - source 7-enum DO
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.leads (
  id                  uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id         uuid NOT NULL,
  company             text NOT NULL,
  contact_name        text,
  phone               text,
  whatsapp            text,
  email               text,
  specialty           text,
  source              text NOT NULL DEFAULT 'Otro'::text,
  referral_partner_id uuid,
  owner_id            uuid,
  converted_org_id    uuid,
  notes               text,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  created_by          uuid DEFAULT auth.uid(),
  referred_by_org     uuid,
  CONSTRAINT leads_pkey PRIMARY KEY (id),
  CONSTRAINT leads_source_check CHECK ((source = ANY (ARRAY['Instagram'::text, 'WhatsApp Business'::text, 'Referido contador'::text, 'Charla sociedad médica'::text, 'Red existente'::text, 'Cliente actual (venta cruzada)'::text, 'Otro'::text]))),
  CONSTRAINT leads_converted_org_id_fkey FOREIGN KEY (converted_org_id) REFERENCES public.organizations(id),
  CONSTRAINT leads_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT leads_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id),
  CONSTRAINT leads_referral_partner_id_fkey FOREIGN KEY (referral_partner_id) REFERENCES public.referral_partners(id) ON DELETE SET NULL,
  CONSTRAINT leads_referred_by_org_fkey FOREIGN KEY (referred_by_org) REFERENCES public.organizations(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_leads_referred_by_org ON public.leads USING btree (referred_by_org);
CREATE INDEX IF NOT EXISTS leads_converted_org_id_fk_idx ON public.leads USING btree (converted_org_id);
CREATE INDEX IF NOT EXISTS leads_operator_idx ON public.leads USING btree (operator_id, created_at DESC);
CREATE INDEX IF NOT EXISTS leads_owner_id_fk_idx ON public.leads USING btree (owner_id);
CREATE INDEX IF NOT EXISTS leads_referral_partner_id_fk_idx ON public.leads USING btree (referral_partner_id);
ALTER TABLE public.leads ENABLE ROW LEVEL SECURITY;

CREATE POLICY leads_insert ON public.leads FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY leads_select ON public.leads FOR SELECT TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY leads_update ON public.leads FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 3. public.lead_users - PK compuesta share
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.lead_users (
  lead_id    uuid NOT NULL,
  user_id    uuid NOT NULL,
  is_active  boolean NOT NULL DEFAULT true,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lead_users_pkey PRIMARY KEY (lead_id, user_id),
  CONSTRAINT lead_users_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT lead_users_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE,
  CONSTRAINT lead_users_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS lead_users_user_ix ON public.lead_users USING btree (user_id) WHERE is_active;
ALTER TABLE public.lead_users ENABLE ROW LEVEL SECURITY;

CREATE POLICY lead_users_select ON public.lead_users FOR SELECT TO authenticated
  USING (((user_id = ( SELECT auth.uid() AS uid)) OR ( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]) AS is_staff)));


-- ============================================================================
-- 4. public.contacts - XOR org/lead + email regex
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.contacts (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  organization_id uuid,
  lead_id         uuid,
  full_name       text NOT NULL,
  role_title      text,
  phone           text,
  whatsapp        text,
  email           text,
  is_primary      boolean NOT NULL DEFAULT false,
  created_at      timestamptz NOT NULL DEFAULT now(),
  contact_role    text NOT NULL DEFAULT 'otro'::text,
  provider_id     uuid,
  clinic_name     text,
  inducted_on     date,
  CONSTRAINT contacts_pkey PRIMARY KEY (id),
  CONSTRAINT contacts_check CHECK ((num_nonnulls(organization_id, lead_id) = 1)),
  CONSTRAINT contacts_contact_role_check CHECK ((contact_role = ANY (ARRAY['medico'::text, 'secretaria'::text, 'administrador'::text, 'contador'::text, 'otro'::text]))),
  CONSTRAINT contacts_email_check CHECK (((email IS NULL) OR (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'::text))),
  CONSTRAINT contacts_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE,
  CONSTRAINT contacts_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT contacts_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT contacts_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS contacts_lead_idx ON public.contacts USING btree (lead_id);
CREATE INDEX IF NOT EXISTS contacts_operator_id_fk_idx ON public.contacts USING btree (operator_id);
CREATE INDEX IF NOT EXISTS contacts_org_idx ON public.contacts USING btree (organization_id);
CREATE INDEX IF NOT EXISTS contacts_provider_idx ON public.contacts USING btree (provider_id);
ALTER TABLE public.contacts ENABLE ROW LEVEL SECURITY;

CREATE POLICY contacts_clinica_propio ON public.contacts AS PERMISSIVE FOR ALL TO PUBLIC
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR (app.client_provider_ok(provider_id) AND ((provider_id IS NOT NULL) OR (NOT app.client_limited(organization_id))))));
CREATE POLICY contacts_delete ON public.contacts FOR DELETE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY contacts_insert ON public.contacts FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY contacts_select ON public.contacts FOR SELECT TO authenticated
  USING ((app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]) OR (organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids))));
CREATE POLICY contacts_update ON public.contacts FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 5. public.opportunities - stage 11-enum pipeline
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.opportunities (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id      uuid NOT NULL,
  lead_id          uuid,
  organization_id  uuid,
  service_code     text NOT NULL,
  stage            text NOT NULL DEFAULT 'prospecto'::text,
  estimated_value  numeric(14,2) NOT NULL DEFAULT 0,
  probability      smallint NOT NULL DEFAULT 10,
  owner_id         uuid,
  next_action      text,
  next_action_date date,
  lost_reason      text,
  closed_on        date,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  created_by       uuid DEFAULT auth.uid(),
  stage_changed_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT opportunities_pkey PRIMARY KEY (id),
  CONSTRAINT opportunities_check CHECK (((lead_id IS NOT NULL) OR (organization_id IS NOT NULL))),
  CONSTRAINT opportunities_check1 CHECK (((stage <> 'perdido'::text) OR (lost_reason IS NOT NULL))),
  CONSTRAINT opportunities_estimated_value_check CHECK ((estimated_value >= (0)::numeric)),
  CONSTRAINT opportunities_probability_check CHECK (((probability >= 0) AND (probability <= 100))),
  CONSTRAINT opportunities_stage_check CHECK ((stage = ANY (ARRAY['prospecto'::text, 'contactado'::text, 'reunion'::text, 'evaluacion'::text, 'propuesta'::text, 'negociacion'::text, 'acuerdo'::text, 'contratado'::text, 'implementacion'::text, 'cliente'::text, 'perdido'::text]))),
  CONSTRAINT opportunities_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE CASCADE,
  CONSTRAINT opportunities_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT opportunities_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT opportunities_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id),
  CONSTRAINT opportunities_service_code_fkey FOREIGN KEY (service_code) REFERENCES public.sofa_services(code)
);
CREATE INDEX IF NOT EXISTS opportunities_lead_id_fk_idx ON public.opportunities USING btree (lead_id);
CREATE INDEX IF NOT EXISTS opportunities_next_idx ON public.opportunities USING btree (next_action_date) WHERE (stage <> ALL (ARRAY['cliente'::text, 'perdido'::text]));
CREATE INDEX IF NOT EXISTS opportunities_organization_id_fk_idx ON public.opportunities USING btree (organization_id);
CREATE INDEX IF NOT EXISTS opportunities_owner_id_fk_idx ON public.opportunities USING btree (owner_id);
CREATE INDEX IF NOT EXISTS opportunities_service_code_fk_idx ON public.opportunities USING btree (service_code);
CREATE INDEX IF NOT EXISTS opportunities_stage_idx ON public.opportunities USING btree (operator_id, stage);
ALTER TABLE public.opportunities ENABLE ROW LEVEL SECURITY;

CREATE POLICY opportunities_insert ON public.opportunities FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY opportunities_select ON public.opportunities FOR SELECT TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY opportunities_update ON public.opportunities FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 6. public.growth_targets - metric 3-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.growth_targets (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  name            text NOT NULL,
  metric          text NOT NULL,
  target_value    numeric(14,2) NOT NULL,
  mix_billing_pct numeric(5,2),
  starts_on       date NOT NULL,
  ends_on         date NOT NULL,
  CONSTRAINT growth_targets_pkey PRIMARY KEY (id),
  CONSTRAINT growth_targets_check CHECK ((ends_on > starts_on)),
  CONSTRAINT growth_targets_metric_check CHECK ((metric = ANY (ARRAY['mrr'::text, 'clientes'::text, 'diagnosticos'::text]))),
  CONSTRAINT growth_targets_mix_billing_pct_check CHECK (((mix_billing_pct >= (0)::numeric) AND (mix_billing_pct <= (100)::numeric))),
  CONSTRAINT growth_targets_target_value_check CHECK ((target_value > (0)::numeric)),
  CONSTRAINT growth_targets_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS growth_targets_operator_id_fk_idx ON public.growth_targets USING btree (operator_id);
ALTER TABLE public.growth_targets ENABLE ROW LEVEL SECURITY;

CREATE POLICY growth_targets_insert ON public.growth_targets FOR INSERT TO authenticated
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY growth_targets_select ON public.growth_targets FOR SELECT TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]));
CREATE POLICY growth_targets_update ON public.growth_targets FOR UPDATE TO authenticated
  USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]))
  WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 7. public.success_cases - DEFINER-only marketing
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.success_cases (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  title           text NOT NULL,
  story           text,
  metrics         jsonb NOT NULL DEFAULT '{}'::jsonb,
  quote           text,
  status          text NOT NULL DEFAULT 'borrador'::text,
  consent_by      text,
  consent_on      date,
  consent_note    text,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT success_cases_pkey PRIMARY KEY (id),
  CONSTRAINT success_cases_status_check CHECK ((status = ANY (ARRAY['borrador'::text, 'interno'::text, 'publicable'::text, 'retirado'::text]))),
  CONSTRAINT success_cases_title_check CHECK ((length(TRIM(BOTH FROM title)) >= 5)),
  CONSTRAINT success_cases_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT success_cases_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_success_cases_organization_id ON public.success_cases USING btree (organization_id);
ALTER TABLE public.success_cases ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.success_cases IS '[rls: DEFINER-only] Casos de exito (marketing). Acceso via RPCs. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 8. public.commercial_documents - workflow firma 5-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.commercial_documents (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id    uuid NOT NULL,
  provider_id        uuid,
  ars_id             uuid,
  template_code      text NOT NULL,
  template_version   integer NOT NULL,
  title              text NOT NULL,
  content            text NOT NULL,
  variables          jsonb NOT NULL DEFAULT '{}'::jsonb,
  status             text NOT NULL DEFAULT 'generado'::text,
  signed_document_id uuid,
  status_changed_at  timestamptz NOT NULL DEFAULT now(),
  created_at         timestamptz NOT NULL DEFAULT now(),
  created_by         uuid DEFAULT auth.uid(),
  CONSTRAINT commercial_documents_pkey PRIMARY KEY (id),
  CONSTRAINT commercial_documents_status_check CHECK ((status = ANY (ARRAY['generado'::text, 'enviado'::text, 'entregado'::text, 'firmado'::text, 'anulado'::text]))),
  CONSTRAINT commercial_documents_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id) ON DELETE SET NULL,
  CONSTRAINT commercial_documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT commercial_documents_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT commercial_documents_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL,
  CONSTRAINT commercial_documents_signed_document_id_fkey FOREIGN KEY (signed_document_id) REFERENCES public.documents(id) ON DELETE SET NULL,
  CONSTRAINT commercial_documents_template_code_fkey FOREIGN KEY (template_code) REFERENCES public.document_templates(code)
);
CREATE INDEX IF NOT EXISTS commercial_documents_ars_idx ON public.commercial_documents USING btree (ars_id);
CREATE INDEX IF NOT EXISTS commercial_documents_by_idx ON public.commercial_documents USING btree (created_by);
CREATE INDEX IF NOT EXISTS commercial_documents_org_idx ON public.commercial_documents USING btree (organization_id, template_code);
CREATE INDEX IF NOT EXISTS commercial_documents_provider_idx ON public.commercial_documents USING btree (provider_id);
CREATE INDEX IF NOT EXISTS commercial_documents_signed_idx ON public.commercial_documents USING btree (signed_document_id);
CREATE INDEX IF NOT EXISTS commercial_documents_template_idx ON public.commercial_documents USING btree (template_code);
ALTER TABLE public.commercial_documents ENABLE ROW LEVEL SECURITY;

CREATE POLICY commercial_documents_clinica_propio ON public.commercial_documents AS PERMISSIVE FOR ALL TO authenticated
  USING (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)))
  WITH CHECK (((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id)));
CREATE POLICY commercial_documents_select ON public.commercial_documents FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


-- ============================================================================
-- 9. public.service_types + 10. public.intake_service_defs - catalogos
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_types (
  code       text NOT NULL,
  name       text NOT NULL,
  sort_order smallint NOT NULL DEFAULT 0,
  CONSTRAINT service_types_pkey PRIMARY KEY (code)
);
ALTER TABLE public.service_types ENABLE ROW LEVEL SECURITY;

CREATE POLICY service_types_delete ON public.service_types FOR DELETE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff));
CREATE POLICY service_types_insert ON public.service_types FOR INSERT TO authenticated
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY service_types_select ON public.service_types FOR SELECT TO authenticated
  USING (( SELECT app.is_active_user() AS is_active_user));
CREATE POLICY service_types_update ON public.service_types FOR UPDATE TO authenticated
  USING (( SELECT app.is_staff(ARRAY['super_admin'::text, 'admin'::text]) AS is_staff))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text]));


CREATE TABLE IF NOT EXISTS public.intake_service_defs (
  code                text NOT NULL,
  label               text NOT NULL,
  hint                text,
  sort_order          smallint NOT NULL DEFAULT 0,
  is_active           boolean NOT NULL DEFAULT true,
  opportunity_service text,
  CONSTRAINT intake_service_defs_pkey PRIMARY KEY (code),
  CONSTRAINT intake_service_defs_opportunity_service_fkey FOREIGN KEY (opportunity_service) REFERENCES public.sofa_services(code)
);
CREATE INDEX IF NOT EXISTS idx_intake_service_defs_opportunity_service ON public.intake_service_defs USING btree (opportunity_service);
ALTER TABLE public.intake_service_defs ENABLE ROW LEVEL SECURITY;

CREATE POLICY intake_service_defs_select ON public.intake_service_defs FOR SELECT TO authenticated
  USING (is_active);


-- ============================================================================
-- 11. public.service_requests - portal publico token+folio+upload_key 3 UNIQUE
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_requests (
  id             uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id    uuid NOT NULL,
  folio          text NOT NULL,
  token_hash     text NOT NULL,
  upload_key     text NOT NULL,
  applicant_kind text NOT NULL,
  full_name      text NOT NULL,
  company        text,
  phone          text NOT NULL,
  whatsapp       text,
  email          text,
  specialty      text,
  city           text,
  channel        text NOT NULL DEFAULT 'web'::text,
  message        text,
  status         text NOT NULL DEFAULT 'nueva'::text,
  lead_id        uuid,
  assigned_to    uuid,
  consent_text   text NOT NULL,
  consent_at     timestamptz NOT NULL,
  expires_at     timestamptz NOT NULL,
  closed_reason  text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  opportunity_id uuid,
  CONSTRAINT service_requests_pkey PRIMARY KEY (id),
  CONSTRAINT service_requests_folio_key UNIQUE (folio),
  CONSTRAINT service_requests_token_hash_key UNIQUE (token_hash),
  CONSTRAINT service_requests_upload_key_key UNIQUE (upload_key),
  CONSTRAINT service_requests_applicant_kind_check CHECK ((applicant_kind = ANY (ARRAY['medico'::text, 'centro'::text, 'laboratorio'::text, 'otro'::text]))),
  CONSTRAINT service_requests_full_name_check CHECK ((length(btrim(full_name)) >= 3)),
  CONSTRAINT service_requests_phone_check CHECK ((length(regexp_replace(phone, '\D'::text, ''::text, 'g'::text)) >= 10)),
  CONSTRAINT service_requests_status_check CHECK ((status = ANY (ARRAY['nueva'::text, 'por_revisar'::text, 'en_contacto'::text, 'documentos_pendientes'::text, 'lista'::text, 'convertida'::text, 'descartada'::text]))),
  CONSTRAINT service_requests_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id),
  CONSTRAINT service_requests_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id),
  CONSTRAINT service_requests_opportunity_id_fkey FOREIGN KEY (opportunity_id) REFERENCES public.opportunities(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_service_requests_operator_id ON public.service_requests USING btree (operator_id);
CREATE INDEX IF NOT EXISTS service_requests_lead_ix ON public.service_requests USING btree (lead_id);
CREATE INDEX IF NOT EXISTS service_requests_opportunity_ix ON public.service_requests USING btree (opportunity_id) WHERE (opportunity_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS service_requests_status_ix ON public.service_requests USING btree (status, created_at DESC);
ALTER TABLE public.service_requests ENABLE ROW LEVEL SECURITY;

CREATE POLICY service_requests_staff ON public.service_requests FOR SELECT TO authenticated
  USING (app.can_operator(operator_id));


-- ============================================================================
-- 12-14. service_request_ars + service_request_services + events - DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.service_request_ars (
  request_id uuid NOT NULL,
  ars_id     uuid NOT NULL,
  CONSTRAINT service_request_ars_pkey PRIMARY KEY (request_id, ars_id),
  CONSTRAINT service_request_ars_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT service_request_ars_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.service_requests(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_service_request_ars_ars_id ON public.service_request_ars USING btree (ars_id);
ALTER TABLE public.service_request_ars ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.service_request_ars IS '[rls: DEFINER-only] Portal publico de solicitudes de servicio. Acceso via RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';


CREATE TABLE IF NOT EXISTS public.service_request_services (
  request_id uuid NOT NULL,
  code       text NOT NULL,
  CONSTRAINT service_request_services_pkey PRIMARY KEY (request_id, code),
  CONSTRAINT service_request_services_code_fkey FOREIGN KEY (code) REFERENCES public.intake_service_defs(code),
  CONSTRAINT service_request_services_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.service_requests(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_service_request_services_code ON public.service_request_services USING btree (code);
ALTER TABLE public.service_request_services ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.service_request_services IS '[rls: DEFINER-only] Portal publico de solicitudes de servicio. Acceso via RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';


CREATE TABLE IF NOT EXISTS public.service_request_events (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL,
  event      text NOT NULL,
  detail     jsonb,
  actor_id   uuid,
  by_public  boolean NOT NULL DEFAULT false,
  at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT service_request_events_pkey PRIMARY KEY (id),
  CONSTRAINT service_request_events_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.service_requests(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS service_request_events_ix ON public.service_request_events USING btree (request_id, at DESC);
ALTER TABLE public.service_request_events ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.service_request_events IS '[rls: DEFINER-only] Portal publico de solicitudes de servicio. Acceso via RPCs service_request_* con token anon. RLS enabled sin policy es intencional (token-gated access, no role-based).';


-- ============================================================================
-- 15. public.marketing_activities - channel 8-enum + kind 8-enum + outcome 6
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.marketing_activities (
  id                bigint NOT NULL DEFAULT nextval('marketing_activities_id_seq'::regclass),
  activity_date     date NOT NULL DEFAULT CURRENT_DATE,
  channel           text NOT NULL,
  kind              text NOT NULL,
  lead_id           uuid,
  organization_id   uuid,
  subject           text NOT NULL,
  outcome           text NOT NULL DEFAULT 'pendiente'::text,
  notes             text,
  actor_id          uuid NOT NULL,
  actor_name_cached text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  operator_id       uuid NOT NULL,
  CONSTRAINT marketing_activities_pkey PRIMARY KEY (id),
  CONSTRAINT marketing_activities_channel_check CHECK ((channel = ANY (ARRAY['whatsapp'::text, 'linkedin'::text, 'instagram'::text, 'llamada'::text, 'email'::text, 'evento'::text, 'referido'::text, 'otro'::text]))),
  CONSTRAINT marketing_activities_kind_check CHECK ((kind = ANY (ARRAY['post'::text, 'mensaje'::text, 'llamada'::text, 'demo'::text, 'reunion'::text, 'visita'::text, 'material'::text, 'otro'::text]))),
  CONSTRAINT marketing_activities_notes_check CHECK (((notes IS NULL) OR (length(notes) <= 2000))),
  CONSTRAINT marketing_activities_outcome_check CHECK ((outcome = ANY (ARRAY['pendiente'::text, 'sin_respuesta'::text, 'interesado'::text, 'demo_agendada'::text, 'no_interesado'::text, 'convertido'::text]))),
  CONSTRAINT marketing_activities_subject_check CHECK (((length(subject) >= 1) AND (length(subject) <= 200))),
  CONSTRAINT marketing_activities_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.leads(id) ON DELETE SET NULL,
  CONSTRAINT marketing_activities_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE RESTRICT,
  CONSTRAINT marketing_activities_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_marketing_activities_date ON public.marketing_activities USING btree (activity_date DESC);
CREATE INDEX IF NOT EXISTS idx_marketing_activities_lead ON public.marketing_activities USING btree (lead_id) WHERE (lead_id IS NOT NULL);
CREATE INDEX IF NOT EXISTS idx_marketing_activities_operator ON public.marketing_activities USING btree (operator_id);
CREATE INDEX IF NOT EXISTS idx_marketing_activities_org ON public.marketing_activities USING btree (organization_id) WHERE (organization_id IS NOT NULL);
ALTER TABLE public.marketing_activities ENABLE ROW LEVEL SECURITY;

CREATE POLICY marketing_activities_rw ON public.marketing_activities AS PERMISSIVE FOR ALL TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));


-- ============================================================================
-- 16. public.marketing_materials - channel 7-enum + status 5-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.marketing_materials (
  id                bigint NOT NULL DEFAULT nextval('marketing_materials_id_seq'::regclass),
  title             text NOT NULL,
  channel           text NOT NULL,
  status            text NOT NULL DEFAULT 'idea'::text,
  due_date          date,
  published_on      date,
  owner_id          uuid,
  owner_name_cached text,
  notes             text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT marketing_materials_pkey PRIMARY KEY (id),
  CONSTRAINT marketing_materials_channel_check CHECK ((channel = ANY (ARRAY['linkedin'::text, 'instagram'::text, 'whatsapp'::text, 'video'::text, 'pdf'::text, 'email'::text, 'otro'::text]))),
  CONSTRAINT marketing_materials_notes_check CHECK (((notes IS NULL) OR (length(notes) <= 2000))),
  CONSTRAINT marketing_materials_status_check CHECK ((status = ANY (ARRAY['idea'::text, 'en_proceso'::text, 'listo'::text, 'publicado'::text, 'pausado'::text]))),
  CONSTRAINT marketing_materials_title_check CHECK (((length(title) >= 1) AND (length(title) <= 160)))
);
CREATE INDEX IF NOT EXISTS idx_marketing_materials_status ON public.marketing_materials USING btree (status, due_date);
ALTER TABLE public.marketing_materials ENABLE ROW LEVEL SECURITY;

CREATE POLICY marketing_materials_rw ON public.marketing_materials AS PERMISSIVE FOR ALL TO PUBLIC
  USING (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]))
  WITH CHECK (app.is_staff(ARRAY['super_admin'::text, 'admin'::text, 'operations'::text]));


-- Totales acumulados tras merge: 354 objetos versionados (338 + 16).
-- Siguiente: PR 24 - intel + onboarding + go-live + e-CF.
