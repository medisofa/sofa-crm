-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261120200554  name: clinica_reclamaciones_propias_252b

create or replace function app.client_document_ok(p_line uuid, p_entity_type text, p_entity_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select app.client_line_ok(p_line)
     and case p_entity_type when 'submission'   then app.client_submission_ok(p_entity_id)
                            when 'service_line' then app.client_line_ok(p_entity_id)
                            when 'glosa'        then app.client_glosa_ok(p_entity_id)
                            when 'payment'      then app.client_payment_ok(p_entity_id)
                            else true end;
$$;
