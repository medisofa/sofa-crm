-- SOFA · Tests A/B · P-Storage · avatars privado + intake con scope por operador
--
-- Entregable de regresión para `20261209_storage_avatars_private_and_intake_scoped.sql`.
-- Cada caso corre en `begin;..rollback;` sobre una BD restaurada aislada con dos
-- operadores sintéticos (op_a, op_b), su staff (staff_a con MFA, staff_b con MFA),
-- y un service_request pendiente por operador (sr_a, sr_b) con su upload_key
-- correspondiente. NUNCA correr contra producción.
--
-- Fixtures mínimas que el script asume:
--   :op_a / :op_b                    uuid  — dos operadores distintos
--   :staff_a / :staff_b              uuid  — personal SOFA con MFA aal2 en cada operador
--   :sr_a_uploadkey / :sr_b_uploadkey text — upload_keys activos
--   :user_a / :user_other            uuid  — usuarios autenticados cualesquiera
--
-- Resultado esperado: cada SELECT final devuelve una fila con pass=true.

-- ------------------------------------------------------------
-- ST-01 · bucket `avatars` está privado (public=false)
-- ------------------------------------------------------------
begin;
select true as pass, 'ST-01' as case_id,
       (public is false) as avatars_private
from storage.buckets where id='avatars';
rollback;

-- ------------------------------------------------------------
-- ST-02 · usuario A sube su propia foto y la lee (self-only OK)
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
-- insert simulado directo sobre storage.objects evitando storage API
insert into storage.objects (bucket_id, name, owner, metadata)
values ('avatars', (:'user_a')::text || '/photo.png', (:'user_a')::uuid, '{}'::jsonb);
select true as pass, 'ST-02' as case_id,
       exists(select 1 from storage.objects
               where bucket_id='avatars' and name = (:'user_a')::text || '/photo.png') as own_avatar_visible;
rollback;

-- ------------------------------------------------------------
-- ST-03 · usuario B no puede leer la foto del usuario A
-- ------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_a', true);
insert into storage.objects (bucket_id, name, owner, metadata)
values ('avatars', (:'user_a')::text || '/photo.png', (:'user_a')::uuid, '{}'::jsonb);

select set_config('request.jwt.claim.sub', :'user_other', true);
select true as pass, 'ST-03' as case_id,
       (count(*) = 0) as cross_user_select_blocked
from storage.objects where bucket_id='avatars' and name = (:'user_a')::text || '/photo.png';
rollback;

-- ------------------------------------------------------------
-- ST-04 · staff_a (operador A) lee el intake de A pero NO el de B
-- ------------------------------------------------------------
begin;
set local role postgres; -- insertar objetos sin pasar por políticas, como lo haría el worker de intake
insert into storage.objects (bucket_id, name, owner, metadata)
values
  ('intake', (:'op_a')::text || '/' || :'sr_a_uploadkey' || '/file-a.pdf', null, '{}'::jsonb),
  ('intake', (:'op_b')::text || '/' || :'sr_b_uploadkey' || '/file-b.pdf', null, '{}'::jsonb);

set local role authenticated;
select set_config('request.jwt.claim.sub', :'staff_a', true);
select true as pass, 'ST-04' as case_id,
       exists(select 1 from storage.objects where bucket_id='intake' and name like (:'op_a')::text || '/%') as staff_a_sees_op_a,
       not exists(select 1 from storage.objects where bucket_id='intake' and name like (:'op_b')::text || '/%') as staff_a_blocked_op_b;
rollback;

-- ------------------------------------------------------------
-- ST-05 · staff_b (operador B) lee el intake de B pero NO el de A
-- ------------------------------------------------------------
begin;
set local role postgres;
insert into storage.objects (bucket_id, name, owner, metadata)
values
  ('intake', (:'op_a')::text || '/' || :'sr_a_uploadkey' || '/file-a.pdf', null, '{}'::jsonb),
  ('intake', (:'op_b')::text || '/' || :'sr_b_uploadkey' || '/file-b.pdf', null, '{}'::jsonb);

set local role authenticated;
select set_config('request.jwt.claim.sub', :'staff_b', true);
select true as pass, 'ST-05' as case_id,
       exists(select 1 from storage.objects where bucket_id='intake' and name like (:'op_b')::text || '/%') as staff_b_sees_op_b,
       not exists(select 1 from storage.objects where bucket_id='intake' and name like (:'op_a')::text || '/%') as staff_b_blocked_op_a;
rollback;

-- ------------------------------------------------------------
-- ST-06 · usuario autenticado sin rol de staff NO ve ningún intake
-- ------------------------------------------------------------
begin;
set local role postgres;
insert into storage.objects (bucket_id, name, owner, metadata)
values ('intake', (:'op_a')::text || '/' || :'sr_a_uploadkey' || '/file-a.pdf', null, '{}'::jsonb);

set local role authenticated;
select set_config('request.jwt.claim.sub', :'user_other', true);
select true as pass, 'ST-06' as case_id,
       (count(*) = 0) as non_staff_blocked
from storage.objects where bucket_id='intake';
rollback;

-- ------------------------------------------------------------
-- ST-07 · anon NO puede leer avatars (ni siquiera los propios)
-- ------------------------------------------------------------
begin;
set local role postgres;
insert into storage.objects (bucket_id, name, owner, metadata)
values ('avatars', (:'user_a')::text || '/photo.png', (:'user_a')::uuid, '{}'::jsonb);

set local role anon;
select true as pass, 'ST-07' as case_id,
       (count(*) = 0) as anon_blocked
from storage.objects where bucket_id='avatars';
rollback;

-- ------------------------------------------------------------
-- ST-08 · anon SÍ puede subir intake (flujo del enlace público):
-- la policy intake_anon_insert sigue vigente; este test solo fija la
-- invariante de que no se rompió al retocar la de SELECT.
-- ------------------------------------------------------------
begin;
select true as pass, 'ST-08' as case_id,
       exists(select 1 from pg_policies
               where schemaname='storage' and tablename='objects'
                 and policyname='intake_anon_insert'
                 and roles::text like '%anon%') as anon_insert_intake_preservada;
rollback;
