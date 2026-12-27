-- P-Storage · Endurecimiento de buckets `avatars` e `intake`.
--
-- F1 · `avatars` estaba marcado como PUBLIC (acceso directo por URL sin JWT).
--      No lo usa ninguna pantalla del frontend (grep sobre `js/` confirma 0
--      referencias a `storage.from('avatars'` y 0 objetos cargados en prod).
--      Si alguien lo empezara a usar, cada subida quedaría world-readable con
--      una ruta predecible (`{auth.uid()}/{file}`). Se flipea a privado y se
--      agrega una policy SELECT self-only, espejo de las de INSERT/UPDATE/DELETE
--      ya existentes. Mostrar la foto de otros requerirá una decisión explícita
--      (DEFINER wrapper o policy ampliada) — mínima exposición mientras tanto.
--
-- F2 · `intake` tenía `intake_staff_read` usando `app.is_staff()` SIN filtro por
--      operador. En un escenario multi-operador cualquier staff vería el intake
--      de otros operadores. Hoy en SOFA hay un solo operador, por lo que el
--      impacto histórico es nulo; se corrige estructuralmente usando
--      `app.can_operator(operator_id)` como la policy de `service_requests`.
--
-- YA APLICADO EN PRODUCCIÓN 2026-12-09 — ver PR #298.
-- Verificado post-apply: avatars.public=false, policies con los qual esperados.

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
