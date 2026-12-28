-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261110233750  name: admin_claim_authorization_correction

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

  if new.service_date < s.period or new.service_date >= (s.period + interval '1 month')::date then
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
end $function$;
create or replace function app.admin_set_claim_authorization(p_line uuid,p_number text,p_reason text,p_expected_number text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare r public.service_lines;v_number text:=btrim(p_number);v_previous text:=current_setting('app.claim_admin_authorization',true);v_updated timestamptz;
begin
 if auth.uid() is null or not app.is_active_user() or exists(select 1 from public.support_view_active()) then
  raise exception 'Inicie sesión con un perfil autorizado y salga del modo soporte.' using errcode='42501';end if;
 select * into r from public.service_lines where id=p_line for update;
 if r.id is null or not app.can(r.organization_id,array['super_admin','admin']) then
  raise exception 'Reclamación no disponible o sin permiso para corregir la autorización.' using errcode='42501';end if;
 if length(coalesce(v_number,'')) not between 1 and 100 or v_number ~ '[[:cntrl:]]' then
  raise exception 'Indique el número de autorización (máximo 100 caracteres).' using errcode='22023';end if;
 if length(btrim(coalesce(p_reason,''))) not between 10 and 1000 then
  raise exception 'Explique el motivo de la corrección (entre 10 y 1000 caracteres).' using errcode='22023';end if;
 if r.authorization_number is distinct from p_expected_number then
  raise exception 'La autorización cambió desde que abrió la ficha. Recargue para revisar el valor actual antes de corregir.' using errcode='40001';end if;
 if r.authorization_number is not distinct from v_number then
  return jsonb_build_object('id',r.id,'authorization_number',r.authorization_number,'updated_at',r.updated_at,'changed',false);end if;
 begin
  perform set_config('app.claim_admin_authorization','on',true);
  update public.service_lines set authorization_number=v_number where id=p_line returning updated_at into v_updated;
  perform set_config('app.claim_admin_authorization',coalesce(v_previous,''),true);
 exception when others then
  perform set_config('app.claim_admin_authorization',coalesce(v_previous,''),true);raise;
 end;
 insert into public.audit_log(user_id,organization_id,table_name,record_id,operation,old_values,new_values)
 values(auth.uid(),r.organization_id,'service_lines',r.id::text,'CORRECCION_AUTORIZACION_ADMIN',
  jsonb_build_object('authorization_number',r.authorization_number),
  jsonb_build_object('authorization_number',v_number,'reason',btrim(p_reason),'claim_status',r.claim_status));
 return jsonb_build_object('id',r.id,'authorization_number',v_number,'updated_at',v_updated,'changed',true);
end $fn$;
revoke all on function app.admin_set_claim_authorization(uuid,text,text,text) from public,anon;
grant execute on function app.admin_set_claim_authorization(uuid,text,text,text) to authenticated;
create or replace function public.admin_set_claim_authorization(p_line uuid,p_number text,p_reason text,p_expected_number text default null)
returns jsonb language sql security invoker set search_path='' as $fn$select app.admin_set_claim_authorization(p_line,p_number,p_reason,p_expected_number);$fn$;
revoke all on function public.admin_set_claim_authorization(uuid,text,text,text) from public,anon;
grant execute on function public.admin_set_claim_authorization(uuid,text,text,text) to authenticated;
