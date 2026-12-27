-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119165338  name: 240c_billing_channel_functions


-- Función para marcar una línea como cobro vía clínica
create or replace function public.set_billing_channel_via_clinica(p_line_id uuid)
returns void
language plpgsql
security invoker
as $$
begin
  update public.service_lines
  set billing_channel = 'via_clinica',
      claim_status = 'pendiente_cobro_clinica',
      status_changed_at = now(),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_line_id
    and billing_channel = 'directo';

  if not found then
    raise exception 'La reclamación no existe o ya está marcada como cobro vía clínica.';
  end if;

  insert into public.claim_status_history (service_line_id, new_status, changed_by, comment)
  values (p_line_id, 'pendiente_cobro_clinica', auth.uid(), 'Marcada como cobro vía clínica — no se radicará por SoFa');
end;
$$;

-- Función para revertir a cobro directo (solo admin)
create or replace function public.revert_billing_channel_to_directo(p_line_id uuid)
returns void
language plpgsql
security invoker
as $$
begin
  update public.service_lines
  set billing_channel = 'directo',
      claim_status = 'capturada',
      status_changed_at = now(),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_line_id
    and billing_channel = 'via_clinica';

  if not found then
    raise exception 'La reclamación no existe o ya es cobro directo.';
  end if;

  insert into public.claim_status_history (service_line_id, new_status, changed_by, comment)
  values (p_line_id, 'capturada', auth.uid(), 'Revertida a cobro directo — entra al flujo normal de radicación');
end;
$$;

-- Grants
grant execute on function public.set_billing_channel_via_clinica(uuid) to authenticated;
grant execute on function public.revert_billing_channel_to_directo(uuid) to authenticated;
