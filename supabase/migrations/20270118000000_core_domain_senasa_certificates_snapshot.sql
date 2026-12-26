-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 3 tablas del dominio SENASA
--                   (certificados de pago) ya estan aplicadas alli;
--                   este archivo las versiona por primera vez.
--                   Parte de ETAPA 02 (#360), PR 16 - SENASA.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 16 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270118000000_core_domain_senasa_certificates_snapshot.sql
-- Fecha de captura: 2026-12-26 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 16 - SENASA)
--
-- QUE ES ESTO
-- -----------
-- 3 tablas del dominio SENASA (Seguro Nacional de Salud DO). Procesa
-- los CERTIFICADOS DE PAGO que SENASA emite al prestador: cada
-- certificado trae un numero OVP, un desglose de autorizaciones
-- pagadas con sus objeciones, y las facturas conciliadas por NCF.
--
-- 3 TABLAS:
--   senasa_payment_certificates (19)       - certificado de pago OVP
--   senasa_certificate_authorizations (13) - detalle autorizaciones pagadas
--   senasa_certificate_invoices (11)       - facturas conciliadas por NCF
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. ovp_number Orden de Pago Vigente SENASA
--
--      ovp_number text NOT NULL
--      UNIQUE (organization_id, ars_id, ovp_number)
--
--    Identificador oficial que SENASA pone en cada certificado de pago.
--    UNIQUE por (org, ars) permite que organizaciones distintas
--    reciban el mismo OVP de distintas ARS sin conflicto.
--
-- B. Dos tipos de objecion separados
--
--      invoice_objection_amount       numeric(14,2) DEFAULT 0
--      authorization_objection_amount numeric(14,2) DEFAULT 0
--
--    SENASA distingue:
--      - invoice_objection:       diferencias por factura (NCF, fecha,
--                                 monto formato)
--      - authorization_objection: diferencias por autorizacion
--                                 (procedimiento, cantidad, monto)
--
--    Permite auditar DONDE esta la discrepancia (administrativa vs
--    clinica).
--
-- C. provider_name_snapshot auditoria preservada
--
--      provider_code text NOT NULL
--      provider_name_snapshot text NOT NULL
--      provider_id uuid FK providers(id)
--      rnc text
--
--    SENASA envia datos del prestador como texto. SOFA los preserva tal
--    cual (snapshot) por auditoria y ADEMAS referencia al provider
--    interno (nullable: puede no estar registrado en el sistema).
--    Patron snapshot+FK consolidado.
--
-- D. status 4-enum workflow conciliacion
--
--      status = ANY (ARRAY[
--        'pendiente', 'revisado', 'conciliado', 'con_diferencias'
--      ])
--
--    Workflow:
--      - pendiente:       acabado de recibir
--      - revisado:        SOFA lo reviso
--      - conciliado:      cuadra con lo radicado
--      - con_diferencias: no cuadra, queda en seguimiento
--
-- E. match_status 4-enum resultado matching por autorizacion
--
--      match_status = ANY (ARRAY[
--        'pendiente', 'coincidencia', 'diferencia', 'no_encontrada'
--      ])
--
--    Resultado del matching SENASA_auth -> service_line:
--      - pendiente:    no evaluado aun
--      - coincidencia: match exacto con service_line
--      - diferencia:   match con diferencia en montos
--      - no_encontrada: no hay service_line que corresponda
--
-- F. double policy pattern (standard CRUD + clinica_propio ALL)
--
--    senasa_payment_certificates tiene 5 policies:
--      - 4 standard (insert/select/update/delete con app.can(org, [...]))
--      - 1 adicional "clinica_propio" ALL (i_am_limited_client + client_
--        provider_ok)
--
--    Como RLS es PERMISSIVE por default, AMBAS deben pasar: un usuario
--    ve el certificado si (a) tiene rol glosas+ en la org Y (b) si es
--    cliente limitado, el provider del certificado es visible. Patron
--    doble-policy ya visto en PR 13 (hospital_reports).
--
-- G. authorizations e invoices solo SELECT policy
--
--    senasa_certificate_authorizations y senasa_certificate_invoices
--    tienen UNA policy SELECT via EXISTS parent, pero ninguna policy de
--    INSERT/UPDATE/DELETE. Writes via DEFINER RPC solamente. Similar
--    al patron hospital_report_lines.
--
-- H. ncf Numero Comprobante Fiscal DGII
--
--      ncf text  (en senasa_certificate_invoices)
--
--    Numero oficial de comprobante fiscal DGII (Direccion General de
--    Impuestos Internos). Clave para trazar el credito fiscal.
--
-- I. service_line_id link bidireccional
--
--    senasa_certificate_authorizations.service_line_id FK a
--    service_lines(id) permite retroalimentar al motor de reclamaciones
--    con el resultado real del pago SENASA. Enlace entre dos dominios
--    criticos.
--
-- J. amount_payable + total_payable (duplicacion controlada)
--
--    certificate.total_payable = sum(invoice.amount_payable)
--    + sum(authorization.paid_amount) - ajustes
--
--    Redundancia intencional para query sin joins. Mantener en sync
--    via trigger (fuera de este snapshot).
--
-- K. Policies de certificados ya con rol 'glosas' integrado
--
--    app.can(organization_id, ARRAY['super_admin', 'admin', 'glosas'])
--
--    El rol 'glosas' es nuevo (PR 1 vs PR 2) y ya aparece como primer
--    citizen en policies. SELECT visible_org_ids mas amplio.
--
-- L. source_file_name trazabilidad de upload
--
--    Cuando SOFA sube el PDF o XLSX de SENASA, guarda el nombre
--    original. Permite relacionar el certificado con el archivo fuente
--    en documents/storage.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-26, PR 16 de #360) - no ejecutable '
    'en limpio todavia. Versiona 3 tablas del dominio SENASA. Ver '
    'hallazgos A (OVP id oficial), B (dos tipos objecion separados), '
    'F (double policy pattern) y I (link bidireccional service_lines).';
end $$;

CREATE SCHEMA IF NOT EXISTS app;


-- ============================================================================
-- 1. public.senasa_payment_certificates - certificado de pago OVP
--    OVP (A). Dos tipos objecion (B). Snapshot+FK (C). Status 4-enum (D).
--    Double policy (F). Rol 'glosas' (K). source_file_name (L).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.senasa_payment_certificates (
  id                             uuid NOT NULL DEFAULT gen_random_uuid(),
  organization_id                uuid NOT NULL,
  provider_id                    uuid,
  ars_id                         uuid NOT NULL,
  provider_code                  text NOT NULL,
  provider_name_snapshot         text NOT NULL,
  rnc                            text,
  ovp_number                     text NOT NULL,
  subtotal                       numeric(14,2) NOT NULL DEFAULT 0,
  invoice_objection_amount       numeric(14,2) NOT NULL DEFAULT 0,
  authorization_objection_amount numeric(14,2) NOT NULL DEFAULT 0,
  total_payable                  numeric(14,2) NOT NULL DEFAULT 0,
  status                         text NOT NULL DEFAULT 'pendiente'::text,
  source_file_name               text,
  notes                          text,
  created_at                     timestamptz NOT NULL DEFAULT now(),
  created_by                     uuid DEFAULT auth.uid(),
  updated_at                     timestamptz NOT NULL DEFAULT now(),
  updated_by                     uuid DEFAULT auth.uid(),
  CONSTRAINT senasa_payment_certificates_pkey PRIMARY KEY (id),
  CONSTRAINT senasa_payment_certificates_organization_id_ars_id_ovp_numb_key UNIQUE (organization_id, ars_id, ovp_number),
  CONSTRAINT senasa_payment_certificates_status_check CHECK ((status = ANY (ARRAY['pendiente'::text, 'revisado'::text, 'conciliado'::text, 'con_diferencias'::text]))),
  CONSTRAINT senasa_payment_certificates_ars_id_fkey FOREIGN KEY (ars_id) REFERENCES public.ars(id),
  CONSTRAINT senasa_payment_certificates_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT senasa_payment_certificates_provider_id_fkey FOREIGN KEY (provider_id) REFERENCES public.providers(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_senasa_payment_certificates_ars_id ON public.senasa_payment_certificates USING btree (ars_id);
CREATE INDEX IF NOT EXISTS idx_senasa_payment_certificates_provider_id ON public.senasa_payment_certificates USING btree (provider_id);
ALTER TABLE public.senasa_payment_certificates ENABLE ROW LEVEL SECURITY;

CREATE POLICY senasa_cert_delete ON public.senasa_payment_certificates FOR DELETE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY senasa_cert_insert ON public.senasa_payment_certificates FOR INSERT TO authenticated
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY senasa_cert_read ON public.senasa_payment_certificates FOR SELECT TO authenticated
  USING ((organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)));
CREATE POLICY senasa_cert_update ON public.senasa_payment_certificates FOR UPDATE TO authenticated
  USING (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]))
  WITH CHECK (app.can(organization_id, ARRAY['super_admin'::text, 'admin'::text, 'glosas'::text]));
CREATE POLICY senasa_payment_certificates_clinica_propio ON public.senasa_payment_certificates FOR ALL TO authenticated
  USING ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id))
  WITH CHECK ((( SELECT app.i_am_limited_client() AS i_am_limited_client) IS NOT TRUE) OR app.client_provider_ok(provider_id));


-- ============================================================================
-- 2. public.senasa_certificate_authorizations - autorizaciones detalle
--    match_status 4-enum (E). service_line link bidireccional (I).
--    SELECT policy unica, writes via DEFINER (G).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.senasa_certificate_authorizations (
  id                   uuid NOT NULL DEFAULT gen_random_uuid(),
  certificate_id       uuid NOT NULL,
  invoice_number       text,
  authorization_number text NOT NULL,
  authorization_date   date,
  affiliate_name       text,
  service_name         text,
  claimed_amount       numeric(14,2) NOT NULL DEFAULT 0,
  objected_amount      numeric(14,2) NOT NULL DEFAULT 0,
  paid_amount          numeric(14,2) NOT NULL DEFAULT 0,
  service_line_id      uuid,
  match_status         text NOT NULL DEFAULT 'pendiente'::text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT senasa_certificate_authorizations_pkey PRIMARY KEY (id),
  CONSTRAINT senasa_certificate_authorizat_certificate_id_authorization__key UNIQUE (certificate_id, authorization_number),
  CONSTRAINT senasa_certificate_authorizations_match_status_check CHECK ((match_status = ANY (ARRAY['pendiente'::text, 'coincidencia'::text, 'diferencia'::text, 'no_encontrada'::text]))),
  CONSTRAINT senasa_certificate_authorizations_certificate_id_fkey FOREIGN KEY (certificate_id) REFERENCES public.senasa_payment_certificates(id) ON DELETE CASCADE,
  CONSTRAINT senasa_certificate_authorizations_service_line_id_fkey FOREIGN KEY (service_line_id) REFERENCES public.service_lines(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_senasa_certificate_authorizations_service_line_id ON public.senasa_certificate_authorizations USING btree (service_line_id);
CREATE INDEX IF NOT EXISTS senasa_auth_match_idx ON public.senasa_certificate_authorizations USING btree (certificate_id, match_status);
ALTER TABLE public.senasa_certificate_authorizations ENABLE ROW LEVEL SECURITY;

CREATE POLICY senasa_auth_read ON public.senasa_certificate_authorizations FOR SELECT TO authenticated
  USING ((certificate_id IN ( SELECT senasa_payment_certificates.id
   FROM public.senasa_payment_certificates
  WHERE (senasa_payment_certificates.organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)))));


-- ============================================================================
-- 3. public.senasa_certificate_invoices - facturas conciliadas por NCF
--    NCF DGII (H). SELECT policy unica, writes via DEFINER (G).
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.senasa_certificate_invoices (
  id                             uuid NOT NULL DEFAULT gen_random_uuid(),
  certificate_id                 uuid NOT NULL,
  internal_number                text,
  ncf                            text,
  receipt_date                   date,
  invoice_date                   date,
  invoice_amount                 numeric(14,2) NOT NULL DEFAULT 0,
  invoice_objection_amount       numeric(14,2) NOT NULL DEFAULT 0,
  authorization_objection_amount numeric(14,2) NOT NULL DEFAULT 0,
  amount_payable                 numeric(14,2) NOT NULL DEFAULT 0,
  created_at                     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT senasa_certificate_invoices_pkey PRIMARY KEY (id),
  CONSTRAINT senasa_certificate_invoices_certificate_id_fkey FOREIGN KEY (certificate_id) REFERENCES public.senasa_payment_certificates(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_senasa_certificate_invoices_certificate_id ON public.senasa_certificate_invoices USING btree (certificate_id);
ALTER TABLE public.senasa_certificate_invoices ENABLE ROW LEVEL SECURITY;

CREATE POLICY senasa_inv_read ON public.senasa_certificate_invoices FOR SELECT TO authenticated
  USING ((certificate_id IN ( SELECT senasa_payment_certificates.id
   FROM public.senasa_payment_certificates
  WHERE (senasa_payment_certificates.organization_id IN ( SELECT app.visible_org_ids() AS visible_org_ids)))));


-- ============================================================================
-- FIN DEL SNAPSHOT (PR 16 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 265 objetos versionados
-- (262 anteriores + 3 tablas).
--
-- Siguiente: PR 17 - correos/inbox (33 funciones) o PR 18 dominios menores.
