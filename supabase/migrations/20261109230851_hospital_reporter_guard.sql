-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261109230851  name: hospital_reporter_guard

-- Las mutaciones legacy siguen disponibles al médico, nunca a supervisión/soporte.
create function app.hospital_require_reporter() returns uuid language plpgsql stable security definer set search_path='' as $f$
declare v_provider uuid:=app.hospital_my_provider();v_org uuid;
begin
 select organization_id into v_org from public.providers where id=v_provider;
 if auth.uid() is null or not app.is_active_user() or v_provider is null or coalesce(app.role_for_org(v_org),'')<>'client' or exists(select 1 from public.support_view_active()) then
  raise exception 'Solo el médico puede modificar su reporte fuera del modo soporte.' using errcode='42501';
 end if;
 return v_provider;
end $f$;
revoke all on function app.hospital_require_reporter() from public,anon,authenticated;

notify pgrst,'reload schema';
