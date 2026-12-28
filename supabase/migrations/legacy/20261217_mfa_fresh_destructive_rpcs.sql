-- ============================================================================
-- seg(mfa): exigir MFA fresh en 7 RPCs destructivas
-- aplicada-primero: ya aplicado en producción (2026-12-17) vía mcp__Supabase__apply_migration
-- ============================================================================
--
-- PATRÓN DE REFERENCIA
-- --------------------
-- `public.void_sofa_invoice(uuid, text)` (ya aplicado) añade como primera
-- línea del body:
--
--   perform app.require_mfa_fresh('void_sofa_invoice');
--
-- `app.require_mfa_fresh(p_operation text)` lanza:
--   «Esta acción requiere verificación en dos pasos ahora. Confirme su
--    código y vuelva a intentarlo.» con errcode 42501 si `mfa_fresh()`
--    devuelve false (JWT sin AAL2 reciente). El frontend captura 42501
--    y abre el modal de re-enrollment.
--
-- ALCANCE
-- -------
-- 7 funciones SECURITY DEFINER sin MFA, que operan sobre datos
-- financieros u operaciones irreversibles de lotes:
--
--   1. public.delete_submission(uuid, text, text)       — borra lote
--   2. public.merge_submissions(uuid, uuid[], text)     — funde lotes
--   3. public.patient_payment_void(uuid, text)          — anula pago paciente
--   4. public.remittance_annul(uuid, text)              — anula remesa
--   5. public.remittance_reopen(uuid, text)             — reabre línea remesa
--   6. public.void_private_charge(uuid, text)           — anula cargo privado
--   7. public.recon_cancel(uuid, text)                  — anula reconsideración
--
-- Todas pasan de 0 checks MFA → 1 check MFA fresh antes del resto del
-- cuerpo. El resto del cuerpo queda idéntico al original (verificado byte
-- a byte con pg_get_functiondef antes de este PR).
--
-- IMPACTO FUNCIONAL
-- ------------------
-- * Si `require_staff_mfa=false` en `app_settings`: sin cambio para nadie.
-- * Si `require_staff_mfa=true`:
--     - User con AAL2 fresh (< TTL de app.mfa_fresh): sin cambio.
--     - User con AAL1 o AAL2 expirado: la RPC falla con 42501
--       «Esta acción requiere verificación en dos pasos ahora.»; el
--       frontend muestra el modal MFA; tras completar, el user reintenta.
--
-- IMPACTO EN RLS / permisos: cero. Sigue habiendo todos los app.can()
-- y app.pm_require() que ya tenía cada función. MFA es una capa extra.
--
-- Estado: YA APLICADO EN PRODUCCIÓN (2026-12-17).
-- Verificación post-apply: 7/7 funciones con `prosrc ~* 'require_mfa_fresh'`.
-- ============================================================================

begin;
set local lock_timeout = '15s';
set local statement_timeout = '180s';

-- ------------------------------------------------------------------
-- 1. delete_submission
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.delete_submission(p_submission uuid, p_reason text, p_confirm text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.submissions; v_lines int; v_pay int; v_glosa int; v_resub int; v_child int; v_files jsonb;
begin
  perform app.require_mfa_fresh('delete_submission');
  select * into s from public.submissions where id = p_submission for update;
  if not found then raise exception 'Radicación no encontrada' using errcode = 'P0002'; end if;
  if coalesce(app.role_for_org(s.organization_id), '') not in ('super_admin','admin') then
    raise exception 'Solo Admin o Super Admin borran un lote' using errcode = '42501';
  end if;
  if not app.is_editable_status(s.status) then
    raise exception 'Solo se borra un lote que nunca fue radicado (estado actual: %)', replace(s.status, '_', ' ') using errcode = '23514';
  end if;
  select count(*) into v_pay from public.payment_allocations where submission_id = s.id;
  if v_pay > 0 then raise exception 'El lote tiene pagos registrados: no se borra' using errcode = '23514'; end if;
  select count(*) into v_glosa from public.glosas where submission_id = s.id;
  if v_glosa > 0 then raise exception 'El lote tiene glosas registradas: no se borra' using errcode = '23514'; end if;
  select count(*) into v_resub from public.claim_resubmissions where from_submission_id = s.id or to_submission_id = s.id;
  if v_resub > 0 then raise exception 'El lote está ligado a un reenvío: no se borra' using errcode = '23514'; end if;
  select count(*) into v_child from public.submissions where parent_submission_id = s.id;
  if v_child > 0 then raise exception 'Otro lote complementario depende de este: no se borra' using errcode = '23514'; end if;
  if coalesce(p_confirm, '') <> s.folio then raise exception 'Para confirmar escriba exactamente el folio del lote: %', s.folio using errcode = '22023'; end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Indique el motivo del borrado (mínimo 10 caracteres)' using errcode = '22023'; end if;
  select count(*) into v_lines from public.service_lines where submission_id = s.id;
  select coalesce(jsonb_agg(jsonb_build_object('bucket', bucket, 'path', storage_path)), '[]'::jsonb) into v_files
    from public.documents where entity_type = 'service_line' and service_line_id in (select id from public.service_lines where submission_id = s.id);
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  select o.operator_id, s.organization_id, 'organization', s.organization_id, 'sistema',
         'Lote ' || s.folio || ' borrado (' || v_lines || ' reclamación/es) · ' || trim(p_reason)
    from public.organizations o where o.id = s.organization_id;
  -- Primero las reclamaciones y sus documentos: el disparador de cada reclamación consulta su lote,
  -- y en una cascada el lote ya no existiría. Después el lote.
  delete from public.documents where entity_type = 'service_line' and service_line_id in (select id from public.service_lines where submission_id = p_submission);
  delete from public.service_lines where submission_id = p_submission;
  delete from public.submissions where id = p_submission;
  return jsonb_build_object('folio', s.folio, 'claims', v_lines, 'files', v_files);
end $function$;

-- ------------------------------------------------------------------
-- 2. merge_submissions
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.merge_submissions(p_target uuid, p_sources uuid[], p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.submissions; s public.submissions; v_from date; v_moved int := 0; v_n int; v_folios text[] := '{}'; v_total numeric;
begin
  perform app.require_mfa_fresh('merge_submissions');
  select * into t from public.submissions where id = p_target for update;
  if not found then raise exception 'Radicación no encontrada. Recargue la pantalla.' using errcode = 'P0002'; end if;
  if auth.uid() is null or coalesce(app.role_for_org(t.organization_id), '') not in ('super_admin','admin')
     or exists (select 1 from public.support_view_active()) then
    raise exception 'Solo Admin o Super Admin unen radicaciones' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_sources), 0) = 0 or p_target = any (p_sources) then
    raise exception 'Elija al menos dos radicaciones distintas' using errcode = '22023';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Escriba el motivo (mínimo 10 caracteres)' using errcode = '22023'; end if;
  if not app.is_editable_status(t.status) or t.status = 'lista_para_radicar' or t.sent_on is not null then
    raise exception 'La radicación % debe estar antes de «Lista para radicar». Devuélvala a «En depuración» y repita.', t.folio using errcode = '23514';
  end if;
  if t.ncf is not null or t.fiscal_amount is not null or t.fiscal_invoice_number is not null or t.fiscal_document_id is not null then
    raise exception 'La radicación % ya tiene factura fiscal. Quítela antes de unir y registre después la del total.', t.folio using errcode = '23514';
  end if;
  v_from := coalesce(t.period_from, t.period);

  for s in select * from public.submissions where id = any (p_sources) order by id for update loop
    if (s.organization_id, s.provider_id, s.ars_id) is distinct from (t.organization_id, t.provider_id, t.ars_id)
       or s.plan_id is distinct from t.plan_id then
      raise exception 'Solo se unen radicaciones del mismo médico, ARS y plan (% no coincide)', s.folio using errcode = '23514';
    end if;
    if s.period > t.period then raise exception 'Una la radicación más antigua hacia la del mes más reciente (% es posterior)', s.folio using errcode = '23514'; end if;
    if not app.is_editable_status(s.status) or s.sent_on is not null or s.is_complementary or s.parent_submission_id is not null then
      raise exception 'La radicación % ya fue enviada o es complementaria: no se une', s.folio using errcode = '23514';
    end if;
    if s.ncf is not null or s.fiscal_amount is not null or s.fiscal_invoice_number is not null or s.fiscal_document_id is not null then
      raise exception 'La radicación % ya tiene factura fiscal: quítela antes de unir', s.folio using errcode = '23514';
    end if;
    if not exists (select 1 from public.service_lines where submission_id = s.id) then
      raise exception 'La radicación % no tiene reclamaciones (quizá ya se unió). Recargue la pantalla.', s.folio using errcode = '23514';
    end if;
    if exists (select 1 from public.payment_allocations where submission_id = s.id)
       or exists (select 1 from public.glosas where submission_id = s.id)
       or exists (select 1 from public.submissions c where c.parent_submission_id = s.id)
       or exists (select 1 from public.documents d where d.entity_type = 'submission' and d.entity_id = s.id) then
      raise exception 'La radicación % tiene pagos, glosas, complementarias o documentos propios: no se une', s.folio using errcode = '23514';
    end if;
    v_from := least(v_from, coalesce(s.period_from, s.period));
    v_folios := v_folios || s.folio;
  end loop;
  if cardinality(v_folios) <> cardinality(p_sources) then raise exception 'Falta una de las radicaciones elegidas. Recargue la pantalla.' using errcode = 'P0002'; end if;

  perform set_config('app.claim_merge', 'on', true);
  update public.submissions set period_from = case when v_from < t.period then v_from end where id = t.id;
  update public.service_lines set submission_id = t.id where submission_id = any (p_sources);
  get diagnostics v_moved = row_count;
  update public.submissions
     set notes = concat_ws(E'\n', notes, 'UNIDA a ' || t.folio || ' · ' || trim(p_reason))
   where id = any (p_sources);
  perform set_config('app.claim_merge', 'off', true);

  select count(*), coalesce(sum(amount), 0) into v_n, v_total from public.service_lines where submission_id = t.id;
  insert into public.activities (operator_id, organization_id, entity_type, entity_id, activity_type, body)
  select o.operator_id, t.organization_id, 'organization', t.organization_id, 'sistema',
         'Radicaciones ' || array_to_string(v_folios, ', ') || ' unidas a ' || t.folio || ' (' || v_moved || ' reclamación/es) · ' || trim(p_reason)
    from public.organizations o where o.id = t.organization_id;
  return jsonb_build_object('folio', t.folio, 'moved', v_moved, 'lines', v_n, 'total', v_total);
end $function$;

-- ------------------------------------------------------------------
-- 3. patient_payment_void
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.patient_payment_void(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_org uuid;
begin
  perform app.require_mfa_fresh('patient_payment_void');
  -- clinica_propio (256)
  if not (not exists (select 1 from public.patient_payments x where x.id = p_id and not (app.client_provider_ok(x.provider_id) and (x.provider_id is not null or not app.client_limited(x.organization_id))))) then
    raise exception 'En una clínica cada médico maneja solo lo suyo. Pida al director de la clínica que haga este cambio.' using errcode = '42501';
  end if;
  select organization_id into v_org from public.patient_payments where id = p_id;
  if v_org is null then raise exception 'Pago no encontrado.' using errcode = '22023'; end if;
  if not app.can(v_org, array['super_admin','admin','client']) then raise exception 'Solo un administrador o el médico puede anular un pago.' using errcode = '42501'; end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then raise exception 'Indique el motivo de la anulación.' using errcode = '22023'; end if;
  update public.patient_payments set voided_at = now(), voided_by = auth.uid(), void_reason = trim(p_reason) where id = p_id and voided_at is null;
end $function$;

-- ------------------------------------------------------------------
-- 4. remittance_annul
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.remittance_annul(p_remittance uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.payment_remittances;
begin
  perform app.require_mfa_fresh('remittance_annul');
  select * into r from public.payment_remittances where id = p_remittance for update;
  if r.id is null then raise exception 'Relación no encontrada. Recargue la página.' using errcode = 'P0002'; end if;
  perform app.pm_require(r.organization_id, 'gestionar');
  if r.status = 'anulada' then raise exception 'Esa relación ya está anulada.' using errcode = '23514'; end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then raise exception 'Escriba el motivo de la anulación (mínimo 5 caracteres).' using errcode = '22023'; end if;
  if exists (select 1 from public.payment_remittance_lines where remittance_id = r.id and state in ('aplicada','glosada')) then
    raise exception 'La relación % ya tiene pagos aplicados o diferencias convertidas en glosa. Para deshacerlos, anule el pago en «Pagos» (Super Admin) y la glosa en «Glosas»; después podrá anular la relación.', r.folio using errcode = '23514';
  end if;
  update public.payment_remittances set status = 'anulada', annulled_reason = left(trim(p_reason), 300) where id = r.id;
end $function$;

-- ------------------------------------------------------------------
-- 5. remittance_reopen
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.remittance_reopen(p_line uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare l public.payment_remittance_lines; v_cnt jsonb;
begin
  perform app.require_mfa_fresh('remittance_reopen');
  select * into l from public.payment_remittance_lines where id = p_line for update;
  if l.id is null then raise exception 'Línea no encontrada. Recargue la página.' using errcode = 'P0002'; end if;
  perform app.pm_require(l.organization_id, 'gestionar');
  if l.state not in ('ignorada','duplicado') then raise exception 'Solo se reabren las líneas ignoradas o marcadas como duplicado.' using errcode = '23514'; end if;
  if l.state = 'duplicado' and length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Escriba por qué no es un duplicado (mínimo 5 caracteres), por ejemplo: «segundo pago parcial real de la misma autorización».' using errcode = '22023';
  end if;
  update public.payment_remittance_lines set state = 'pendiente', allow_duplicate = (allow_duplicate or l.state = 'duplicado'), note = left(nullif(trim(coalesce(p_reason, '')), ''), 300),
         chosen_by = null, reason_text = null where id = l.id;
  v_cnt := app.pm_match_rows(l.remittance_id, l.id, false, null);
  return v_cnt;
end $function$;

-- ------------------------------------------------------------------
-- 6. void_private_charge
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.void_private_charge(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.private_charges;
begin
  perform app.require_mfa_fresh('void_private_charge');
  select * into c from public.private_charges where id = p_id for update;
  if not found then raise exception 'Cobro no encontrado' using errcode = 'P0002'; end if;
  -- (1) Cross-org / role gate: consultorio_access resuelve org del cobro
  if not app.consultorio_access(c.provider_id, true) then
    raise exception 'Sin acceso a la caja de este médico' using errcode = '42501';
  end if;
  -- (2) Clínica compartida: el no-dueño del provider no puede anular ajeno aunque pertenezca a la misma org
  if not app.client_provider_ok(c.provider_id) then
    raise exception 'En una clínica cada médico maneja solo lo suyo. Pida al director de la clínica que haga este cambio.' using errcode = '42501';
  end if;
  if c.status = 'anulado' then raise exception 'El cobro ya está anulado' using errcode = '23514'; end if;
  -- SEG-16: un cobro ya cobrado (dinero recibido) solo lo anula el médico o la administración; la Secretaria solo anula los pendientes
  if c.status = 'cobrado' and coalesce(app.role_for_org(c.organization_id), '') not in ('super_admin', 'admin', 'client') then
    raise exception 'Un cobro ya cobrado solo lo anula el médico o la administración. Pídale al médico que lo anule (quedará en el cuadre del día como anulación).' using errcode = '42501';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Indique el motivo de la anulación (mínimo 10 caracteres)' using errcode = '22023'; end if;
  if app.day_closed(c.provider_id, coalesce(c.collected_on, c.charge_date)) then raise exception 'Ese día ya está cuadrado: el médico o un administrador deben reabrirlo para anular' using errcode = '23514'; end if;
  update public.private_charges set status = 'anulado', void_reason = trim(p_reason) where id = p_id;
  update public.appointments set status = 'en_espera', private_charge_id = null, status_changed_at = now() where private_charge_id = p_id;
end $function$;

-- ------------------------------------------------------------------
-- 7. recon_cancel
-- ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.recon_cancel(p_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.glosa_reconsiderations;
begin
  perform app.require_mfa_fresh('recon_cancel');
  select * into r from public.glosa_reconsiderations where id = p_id for update;
  if not found or app.recon_role(r.organization_id) is distinct from 'editor' then
    raise exception 'Paquete no encontrado o su rol no lo anula. Pídale a Glosas o a la Administración de SOFA que lo anule.' using errcode = '42501';
  end if;
  if r.status <> 'preparada' then raise exception 'Solo se anula un paquete sin enviar. Este está %: registre su resultado.', lower(app.recon_status_label(r.status)) using errcode = '22023'; end if;
  if length(trim(coalesce(p_reason, ''))) < 10 then raise exception 'Escriba por qué se anula el paquete (mínimo 10 caracteres).' using errcode = '22023'; end if;
  update public.glosa_reconsiderations set status = 'anulada', cancelled_on = app.recon_today(), cancelled_by = auth.uid(), cancel_reason = trim(p_reason) where id = r.id;
  return jsonb_build_object('id', r.id, 'status', 'anulada');
end $function$;

commit;
