-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030084824  name: insumos_existencias

-- Control de existencias sobre el catálogo de insumos ya existente (supplies): cuánto hay en
-- almacén y cuándo avisar que hay que reponer. No duplica insumos.js; lo extiende.
alter table public.supplies add column if not exists stock_on_hand numeric not null default 0;
alter table public.supplies add column if not exists reorder_point numeric not null default 0;

create table if not exists public.supply_movements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  supply_id uuid not null references public.supplies(id),
  kind text not null check (kind in ('entrada','ajuste')),
  quantity numeric not null,
  moved_on date not null default current_date,
  reference text,
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
create index if not exists supply_movements_org_idx on public.supply_movements(organization_id, moved_on desc);
alter table public.supply_movements enable row level security;
-- Sin políticas directas: acceso por funciones, igual que supply_usage.

-- supply_usage_add ya descuenta consumo; ahora también resta de existencias al registrar consumo.
create or replace function public.supply_usage_add(p_org uuid, p_supply uuid, p_qty numeric, p_used_on date DEFAULT NULL::date, p_provider uuid DEFAULT NULL::uuid, p_patient text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  perform app.supply_access(p_org, 'consumo');
  if p_provider is not null and not app.consultorio_access(p_provider, true) then
    raise exception 'Sin acceso a ese médico: elija uno de los médicos que tiene asignados.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.supplies where id = p_supply and organization_id = p_org and is_active) then raise exception 'Elija un insumo activo del catálogo.' using errcode = '22023'; end if;
  if p_qty is null or p_qty <= 0 then raise exception 'Indique la cantidad usada.' using errcode = '22023'; end if;
  if coalesce(p_used_on, current_date) > current_date then raise exception 'La fecha de uso no puede ser futura.' using errcode = '22023'; end if;
  if p_provider is not null and not exists (select 1 from public.providers where id = p_provider and organization_id = p_org) then
    raise exception 'El médico no pertenece a este cliente.' using errcode = '22023';
  end if;
  insert into public.supply_usage (organization_id, provider_id, supply_id, used_on, quantity, patient_name, procedure_note, created_by)
  values (p_org, p_provider, p_supply, coalesce(p_used_on, current_date), p_qty, nullif(trim(coalesce(p_patient, '')), ''), nullif(trim(coalesce(p_note, '')), ''), auth.uid())
  returning id into v_id;
  update public.supplies set stock_on_hand = stock_on_hand - p_qty where id = p_supply;
  return v_id;
end
$function$;

create or replace function public.supply_movement_add(p_org uuid, p_supply uuid, p_kind text, p_qty numeric, p_moved_on date default null, p_reference text default null, p_notes text default null)
returns uuid
language plpgsql security definer
set search_path to ''
as $function$
declare v_id uuid; v_delta numeric;
begin
  perform app.supply_access(p_org, 'admin');
  if not exists (select 1 from public.supplies where id = p_supply and organization_id = p_org) then raise exception 'Insumo no encontrado en este cliente.' using errcode = '22023'; end if;
  if p_kind not in ('entrada','ajuste') then raise exception 'Tipo de movimiento no reconocido.' using errcode = '22023'; end if;
  if p_qty is null or p_qty = 0 then raise exception 'Indique una cantidad distinta de cero.' using errcode = '22023'; end if;
  if p_kind = 'entrada' and p_qty < 0 then raise exception 'Una entrada no puede ser negativa; use «ajuste» para corregir.' using errcode = '22023'; end if;
  if coalesce(p_moved_on, current_date) > current_date then raise exception 'La fecha no puede ser futura.' using errcode = '22023'; end if;
  v_delta := p_qty;
  insert into public.supply_movements (organization_id, supply_id, kind, quantity, moved_on, reference, notes, created_by)
  values (p_org, p_supply, p_kind, p_qty, coalesce(p_moved_on, current_date), nullif(trim(coalesce(p_reference, '')), ''), nullif(trim(coalesce(p_notes, '')), ''), auth.uid())
  returning id into v_id;
  update public.supplies set stock_on_hand = stock_on_hand + v_delta where id = p_supply;
  return v_id;
end
$function$;

create or replace function public.supply_catalog(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform app.supply_access(p_org, 'consumo');
  return jsonb_build_object(
    'supplies', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'code', s.code, 'name', s.name, 'unit', s.unit, 'unit_cost', s.unit_cost, 'billable', s.billable,
                   'procedure_id', s.procedure_id, 'procedure', p.description, 'is_active', s.is_active,
                   'stock_on_hand', s.stock_on_hand, 'reorder_point', s.reorder_point, 'low_stock', s.stock_on_hand <= s.reorder_point) order by s.name)
                   from public.supplies s left join public.procedures p on p.id = s.procedure_id where s.organization_id = p_org), '[]'::jsonb),
    'providers', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', full_name) order by full_name) from public.providers where organization_id = p_org and is_active), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('used_on', u.used_on, 'supply', s.name, 'quantity', u.quantity, 'patient', u.patient_name, 'provider', pr.full_name,
                   'by', pf.full_name) order by u.used_on desc, u.created_at desc)
                   from (select * from public.supply_usage where organization_id = p_org order by used_on desc, created_at desc limit 30) u
                   join public.supplies s on s.id = u.supply_id left join public.providers pr on pr.id = u.provider_id left join public.profiles pf on pf.id = u.created_by), '[]'::jsonb),
    'movements', coalesce((select jsonb_agg(jsonb_build_object('moved_on', m.moved_on, 'supply', s.name, 'kind', m.kind, 'quantity', m.quantity, 'reference', m.reference, 'by', pf.full_name) order by m.moved_on desc, m.created_at desc)
                   from (select * from public.supply_movements where organization_id = p_org order by moved_on desc, created_at desc limit 30) m
                   join public.supplies s on s.id = m.supply_id left join public.profiles pf on pf.id = m.created_by), '[]'::jsonb),
    'low_stock_count', coalesce((select count(*) from public.supplies where organization_id = p_org and is_active and stock_on_hand <= reorder_point), 0),
    'can_admin', app.can(p_org, array['super_admin','admin','operations','client']));
end
$function$;
