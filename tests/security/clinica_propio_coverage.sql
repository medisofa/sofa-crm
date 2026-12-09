-- SOFA · Cobertura clinica_propio de tablas con provider_id FK a providers
-- que ADEMÁS exponen datos a clientes de la org (patrón visible_org_ids en
-- su policy SELECT/ALL). Etapas 04 Fase B, 06 Fase A y 07 del audit SOFA-UX-2026.
--
-- El contrato clinica_propio dice: toda tabla con `provider_id uuid REFERENCES
-- providers(id)` que un cliente limitado pueda leer debe tener una policy
-- RESTRICTIVE que filtre por provider_id = su médico (patrón idéntico al de
-- message_queue_clinica_propio).
--
-- Este test cruza tres conjuntos:
--   1. Tablas en public con provider_id FK a providers
--   2. Tablas con al menos una policy PERMISSIVE SELECT/ALL cuyo qual
--      contenga `visible_org_ids` (= visibles a clientes de la org)
--   3. Tablas con al menos una policy RESTRICTIVE con "clinica_propio" en el
--      nombre
--
-- Reporta: (1 ∩ 2) \ 3. Las tablas staff-only o clinical-only (que no exponen
-- el dato a clientes) se filtran correctamente — no aparecen como falsos
-- positivos aunque tengan provider_id.
--
-- Cómo correr:
--   psql $DATABASE_URL -f tests/security/clinica_propio_coverage.sql
--
-- Resultado esperado: 0 filas. Si aparece una fila, hay que añadir su policy
-- clinica_propio siguiendo el patrón de message_queue_clinica_propio.

\echo '== Tablas provider-visibles-a-clientes sin policy clinica_propio =='

with cols as (
  select distinct c.relname as t
  from pg_attribute a
  join pg_class c on c.oid = a.attrelid and c.relkind = 'r'
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
  where a.attname = 'provider_id' and a.attnum > 0 and not a.attisdropped
    and exists (select 1 from pg_constraint fk
                 where fk.conrelid = c.oid and fk.contype = 'f'
                   and a.attnum = ANY (fk.conkey)
                   and fk.confrelid = 'public.providers'::regclass)
),
visible as (
  select distinct tablename as t
  from pg_policies
  where schemaname = 'public'
    and permissive = 'PERMISSIVE'
    and cmd in ('SELECT', 'ALL')
    and qual like '%visible_org_ids%'
),
cp as (
  select distinct tablename as t
  from pg_policies
  where schemaname = 'public'
    and permissive = 'RESTRICTIVE'
    and policyname like '%clinica_propio%'
)
select cols.t as table_name
from cols
join visible using (t)
left join cp using (t)
where cp.t is null
order by cols.t;
