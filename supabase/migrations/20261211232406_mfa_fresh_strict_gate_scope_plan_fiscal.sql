-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261211232406  name: mfa_fresh_strict_gate_scope_plan_fiscal


-- Grupo 2: asignación de secretaria (capturer scope), plan de cliente, sistema fiscal.

create or replace function public.set_capturer_scope(p_user uuid, p_providers uuid[])
 returns integer
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_org uuid; v_n int;
begin
  perform app.require_mfa_fresh('set_capturer_scope');
  select organization_id into v_org from public.organization_users where user_id = p_user and role_code = 'capturer' and is_active limit 1;
  if v_org is null then raise exception 'El usuario no tiene el rol Capturador / Secretaria' using errcode = '23514'; end if;
  if coalesce(app.role_for_org(v_org), '') not in ('super_admin','admin') then raise exception 'Solo un administrador asigna médicos a un capturador' using errcode = '42501'; end if;
  if exists (select 1 from unnest(coalesce(p_providers, '{}')) x(id) left join public.providers p on p.id = x.id where p.id is null or p.organization_id <> v_org) then
    raise exception 'Todos los médicos deben pertenecer al mismo cliente del capturador' using errcode = '23514';
  end if;
  delete from public.capturer_scopes where user_id = p_user and not (provider_id = any (coalesce(p_providers, '{}')));
  insert into public.capturer_scopes (user_id, provider_id, organization_id)
  select p_user, x.id, v_org from unnest(coalesce(p_providers, '{}')) x(id) on conflict do nothing;
  select count(*) into v_n from public.capturer_scopes where user_id = p_user;
  return v_n;
end $function$;

create or replace function public.assign_org_plan(p_org uuid, p_plan text, p_starts_on date default current_date, p_note text default null::text, p_founder boolean default false)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_note text := nullif(regexp_replace(trim(coalesce(p_note, '')), '\s+', ' ', 'g'), ''); v_cur public.organization_plans; v_new uuid := gen_random_uuid(); v_plan public.plans;
        v_warn jsonb := '[]'::jsonb; r record; v_used int; v_eff int;
begin
  perform app.require_mfa_fresh('assign_org_plan');
  if not app.is_staff(array['super_admin','admin']) then
    raise exception 'Solo el Super Admin o el Administrador de SOFA asignan planes. Si quiere cambiar su plan, escriba a SOFA (%).', app.plan_contact() using errcode = '42501';
  end if;
  if not exists (select 1 from public.organizations o where o.id = p_org and o.kind = 'client') or coalesce(app.role_for_org(p_org), '') not in ('super_admin','admin') then
    raise exception 'Cliente no encontrado o sin acceso. Elija un cliente de la lista.' using errcode = 'P0002';
  end if;
  select * into v_plan from public.plans where code = p_plan;
  if not found or not v_plan.is_active then
    raise exception 'El plan «%» no existe o está desactivado. Elija un plan activo de la lista.', coalesce(p_plan, '') using errcode = 'P0002';
  end if;
  if p_starts_on is null or p_starts_on < current_date - 31 or p_starts_on > current_date + 366 then
    raise exception 'La fecha de inicio debe estar entre los últimos 31 días y el próximo año.' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 10 then
    raise exception 'Escriba el motivo del cambio de plan (mínimo 10 caracteres). Queda en el historial del cliente.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('plan:' || p_org::text, 0));
  select * into v_cur from public.organization_plans x
   where x.organization_id = p_org and x.status = 'activo' and x.starts_on <= p_starts_on and (x.ends_on is null or x.ends_on >= p_starts_on) order by x.starts_on desc limit 1;
  if found and v_cur.plan_code = p_plan and v_cur.founder_price = coalesce(p_founder, false) then
    raise exception 'Ese cliente ya está en el plan «%» con esas condiciones. No hay nada que cambiar.', v_plan.name using errcode = '22023';
  end if;
  update public.organization_plans set status = 'cancelado', note = left(coalesce(note, '') || ' [reemplazado el ' || current_date || ']', 500)
   where organization_id = p_org and status = 'activo' and starts_on >= p_starts_on;
  update public.organization_plans set ends_on = p_starts_on - 1, status = case when p_starts_on - 1 < current_date then 'finalizado' else 'activo' end
   where organization_id = p_org and status = 'activo' and starts_on < p_starts_on and (ends_on is null or ends_on >= p_starts_on);
  insert into public.organization_plans (id, organization_id, plan_code, starts_on, status, founder_price, note)
  values (v_new, p_org, p_plan, p_starts_on, 'activo', coalesce(p_founder, false), v_note);
  for r in select pl.limit_code, pl.limit_value, d.label from public.plan_limits pl join public.plan_limit_defs d on d.code = pl.limit_code where pl.plan_code = p_plan loop
    v_used := app.plan_usage_of(p_org, r.limit_code); v_eff := r.limit_value * app.plan_multiplier(p_org, r.limit_code);
    if v_used > v_eff then v_warn := v_warn || to_jsonb(format('%s: el cliente ya usa %s y el plan nuevo permite %s.', r.label, v_used, v_eff)); end if;
  end loop;
  return jsonb_build_object('id', v_new, 'organization_id', p_org, 'plan_code', p_plan, 'starts_on', p_starts_on, 'previous_plan', v_cur.plan_code, 'warnings', v_warn);
end $function$;

create or replace function public.set_fiscal_system(p_name text)
 returns void
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  perform app.require_mfa_fresh('set_fiscal_system');
  if not app.is_staff(array['super_admin']) then raise exception 'Solo el Super Admin configura el sistema fiscal' using errcode = '42501'; end if;
  update public.app_settings set sofa_fiscal_system = nullif(trim(coalesce(p_name, '')), '') where operator_id in (select app.my_operator_ids());
end $function$;
