-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. 22 tablas intel + onboarding + go-live
--                   + e-CF + reports/archives ya aplicadas en produccion.
--                   Parte de ETAPA 02 (#360), PR 24.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 24 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
-- 22 TABLAS:
--   intel (7): sources, runs, items, entities, entity_notes, guides, ideas
--   onboarding (4): items, reviews, followup_log, user_onboarding
--   go-live (6): clients, load_batches, load_rows, log, step_defs, steps
--   e-CF (3): client_steps, followup_log, providers
--   reports (2): quarterly_reports, period_archives
--
-- HALLAZGOS DESTACADOS:
-- A. intel_sources CHECK ANTI-SSRF compleja para URLs RSS (PATRON NUEVO):
--    8 sub-checks bloquean SSRF a localhost, redes privadas, IPv6 bracket,
--    userinfo @, dirs IP, caracteres control, http://. Solo https:// publico.
-- B. intel_ideas.score GENERATED STORED (PATRON NUEVO):
--    score = round((impact * fit) / effort, 1) ICE scoring automatico
-- C. golive_load_batches CHECK invariante batch:
--    rows_accepted + rows_rejected = rows_total
-- D. period_archives PARTIAL UNIQUE active + date_trunc normalizado:
--    CHECK (period = date_trunc('month', period)::date) + UNIQ (org, period)
--    WHERE restored_at IS NULL (patron SUPERSEDED + first-of-month enforcer)
-- E. 11 tablas DEFINER-only (dominios SOFA-interno sensibles)
-- F. golive_step_defs CHECK code regex ^[a-z0-9_]+$ (slug enforcer)
-- G. intel_entities.threat_level 4-enum (alto/medio/bajo/n/a)
--    + kind 7-enum (competidor_* 2, referente_* 2, regulador, gremio, aliado)
-- H. onboarding_items.step_code 9-enum DO fijo workflow onboarding medico
-- I. ecf_client_steps.step_code 6-enum fiscal DO workflow
-- J. intel_items 2 fingerprints: url_hash + title_hash (dedup granular)
-- K. intel_sources.weight 1-3 bounded + kind 2-enum (google_news/rss)
-- L. 7 UNIQUE compuestas (operator_id, name|code|url_hash|title)

do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 24 de #360) - no ejecutable. '
    '22 tablas intel+onboarding+golive+ecf. Ver hallazgos A (CHECK ANTI-SSRF '
    'PATRON NUEVO), B (GENERATED STORED ICE score), C (invariante batch), '
    'D (SUPERSEDED + date_trunc), E (11 DEFINER-only).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. intel_sources - ANTI-SSRF compleja RSS
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_sources (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id     uuid NOT NULL,
  name            text NOT NULL,
  kind            text NOT NULL DEFAULT 'google_news'::text,
  query           text NOT NULL,
  lang            text NOT NULL DEFAULT 'es'::text,
  topic           text NOT NULL DEFAULT 'mercado'::text,
  weight          smallint NOT NULL DEFAULT 2,
  is_active       boolean NOT NULL DEFAULT true,
  last_fetched_at timestamptz,
  last_error      text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intel_sources_pkey PRIMARY KEY (id),
  CONSTRAINT intel_sources_operator_id_name_key UNIQUE (operator_id, name),
  CONSTRAINT intel_sources_kind_check CHECK ((kind = ANY (ARRAY['google_news'::text, 'rss'::text]))),
  CONSTRAINT intel_sources_lang_check CHECK ((lang = ANY (ARRAY['es'::text, 'en'::text]))),
  CONSTRAINT intel_sources_name_check CHECK ((length(TRIM(BOTH FROM name)) >= 3)),
  CONSTRAINT intel_sources_query_check CHECK ((length(TRIM(BOTH FROM query)) >= 2)),
  CONSTRAINT intel_sources_rss_public_https_url CHECK (((kind <> 'rss'::text) OR ((query ~ '^https://'::text) AND (query !~ '[[:space:][:cntrl:]]'::text) AND (query !~ '^https://[^/]*@'::text) AND (query !~ '^https://[0-9]'::text) AND (query !~ '^https://\['::text) AND (query !~* '^https://(localhost|127\.|0\.0\.0\.0)'::text) AND (query !~ '^https://(10\.|192\.168\.|169\.254\.)'::text) AND (query !~ '^https://172\.(1[6-9]|2[0-9]|3[0-1])\.'::text)))),
  CONSTRAINT intel_sources_weight_check CHECK (((weight >= 1) AND (weight <= 3))),
  CONSTRAINT intel_sources_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.intel_sources ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_sources_delete ON public.intel_sources FOR DELETE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY intel_sources_insert ON public.intel_sources FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY intel_sources_select ON public.intel_sources FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'assistant'::text]));
CREATE POLICY intel_sources_update ON public.intel_sources FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 2. intel_runs - trigger 2-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_runs (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id  uuid NOT NULL,
  started_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz,
  trigger      text NOT NULL DEFAULT 'manual'::text,
  triggered_by uuid,
  sources      integer NOT NULL DEFAULT 0,
  fetched      integer NOT NULL DEFAULT 0,
  inserted     integer NOT NULL DEFAULT 0,
  ai_enriched  integer NOT NULL DEFAULT 0,
  errors       jsonb NOT NULL DEFAULT '[]'::jsonb,
  CONSTRAINT intel_runs_pkey PRIMARY KEY (id),
  CONSTRAINT intel_runs_trigger_check CHECK ((trigger = ANY (ARRAY['manual'::text, 'cron'::text]))),
  CONSTRAINT intel_runs_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT intel_runs_triggered_by_fkey FOREIGN KEY (triggered_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS intel_runs_operator_idx ON public.intel_runs USING btree (operator_id, started_at DESC);
CREATE INDEX IF NOT EXISTS intel_runs_triggered_idx ON public.intel_runs USING btree (triggered_by);
ALTER TABLE public.intel_runs ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_runs_select ON public.intel_runs FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 3. intel_entities - kind 7-enum + threat_level 4-enum
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_entities (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id      uuid NOT NULL,
  name             text NOT NULL,
  kind             text NOT NULL,
  country          text,
  website          text,
  description      text,
  services         text,
  strengths        text,
  weaknesses       text,
  pricing_notes    text,
  threat_level     text NOT NULL DEFAULT 'n/a'::text,
  monitor          boolean NOT NULL DEFAULT false,
  monitor_query    text,
  last_reviewed_on date,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intel_entities_pkey PRIMARY KEY (id),
  CONSTRAINT intel_entities_operator_id_name_key UNIQUE (operator_id, name),
  CONSTRAINT intel_entities_kind_check CHECK ((kind = ANY (ARRAY['competidor_directo'::text, 'competidor_indirecto'::text, 'referente_local'::text, 'referente_internacional'::text, 'regulador'::text, 'gremio'::text, 'aliado_potencial'::text]))),
  CONSTRAINT intel_entities_name_check CHECK ((length(TRIM(BOTH FROM name)) >= 2)),
  CONSTRAINT intel_entities_threat_level_check CHECK ((threat_level = ANY (ARRAY['alto'::text, 'medio'::text, 'bajo'::text, 'n/a'::text]))),
  CONSTRAINT intel_entities_website_check CHECK (((website IS NULL) OR (website ~* '^https?://'::text))),
  CONSTRAINT intel_entities_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.intel_entities ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_entities_delete ON public.intel_entities FOR DELETE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY intel_entities_insert ON public.intel_entities FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY intel_entities_select ON public.intel_entities FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'assistant'::text]));
CREATE POLICY intel_entities_update ON public.intel_entities FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 4. intel_items - 2 fingerprints (url_hash + title_hash)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_items (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id  uuid NOT NULL,
  source_id    uuid,
  entity_id    uuid,
  url          text NOT NULL,
  url_hash     text NOT NULL,
  title        text NOT NULL,
  title_hash   text NOT NULL,
  publisher    text,
  published_at timestamptz,
  lang         text NOT NULL DEFAULT 'es'::text,
  topic        text NOT NULL DEFAULT 'mercado'::text,
  relevance    smallint NOT NULL DEFAULT 0,
  implication  text,
  is_ai        boolean NOT NULL DEFAULT false,
  status       text NOT NULL DEFAULT 'nuevo'::text,
  fetched_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intel_items_pkey PRIMARY KEY (id),
  CONSTRAINT intel_items_operator_id_url_hash_key UNIQUE (operator_id, url_hash),
  CONSTRAINT intel_items_relevance_check CHECK (((relevance >= 0) AND (relevance <= 100))),
  CONSTRAINT intel_items_status_check CHECK ((status = ANY (ARRAY['nuevo'::text, 'leido'::text, 'destacado'::text, 'descartado'::text]))),
  CONSTRAINT intel_items_url_check CHECK ((url ~* '^https?://'::text)),
  CONSTRAINT intel_items_entity_id_fkey FOREIGN KEY (entity_id) REFERENCES public.intel_entities(id) ON DELETE SET NULL,
  CONSTRAINT intel_items_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT intel_items_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.intel_sources(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS intel_items_entity_idx ON public.intel_items USING btree (entity_id);
CREATE INDEX IF NOT EXISTS intel_items_feed_idx ON public.intel_items USING btree (operator_id, status, published_at DESC);
CREATE INDEX IF NOT EXISTS intel_items_source_idx ON public.intel_items USING btree (source_id);
CREATE INDEX IF NOT EXISTS intel_items_title_idx ON public.intel_items USING btree (operator_id, title_hash);
ALTER TABLE public.intel_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_items_select ON public.intel_items FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'assistant'::text]));
CREATE POLICY intel_items_update ON public.intel_items FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 5. intel_entity_notes - URL regex + note length>=5
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_entity_notes (
  id          uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id uuid NOT NULL,
  entity_id   uuid NOT NULL,
  observed_on date NOT NULL DEFAULT CURRENT_DATE,
  note        text NOT NULL,
  source_url  text,
  created_by  uuid DEFAULT auth.uid(),
  created_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intel_entity_notes_pkey PRIMARY KEY (id),
  CONSTRAINT intel_entity_notes_note_check CHECK ((length(TRIM(BOTH FROM note)) >= 5)),
  CONSTRAINT intel_entity_notes_source_url_check CHECK (((source_url IS NULL) OR (source_url ~* '^https?://'::text))),
  CONSTRAINT intel_entity_notes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id),
  CONSTRAINT intel_entity_notes_entity_id_fkey FOREIGN KEY (entity_id) REFERENCES public.intel_entities(id) ON DELETE CASCADE,
  CONSTRAINT intel_entity_notes_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS intel_notes_created_by_idx ON public.intel_entity_notes USING btree (created_by);
CREATE INDEX IF NOT EXISTS intel_notes_entity_idx ON public.intel_entity_notes USING btree (entity_id);
CREATE INDEX IF NOT EXISTS intel_notes_operator_idx ON public.intel_entity_notes USING btree (operator_id);
ALTER TABLE public.intel_entity_notes ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_entity_notes_delete ON public.intel_entity_notes FOR DELETE TO authenticated USING ((app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]) OR (created_by = ( SELECT auth.uid() AS uid))));
CREATE POLICY intel_entity_notes_insert ON public.intel_entity_notes FOR INSERT TO authenticated WITH CHECK ((app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]) AND (created_by = ( SELECT auth.uid() AS uid))));
CREATE POLICY intel_entity_notes_select ON public.intel_entity_notes FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'assistant'::text]));


-- ============================================================================
-- 6. intel_guides - checklist jsonb array
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_guides (
  id           uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id  uuid NOT NULL,
  code         text NOT NULL,
  category     text NOT NULL,
  title        text NOT NULL,
  summary      text,
  body         text NOT NULL DEFAULT ''::text,
  checklist    jsonb NOT NULL DEFAULT '[]'::jsonb,
  reference    text,
  is_published boolean NOT NULL DEFAULT true,
  sort_order   smallint NOT NULL DEFAULT 0,
  updated_at   timestamptz NOT NULL DEFAULT now(),
  updated_by   uuid DEFAULT auth.uid(),
  CONSTRAINT intel_guides_pkey PRIMARY KEY (id),
  CONSTRAINT intel_guides_operator_id_code_key UNIQUE (operator_id, code),
  CONSTRAINT intel_guides_checklist_check CHECK ((jsonb_typeof(checklist) = 'array'::text)),
  CONSTRAINT intel_guides_title_check CHECK ((length(TRIM(BOTH FROM title)) >= 5)),
  CONSTRAINT intel_guides_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT intel_guides_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS intel_guides_updated_by_idx ON public.intel_guides USING btree (updated_by);
ALTER TABLE public.intel_guides ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_guides_insert ON public.intel_guides FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY intel_guides_select ON public.intel_guides FOR SELECT TO authenticated USING ((app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'billing'::text, 'glosas'::text, 'assistant'::text, 'auditor'::text]) AND (is_published OR app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]))));
CREATE POLICY intel_guides_update ON public.intel_guides FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));


-- ============================================================================
-- 7. intel_ideas - score GENERATED STORED (ICE scoring)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.intel_ideas (
  id               uuid NOT NULL DEFAULT gen_random_uuid(),
  operator_id      uuid NOT NULL,
  title            text NOT NULL,
  description      text,
  value_prop       text,
  segment          text,
  revenue_model    text,
  impact           smallint NOT NULL DEFAULT 3,
  effort           smallint NOT NULL DEFAULT 3,
  fit              smallint NOT NULL DEFAULT 3,
  score            numeric(4,1) GENERATED ALWAYS AS (round((((impact)::numeric * (fit)::numeric) / (effort)::numeric), 1)) STORED,
  status           text NOT NULL DEFAULT 'idea'::text,
  evidence_item_id uuid,
  owner_id         uuid DEFAULT auth.uid(),
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intel_ideas_pkey PRIMARY KEY (id),
  CONSTRAINT intel_ideas_operator_id_title_key UNIQUE (operator_id, title),
  CONSTRAINT intel_ideas_effort_check CHECK (((effort >= 1) AND (effort <= 5))),
  CONSTRAINT intel_ideas_fit_check CHECK (((fit >= 1) AND (fit <= 5))),
  CONSTRAINT intel_ideas_impact_check CHECK (((impact >= 1) AND (impact <= 5))),
  CONSTRAINT intel_ideas_status_check CHECK ((status = ANY (ARRAY['idea'::text, 'evaluando'::text, 'piloto'::text, 'lanzado'::text, 'descartado'::text]))),
  CONSTRAINT intel_ideas_title_check CHECK ((length(TRIM(BOTH FROM title)) >= 5)),
  CONSTRAINT intel_ideas_evidence_item_id_fkey FOREIGN KEY (evidence_item_id) REFERENCES public.intel_items(id) ON DELETE SET NULL,
  CONSTRAINT intel_ideas_operator_id_fkey FOREIGN KEY (operator_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT intel_ideas_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id)
);
CREATE INDEX IF NOT EXISTS intel_ideas_evidence_idx ON public.intel_ideas USING btree (evidence_item_id);
CREATE INDEX IF NOT EXISTS intel_ideas_owner_idx ON public.intel_ideas USING btree (owner_id);
ALTER TABLE public.intel_ideas ENABLE ROW LEVEL SECURITY;

CREATE POLICY intel_ideas_delete ON public.intel_ideas FOR DELETE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text]));
CREATE POLICY intel_ideas_insert ON public.intel_ideas FOR INSERT TO authenticated WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));
CREATE POLICY intel_ideas_select ON public.intel_ideas FOR SELECT TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'auditor'::text, 'assistant'::text]));
CREATE POLICY intel_ideas_update ON public.intel_ideas FOR UPDATE TO authenticated USING (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text])) WITH CHECK (app.can_operator(operator_id, ARRAY['super_admin'::text, 'admin'::text, 'assistant'::text]));


-- ============================================================================
-- 8-11. ONBOARDING - items + reviews + followup_log + user_onboarding
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.onboarding_items (
  organization_id uuid NOT NULL,
  step_code       text NOT NULL,
  done            boolean NOT NULL DEFAULT false,
  done_at         timestamptz,
  done_by         uuid,
  notes           text,
  CONSTRAINT onboarding_items_pkey PRIMARY KEY (organization_id, step_code),
  CONSTRAINT onboarding_items_step_code_check CHECK ((step_code = ANY (ARRAY['contrato'::text, 'autorizacion'::text, 'datos_medico'::text, 'ars_cartas'::text, 'carta_clinica'::text, 'tarifario'::text, 'secretaria'::text, 'formulario'::text, 'primera_reclamacion'::text]))),
  CONSTRAINT onboarding_items_done_by_fkey FOREIGN KEY (done_by) REFERENCES public.profiles(id),
  CONSTRAINT onboarding_items_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS onboarding_items_by_idx ON public.onboarding_items USING btree (done_by);
ALTER TABLE public.onboarding_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY onboarding_items_select ON public.onboarding_items FOR SELECT TO authenticated USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));


CREATE TABLE IF NOT EXISTS public.onboarding_reviews (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  held_on         date NOT NULL,
  satisfaction    smallint NOT NULL,
  went_well       text,
  pending         text,
  next_goals      text,
  baseline        jsonb,
  actual          jsonb,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT onboarding_reviews_pkey PRIMARY KEY (id),
  CONSTRAINT onboarding_reviews_satisfaction_check CHECK (((satisfaction >= 1) AND (satisfaction <= 5))),
  CONSTRAINT onboarding_reviews_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT onboarding_reviews_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_onboarding_reviews_organization_id ON public.onboarding_reviews USING btree (organization_id);
ALTER TABLE public.onboarding_reviews ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.onboarding_reviews IS '[rls: DEFINER-only] Onboarding (log de seguimientos y reviews). Acceso via RPCs onboarding_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.onboarding_followup_log (
  organization_id uuid NOT NULL,
  milestone       smallint NOT NULL,
  task_id         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT onboarding_followup_log_pkey PRIMARY KEY (organization_id, milestone),
  CONSTRAINT onboarding_followup_log_milestone_check CHECK ((milestone = ANY (ARRAY[7, 14, 30]))),
  CONSTRAINT onboarding_followup_log_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.onboarding_followup_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.onboarding_followup_log IS '[rls: DEFINER-only] Onboarding (log de seguimientos y reviews). Acceso via RPCs onboarding_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.user_onboarding (
  user_id        uuid NOT NULL,
  tour_done_at   timestamptz,
  manual_seen_at timestamptz,
  manual_role    text,
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT user_onboarding_pkey PRIMARY KEY (user_id),
  CONSTRAINT user_onboarding_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE
);
ALTER TABLE public.user_onboarding ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_onboarding_self_sel ON public.user_onboarding FOR SELECT TO PUBLIC USING ((user_id = ( SELECT auth.uid() AS uid)));


-- ============================================================================
-- 12-17. GO-LIVE - 6 tablas DEFINER-only
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.golive_step_defs (
  code           text NOT NULL,
  label          text NOT NULL,
  description    text,
  mandatory      boolean NOT NULL DEFAULT true,
  default_offset integer NOT NULL DEFAULT 0,
  default_owner  text NOT NULL DEFAULT 'sofa'::text,
  sort_order     integer NOT NULL DEFAULT 100,
  CONSTRAINT golive_step_defs_pkey PRIMARY KEY (code),
  CONSTRAINT golive_step_defs_code_check CHECK ((code ~ '^[a-z0-9_]+$'::text)),
  CONSTRAINT golive_step_defs_default_offset_check CHECK (((default_offset >= 0) AND (default_offset <= 365))),
  CONSTRAINT golive_step_defs_default_owner_check CHECK ((default_owner = ANY (ARRAY['sofa'::text, 'medico'::text, 'secretaria'::text, 'otro'::text])))
);
ALTER TABLE public.golive_step_defs ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_step_defs IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.golive_clients (
  organization_id uuid NOT NULL,
  mode            text NOT NULL DEFAULT 'prueba'::text,
  signed_on       date,
  months_back     integer NOT NULL DEFAULT 12,
  real_since      timestamptz,
  real_by         uuid,
  note            text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT golive_clients_pkey PRIMARY KEY (organization_id),
  CONSTRAINT golive_clients_mode_check CHECK ((mode = ANY (ARRAY['prueba'::text, 'real'::text]))),
  CONSTRAINT golive_clients_months_back_check CHECK (((months_back >= 1) AND (months_back <= 60))),
  CONSTRAINT golive_clients_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT golive_clients_real_by_fkey FOREIGN KEY (real_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.golive_clients ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_clients IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.golive_steps (
  organization_id uuid NOT NULL,
  step_code       text NOT NULL,
  owner_role      text NOT NULL DEFAULT 'sofa'::text,
  owner_label     text,
  due_on          date,
  status          text NOT NULL DEFAULT 'pendiente'::text,
  evidence        text,
  done_at         timestamptz,
  done_by         uuid,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT golive_steps_pkey PRIMARY KEY (organization_id, step_code),
  CONSTRAINT golive_steps_owner_role_check CHECK ((owner_role = ANY (ARRAY['sofa'::text, 'medico'::text, 'secretaria'::text, 'otro'::text]))),
  CONSTRAINT golive_steps_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'en_curso'::text, 'completado'::text, 'no_aplica'::text]))),
  CONSTRAINT golive_steps_done_by_fkey FOREIGN KEY (done_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT golive_steps_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT golive_steps_step_code_fkey FOREIGN KEY (step_code) REFERENCES public.golive_step_defs(code) ON UPDATE CASCADE ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_golive_steps_step_code ON public.golive_steps USING btree (step_code);
ALTER TABLE public.golive_steps ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_steps IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.golive_load_batches (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  provider_id     uuid,
  kind            text NOT NULL,
  source_system   text,
  file_name       text,
  months_back     integer NOT NULL,
  rows_total      integer NOT NULL,
  rows_accepted   integer NOT NULL,
  rows_rejected   integer NOT NULL,
  by_user         uuid DEFAULT auth.uid(),
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT golive_load_batches_pkey PRIMARY KEY (id),
  CONSTRAINT golive_load_batches_check CHECK (((rows_accepted + rows_rejected) = rows_total)),
  CONSTRAINT golive_load_batches_kind_check CHECK ((kind = ANY (ARRAY['pacientes'::text, 'citas'::text, 'cuentas'::text]))),
  CONSTRAINT golive_load_batches_rows_accepted_check CHECK ((rows_accepted >= 0)),
  CONSTRAINT golive_load_batches_rows_rejected_check CHECK ((rows_rejected >= 0)),
  CONSTRAINT golive_load_batches_rows_total_check CHECK ((rows_total >= 0)),
  CONSTRAINT golive_load_batches_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT golive_load_batches_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS golive_load_batches_org_idx ON public.golive_load_batches USING btree (organization_id, at DESC);
CREATE INDEX IF NOT EXISTS idx_golive_load_batches_provider_id ON public.golive_load_batches USING btree (provider_id);
ALTER TABLE public.golive_load_batches ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_load_batches IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.golive_load_rows (
  batch_id  uuid NOT NULL,
  row_no    integer NOT NULL,
  status    text NOT NULL,
  reasons   text[] NOT NULL DEFAULT '{}'::text[],
  doc       text,
  name      text,
  entity_id uuid,
  CONSTRAINT golive_load_rows_pkey PRIMARY KEY (batch_id, row_no),
  CONSTRAINT golive_load_rows_status_check CHECK ((status = ANY (ARRAY['aceptada'::text, 'rechazada'::text]))),
  CONSTRAINT golive_load_rows_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES public.golive_load_batches(id) ON DELETE CASCADE
);
ALTER TABLE public.golive_load_rows ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_load_rows IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.golive_log (
  id              bigint GENERATED ALWAYS AS IDENTITY,
  organization_id uuid NOT NULL,
  at              timestamptz NOT NULL DEFAULT now(),
  user_id         uuid DEFAULT auth.uid(),
  action          text NOT NULL,
  detail          text,
  data            jsonb,
  CONSTRAINT golive_log_pkey PRIMARY KEY (id),
  CONSTRAINT golive_log_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS golive_log_org_idx ON public.golive_log USING btree (organization_id, at DESC);
ALTER TABLE public.golive_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.golive_log IS '[rls: DEFINER-only] Pipeline de implementacion (go-live). Acceso via RPCs golive_* operadas por staff SOFA. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 18-20. e-CF - client_steps + followup_log + providers
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.ecf_providers (
  id         uuid NOT NULL DEFAULT gen_random_uuid(),
  name       text NOT NULL,
  website    text,
  notes      text,
  is_active  boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  CONSTRAINT ecf_providers_pkey PRIMARY KEY (id),
  CONSTRAINT ecf_providers_name_check CHECK (((length(TRIM(BOTH FROM name)) >= 2) AND (length(TRIM(BOTH FROM name)) <= 120))),
  CONSTRAINT ecf_providers_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS ecf_providers_name_ux ON public.ecf_providers USING btree (lower(name));
ALTER TABLE public.ecf_providers ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.ecf_providers IS '[rls: DEFINER-only] eCF (facturacion electronica fiscal). Acceso via RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.ecf_client_steps (
  organization_id uuid NOT NULL,
  step_code       text NOT NULL,
  done            boolean NOT NULL DEFAULT false,
  done_on         date,
  note            text,
  updated_by      uuid,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ecf_client_steps_pkey PRIMARY KEY (organization_id, step_code),
  CONSTRAINT ecf_client_steps_step_code_check CHECK ((step_code = ANY (ARRAY['rnc'::text, 'certificado'::text, 'proveedor'::text, 'autorizacion'::text, 'pruebas'::text, 'primer_e31'::text]))),
  CONSTRAINT ecf_client_steps_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT ecf_client_steps_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE public.ecf_client_steps ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.ecf_client_steps IS '[rls: DEFINER-only] eCF (facturacion electronica fiscal). Acceso via RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.ecf_followup_log (
  organization_id uuid NOT NULL,
  threshold       smallint NOT NULL,
  required_from   date NOT NULL,
  task_id         uuid,
  at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ecf_followup_log_pkey PRIMARY KEY (organization_id, threshold, required_from),
  CONSTRAINT ecf_followup_log_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
ALTER TABLE public.ecf_followup_log ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.ecf_followup_log IS '[rls: DEFINER-only] eCF (facturacion electronica fiscal). Acceso via RPCs ecf_* + set_submission_ecf. RLS enabled sin policy es intencional.';


-- ============================================================================
-- 21-22. Reports - quarterly_reports + period_archives (SUPERSEDED)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.quarterly_reports (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  quarter_start   date NOT NULL,
  data            jsonb NOT NULL,
  created_by      uuid,
  created_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT quarterly_reports_pkey PRIMARY KEY (id),
  CONSTRAINT quarterly_reports_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL,
  CONSTRAINT quarterly_reports_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS quarterly_reports_ix ON public.quarterly_reports USING btree (organization_id, quarter_start DESC);
ALTER TABLE public.quarterly_reports ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.quarterly_reports IS '[rls: DEFINER-only] Reportes trimestrales. Acceso via RPCs quarterly_report_*. RLS enabled sin policy es intencional.';


CREATE TABLE IF NOT EXISTS public.period_archives (
  id              uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  period          date NOT NULL,
  reason          text,
  archived_at     timestamptz NOT NULL DEFAULT now(),
  archived_by     uuid DEFAULT auth.uid(),
  restored_at     timestamptz,
  restored_by     uuid,
  restore_reason  text,
  CONSTRAINT period_archives_pkey PRIMARY KEY (id),
  CONSTRAINT period_archives_period_check CHECK ((period = (date_trunc('month'::text, (period)::timestamptz))::date)),
  CONSTRAINT period_archives_reason_check CHECK (((reason IS NULL) OR (length(reason) <= 300))),
  CONSTRAINT period_archives_restore_reason_check CHECK (((restore_reason IS NULL) OR (length(restore_reason) <= 300))),
  CONSTRAINT period_archives_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS period_archives_active_uidx ON public.period_archives USING btree (organization_id, period) WHERE (restored_at IS NULL);
ALTER TABLE public.period_archives ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.period_archives IS '[rls: DEFINER-only] Archivado de periodos facturados. Acceso via RPCs archive_period/archive_periods_until/archives_list. RLS enabled sin policy es intencional.';


-- Totales acumulados: 376 objetos versionados (354 + 22).
