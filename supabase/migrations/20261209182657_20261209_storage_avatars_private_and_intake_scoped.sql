-- ya aplicado en produccion (pull desde supabase_migrations.schema_migrations)
-- version: 20261209182657  name: 20261209_storage_avatars_private_and_intake_scoped

-- P-Storage · Endurecimiento de buckets `avatars` e `intake`.

-- F1 · avatars: privado + SELECT self-only
update storage.buckets set public = false where id = 'avatars';

drop policy if exists sofa_avatars_select on storage.objects;
create policy sofa_avatars_select on storage.objects
  for select to authenticated
  using (bucket_id = 'avatars'
         and (storage.foldername(name))[1] = (auth.uid())::text);

comment on policy sofa_avatars_select on storage.objects is
  'P-Storage-F1 · avatars se mantiene privado; la lectura queda restringida a la propia foto del usuario (primer segmento del path = auth.uid()). Para mostrar avatares de otros, crear un RPC SECURITY DEFINER o una policy explícita con el alcance correcto (p.ej. compartir organización).';

-- F2 · intake: SELECT solo para staff del operador dueño del path
drop policy if exists intake_staff_read on storage.objects;
create policy intake_staff_read on storage.objects
  for select to authenticated
  using (bucket_id = 'intake'
         and app.can_operator(app.try_uuid((storage.foldername(name))[1])));

comment on policy intake_staff_read on storage.objects is
  'P-Storage-F2 · Solo el staff del operador cuyo UUID aparece en el primer segmento del path lee ese intake. Antes la policy usaba app.is_staff() sin filtro por operador, lo que en un entorno multi-operador permitía cross-operator read. Se alinea con app.can_operator() como la policy de public.service_requests.';
