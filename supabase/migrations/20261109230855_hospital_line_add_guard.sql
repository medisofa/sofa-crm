-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230855  name: hospital_line_add_guard

CREATE OR REPLACE FUNCTION public.hospital_report_line_add(p_report uuid, p_procedure uuid, p_service_date date, p_quantity numeric DEFAULT 1, p_unit_amount numeric DEFAULT NULL::numeric, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_p uuid := app.hospital_my_provider(); r public.hospital_reports; v_price numeric;
begin
  perform app.hospital_require_reporter();
  if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode = '42501'; end if;
  select * into r from public.hospital_reports where id = p_report for update;
  if r.id is null or r.provider_id is distinct from v_p then raise exception 'Reporte no encontrado o no es tuyo.' using errcode = 'P0002'; end if;
  if r.status <> 'borrador' then raise exception 'El reporte ya fue enviado: no se le agregan servicios. Pide que lo reabran si hace falta.' using errcode = '42501'; end if;
  if p_procedure is null or p_service_date is null then raise exception 'Indica el servicio y la fecha en que se dio.' using errcode = '22023'; end if;
  if coalesce(p_quantity,0) <= 0 then raise exception 'La cantidad debe ser mayor que cero.' using errcode = '22023'; end if;
  v_price := coalesce(p_unit_amount, app.private_tariff_for(v_p, p_procedure, p_service_date));
  if v_price is null then
    raise exception 'Ese servicio no tiene precio en tu tarifario para esa fecha. Ponle el precio a mano o agrégalo a tu tarifario (Mi ficha).' using errcode = '22023';
  end if;
  if v_price < 0 then raise exception 'El precio no puede ser negativo.' using errcode = '22023'; end if;
  insert into public.hospital_report_lines (report_id, service_date, procedure_id, quantity, unit_amount, notes)
  values (p_report, p_service_date, p_procedure, p_quantity, v_price, nullif(btrim(coalesce(p_notes,'')),''));
  return public.hospital_report_get(p_report);
end $function$
;

notify pgrst,'reload schema';
