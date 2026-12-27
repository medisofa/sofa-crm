-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261007173847  name: 063_guard_line_check_test

do $$
begin
  if not exists (select 1 from app.schema_migrations where version = '062') then
    raise exception 'Falta la migración 062_guard_line_check.sql. Aplíquela antes de instalar esta suite.';
  end if;
end $$;

create or replace function app.qa_run_tests_guard_line_check()
returns table(n integer, resultado text, prueba text, detalle text)
language plpgsql
set search_path = ''
as $function$
declare v_res jsonb := '[]'::jsonb; v_a jsonb; v_b jsonb; v_c jsonb; v_x jsonb; v_lote uuid; v_lote2 uuid; v_n int;
begin
  if auth.uid() is not null then raise exception 'Las pruebas solo se ejecutan desde el SQL Editor' using errcode = '42501'; end if;
  begin
    insert into auth.users (id, email) values ('a8000000-0000-4000-8000-000000000001','qa.glc.admin@sofa.test'), ('a8000000-0000-4000-8000-000000000002','qa.glc.fact@sofa.test');
    insert into public.profiles (id, full_name) select id, replace(email, '@sofa.test', '') from auth.users where email like 'qa.glc.%@sofa.test' on conflict (id) do nothing;
    insert into public.organizations (id, kind, operator_id, legal_name, tax_id, org_type, status, started_on) values ('b8000000-0000-4000-8000-00000000000a','client','00000000-0000-4000-8000-000000000001','QA GLC A','00000000094','Centro médico','activo', current_date - 90);
    update public.organizations set ecf_required_from = date '2099-12-31' where kind = 'client' and ecf_required_from is distinct from date '2099-12-31';
    insert into public.providers (id, organization_id, full_name) values ('c8000000-0000-4000-8000-00000000000a','b8000000-0000-4000-8000-00000000000a','Dr. Médico A QA');
    insert into public.organization_users (organization_id, user_id, role_code) values ('00000000-0000-4000-8000-000000000001','a8000000-0000-4000-8000-000000000001','admin'), ('00000000-0000-4000-8000-000000000001','a8000000-0000-4000-8000-000000000002','billing');
    perform set_config('request.jwt.claims', json_build_object('sub','a8000000-0000-4000-8000-000000000002','role','authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
    perform public.create_contract_tariff('c8000000-0000-4000-8000-00000000000a', (select id from public.ars where code='humano'), (select id from public.procedures where internal_code='SOFA-P07'), 1200, date_trunc('month', current_date)::date - 100, null, 'CT-GLC');
    perform public.create_contract_tariff('c8000000-0000-4000-8000-00000000000a', (select id from public.ars where code='universal'), (select id from public.procedures where internal_code='SOFA-P07'), 1200, date_trunc('month', current_date)::date - 100, null, 'CT-GLC');
    v_a := public.capture_claim('c8000000-0000-4000-8000-00000000000a', (select id from public.ars where code='humano'), (select id from public.procedures where internal_code='SOFA-P07'), date_trunc('month', current_date)::date, 'Paciente GLC A', 'NSS-GLC-1', 'AUT-GLC-1', null, null, 1, 'ambulatorio');
    v_b := public.capture_claim('c8000000-0000-4000-8000-00000000000a', (select id from public.ars where code='humano'), (select id from public.procedures where internal_code='SOFA-P07'), date_trunc('month', current_date)::date, 'Paciente GLC B', 'NSS-GLC-2', 'AUT-GLC-2', null, null, 1, 'ambulatorio');
    v_c := public.capture_claim('c8000000-0000-4000-8000-00000000000a', (select id from public.ars where code='universal'), (select id from public.procedures where internal_code='SOFA-P07'), date_trunc('month', current_date)::date, 'Paciente GLC C', 'NSS-GLC-3', 'AUT-GLC-3', null, null, 1, 'ambulatorio');
    v_lote := (v_a->>'submission_id')::uuid; v_lote2 := (v_c->>'submission_id')::uuid;
    perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
    insert into public.documents (organization_id, entity_type, entity_id, service_line_id, document_type_code, bucket, storage_path, file_name, mime_type, size_bytes) values
      ('b8000000-0000-4000-8000-00000000000a', 'service_line', (v_a->>'id')::uuid, (v_a->>'id')::uuid, 'autorizacion', 'claim-documents', 'b8000000-0000-4000-8000-00000000000a/' || v_lote || '/a.pdf', 'a.pdf', 'application/pdf', 10),
      ('b8000000-0000-4000-8000-00000000000a', 'service_line', (v_b->>'id')::uuid, (v_b->>'id')::uuid, 'autorizacion', 'claim-documents', 'b8000000-0000-4000-8000-00000000000a/' || v_lote || '/b.pdf', 'b.pdf', 'application/pdf', 10),
      ('b8000000-0000-4000-8000-00000000000a', 'service_line', (v_c->>'id')::uuid, (v_c->>'id')::uuid, 'autorizacion', 'claim-documents', 'b8000000-0000-4000-8000-00000000000a/' || v_lote2 || '/c.pdf', 'c.pdf', 'application/pdf', 10);
    select count(*) into v_n from public.line_document_checks where service_line_id in ((v_a->>'id')::uuid, (v_c->>'id')::uuid);
    v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-01 · Subir el documento marca el checklist (condición del error)','ok',v_n = 2,'d',v_n || ' marcas'));

    -- CT-02 · Facturación quita una reclamación con documento y checklist marcado
    perform set_config('request.jwt.claims', json_build_object('sub','a8000000-0000-4000-8000-000000000002','role','authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
    begin
      v_x := public.remove_service_line((v_a->>'id')::uuid, 'QA: reclamación con documento capturada dos veces');
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-02 · Se quita una reclamación con documento y checklist marcado','ok',(v_x->>'documents')::int = 1 and not exists (select 1 from public.line_document_checks where service_line_id = (v_a->>'id')::uuid),'d',v_x::text));
    exception when others then
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-02 · Se quita una reclamación con documento y checklist marcado','ok',false,'d',left(sqlerrm, 200)));
    end;

    -- CT-03 · El Admin borra un lote cuyas reclamaciones tienen documentos (058)
    perform set_config('request.jwt.claims', json_build_object('sub','a8000000-0000-4000-8000-000000000001','role','authenticated')::text, true);
    begin
      v_x := public.delete_submission(v_lote2, 'QA: lote con documentos cargado por error', (select folio from public.submissions where id = v_lote2));
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-03 · Se borra un lote cuyas reclamaciones tienen documentos','ok',(v_x->>'claims')::int = 1 and jsonb_array_length(v_x->'files') = 1 and not exists (select 1 from public.submissions where id = v_lote2),'d',v_x::text));
    exception when others then
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-03 · Se borra un lote cuyas reclamaciones tienen documentos','ok',false,'d',left(sqlerrm, 200)));
    end;

    -- CT-04 · La protección sigue: en un lote radicado no se desmarca el checklist
    update public.submissions set ncf = 'B0100000602', invoice_date = current_date where id = v_lote;
    perform public.change_submission_status(v_lote, 'recibida');
    perform public.change_submission_status(v_lote, 'en_depuracion');
    perform public.change_submission_status(v_lote, 'lista_para_radicar', null, 'QA: lote de prueba autorizado por administración');
    update public.submissions set fiscal_invoice_number = 'F-B0100000602', accountant_name = 'Lic. QA', fiscal_amount = (select sum(amount) from public.service_lines where submission_id = v_lote) where id = v_lote;
    perform public.change_submission_status(v_lote, 'radicada', null, null, current_date, 'R-GLC-1', 'fisico', 'LOTE-GLC-1');
    perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
    begin
      delete from public.line_document_checks where service_line_id = (v_b->>'id')::uuid;
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-04 · En un lote radicado no se desmarca el checklist','ok',false,'d','Se permitió y debía bloquearse'));
    exception when others then
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','CT-04 · En un lote radicado no se desmarca el checklist','ok',sqlerrm like '%no admite cambios%','d','Bloqueado: ' || left(sqlerrm, 110)));
    end;

    raise exception using errcode = 'P0001', message = 'sofa_qa_rollback';
  exception when others then
    if sqlerrm <> 'sofa_qa_rollback' then
      v_res := v_res || jsonb_build_array(jsonb_build_object('p','Error inesperado (las pruebas se detuvieron aquí)','ok',false,'d',left(sqlerrm, 300)));
    end if;
  end;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return query
    select 0, case when bool_and((e->>'ok')::boolean) then 'TODO OK' else 'REVISAR' end,
           format('%s de %s pruebas aprobadas', count(*) filter (where (e->>'ok')::boolean), count(*)), null::text
      from jsonb_array_elements(v_res) e
    union all
    select x.i::int, case when (x.e->>'ok')::boolean then 'APROBADA' else 'FALLÓ' end, x.e->>'p', x.e->>'d'
      from jsonb_array_elements(v_res) with ordinality as x(e, i)
    order by 1;
end
$function$;
revoke all on function app.qa_run_tests_guard_line_check() from public, anon, authenticated;
