-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261028231116  name: fix_clinical_require_overload_huerfano

drop function app.clinical_require(uuid, uuid, boolean);

create or replace function app.clinical_require(p_org uuid, p_write boolean default false, p_patient uuid default null::uuid)
 returns text language plpgsql stable security definer set search_path = ''
as $$
declare v_role text; v_set public.clinical_settings; v_status text;
begin
  if app.clinical_mode(p_org) = 'desactivada' then
    raise exception 'La historia clínica no está activada en este consultorio. El Super Admin la activa en Configuración › Historia clínica: control.' using errcode = '42501';
  end if;
  v_role := app.clinical_role(p_org);
  if v_role is null then
    raise exception 'Sin acceso a la historia clínica: solo el médico del consultorio o su asistente de consulta autorizado la consultan. La Secretaria y el personal de SOFA no ven datos clínicos.' using errcode = '42501';
  end if;
  if p_patient is not null and not app.clinical_patient_ok(p_org, p_patient) then
    raise exception 'Solo el médico que atiende a este paciente consulta su historia clínica. Si lo atiende usted, pida al Administrador de SOFA que enlace su usuario con su ficha de médico (Médicos › Enlazar usuario).' using errcode = '42501';
  end if;
  select * into v_set from public.clinical_settings where organization_id = p_org;
  if v_set.require_mfa and coalesce(auth.jwt()->>'aal', 'aal1') <> 'aal2' then
    raise exception 'Este consultorio exige verificación en dos pasos para la historia clínica. Actívela en Mi cuenta › Seguridad y vuelva a entrar.' using errcode = '42501';
  end if;
  if p_write then
    if v_role not in ('medico', 'asistente') then
      raise exception 'El acceso de emergencia es solo de lectura. Las notas las escribe el médico del consultorio o su asistente de consulta autorizado.' using errcode = '42501';
    end if;
    select status into v_status from public.organizations where id = p_org;
    if v_status not in ('activo', 'incorporacion') then
      raise exception 'El consultorio está % en SOFA: su historia clínica queda conservada en solo lectura. Para una copia use «Exportar».', v_status using errcode = '42501';
    end if;
  end if;
  return v_role;
end
$$;
revoke all on function app.clinical_require(uuid, boolean, uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
