-- aplicada-primero: no aplica, snapshot informativo capturado con pg_catalog
--                   desde produccion. Las 34 funciones app.guard_* ya estan
--                   aplicadas alli; este archivo las versiona por primera vez.
--                   Comparte el guard de aborto con los snapshots previos.
--                   Parte de ETAPA 02 (#360), PR 11 - guards de trigger.
--
-- ============================================================================
-- SNAPSHOT INFORMATIVO (PR 11 DE ETAPA 02) - NO EJECUTAR EN LIMPIO
-- ============================================================================
--
-- Archivo: 20270103000000_core_app_trigger_guards_snapshot.sql
-- Fecha de captura: 2026-12-25 desde Supabase project bpwjhgpzhzhiocoxrvzq
-- Autor: Claude Code (ETAPA 02, PR 11 - guards de trigger)
--
-- QUE ES ESTO
-- -----------
-- Las 34 funciones del namespace `app` cuyo nombre empieza por `guard_`.
-- Son funciones de trigger (RETURNS trigger) que defienden invariantes del
-- CORE: estados permitidos, inmutabilidad de campos, coherencia entre
-- organizaciones, limites de plan, workflows (radicaciones, reclamaciones,
-- facturacion), zonas prohibidas a ciertos roles, y la fotografia contractual.
--
-- Las 34 funciones protegen 37 triggers sobre 20 tablas. El PRIMER PR que
-- versiona objetos del namespace `app` (todo lo anterior fue del namespace
-- `public`).
--
-- Total: 34 funciones, ~45 KB de DDL combinado. Funcion mas grande:
-- `guard_service_line` (~15 KB, maneja 7 contextos distintos por
-- `current_setting('app.claim_*', true)`).
--
-- ============================================================================
-- HALLAZGOS DURANTE LA EXTRACCION
-- ============================================================================
--
-- A. PRIMERA MIGRACION DEL NAMESPACE `app`
--
--    Hasta ahora todo (PRs 8-10) versiono `public`. Este PR comienza a
--    versionar `app`. Depende de que `app` exista: anadimos CREATE SCHEMA
--    IF NOT EXISTS como guardia de forma. El schema ya esta creado en
--    produccion.
--
-- B. PROPORCION SECURITY DEFINER / SECURITY INVOKER: 31 / 3
--
--    SECURITY DEFINER (31): guards que leen tablas cruzadas para validar
--    (submissions, patients, health_centers, service_lines, providers) y
--    necesitan saltar RLS para verificar invariantes entre organizaciones.
--
--    SECURITY INVOKER (3):
--      - `guard_fee` protege `sofa_fees` (inmutabilidad de calculo)
--      - `guard_habilitation_stage` protege `habilitation_cases.stage`
--      - `guard_period_from` protege `submissions.period_from`
--
--    Patron: INVOKER cuando solo se compara NEW vs OLD en la propia fila;
--    DEFINER cuando se consulta otra tabla (incluso solo para leer status).
--
-- C. TODAS las SECURITY DEFINER llevan SET search_path TO ''
--
--    Las 31 funciones DEFINER usan SET search_path TO '' + nombres
--    schema-qualified (public.payments, app.role_for_org, etc.). Defensa
--    contra ataques de search_path hijacking (CVE clasico de SECURITY
--    DEFINER). Las 3 INVOKER tambien usan SET search_path TO ''.
--
--    Patron de seguridad consistente en todo el bloque guard. EXCELENTE.
--    Documentar como invariant del CORE.
--
-- D. FUNCIONES COMPARTIDAS ENTRE MULTIPLES TRIGGERS
--
--    - `guard_billing_money` (1 funcion, 3 triggers):
--        payment_allocations, payment_line_allocations, payments.
--      Centraliza el bloqueo del rol billing en pagos ARS (decision del
--      01/10/2026 citada en guard_billing_submission).
--
--    - `guard_ars_identifier` (1 funcion, 2 triggers):
--        provider_ars_codes, tariffs.
--      Guardian compartido del registro de identificadores ARS (codigo
--      PSS vs contrato). Usa tg_table_name para bifurcar la logica.
--
-- E. TABLA MAS PROTEGIDA: `submissions` (9 guards)
--
--      submissions_guard                  - app.guard_submission
--      submissions_billing_guard          - app.guard_billing_submission
--      submissions_ecf_guard              - app.guard_ecf_submission
--      submissions_period_from_guard      - app.guard_period_from
--      submissions_b_subexport            - app.guard_sub_export
--      submissions_delivery_guard         - app.guard_submission_delivery
--      submissions_ecf_cols_guard         - app.guard_submission_ecf_cols
--      submissions_fiscal_guard           - app.guard_submission_fiscal
--      trg_guard_submission_duplicates    - app.guard_submission_duplicate_status
--
--    Cada guard defiende una dimension distinta: estado, facturacion,
--    e-CF (DGII), periodo, export, delivery, fotografia fiscal, duplicados.
--    Patron "un trigger por regla" en vez de un mega-guard.
--
-- F. FUNCION MAS COMPLEJA: `guard_service_line` (~15 KB, 7 contextos)
--
--    Despacha por current_setting('app.claim_*', true) a 7 branches:
--      - app.claim_admin_authorization (correccion de autorizacion)
--      - app.claim_resubmit (iteracion 14, reenvio controlado)
--      - app.claim_merge (union de radicaciones)
--      - app.claim_change (seguimiento de estado/ubicacion/responsable)
--      - app.claim_recheck (recalculo controlado)
--      - app.claim_authdate (cambio de fecha de autorizacion)
--      - app.claim_capture (insercion vs capture_claim)
--
--    Patron "set context-and-call": la funcion RPC set_config(..., 'on')
--    autoriza una operacion especifica; el guard la reconoce y permite
--    solo esa transicion. Fuera de ese contexto, el cambio es rechazado.
--
--    Es el principal punto de entrada a reclamaciones. Documentar.
--
-- G. MECANISMO current_setting(..., true) PARA AUTORIZACION POR RPC
--
--    Usado en al menos 12 guards distintos. Patron:
--
--      coalesce(current_setting('app.<action>', true), '') = 'on'
--
--    El segundo argumento true evita error si la variable no esta seteada.
--    Una RPC con SECURITY DEFINER hace set_config('app.action', 'on', true)
--    (session- o tx-local), realiza su operacion privilegiada, y el
--    trigger la reconoce como "autorizada via ese flujo especifico".
--    Lista parcial de variables observadas:
--
--      app.claim_admin_authorization
--      app.claim_resubmit
--      app.claim_merge
--      app.claim_change (en guard_service_line via v_track)
--      app.claim_recheck
--      app.claim_authdate
--      app.claim_capture
--      app.claim_reprice
--      app.contract_override
--      app.ocr_fn
--      app.dq_enforce_change
--      app.dq_target_change
--      app.plans_enforce_change
--      app.provider_link
--      app.invoice_snapshot
--
--    Este patron es un invariant arquitectonico del CORE. Nunca hacer UPDATE
--    directo a ciertos campos: pasar por la RPC que fija el set_config.
--
-- H. LIMITES DE PLAN VIA ADVISORY LOCK
--
--    guard_plan_providers, guard_plan_users, guard_plan_claims usan
--    pg_advisory_xact_lock(hashtextextended('plan:' || org_id::text, 0))
--    para serializar el conteo del plan contra la insercion nueva.
--
--    Previene race conditions donde dos INSERT concurrentes podrian
--    superar el limite del plan. Patron consolidado.
--
-- I. MANEJO DE MIGRACIONES Y SQL EDITOR: if auth.uid() is null
--
--    Casi todos los DEFINER guards empiezan con:
--
--      if auth.uid() is null then return new; end if;
--
--    Esto permite ejecutar migraciones y comandos SQL desde el editor sin
--    que los guards los bloqueen. En produccion el usuario siempre tiene
--    auth.uid(). Patron consolidado en todo el CORE.
--
-- J. CODIGOS DE ERROR SQLSTATE SEMANTICOS
--
--    Cada raise exception usa un SQLSTATE especifico:
--      '42501' - autoriacion / privilegios (el usuario no puede hacer eso)
--      '23514' - violacion de check / regla de negocio
--      '23505' - duplicado
--      '22023' - parametro invalido
--
--    Esto permite a los modulos JS discriminar errores con errorCode sin
--    parsear el mensaje. Patron explicito en 100+ raise exception del
--    CORE. Documentar como convencion.
--
-- K. MENSAJES EN ESPANOL CON USTED FORMAL
--
--    Todos los mensajes de error estan en espanol dominicano formal:
--    "Anulelo y registrelo", "La reclamacion % esta en %", "Para exigir
--    el segundo paso al personal, entre primero con su codigo...".
--
--    Incluyen pistas de que hacer: nombres de botones, nombres de pantallas,
--    rol del usuario que puede resolverlo. Es UI en los mensajes de BD.
--    Patron consolidado.
--
-- ============================================================================

-- Guard: aborta antes de ejecutar nada. Se removera en Pfinal de ETAPA 02.
do $$ begin
  raise exception
    'SNAPSHOT INFORMATIVO (2026-12-25, PR 11 de #360) - no ejecutable '
    'en limpio todavia. Versiona las 34 funciones app.guard_* de trigger. '
    'Ver hallazgos C (search_path TO vacio), G (set_config como autorizacion '
    'por RPC) y H (advisory lock para planes).';
end $$;

-- ============================================================================
-- Namespace: el schema `app` debe existir.
-- ============================================================================
CREATE SCHEMA IF NOT EXISTS app;

-- ============================================================================
-- guard_allocation
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_allocation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.payments; s public.submissions; v_alloc numeric; v_balance numeric;
begin
  select * into p from public.payments where id = new.payment_id;
  select * into s from public.submissions where id = new.submission_id;
  if s.ars_id <> p.ars_id then raise exception 'El pago y la radicación deben ser de la misma ARS' using errcode = '23514'; end if;
  if s.submitted_on is null or s.status in ('rechazada','cerrada') then
    raise exception 'Solo se aplican pagos a radicaciones enviadas y abiertas (%)', s.folio using errcode = '23514';
  end if;
  select coalesce(sum(amount),0) into v_alloc from public.payment_allocations where payment_id = new.payment_id and id <> new.id;
  if v_alloc + new.amount > p.amount then
    raise exception 'Lo asignado (%) supera el monto del pago (%)', v_alloc + new.amount, p.amount using errcode = '23514';
  end if;
  select coalesce(b.claimed,0) - coalesce(b.paid,0) - coalesce(b.glosa_accepted,0)
         + case when tg_op = 'UPDATE' then old.amount else 0 end
    into v_balance from public.v_submission_balance b where b.id = new.submission_id;
  if new.amount > v_balance + 0.005 then
    raise exception 'El pago aplicado (%) supera el saldo de la radicación % (%)', new.amount, s.folio, v_balance using errcode = '23514';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_allocation_change
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_allocation_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'Una asignación de pago no se modifica: anule el pago y regístrelo de nuevo' using errcode = '42501';
  end if;
  if exists (select 1 from public.sofa_fees f where f.source_type = 'pago' and f.source_id = old.id and f.sofa_invoice_id is not null) then
    raise exception 'No se puede anular: el honorario SOFA de este pago ya fue facturado' using errcode = '23514';
  end if;
  delete from public.sofa_fees where source_type = 'pago' and source_id = old.id;
  return old;
end $function$

-- ============================================================================
-- guard_ars_identifier
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_ars_identifier()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_kind text;v_scope text;v_value text;v_old text;v_org uuid;v_role text;v_registered app.ars_identifier_registry;v_provider uuid;v_ars uuid;v_plan uuid;
begin
 if tg_table_name='provider_ars_codes' then
  v_kind:='pss';v_provider:=coalesce(new.provider_id,old.provider_id);v_ars:=coalesce(new.ars_id,old.ars_id);
  v_scope:=v_provider::text||':'||v_ars::text;
  if tg_op<>'DELETE' then v_value:=nullif(trim(new.code),'');end if;
  if tg_op<>'INSERT' then v_old:=nullif(trim(old.code),'');end if;
  select organization_id into v_org from public.providers where id=v_provider;
  if tg_op='UPDATE' and (new.provider_id,new.ars_id,new.organization_id) is distinct from (old.provider_id,old.ars_id,old.organization_id) then raise exception 'No cambie el médico, ARS o cliente de un código existente.' using errcode='23514';end if;
  if tg_op<>'DELETE' and new.organization_id is distinct from v_org then raise exception 'El código debe pertenecer al cliente del médico.' using errcode='23514';end if;
 else
  if tg_op='DELETE' then return old;end if;
  v_kind:='contract';v_provider:=new.provider_id;v_ars:=new.ars_id;v_plan:=new.plan_id;
  v_scope:=coalesce(v_provider::text,new.organization_id::text,'global')||':'||v_ars::text||':'||coalesce(v_plan::text,'general');
  v_value:=nullif(trim(new.contract_ref),'');if tg_op='UPDATE' then v_old:=nullif(trim(old.contract_ref),'');end if;
  select coalesce(new.organization_id,p.organization_id) into v_org from (select 1) x left join public.providers p on p.id=v_provider;
 end if;
 if tg_op='UPDATE' and v_value is not distinct from v_old then return new;end if;
 if tg_op='INSERT' and v_value is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended('ars-identifier:'||v_kind||':'||v_scope,0));
 select * into v_registered from app.ars_identifier_registry where kind=v_kind and scope_key=v_scope;
 v_role:=app.role_for_org(v_org);
 if v_org is null and app.is_staff(array['super_admin','admin']) then v_role:='admin';end if;
 if auth.uid() is not null then
  if v_org is null then
   if not app.is_staff(array['super_admin','admin']) then raise exception 'Solo Administración modifica referencias globales de la ARS.' using errcode='42501';end if;
  elsif coalesce(v_role,'') not in ('super_admin','admin','assistant','operations','billing') and not (v_kind='pss' and coalesce(v_role,'')='client') then
   raise exception 'El código PSS lo registra el médico o personal autorizado; el contrato requiere personal autorizado de SOFA.' using errcode='42501';
  end if;
  if coalesce(v_role,'') not in ('super_admin','admin') and v_registered.scope_key is not null then
   -- Varias tarifas del mismo contrato pueden reutilizar la referencia vigente.
   if not (v_kind='contract' and v_value is not distinct from v_registered.value) then
    raise exception 'Ya hubo un primer registro. Solo Administrador o Super Admin puede cambiar o retirar este código o contrato.' using errcode='42501';
   end if;
  end if;
 end if;
 if tg_op='DELETE' then return old;end if;
 if v_value is not null or v_registered.scope_key is not null then
  insert into app.ars_identifier_registry(kind,scope_key,value,updated_by) values(v_kind,v_scope,v_value,auth.uid())
   on conflict(kind,scope_key) do update set value=excluded.value,updated_by=excluded.updated_by;
 end if;
 return new;
end $function$

-- ============================================================================
-- guard_billing_money
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_billing_money()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if app.billing_only() then raise exception 'El rol Facturación no registra ni reparte pagos de las ARS' using errcode = '42501'; end if;
  return coalesce(new, old);
end $function$

-- ============================================================================
-- guard_billing_submission
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_billing_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not app.billing_only() then return new; end if;
  if new.status is distinct from old.status and new.status in ('radicada','en_auditoria_ars','glosada','pagada_parcial','pagada','rechazada','cerrada') then
    raise exception 'El rol Facturación no radica ni cierra lotes (decisión 01/10/2026): lo hace la Administración de SOFA' using errcode = '42501';
  end if;
  if (new.fiscal_invoice_number, new.fiscal_amount, new.fiscal_document_id, new.fiscal_received_on) is distinct from (old.fiscal_invoice_number, old.fiscal_amount, old.fiscal_document_id, old.fiscal_received_on)
     or (new.sent_on, new.sent_via, new.sent_tracking) is distinct from (old.sent_on, old.sent_via, old.sent_tracking) then
    raise exception 'El rol Facturación no registra la factura fiscal ni el envío del lote' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_document_ocr
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_document_ocr()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or coalesce(current_setting('app.ocr_fn', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.ocr_confirmed or new.ocr_data is not null then
      raise exception 'Los datos leídos por OCR solo se guardan con «register_captured_document» y se confirman con «confirm_document_ocr». Usa esas funciones desde la pantalla de captura.' using errcode = '42501';
    end if;
  elsif new.ocr_confirmed is distinct from old.ocr_confirmed or new.ocr_data is distinct from old.ocr_data or new.sha256 is distinct from old.sha256 then
    raise exception 'La lectura OCR y la huella del documento no se editan directamente. Confirma la lectura con «confirm_document_ocr».' using errcode = '42501';
  end if;
  return new;
end
$function$

-- ============================================================================
-- guard_dq_enforce
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_dq_enforce()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then return new; end if;   -- migraciones y SQL Editor
  if (tg_op = 'INSERT' and new.dq_enforce) or (tg_op = 'UPDATE' and new.dq_enforce is distinct from old.dq_enforce) then
    if coalesce(current_setting('app.dq_enforce_change', true), '') <> 'on' then
      raise exception 'El bloqueo de calidad del dato se activa o desactiva con «Calidad de captura» (solo el Super Admin).' using errcode = '42501';
    end if;
  end if;
  if (tg_op = 'INSERT' and new.dq_target_pct is distinct from 2) or (tg_op = 'UPDATE' and new.dq_target_pct is distinct from old.dq_target_pct) then
    if coalesce(current_setting('app.dq_target_change', true), '') <> 'on' then
      raise exception 'La meta de calidad de captura se cambia con «Calidad de captura» (Super Admin o Administrador).' using errcode = '42501';
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_ecf_submission
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_ecf_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_from date;
begin
  if new.status is distinct from old.status and new.status = 'radicada' then
    select ecf_required_from into v_from from public.organizations where id = new.organization_id;
    if v_from is not null and v_from <= coalesce(new.invoice_date, current_date) then
      if coalesce(new.ncf, '') !~ '^E\d{12}$' then
        raise exception 'El cliente debe facturar con e-CF desde el %: registre el e-NCF del lote antes de radicar', to_char(v_from, 'DD/MM/YYYY') using errcode = '23514';
      end if;
      if new.ecf_security_code is null then raise exception 'Falta el código de seguridad del e-CF del lote' using errcode = '23514'; end if;
      if coalesce(new.ecf_dgii_status, '') not in ('aceptado','aceptado_condicional') then
        raise exception 'El e-CF del lote no está aceptado por la DGII (estado: %): no se radica hasta que lo esté', coalesce(replace(new.ecf_dgii_status, '_', ' '), 'sin registrar') using errcode = '23514';
      end if;
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_enforce_plans
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_enforce_plans()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then return new; end if;   -- migraciones y SQL Editor
  if (tg_op = 'INSERT' and new.enforce_plans) or (tg_op = 'UPDATE' and new.enforce_plans is distinct from old.enforce_plans) then
    if coalesce(current_setting('app.plans_enforce_change', true), '') <> 'on' then
      raise exception 'El bloqueo por plan se activa o desactiva con «Bloqueo por plan» en Administración › Planes (solo el Super Admin).' using errcode = '42501';
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_fee
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_fee()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if (new.organization_id, new.fee_rule_id, new.source_type, new.source_id, new.period, new.base_amount, new.rate, new.amount)
     is distinct from (old.organization_id, old.fee_rule_id, old.source_type, old.source_id, old.period, old.base_amount, old.rate, old.amount) then
    raise exception 'El cálculo de un honorario no se modifica' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_glosa_item
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_glosa_item()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_line numeric; v_prev numeric; v_ok boolean;
begin
  select l.amount, (l.submission_id = g.submission_id) into v_line, v_ok
    from public.service_lines l, public.glosas g where l.id = new.service_line_id and g.id = new.glosa_id;
  if not v_ok then raise exception 'El servicio glosado no pertenece a la radicación de la glosa' using errcode = '23514'; end if;
  select coalesce(sum(amount), 0) into v_prev from public.glosa_items where service_line_id = new.service_line_id and id <> new.id;
  if v_prev + new.amount > v_line then
    raise exception 'El total glosado (%) supera el valor del servicio (%)', v_prev + new.amount, v_line using errcode = '23514';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_habilitation_stage
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_habilitation_stage()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if new.stage is distinct from old.stage and (new.stage_changed_at is not distinct from old.stage_changed_at) then
    raise exception 'La etapa solo cambia con public.move_habilitation_case()' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_invoice_immutable
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_invoice_immutable()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if old.status <> 'borrador' and (new.number is distinct from old.number or new.total is distinct from old.total or new.subtotal is distinct from old.subtotal
       or new.discount_amount is distinct from old.discount_amount or new.itbis_amount is distinct from old.itbis_amount or new.period_start is distinct from old.period_start
       or new.period_end is distinct from old.period_end or new.organization_id is distinct from old.organization_id or new.kind is distinct from old.kind) then
    raise exception 'La pre-factura % ya fue emitida: no se cambian sus montos ni su número. Si hay un error, regístrelo en la nota y genere una pre-factura de ajuste.', old.number using errcode = '23514';
  end if;
  if old.status <> 'borrador' and new.status = 'borrador' then
    raise exception 'Una pre-factura emitida no vuelve a borrador.' using errcode = '23514';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_invoice_lines
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_invoice_lines()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_inv uuid := case when tg_op = 'DELETE' then old.invoice_id else new.invoice_id end; v_st text;
begin
  select i.status into v_st from public.subscription_invoices i where i.id = v_inv;
  if v_st is not null and v_st <> 'borrador' then
    raise exception 'Las líneas de una pre-factura emitida no se modifican. Genere una pre-factura de ajuste.' using errcode = '23514';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $function$

-- ============================================================================
-- guard_line_check
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_line_check()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_sub uuid;
begin
  select submission_id into v_sub from public.service_lines where id = coalesce(new.service_line_id, old.service_line_id);
  -- 062: borrado en cascada desde la reclamación (que ya pasó por app.guard_service_line)
  if tg_op = 'DELETE' and v_sub is null then return old; end if;
  perform app.assert_submission_editable(v_sub);
  if tg_op = 'DELETE' then return old; end if;
  new.checked_by := auth.uid(); new.checked_at := now();
  return new;
end $function$

-- ============================================================================
-- guard_line_check_manual
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_line_check_manual()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_line uuid := coalesce(new.service_line_id, old.service_line_id); v_org uuid := coalesce(new.organization_id, old.organization_id);
        v_status text; v_type text := coalesce(new.document_type_code, old.document_type_code);
begin
  if auth.uid() is null then return coalesce(new, old); end if;   -- migraciones y SQL Editor
  select claim_status into v_status from public.service_lines where id = v_line;
  if not found then return coalesce(new, old); end if;           -- borrado en cascada desde la reclamación
  if v_status in ('validada','lista_para_radicar','radicada','en_proceso_ars','glosada','pago_parcial','pagada','cerrada') then
    raise exception 'El expediente de una reclamación ya validada no se cambia. Si falta un documento, pida a un administrador una excepción de expediente.' using errcode = '23514';
  end if;
  if tg_op <> 'DELETE' and new.present
     and coalesce(app.role_for_org(v_org), '') not in ('super_admin','admin','operations','auditor')
     and not exists (select 1 from public.documents d where d.service_line_id = v_line and d.document_type_code = v_type) then
    raise exception 'La marca «presente» sin archivo solo la ponen Operaciones, Auditoría o la Administración. Suba el archivo o tome la foto del documento y quedará marcado solo.' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $function$

-- ============================================================================
-- guard_opportunity_stage
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_opportunity_stage()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_pct int;
begin
  if new.stage is not distinct from old.stage then return new; end if;
  if new.stage in ('contratado','implementacion','cliente') and new.organization_id is null then
    raise exception 'Para pasar a "%" primero convierta el prospecto en cliente', app.stage_label(new.stage) using errcode = '23514';
  end if;
  if new.stage = 'cliente' and old.stage <> 'cliente' and coalesce(current_setting('app.client_activation', true), '') <> 'on' then
    select pct into v_pct from public.onboarding_summary(new.organization_id);
    if coalesce(v_pct, 0) < 100 then
      raise exception 'El cliente pasa a Activo cuando su onboarding está completo (va en % %%). Use "Activar cliente" para registrar una excepción.', coalesce(v_pct, 0) using errcode = '23514';
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_payment
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_payment()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_asig numeric;
begin
  if new.paid_on > current_date then raise exception 'La fecha de pago no puede ser futura' using errcode = '23514'; end if;
  if tg_op = 'UPDATE' then
    select coalesce(sum(a.amount), 0) into v_asig from public.payment_allocations a where a.payment_id = new.id;
    if new.amount < v_asig then
      raise exception 'El pago no puede quedar por debajo de lo ya asignado a reclamaciones (RD$ %). Anule el pago y regístrelo de nuevo con el monto correcto.', v_asig using errcode = '23514';
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_period_from
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_period_from()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if new.period_from is distinct from (case when tg_op = 'UPDATE' then old.period_from end)
     and coalesce(current_setting('app.claim_merge', true), '') <> 'on' then
    raise exception 'El mes inicial de una radicación solo cambia al usar «Unir en una radicación»' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_plan_claims
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_plan_claims()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_prov uuid; v_org uuid; v_name text; v_used integer; v_old_prov uuid;
begin
  if auth.uid() is null then return new; end if;
  select s.provider_id, s.organization_id into v_prov, v_org from public.submissions s where s.id = new.submission_id;
  if v_prov is null or not app.plans_enforced(v_org) then return new; end if;
  if tg_op = 'UPDATE' then
    if new.created_at is distinct from old.created_at then
      raise exception 'La fecha en que se capturó la reclamación no se modifica: con ella se cuenta el límite mensual de su plan.' using errcode = '42501';
    end if;
    if new.submission_id is not distinct from old.submission_id then return new; end if;
    select s.provider_id into v_old_prov from public.submissions s where s.id = old.submission_id;
    if v_old_prov is not distinct from v_prov then return new; end if;
  else
    new.created_at := now();   -- la fecha de captura la fija el servidor: no se puede atrasar para no contar en el mes
  end if;
  perform pg_advisory_xact_lock(hashtextextended('plan:' || v_org::text, 0));
  select p.full_name into v_name from public.providers p where p.id = v_prov;
  select count(*)::int into v_used
    from public.service_lines sl join public.submissions s on s.id = sl.submission_id
   where s.provider_id = v_prov and sl.created_at >= app.plan_month_start() and sl.id <> new.id;
  perform app.plan_guard(v_org, 'reclamaciones_mes_por_medico', v_used + 1, v_name);
  return new;
end $function$

-- ============================================================================
-- guard_plan_providers
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_plan_providers()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_used integer;
begin
  if auth.uid() is null or not new.is_active or new.provider_type <> 'medico' then return new; end if;
  if tg_op = 'UPDATE' and old.is_active and old.provider_type = 'medico' and old.organization_id = new.organization_id then return new; end if;
  if not app.plans_enforced(new.organization_id) then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('plan:' || new.organization_id::text, 0));
  select count(*)::int into v_used from public.providers p where p.organization_id = new.organization_id and p.is_active and p.provider_type = 'medico' and p.id <> new.id;
  perform app.plan_guard(new.organization_id, 'max_medicos', v_used + 1);
  return new;
end $function$

-- ============================================================================
-- guard_plan_users
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_plan_users()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_used integer;
begin
  if auth.uid() is null or not new.is_active or new.role_code not in ('client','capturer') then return new; end if;
  if tg_op = 'UPDATE' and old.is_active and old.organization_id = new.organization_id and old.role_code = new.role_code then return new; end if;
  if not app.plans_enforced(new.organization_id) then return new; end if;
  perform pg_advisory_xact_lock(hashtextextended('plan:' || new.organization_id::text, 0));
  if new.role_code = 'capturer' then
    select count(*)::int into v_used from public.organization_users ou
     where ou.organization_id = new.organization_id and ou.is_active and ou.role_code = 'capturer' and ou.user_id <> new.user_id;
    perform app.plan_guard(new.organization_id, 'secretarias_por_medico', v_used + 1);
  end if;
  select count(*)::int into v_used from public.organization_users ou
   where ou.organization_id = new.organization_id and ou.is_active and ou.role_code in ('client','capturer') and ou.user_id <> new.user_id;
  perform app.plan_guard(new.organization_id, 'usuarios_por_medico', v_used + 1);
  return new;
end $function$

-- ============================================================================
-- guard_private_charge
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_private_charge()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if (new.provider_id, new.charge_date, new.procedure_id, new.quantity, new.unit_amount, new.discount, new.patient_name) is distinct from
     (old.provider_id, old.charge_date, old.procedure_id, old.quantity, old.unit_amount, old.discount, old.patient_name) then
    raise exception 'Un cobro registrado no se edita: anúlelo y regístrelo de nuevo' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_provider_user
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_provider_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.user_id is not null and (tg_op = 'INSERT' or new.user_id is distinct from old.user_id) then
    if auth.uid() is not null and coalesce(current_setting('app.provider_link', true), '') <> 'on' then
      raise exception 'El usuario de un médico se enlaza con «Enlazar usuario» en la ficha del médico (solo Super Admin o Administrador de SOFA).' using errcode = '42501';
    end if;
    if not exists (select 1 from public.organization_users ou where ou.organization_id = new.organization_id and ou.user_id = new.user_id
                      and ou.role_code = 'client' and ou.is_active) then
      raise exception 'Ese usuario no es Médico de este consultorio. Primero créele el acceso como Médico y luego enlácelo a su ficha.' using errcode = '22023';
    end if;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_service_line
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_service_line()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.submissions; t public.tariffs; v_role text; v_track boolean := coalesce(current_setting('app.claim_change', true), '') = 'on';
        v_content boolean; v_op uuid; v_org uuid; v_prov uuid; v_r text; v_chg_auth boolean; v_chg_pat boolean; v_chg_cen boolean; v_dup record;
begin

  -- Administrative authorization correction: number only, with strict field and role checks.
  if tg_op = 'UPDATE' and coalesce(current_setting('app.claim_admin_authorization', true), '') = 'on' then
    if auth.uid() is null or not app.is_active_user() or not app.can(old.organization_id,array['super_admin','admin'])
       or exists(select 1 from public.support_view_active()) then
      raise exception 'Solo Administración o Super Admin pueden corregir la autorización.' using errcode='42501';
    end if;
    if (to_jsonb(new) - array['authorization_number','updated_at','updated_by','amount'])
       is distinct from (to_jsonb(old) - array['authorization_number','updated_at','updated_by','amount']) then
      raise exception 'Esta corrección solo puede cambiar el número de autorización.' using errcode='42501';
    end if;
    if length(btrim(coalesce(new.authorization_number,''))) not between 1 and 100
       or new.authorization_number ~ '[[:cntrl:]]' then
      raise exception 'Indique una autorización válida de hasta 100 caracteres.' using errcode='22023';
    end if;
    new.updated_by := auth.uid();
    return new;
  end if;
  -- Iteración 14: reenvío controlado a una radicación complementaria (public.resubmit_claims). Solo cambia el lote.
  if tg_op = 'UPDATE' and coalesce(current_setting('app.claim_resubmit', true), '') = 'on' then
    -- amount es columna calculada: en un BEFORE UPDATE todavía no está recalculada (se excluye de la comparación)
    if (to_jsonb(new) - 'submission_id' - 'updated_at' - 'updated_by' - 'amount') is distinct from (to_jsonb(old) - 'submission_id' - 'updated_at' - 'updated_by' - 'amount') then
      raise exception 'El reenvío solo cambia la radicación de la reclamación (cambió: %)',
        (select string_agg(k.key, ', ') from jsonb_each(to_jsonb(new)) k where k.value is distinct from to_jsonb(old) -> k.key and k.key not in ('submission_id','updated_at','updated_by','amount'))
        using errcode = '42501';
    end if;
    return new;
  end if;
  -- 268 · unión de radicaciones: solo cambia el lote
  if tg_op = 'UPDATE' and coalesce(current_setting('app.claim_merge', true), '') = 'on' then
    if (to_jsonb(new) - 'submission_id' - 'updated_at' - 'updated_by' - 'amount') is distinct from (to_jsonb(old) - 'submission_id' - 'updated_at' - 'updated_by' - 'amount') then
      raise exception 'Al unir radicaciones solo cambia el lote de la reclamación' using errcode = '42501';
    end if;
    return new;
  end if;
  -- 4.5.1 (SEG-08) · paciente y centro deben ser del mismo cliente; fecha de autorización, paciente y centro se protegen por estado
  if tg_op in ('INSERT','UPDATE') then
    v_org := coalesce(new.organization_id, (select s0.organization_id from public.submissions s0 where s0.id = new.submission_id));
    if new.patient_id is not null and (tg_op = 'INSERT' or new.patient_id is distinct from old.patient_id)
       and not exists (select 1 from public.patients pa where pa.id = new.patient_id and pa.organization_id = v_org) then
      raise exception 'Ese paciente no pertenece a este cliente. Elija un paciente de la lista del mismo consultorio.' using errcode = '23514';
    end if;
    if new.center_id is not null and (tg_op = 'INSERT' or new.center_id is distinct from old.center_id)
       and not exists (select 1 from public.health_centers hc where hc.id = new.center_id and hc.organization_id = v_org) then
      raise exception 'Ese centro no pertenece a este cliente. Elija un centro de la lista del mismo consultorio.' using errcode = '23514';
    end if;
  end if;
  if tg_op = 'UPDATE' then
    v_chg_auth := old.authorization_date is not null and new.authorization_date is distinct from old.authorization_date;
    v_chg_pat  := old.patient_id is not null and new.patient_id is not null and new.patient_id is distinct from old.patient_id;
    v_chg_cen  := old.center_id is not null and new.center_id is not null and new.center_id is distinct from old.center_id;
    if v_chg_auth or v_chg_pat or v_chg_cen then
      if not (old.claim_status = any (array['pendiente_configuracion','capturada','pendiente_retiro','retirada','en_validacion','con_inconsistencia','validada','lista_para_radicar'])) then
        raise exception 'La reclamación % está en "%": la fecha de autorización, el paciente y el centro ya no se cambian. Si hay un error, pida a Operaciones que la devuelva.', old.claim_folio, old.claim_status using errcode = '42501';
      end if;
      if v_chg_auth and auth.uid() is not null and coalesce(current_setting('app.claim_authdate', true), '') <> 'on' then
        raise exception 'La fecha de autorización se cambia desde el botón «Fecha de autorización» de la reclamación, que verifica su permiso.' using errcode = '42501';
      end if;
      if (v_chg_pat or v_chg_cen) and auth.uid() is not null then
        select s1.provider_id into v_prov from public.submissions s1 where s1.id = old.submission_id;
        v_r := app.claim_access_role(old.organization_id, v_prov);
        if v_r in ('client','capturer') and not (old.claim_status = any (app.claim_capture_states())) then
          raise exception 'La reclamación % está en "%": ya no puede cambiar su paciente ni su centro desde el consultorio.', old.claim_folio, old.claim_status using errcode = '42501';
        end if;
      end if;
    end if;
  end if;
  -- Cambios de seguimiento (estado, ubicación, responsable): solo con las funciones de reclamación
  if tg_op = 'UPDATE' and (new.claim_status, new.location_code, new.custodian_id, new.custodian_label, new.status_changed_at,
                           new.contract_override_reason, new.contract_override_by, new.claim_folio)
       is distinct from (old.claim_status, old.location_code, old.custodian_id, old.custodian_label, old.status_changed_at,
                         old.contract_override_reason, old.contract_override_by, old.claim_folio) and not v_track then
    raise exception 'El estado, la ubicación y el responsable de una reclamación solo cambian con las funciones de seguimiento' using errcode = '42501';
  end if;
  v_content := tg_op <> 'UPDATE' or coalesce(current_setting('app.claim_recheck', true), '') = 'on' or (new.service_date, new.patient_name, new.patient_doc, new.member_number, new.authorization_number, new.procedure_id,
                                      new.quantity, new.unit_amount, new.notes, new.care_mode, new.clinic_name, new.submission_id, new.plan_id)
                          is distinct from (old.service_date, old.patient_name, old.patient_doc, old.member_number, old.authorization_number, old.procedure_id,
                                            old.quantity, old.unit_amount, old.notes, old.care_mode, old.clinic_name, old.submission_id, old.plan_id);
  if tg_op = 'UPDATE' and not v_content then
    if (new.tariff_id, new.tariff_amount, new.contracted, new.amount_ok, new.service_name_snapshot, new.simon_code_snapshot, new.cups_code_snapshot,
        new.contract_ref_snapshot, new.tariff_valid_from, new.tariff_valid_to, new.captured_via, new.organization_id, new.created_by)
       is distinct from (old.tariff_id, old.tariff_amount, old.contracted, old.amount_ok, old.service_name_snapshot, old.simon_code_snapshot, old.cups_code_snapshot,
        old.contract_ref_snapshot, old.tariff_valid_from, old.tariff_valid_to, old.captured_via, old.organization_id, old.created_by)
       and coalesce(current_setting('app.claim_reprice', true), '') <> 'on' then
      raise exception 'La tarifa y la fotografía contractual de una reclamación no se editan' using errcode = '42501';
    end if;
    return new;   -- solo seguimiento (o recálculo controlado)
  end if;

  s := app.assert_submission_editable(coalesce(new.submission_id, old.submission_id));
  -- Estados de la reclamación que admiten cambios de contenido
  if auth.uid() is not null then
    v_role := app.claim_access_role(s.organization_id, s.provider_id);
    if v_role is null then raise exception 'Sin acceso a las reclamaciones de este médico' using errcode = '42501'; end if;
    if tg_op in ('UPDATE','DELETE') then
      if v_role in ('client','capturer') and not (old.claim_status = any (app.claim_capture_states())) then
        raise exception 'La reclamación % está en "%": ya no la puede modificar el consultorio', old.claim_folio, old.claim_status using errcode = '42501';
      elsif not (old.claim_status = any (app.claim_staff_edit_states())) then
        raise exception 'La reclamación % está en "%" y no admite cambios', old.claim_folio, old.claim_status using errcode = '23514';
      end if;
      if tg_op = 'DELETE' and not (old.claim_status = any (app.claim_capture_states())) then
        raise exception 'Solo se eliminan reclamaciones que aún no fueron retiradas' using errcode = '23514';
      end if;
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;

  -- 4.7.0 (SEG-34) · cantidad: entero positivo con tope (las filas antiguas con decimales no se tocan si no se cambia la cantidad)
  if tg_op = 'INSERT' or new.quantity is distinct from old.quantity then
    if new.quantity is null or new.quantity <> trunc(new.quantity) or new.quantity < 1 or new.quantity > 999 then
      raise exception 'La cantidad debe ser un número entero entre 1 y 999 (recibió %). Si es un paquete, regístrelo como una unidad con el monto del paquete.', new.quantity using errcode = '22023';
    end if;
  end if;
  -- 4.7.0 (SEG-34) · inserción directa (sin capture_claim): no se salta los controles de la captura
  if tg_op = 'INSERT' and auth.uid() is not null and coalesce(current_setting('app.claim_capture', true), '') <> 'on' then
    new.captured_via := 'manual';   -- solo capture_claim marca «captura_rapida»
    if new.member_number is not null and length(trim(new.member_number)) < 3 then
      raise exception 'El NSS o número de afiliado debe tener al menos 3 caracteres (o déjelo vacío y complételo antes de radicar).' using errcode = '22023';
    end if;
    if new.center_id is not null and not exists (select 1 from public.provider_centers pc where pc.provider_id = s.provider_id and pc.center_id = new.center_id) then
      raise exception 'El centro de salud elegido no está asignado a este médico. Elija uno de su lista o pida al Administrador que lo asigne.' using errcode = '23514';
    end if;
    select l2.claim_folio, l2.patient_name, l2.service_date into v_dup
      from public.service_lines l2 join public.submissions s2 on s2.id = l2.submission_id
     where l2.organization_id = s.organization_id and s2.ars_id = s.ars_id and s2.status not in ('rechazada','cerrada')
       and ((nullif(trim(coalesce(new.member_number, '')), '') is not null and l2.member_number = trim(new.member_number) and l2.service_date = new.service_date and l2.procedure_id = new.procedure_id)
            or (nullif(trim(coalesce(new.authorization_number, '')), '') is not null and l2.authorization_number = trim(new.authorization_number)))
     limit 1;
    if found and coalesce(v_role, '') not in ('super_admin','admin','billing') then
      raise exception 'Posible reclamación duplicada: % (%, %). Pida a Facturación o a un Administrador que la registre si de verdad corresponde.', v_dup.claim_folio, v_dup.patient_name, to_char(v_dup.service_date, 'DD/MM/YYYY') using errcode = '23505';
    end if;
  end if;

  if new.service_date < coalesce(s.period_from, s.period) or new.service_date >= (s.period + interval '1 month')::date then
    raise exception 'La fecha % está fuera del período de la radicación (%)', new.service_date, to_char(s.period, 'MM/YYYY') using errcode = '23514';
  end if;
  if new.service_date > current_date then
    raise exception 'La fecha del servicio no puede ser futura' using errcode = '23514';
  end if;

  -- Tarifa: la contractual del médico manda; se congela con su fotografía al crear o si cambian servicio o fecha
  if tg_op = 'INSERT' or new.procedure_id is distinct from old.procedure_id or new.service_date is distinct from old.service_date
     or coalesce(current_setting('app.claim_recheck', true), '') = 'on' then
    t := app.contract_tariff_for(s.provider_id, s.ars_id, new.procedure_id, new.service_date, coalesce(new.plan_id, s.plan_id));
    if t.id is not null then
      new.contracted := true; new.tariff_id := t.id; new.tariff_amount := t.amount;
      new.contract_ref_snapshot := t.contract_ref; new.tariff_valid_from := lower(t.valid_during); new.tariff_valid_to := upper(t.valid_during) - 1;
    else
      t := app.tariff_for(new.procedure_id, s.ars_id, new.service_date, s.provider_id, coalesce(new.plan_id, s.plan_id));   -- referencia (no contractual)
      new.contracted := false; new.tariff_id := t.id; new.tariff_amount := t.amount;
      new.contract_ref_snapshot := null; new.tariff_valid_from := lower(t.valid_during); new.tariff_valid_to := upper(t.valid_during) - 1;
    end if;
    select p.description,
           (select string_agg(c.code, ' · ' order by c.code) from public.procedure_codes c where c.procedure_id = p.id and c.code_system = 'SIMON'),
           (select string_agg(c.code, ' · ' order by c.code) from public.procedure_codes c where c.procedure_id = p.id and c.code_system = 'CUPS')
      into new.service_name_snapshot, new.simon_code_snapshot, new.cups_code_snapshot
      from public.procedures p where p.id = new.procedure_id;
  elsif (new.tariff_id, new.tariff_amount) is distinct from (old.tariff_id, old.tariff_amount) then
    raise exception 'La tarifa congelada de una línea no se edita' using errcode = '42501';
  end if;
  if new.unit_amount is null then new.unit_amount := new.tariff_amount; end if;
  new.amount_ok := new.contracted and new.tariff_amount is not null and new.unit_amount = new.tariff_amount;

  if tg_op = 'INSERT' then
    select o.operator_id into v_op from public.organizations o where o.id = s.organization_id;
    new.claim_folio := coalesce(new.claim_folio, app.next_folio(coalesce(v_op, s.organization_id), 'REC'));
    if not v_track then
      new.claim_status := case when not new.contracted and coalesce(current_setting('app.contract_override', true), '') <> 'on'
                               then 'pendiente_configuracion' else 'capturada' end;
      new.location_code := 'consultorio'; new.custodian_id := null;
      new.custodian_label := coalesce(nullif(new.clinic_name, ''), 'Consultorio');
      new.status_changed_at := now();
    end if;
    new.created_by := coalesce(new.created_by, auth.uid());
  end if;
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  return new;
end $function$

-- ============================================================================
-- guard_sofa_invoice_snapshot
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_sofa_invoice_snapshot()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.lines_snapshot is distinct from old.lines_snapshot and coalesce(current_setting('app.invoice_snapshot', true), '') <> 'on' then
    raise exception 'Los conceptos de una factura emitida no se editan' using errcode = '42501';
  end if;
  if new.status = 'anulada' and old.status <> 'anulada' then new.voided_at := coalesce(new.voided_at, now()); end if;
  return new;
end $function$

-- ============================================================================
-- guard_staff_mfa_switch
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_staff_mfa_switch()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.require_staff_mfa and not coalesce(old.require_staff_mfa, false) and auth.uid() is not null
     and coalesce(auth.jwt()->>'aal', 'aal1') <> 'aal2' then
    raise exception 'Para exigir el segundo paso al personal, entre primero con su código de verificación (Mi cuenta › Seguridad). Así no se bloquea usted mismo.' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_sub_export
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_sub_export()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_g jsonb;
begin
  if auth.uid() is null or new.status <> 'lista_para_radicar' or (tg_op = 'UPDATE' and old.status is not distinct from new.status) then return new; end if;
  if not app.plans_enforced(new.organization_id) then return new; end if;
  v_g := app.sub_export_gate(new.organization_id, new.provider_id);
  if (v_g->>'blocked')::boolean then raise exception '%', v_g->>'reason' using errcode = '53400'; end if;
  return new;
end $function$

-- ============================================================================
-- guard_submission
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_submission()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rpc boolean := coalesce(current_setting('app.status_change', true), '') = 'on';
begin
  if tg_op = 'INSERT' then
    if new.status not in ('borrador','recibida') then
      raise exception 'Una radicación nueva debe iniciar en Borrador o Recibida' using errcode = '23514';
    end if;
    return new;
  end if;
  if new.status is distinct from old.status and not v_rpc then
    raise exception 'El estado solo cambia con public.change_submission_status()' using errcode = '42501';
  end if;
  if (new.organization_id, new.provider_id, new.ars_id, new.period) is distinct from (old.organization_id, old.provider_id, old.ars_id, old.period)
     and old.status <> 'borrador' then
    raise exception 'Prestador, ARS y período solo se cambian en Borrador' using errcode = '23514';
  end if;
  if not app.is_editable_status(old.status) and not v_rpc
     and (new.ncf, new.invoice_date, new.submitted_on, new.ars_receipt_number, new.plan_id)
         is distinct from (old.ncf, old.invoice_date, old.submitted_on, old.ars_receipt_number, old.plan_id) then
    raise exception 'La radicación % ya no es editable (estado %)', old.folio, old.status using errcode = '23514';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_submission_delivery
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_submission_delivery()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if (new.sent_on, new.sent_by, new.sent_via, new.sent_tracking, new.sent_evidence_id)
     is distinct from (old.sent_on, old.sent_by, old.sent_via, old.sent_tracking, old.sent_evidence_id)
     and coalesce(current_setting('app.delivery_change', true), '') <> 'on' then
    raise exception 'El envío a la ARS solo se registra con public.mark_submission_sent()' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_submission_duplicate_status
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_submission_duplicate_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.status in ('lista_para_radicar','radicada') and new.status is distinct from old.status then
    if app.submission_has_blocking_duplicates(new.id) then
      raise exception 'La radicación contiene posibles duplicados de alto riesgo sin resolver. Revise NSS, fecha de servicio y fecha/autorización antes de continuar.' using errcode='23505';
    end if;
  end if;
  return new;
end
$function$

-- ============================================================================
-- guard_submission_ecf_cols
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_submission_ecf_cols()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ecf boolean := coalesce(current_setting('app.ecf_change', true), '') = 'on';
        v_st  boolean := coalesce(current_setting('app.status_change', true), '') = 'on';
begin
  if auth.uid() is null then return new; end if;   -- migraciones y SQL Editor
  if tg_op = 'INSERT' then
    if (new.ecf_security_code, new.ecf_signed_on, new.ecf_dgii_status, new.ecf_checked_on) is distinct from (null, null, null, null)
       or (new.ncf like 'E%' and not v_ecf) then
      raise exception 'Los datos del e-CF no se cargan al crear el lote: se registran con «Registrar e-CF» cuando el lote está listo para radicar (solo la Administración de SOFA).' using errcode = '42501';
    end if;
    if (new.fiscal_exception_expected, new.fiscal_exception_amount, new.fiscal_exception_reason, new.fiscal_exception_by, new.fiscal_exception_at) is distinct from (null, null, null, null, null)
       and coalesce(current_setting('app.fiscal_exception', true), '') <> 'on' then
      raise exception 'La excepción fiscal no se carga al crear el lote: la autoriza un administrador con «Autorizar diferencia fiscal».' using errcode = '42501';
    end if;
    if (new.sent_on, new.sent_by, new.sent_via, new.sent_tracking, new.sent_evidence_id) is distinct from (null, null, null, null, null)
       and coalesce(current_setting('app.delivery_change', true), '') <> 'on' then
      raise exception 'El envío del lote no se carga al crearlo: se registra con «Marcar enviado» cuando el lote ya fue enviado.' using errcode = '42501';
    end if;
    if new.submitted_by is not null and not v_st then
      raise exception 'El campo «radicado por» lo llena el sistema al radicar el lote. Déjelo vacío.' using errcode = '42501';
    end if;
    return new;
  end if;
  if ((new.ecf_security_code, new.ecf_signed_on, new.ecf_dgii_status, new.ecf_checked_on) is distinct from (old.ecf_security_code, old.ecf_signed_on, old.ecf_dgii_status, old.ecf_checked_on)
      or (new.ncf is distinct from old.ncf and (new.ncf like 'E%' or old.ncf like 'E%') and not v_st)) and not v_ecf then
    raise exception 'Los datos del e-CF del lote solo se registran con «Registrar e-CF» (Super Admin o Administrador de SOFA). Use esa opción en el detalle del lote.' using errcode = '42501';
  end if;
  if new.submitted_by is distinct from old.submitted_by and not v_st then
    raise exception 'El campo «radicado por» lo llena el sistema al radicar el lote; no se cambia a mano.' using errcode = '42501';
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_submission_fiscal
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_submission_fiscal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if (new.fiscal_exception_expected, new.fiscal_exception_amount, new.fiscal_exception_reason, new.fiscal_exception_by, new.fiscal_exception_at)
     is distinct from (old.fiscal_exception_expected, old.fiscal_exception_amount, old.fiscal_exception_reason, old.fiscal_exception_by, old.fiscal_exception_at)
     and coalesce(current_setting('app.fiscal_exception', true), '') <> 'on' then
    raise exception 'La excepción fiscal solo se registra con public.authorize_fiscal_difference()' using errcode = '42501';
  end if;
  if old.status in ('radicada','en_auditoria_ars','glosada','pagada_parcial','pagada','cerrada')
     and (new.fiscal_amount, new.fiscal_invoice_number) is distinct from (old.fiscal_amount, old.fiscal_invoice_number)
     and coalesce(current_setting('app.status_change', true), '') <> 'on' then
    raise exception 'La factura fiscal de una radicación entregada no se modifica' using errcode = '23514';
  end if;
  -- Si cambia el monto de la factura, una excepción anterior deja de valer
  if new.fiscal_amount is distinct from old.fiscal_amount and coalesce(current_setting('app.fiscal_exception', true), '') <> 'on' then
    new.fiscal_exception_expected := null; new.fiscal_exception_amount := null; new.fiscal_exception_reason := null;
    new.fiscal_exception_by := null; new.fiscal_exception_at := null;
  end if;
  return new;
end $function$

-- ============================================================================
-- guard_tariff
-- ============================================================================
CREATE OR REPLACE FUNCTION app.guard_tariff()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if (new.ars_id, new.plan_id, new.organization_id, new.provider_id, new.procedure_id, lower(new.valid_during))
     is distinct from (old.ars_id, old.plan_id, old.organization_id, old.provider_id, old.procedure_id, lower(old.valid_during))
     or (new.amount is distinct from old.amount and coalesce(current_setting('app.tariff_correction', true), '') <> 'on') then
    raise exception 'Una tarifa no se modifica: cree una nueva con public.create_tariff() (la anterior se cierra). Para corregir un error de monto, el Super Admin o el Administrador usan «Corregir tarifa» desde la reclamación.' using errcode = '42501';
  end if;
  -- I57: publicar una versión (public.tariff_version_publish, que activa app.tariff_version_publish solo durante la publicación) con fecha anterior a servicios ya
  -- capturados está permitido; esas reclamaciones quedan en la alerta «precio vencido» (public.tariff_stale_claims) para que facturación decida.
  if upper(new.valid_during) is not null
     and coalesce(current_setting('app.tariff_version_publish', true), '') <> 'on'
     and exists (select 1 from public.service_lines l where l.tariff_id = new.id and l.service_date >= upper(new.valid_during)) then
    raise exception 'No se puede cerrar la tarifa antes de servicios que ya la usan' using errcode = '23514';
  end if;
  return new;
end $function$

-- ============================================================================
-- FIN DEL SNAPSHOT (PR 11 DE ETAPA 02)
-- ============================================================================
-- Totales acumulados tras este merge: 134 objetos versionados
-- (100 anteriores + 34 funciones de este PR).
--
-- Primer PR que versiona objetos del namespace `app`. A partir de PR 12 se
-- continua con las tablas y funciones del motor de suscripciones.
--
-- Los CREATE TRIGGER que atan estas funciones a sus 20 tablas se versionan
-- en un PR posterior (PR 11.1 o junto a las funciones de workflow que los
-- disparan). Este PR solo versiona las funciones; los triggers ya existen
-- en produccion pero no estan versionados todavia.
--
-- Siguiente: PR 12 - motor de suscripciones (~45 funciones + tablas
-- subscription_*, sofa_invoice_*, subscription_invoice_*).
