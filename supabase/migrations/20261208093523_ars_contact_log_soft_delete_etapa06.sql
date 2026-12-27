-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261208093523  name: ars_contact_log_soft_delete_etapa06

-- C.5 del audit SOFA-UX-2026: ars_contact_log_delete hacía hard-delete sin audit trail.
-- Añade deleted_at/deleted_by, convierte la función en soft-delete y oculta los
-- registros borrados con una policy RESTRICTIVE SELECT.

alter table public.ars_contact_log add column if not exists deleted_at timestamptz;
alter table public.ars_contact_log add column if not exists deleted_by uuid references auth.users;

create index if not exists ars_contact_log_not_deleted_idx on public.ars_contact_log (ars_id, occurred_at desc) where deleted_at is null;

create or replace function public.ars_contact_log_delete(p_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v public.ars_contact_log;
begin
  perform app.ars_staff_require('admin');
  select * into v from public.ars_contact_log where id = p_id for update;
  if not found then
    raise exception 'La entrada ya no existe. Actualiza la lista.' using errcode = 'P0002';
  end if;
  if v.deleted_at is not null then
    raise exception 'La entrada ya fue eliminada el %.', to_char(v.deleted_at, 'YYYY-MM-DD HH24:MI') using errcode = '23505';
  end if;
  update public.ars_contact_log
     set deleted_at = now(),
         deleted_by = auth.uid(),
         updated_at = now()
   where id = p_id;
  return jsonb_build_object('id', p_id, 'borrada', true, 'soft_delete_at', now());
end $function$;

comment on function public.ars_contact_log_delete(uuid) is
'Soft-delete: marca deleted_at + deleted_by y deja el registro para auditoría. Hardened en Etapa 06 Fase A del audit SOFA-UX-2026.';

-- Policy RESTRICTIVE: ningún usuario autenticado puede ver filas soft-deleted.
-- Como RESTRICTIVE, se compone con AND sobre las demás policies de SELECT.
drop policy if exists ars_contact_log_hide_soft_deleted on public.ars_contact_log;
create policy ars_contact_log_hide_soft_deleted on public.ars_contact_log
as restrictive for select to authenticated
using (deleted_at is null);

comment on policy ars_contact_log_hide_soft_deleted on public.ars_contact_log is
'Oculta registros soft-deleted. Añadido en Etapa 06 Fase A del audit SOFA-UX-2026.';
