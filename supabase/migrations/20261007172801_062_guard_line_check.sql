-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261007172801  name: 062_guard_line_check

do $$
begin
  if not exists (select 1 from app.schema_migrations where version = '060') then
    raise exception 'Falta la migración 060_estabilizacion.sql. Aplíquela primero y vuelva a correr la 062.';
  end if;
end $$;

create or replace function app.guard_line_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare v_sub uuid;
begin
  select submission_id into v_sub from public.service_lines where id = coalesce(new.service_line_id, old.service_line_id);
  -- 062: borrado en cascada desde la reclamación (que ya pasó por app.guard_service_line)
  if tg_op = 'DELETE' and v_sub is null then return old; end if;
  perform app.assert_submission_editable(v_sub);
  if tg_op = 'DELETE' then return old; end if;
  new.checked_by := auth.uid(); new.checked_at := now();
  return new;
end $function$;

insert into app.schema_migrations (version) values ('062') on conflict (version) do nothing;
