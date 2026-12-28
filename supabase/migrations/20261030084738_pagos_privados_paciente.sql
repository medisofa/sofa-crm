-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261030084738  name: pagos_privados_paciente

-- Pagos privados del paciente (no ARS): lo que el consultorio cobra directo al paciente por un
-- servicio. El médico siempre puede registrar los suyos; una secretaria solo si el médico la
-- autorizó explícitamente para esto (can_payments en capturer_scopes, mismo patrón que
-- can_book/can_whatsapp ya usado en "Mis secretarias").

alter table public.capturer_scopes add column if not exists can_payments boolean not null default false;

create table if not exists public.patient_payments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  provider_id uuid not null references public.providers(id),
  patient_id uuid references public.patients(id),
  patient_name text not null,
  concept text not null,
  amount numeric not null check (amount > 0),
  method text not null check (method in ('efectivo','tarjeta','transferencia','cheque','otro')),
  paid_on date not null default current_date,
  notes text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references public.profiles(id),
  void_reason text
);
create index if not exists patient_payments_org_idx on public.patient_payments(organization_id, paid_on desc);
create index if not exists patient_payments_provider_idx on public.patient_payments(provider_id, paid_on desc);
alter table public.patient_payments enable row level security;
-- Sin políticas: todo el acceso pasa por las funciones SECURITY DEFINER de abajo, mismo
-- patrón ya usado por supply_usage/supply_catalog.

create or replace function app.payments_write_ok(p_provider uuid)
returns boolean
language sql stable security definer
set search_path to ''
as $function$
  select exists (
    select 1 from public.providers p where p.id = p_provider and (
         app.can(p.organization_id, array['super_admin','admin'])
      or app.can(p.organization_id, array['client'])
      or exists (select 1 from public.capturer_scopes cs where cs.user_id = auth.uid() and cs.provider_id = p_provider and cs.can_payments)
    )
  );
$function$;

create or replace function app.payments_read_ok(p_org uuid)
returns boolean
language sql stable security definer
set search_path to ''
as $function$
  select app.can(p_org, array['super_admin','admin','operations','billing','auditor','client'])
      or exists (select 1 from public.capturer_scopes cs where cs.user_id = auth.uid() and cs.organization_id = p_org);
$function$;

create or replace function public.patient_payments_board(p_org uuid)
returns jsonb
language plpgsql stable security definer
set search_path to ''
as $function$
begin
  if not app.payments_read_ok(p_org) then raise exception 'Sin permiso para los pagos de este cliente.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'providers', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'can_write', app.payments_write_ok(id)) order by full_name)
                   from public.providers where organization_id = p_org and is_active), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(jsonb_build_object('id', pp.id, 'paid_on', pp.paid_on, 'provider', pr.full_name, 'provider_id', pp.provider_id,
                   'patient', pp.patient_name, 'concept', pp.concept, 'amount', pp.amount, 'method', pp.method, 'notes', pp.notes,
                   'by', pf.full_name, 'voided', pp.voided_at is not null, 'void_reason', pp.void_reason) order by pp.paid_on desc, pp.created_at desc)
                   from (select * from public.patient_payments where organization_id = p_org order by paid_on desc, created_at desc limit 60) pp
                   left join public.providers pr on pr.id = pp.provider_id left join public.profiles pf on pf.id = pp.created_by), '[]'::jsonb),
    'total_mes', coalesce((select sum(amount) from public.patient_payments where organization_id = p_org and voided_at is null
                   and date_trunc('month', paid_on) = date_trunc('month', current_date)), 0),
    'total_hoy', coalesce((select sum(amount) from public.patient_payments where organization_id = p_org and voided_at is null and paid_on = current_date), 0),
    'can_void', app.can(p_org, array['super_admin','admin','client']));
end
$function$;

create or replace function public.patient_payment_add(
  p_org uuid, p_provider uuid, p_patient_name text, p_concept text, p_amount numeric,
  p_method text, p_paid_on date default null, p_patient uuid default null, p_notes text default null
)
returns uuid
language plpgsql security definer
set search_path to ''
as $function$
declare v_id uuid;
begin
  if not app.payments_write_ok(p_provider) then raise exception 'Sin permiso para registrar pagos de este médico.' using errcode = '42501'; end if;
  if length(trim(coalesce(p_patient_name, ''))) < 2 then raise exception 'Indique el nombre del paciente.' using errcode = '22023'; end if;
  if length(trim(coalesce(p_concept, ''))) < 2 then raise exception 'Indique el concepto del servicio.' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Indique un monto mayor a cero.' using errcode = '22023'; end if;
  if p_method not in ('efectivo','tarjeta','transferencia','cheque','otro') then raise exception 'Método de pago no reconocido.' using errcode = '22023'; end if;
  if coalesce(p_paid_on, current_date) > current_date then raise exception 'La fecha de pago no puede ser futura.' using errcode = '22023'; end if;
  if not exists (select 1 from public.providers where id = p_provider and organization_id = p_org) then
    raise exception 'El médico no pertenece a este cliente.' using errcode = '22023';
  end if;
  if p_patient is not null and not exists (select 1 from public.patients where id = p_patient and organization_id = p_org) then
    raise exception 'El paciente no pertenece a este cliente.' using errcode = '22023';
  end if;
  insert into public.patient_payments (organization_id, provider_id, patient_id, patient_name, concept, amount, method, paid_on, notes, created_by)
  values (p_org, p_provider, p_patient, trim(p_patient_name), trim(p_concept), p_amount, p_method, coalesce(p_paid_on, current_date), nullif(trim(coalesce(p_notes, '')), ''), auth.uid())
  returning id into v_id;
  return v_id;
end
$function$;

create or replace function public.patient_payment_void(p_id uuid, p_reason text)
returns void
language plpgsql security definer
set search_path to ''
as $function$
declare v_org uuid;
begin
  select organization_id into v_org from public.patient_payments where id = p_id;
  if v_org is null then raise exception 'Pago no encontrado.' using errcode = '22023'; end if;
  if not app.can(v_org, array['super_admin','admin','client']) then raise exception 'Solo un administrador o el médico puede anular un pago.' using errcode = '42501'; end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then raise exception 'Indique el motivo de la anulación.' using errcode = '22023'; end if;
  update public.patient_payments set voided_at = now(), voided_by = auth.uid(), void_reason = trim(p_reason) where id = p_id and voided_at is null;
end
$function$;
