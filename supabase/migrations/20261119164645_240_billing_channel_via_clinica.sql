-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261119164645  name: 240_billing_channel_via_clinica


begin;

-- ─── Idempotencia ───────────────────────────────────────────────────────────
do $guard$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'service_lines' and column_name = 'billing_channel'
  ) then
    raise notice '240: billing_channel ya existe, saltando migración';
    return;
  end if;

  -- 1. Nuevo campo
  alter table public.service_lines
    add column billing_channel text not null default 'directo'
    constraint service_lines_billing_channel_check
    check (billing_channel in ('directo', 'via_clinica'));

  comment on column public.service_lines.billing_channel is
    'Canal de cobro: directo = SoFa radica ante la ARS; via_clinica = la clínica cobra y paga al médico';

  -- 2. Nuevo status
  insert into public.claim_statuses (code, name, stage, sort_order)
  values ('pendiente_cobro_clinica', 'Pendiente cobro clínica', 'cobro', 75)
  on conflict (code) do nothing;

  -- 3. Índice parcial para consultas de líneas vía clínica pendientes
  create index if not exists idx_service_lines_via_clinica
    on public.service_lines (organization_id, billing_channel)
    where billing_channel = 'via_clinica';

end $guard$;

commit;
