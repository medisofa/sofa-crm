-- YA APLICADO EN PRODUCCIÓN (2026-12-08, migración `ars_contact_log_soft_delete_etapa06`).
--
-- Hallazgo C.5 del audit SOFA-UX-2026 — Etapa 06 Fase A (gobernanza CRM).
--
-- ars_contact_log_delete hacía hard-delete sin dejar rastro. En un log de
-- bitácora de contactos con la ARS eso es malo por dos motivos: (1) pérdida de
-- auditoría ante disputas (quién borró qué y cuándo), y (2) un admin
-- descontento o una sesión comprometida puede borrar historial sin huella.
--
-- Fix: soft-delete.
--   - Añade `deleted_at timestamptz NULL` y `deleted_by uuid REFERENCES auth.users NULL`.
--   - Reescribe ars_contact_log_delete para UPDATE deleted_at=now(), deleted_by=auth.uid()
--     en vez de DELETE. Idempotente: si ya está soft-deleted, da error 23505.
--   - Policy RESTRICTIVE SELECT `ars_contact_log_hide_soft_deleted` que oculta los
--     registros soft-deleted a todo authenticated. Como es RESTRICTIVE, se compone
--     con AND sobre las demás policies: ningún usuario autenticado los ve, pero
--     siguen en la tabla para auditoría (super_admin puede hacer una consulta
--     directa en Supabase Studio).
--   - Índice parcial ars_contact_log_not_deleted_idx acelera los SELECTs comunes
--     (filtrados por ars_id ordenados por occurred_at) ignorando los soft-deleted.
--
-- Compatibilidad: ninguna; no hay ruta que lea `deleted_at IS NOT NULL`.
-- La UI y los servicios siguen viendo los mismos registros que antes.
-- Si en el futuro se quiere una "papelera", un RPC admin-only hace el SELECT
-- filtrando `deleted_at IS NOT NULL`.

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

drop policy if exists ars_contact_log_hide_soft_deleted on public.ars_contact_log;
create policy ars_contact_log_hide_soft_deleted on public.ars_contact_log
as restrictive for select to authenticated
using (deleted_at is null);

comment on policy ars_contact_log_hide_soft_deleted on public.ars_contact_log is
'Oculta registros soft-deleted. Añadido en Etapa 06 Fase A del audit SOFA-UX-2026.';
