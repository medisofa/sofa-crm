-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261116045014  name: duplicate_exclusion_execute

-- SOFA · 5.41.0 · Duplicados: la exclusión solicitada la ejecuta Administración o Super Admin.
-- Ya aplicado en producción (mcp__Supabase__apply_migration 2026-11-16, duplicate_exclusion_execute).
--
-- Cierra el ciclo que la 5.39.0 dejó abierto: la solicitud de exclusión quedaba «pendiente»
-- y nada la ejecutaba. Ahora:
--   · Operaciones y Facturación SOLICITAN (request_claim_duplicate_exclusion, sin cambios).
--   · Administración y Super Admin EJECUTAN con cancel_duplicate_line, siempre sobre una
--     solicitud pendiente y respetando la reclamación que la solicitud pidió conservar.
--   · La solicitud pasa a «ejecutada», con quién y cuándo.
-- La transacción solo se confirma si la suite app.qa_run_tests_anulacion_blindaje() pasa completa.

alter table app.claim_duplicate_resolution_requests
  add column if not exists executed_by uuid,
  add column if not exists executed_at timestamptz;
alter table app.claim_duplicate_resolution_requests
  drop constraint if exists claim_duplicate_resolution_requests_status_check;
alter table app.claim_duplicate_resolution_requests
  add constraint claim_duplicate_resolution_requests_status_check check (status in ('pendiente','ejecutada'));
create index if not exists claim_duplicate_resolution_requests_org_idx
  on app.claim_duplicate_resolution_requests (organization_id);

create or replace function public.cancel_duplicate_line(p_cancel_id uuid, p_keep_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_cancel_org  uuid;
  v_keep_org    uuid;
  v_cancel_folio text;
  v_keep_folio   text;
  v_cancel_status text;
  v_review_id    bigint;
  v_req_id       uuid;
  v_req_keep     uuid;
  v_req_status   text;
  v_a uuid := least(p_cancel_id, p_keep_id);
  v_b uuid := greatest(p_cancel_id, p_keep_id);
begin
  if auth.uid() is null or not app.is_active_user()
     or exists (select 1 from public.support_view_active()) then
    raise exception 'Inicie sesión con un perfil autorizado y salga del modo soporte.' using errcode = '42501';
  end if;

  select organization_id, claim_folio, claim_status
    into v_cancel_org, v_cancel_folio, v_cancel_status
    from public.service_lines where id = p_cancel_id;

  if v_cancel_org is null then
    raise exception 'La reclamación a anular no existe.' using errcode = '22023';
  end if;

  select organization_id, claim_folio
    into v_keep_org, v_keep_folio
    from public.service_lines where id = p_keep_id;

  if v_keep_org is null then
    raise exception 'La reclamación a conservar no existe.' using errcode = '22023';
  end if;

  if v_cancel_org <> v_keep_org then
    raise exception 'Ambas reclamaciones deben pertenecer a la misma organización.'
      using errcode = '22023';
  end if;

  if not app.can(v_cancel_org, array['super_admin','admin']) then
    raise exception 'Solo Administración o Super Admin pueden ejecutar la exclusión de un duplicado. Registre la solicitud en «Gestionar duplicado» y pida a un Administrador que la ejecute.'
      using errcode = '42501';
  end if;

  select id into v_review_id
    from public.claim_duplicate_reviews
   where line_a = v_a and line_b = v_b
     and decision = 'duplicado_confirmado';

  if v_review_id is null then
    raise exception 'Este par no tiene revisión de "Duplicado confirmado". Revíselo primero antes de anular.'
      using errcode = '22023';
  end if;

  select r.id, r.keep_line, r.status into v_req_id, v_req_keep, v_req_status
    from app.claim_duplicate_resolution_requests r
   where r.line_a = v_a and r.line_b = v_b
   for update;

  if v_req_id is null then
    raise exception 'Este par no tiene una solicitud de exclusión. Regístrela primero en «Gestionar duplicado», indicando cuál reclamación se conserva.'
      using errcode = '22023';
  end if;

  if v_req_status <> 'pendiente' then
    raise exception 'La solicitud de exclusión de este par ya fue ejecutada. Vuelva a comprobar la coincidencia.'
      using errcode = '22023';
  end if;

  if v_req_keep <> p_keep_id then
    raise exception 'Ya hay una solicitud de exclusión para este par que conserva la reclamación % y excluye la %. Anule la % para respetar esa solicitud, o pida a un Administrador que la corrija antes de continuar.',
      v_cancel_folio, v_keep_folio, v_keep_folio using errcode = '22023';
  end if;

  if v_cancel_status in ('anulada_duplicado','cerrada','devuelta') then
    raise exception 'La reclamación % ya está en estado "%". No se puede anular de nuevo.',
      v_cancel_folio, v_cancel_status using errcode = '22023';
  end if;

  if v_cancel_status in ('radicada','pago_parcial') then
    raise exception 'La reclamación % ya fue radicada (estado "%"). Retírela manualmente de la radicación antes de anularla como duplicado.',
      v_cancel_folio, v_cancel_status using errcode = '22023';
  end if;

  -- Activar bypass del trigger guard_service_line para el cambio de estado
  perform set_config('app.claim_change', 'on', true);

  update public.service_lines
     set claim_status    = 'anulada_duplicado',
         status_changed_at = now(),
         updated_by      = auth.uid(),
         updated_at      = now(),
         notes           = coalesce(notes,'') ||
           E'\n[Anulada como duplicado de ' || v_keep_folio || ' el ' ||
           to_char(now(),'DD/MM/YYYY HH24:MI') || ']'
   where id = p_cancel_id;

  perform set_config('app.claim_change', '', true);

  update app.claim_duplicate_resolution_requests
     set status = 'ejecutada', executed_by = auth.uid(), executed_at = now()
   where id = v_req_id;

  insert into public.audit_log(user_id, organization_id, table_name, record_id, operation, new_values)
  values(
    auth.uid(), v_cancel_org, 'service_lines', p_cancel_id::text,
    'ANULACION_DUPLICADO',
    jsonb_build_object(
      'cancel_folio', v_cancel_folio,
      'keep_folio',   v_keep_folio,
      'cancel_id',    p_cancel_id,
      'keep_id',      p_keep_id,
      'review_id',    v_review_id,
      'request_id',   v_req_id
    )
  );

  return jsonb_build_object(
    'ok',           true,
    'canceled_folio', v_cancel_folio,
    'kept_folio',     v_keep_folio,
    'request_id',     v_req_id,
    'message',      'Reclamación ' || v_cancel_folio || ' anulada como duplicado. Se conserva ' || v_keep_folio || '.'
  );
end
$function$;

revoke all on function public.cancel_duplicate_line(uuid, uuid) from public, anon;
grant execute on function public.cancel_duplicate_line(uuid, uuid) to authenticated, service_role;

-- Suite: crea sus datos y los deshace (subtransacción). No deja nada en producción.
create or replace function app.qa_run_tests_anulacion_blindaje()
returns table(prueba text, resultado text, detalle text)
language plpgsql
set search_path = ''
as $suite$
declare
  r_id text[] := '{}'; r_ok boolean[] := '{}'; r_det text[] := '{}';
  v_ok boolean; v_det text; v_n int; v_txt text; v_res jsonb; v_req uuid; v_by uuid;
  u_adm uuid := 'a0000000-0000-0000-0000-000000000233';
  u_bil uuid := 'b0000000-0000-0000-0000-000000000233';
  u_out uuid := 'c0000000-0000-0000-0000-000000000233';
  org_id uuid := 'd0000000-0000-0000-0000-000000000233';
  ars_id uuid := 'e0000000-0000-0000-0000-000000000233';
  sub_id uuid := 'f0000000-0000-0000-0000-000000000233';
  l_a uuid := '10000000-0000-0000-0000-000000000233';
  l_b uuid := '20000000-0000-0000-0000-000000000233';
  l_c uuid := '30000000-0000-0000-0000-000000000233';
  proc_id uuid := '40000000-0000-0000-0000-000000000233';
  prov_id uuid := '50000000-0000-0000-0000-000000000233';
  v_operator uuid := '00000000-0000-4000-8000-000000000001';
  i int; v_fail int := 0;
begin
  select coalesce(c.reloptions::text,'') like '%security_invoker=true%' into v_ok
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
   where n.nspname='public' and c.relname='v_canceled_duplicates';
  r_id := r_id||'BD-01 la vista respeta RLS (security_invoker)'::text; r_ok := r_ok||coalesce(v_ok,false); r_det := r_det||''::text;

  v_ok := not has_function_privilege('anon','public.cancel_duplicate_line(uuid,uuid)','execute');
  r_id := r_id||'BD-02 anon no puede ejecutar cancel_duplicate_line'::text; r_ok := r_ok||v_ok; r_det := r_det||''::text;

  v_ok := has_function_privilege('authenticated','public.cancel_duplicate_line(uuid,uuid)','execute');
  r_id := r_id||'BD-03 authenticated sí puede ejecutarla'::text; r_ok := r_ok||v_ok; r_det := r_det||''::text;

  v_ok := has_table_privilege('authenticated','public.v_canceled_duplicates','select')
      and not has_table_privilege('authenticated','public.v_canceled_duplicates','insert')
      and not has_table_privilege('authenticated','public.v_canceled_duplicates','update')
      and not has_table_privilege('authenticated','public.v_canceled_duplicates','delete')
      and not has_table_privilege('anon','public.v_canceled_duplicates','select');
  r_id := r_id||'BD-04 la vista es de solo lectura y cerrada a anon'::text; r_ok := r_ok||v_ok; r_det := r_det||''::text;

  begin
    insert into auth.users(id,email,role) values
      (u_adm,'qa233_admin@test.local','authenticated'),
      (u_bil,'qa233_billing@test.local','authenticated'),
      (u_out,'qa233_ajeno@test.local','authenticated');
    insert into public.profiles(id,full_name) values
      (u_adm,'QA233 Admin'),(u_bil,'QA233 Facturación'),(u_out,'QA233 Ajeno')
    on conflict(id) do update set full_name=excluded.full_name;
    insert into public.organizations(id,kind,operator_id,legal_name,tax_id)
      values (org_id,'client',v_operator,'QA233 Clínica Test','000000233');
    insert into public.organization_users(organization_id,user_id,role_code,is_active) values
      (v_operator,u_adm,'admin',true),(v_operator,u_bil,'billing',true);
    insert into public.staff_client_access(user_id,client_org_id) values (u_adm,org_id),(u_bil,org_id);
    insert into public.ars(id,code,name) values (ars_id,'qa233','QA233 ARS Test');
    insert into public.procedures(id,description,service_type_code) values (proc_id,'Consulta QA233','consulta');
    insert into public.providers(id,organization_id,full_name) values (prov_id,org_id,'Dr. QA233 Test');
    insert into public.submissions(id,organization_id,provider_id,ars_id,period,status,created_by)
      values (sub_id,org_id,prov_id,ars_id,'2026-10-01','borrador',u_adm);

    perform set_config('request.jwt.claims', json_build_object(
      'sub',u_adm,'role','authenticated','aal','aal2')::text, true);
    perform set_config('request.jwt.claim.sub', u_adm::text, true);

    insert into public.service_lines(id,submission_id,organization_id,claim_folio,
      patient_name,member_number,service_date,authorization_number,procedure_id,quantity,unit_amount,claim_status) values
      (l_a,sub_id,org_id,'REC-QA233-000001','Paciente QA233','099900233','2026-10-15','AUTH233001',proc_id,1,500,'capturada'),
      (l_b,sub_id,org_id,'REC-QA233-000002','Paciente QA233','099900233','2026-10-15','AUTH233001',proc_id,1,500,'capturada'),
      (l_c,sub_id,org_id,'REC-QA233-000003','Paciente QA233','099900233','2026-10-15','AUTH233001',proc_id,1,500,'capturada');

    perform set_config('request.jwt.claims','',true);
    perform set_config('request.jwt.claim.sub','',true);
    perform set_config('app.claim_change','on',true);
    update public.service_lines set claim_status='capturada', notes=null where id in (l_a,l_b,l_c);
    perform set_config('app.claim_change','',true);
    perform set_config('request.jwt.claims', json_build_object(
      'sub',u_adm,'role','authenticated','aal','aal2')::text, true);
    perform set_config('request.jwt.claim.sub', u_adm::text, true);

    insert into public.claim_duplicate_reviews(line_a,line_b,organization_id,decision,reason,reviewed_by,reviewed_at) values
      (l_a,l_b,org_id,'duplicado_confirmado','QA233 par a-b',u_adm,now()),
      (l_a,l_c,org_id,'duplicado_confirmado','QA233 par a-c',u_adm,now());

    -- BD-05: un par confirmado SIN solicitud no se puede anular
    begin
      perform public.cancel_duplicate_line(l_c, l_a);
      v_ok := false; v_det := 'No lanzó error';
    exception when others then
      v_ok := sqlerrm like 'Este par no tiene una solicitud de exclusión%'; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-05 sin solicitud no se anula'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    -- Facturación registra la solicitud por la vía real: conservar A, excluir B.
    perform set_config('request.jwt.claims', json_build_object('sub',u_bil,'role','authenticated','aal','aal2')::text, true);
    perform set_config('request.jwt.claim.sub', u_bil::text, true);
    begin
      v_res := public.request_claim_duplicate_exclusion(l_a, l_b, l_a, 'QA233 se conserva la A por evidencia');
      v_req := (v_res->>'id')::uuid;
      v_ok := v_res->>'status'='pendiente'; v_det := left(v_res::text,160);
    exception when others then v_ok := false; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-06 Facturación puede solicitar la exclusión'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    -- BD-07: Facturación NO puede ejecutar su propia solicitud
    begin
      perform public.cancel_duplicate_line(l_b, l_a);
      v_ok := false; v_det := 'No lanzó error';
    exception when others then
      v_ok := sqlerrm like 'Solo Administración o Super Admin%'; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-07 Facturación no puede ejecutar'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    perform set_config('request.jwt.claims', json_build_object('sub',u_adm,'role','authenticated','aal','aal2')::text, true);
    perform set_config('request.jwt.claim.sub', u_adm::text, true);

    -- BD-08: Admin no puede anular la que la solicitud pidió conservar
    begin
      perform public.cancel_duplicate_line(l_a, l_b);
      v_ok := false; v_det := 'No lanzó error';
    exception when others then
      v_ok := sqlerrm like 'Ya hay una solicitud de exclusión%' and sqlerrm like '%REC-QA233-000001%'; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-08 no deja anular la que la solicitud conserva'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    select claim_status into v_txt from public.service_lines where id=l_a;
    r_id := r_id||'BD-09 tras los bloqueos la reclamación A sigue intacta'::text; r_ok := r_ok||(v_txt='capturada'); r_det := r_det||('estado='||v_txt);

    -- BD-10: Admin ejecuta la solicitud
    begin
      v_res := public.cancel_duplicate_line(l_b, l_a);
      v_ok := (v_res->>'ok')::boolean and v_res->>'canceled_folio'='REC-QA233-000002' and v_res->>'request_id'=v_req::text; v_det := left(v_res::text,160);
    exception when others then v_ok := false; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-10 Admin ejecuta la exclusión solicitada'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    select status, executed_by into v_txt, v_by from app.claim_duplicate_resolution_requests where id=v_req;
    r_id := r_id||'BD-11 la solicitud queda ejecutada, con quién'::text; r_ok := r_ok||(v_txt='ejecutada' and v_by=u_adm); r_det := r_det||('estado='||coalesce(v_txt,'NULL'));

    select count(*) into v_n from public.audit_log al
     where al.record_id=l_b::text and al.operation='ANULACION_DUPLICADO'
       and al.new_values->>'request_id'=v_req::text;
    r_id := r_id||'BD-12 la auditoría guarda el id de la solicitud'::text; r_ok := r_ok||(v_n=1); r_det := r_det||('filas='||v_n);

    -- BD-13: no se ejecuta dos veces
    begin
      perform public.cancel_duplicate_line(l_b, l_a);
      v_ok := false; v_det := 'No lanzó error';
    exception when others then
      v_ok := sqlerrm like 'La solicitud de exclusión de este par ya fue ejecutada%'; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-13 una solicitud ejecutada no se repite'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    select count(*) into v_n from public.claim_duplicate_candidates(null, sub_id) where line_id=l_b or other_line_id=l_b;
    r_id := r_id||'BD-14 la anulada sale del listado (fin del bucle)'::text; r_ok := r_ok||(v_n=0); r_det := r_det||('pares='||v_n);

    execute 'set local role authenticated';
    select count(*), min(kept_folio) into v_n, v_txt from public.v_canceled_duplicates where organization_id=org_id;
    execute 'reset role';
    r_id := r_id||'BD-15 Admin ve el historial con el folio conservado'::text; r_ok := r_ok||(v_n=1 and v_txt='REC-QA233-000001'); r_det := r_det||('filas='||v_n||' conservada='||coalesce(v_txt,'NULL'));

    perform set_config('request.jwt.claims', json_build_object('sub',u_out,'role','authenticated','aal','aal2')::text, true);
    perform set_config('request.jwt.claim.sub', u_out::text, true);
    execute 'set local role authenticated';
    select count(*) into v_n from public.v_canceled_duplicates;
    execute 'reset role';
    r_id := r_id||'BD-16 un usuario ajeno no ve anulaciones de otros'::text; r_ok := r_ok||(v_n=0); r_det := r_det||('filas='||v_n);

    begin
      perform public.cancel_duplicate_line(l_c, l_a);
      v_ok := false; v_det := 'No lanzó error';
    exception when others then
      v_ok := sqlerrm like 'Solo Administración o Super Admin%'; v_det := left(sqlerrm,160);
    end;
    r_id := r_id||'BD-17 un usuario ajeno no puede anular'::text; r_ok := r_ok||v_ok; r_det := r_det||v_det;

    raise exception 'QA_DESHACER';
  exception when others then
    begin execute 'reset role'; exception when others then null; end;
    if sqlerrm <> 'QA_DESHACER' then
      r_id := r_id||'BD-XX la suite se interrumpió'::text; r_ok := r_ok||false; r_det := r_det||left(sqlerrm,300);
    end if;
  end;

  for i in 1..cardinality(r_id) loop if not r_ok[i] then v_fail := v_fail + 1; end if; end loop;
  prueba := case when v_fail=0 then 'TODO OK · '||cardinality(r_id)||' de '||cardinality(r_id)
                 else 'FALLARON '||v_fail||' de '||cardinality(r_id) end;
  resultado := case when v_fail=0 then 'APROBADA' else 'FALLIDA' end; detalle := ''; return next;
  for i in 1..cardinality(r_id) loop
    prueba := r_id[i]; resultado := case when r_ok[i] then 'APROBADA' else 'FALLIDA' end; detalle := r_det[i]; return next;
  end loop;
end
$suite$;

revoke all on function app.qa_run_tests_anulacion_blindaje() from public, anon, authenticated;

-- Compuerta: si alguna prueba falla, la migración entera se deshace.
do $$
declare v_mal text;
begin
  select string_agg(prueba||coalesce(' ['||nullif(detalle,'')||']',''), E'\n') into v_mal
    from app.qa_run_tests_anulacion_blindaje() where resultado <> 'APROBADA';
  if v_mal is not null then
    raise exception E'La suite no pasó; no se aplicó nada:\n%', v_mal;
  end if;
end $$;
