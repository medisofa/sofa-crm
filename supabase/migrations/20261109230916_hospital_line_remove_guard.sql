-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230916  name: hospital_line_remove_guard

CREATE OR REPLACE FUNCTION public.hospital_report_line_remove(p_line uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_p uuid := app.hospital_my_provider(); v_report uuid; v_status text;
begin
  perform app.hospital_require_reporter();
  if auth.uid() is null or not app.is_active_user() then raise exception 'Inicia sesión.' using errcode = '42501'; end if;
  select l.report_id, r.status into v_report, v_status
    from public.hospital_report_lines l join public.hospital_reports r on r.id = l.report_id
   where l.id = p_line and r.provider_id = v_p for update of r;
  if v_report is null then raise exception 'Línea no encontrada o no es tuya.' using errcode = 'P0002'; end if;
  if v_status <> 'borrador' then raise exception 'El reporte ya fue enviado: no se le quitan servicios.' using errcode = '42501'; end if;
  delete from public.hospital_report_lines where id = p_line;
  return public.hospital_report_get(v_report);
end $function$
;

notify pgrst,'reload schema';
