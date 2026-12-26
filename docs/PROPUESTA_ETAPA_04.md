# Propuesta técnica — ETAPA 04

Fecha: 2026-12-26
Autor: Claude Opus 4.7
Estado: **propuesta, sin autorización de ejecución todavía**

---

## 1. Objetivo

Audit y versionado del **Storage** de Supabase: 7 buckets, 34 policies
en `storage.objects`. Cerrar la deuda técnica que SOFA CRM arrastra en
esta capa, que ya causó una **fuga de datos entre organizaciones en el
pasado** (mencionada en `CLAUDE.md`). Las ETAPAS 01+02+03 cubrieron
tablas de `public`; `storage` quedó fuera.

ETAPA 04 **no agrega buckets nuevos** ni cambia la lógica de la
aplicación. Es ingeniería defensiva + documentación + snapshot.

## 2. Alcance

### 2.1 Inventario verificado contra prod (2026-12-26)

| Bucket | Público | Tamaño max | MIME permitidos | # policies |
|---|---|---|---|---|
| `avatars` | no | 1 MB | jpeg/png/webp | 4 (CRUD) |
| `claim-documents` | no | 10 MB | pdf/jpeg/png/webp | 8 (CRUD + capturer + operations) |
| `clinical-records` | no | 20 MB | pdf/jpeg/png | 2 (INSERT + SELECT, inmutable) |
| `contracts` | no | 10 MB | pdf/jpeg/png | 6 (CRUD por rol) |
| `habilitation-documents` | no | 10 MB | pdf/jpeg/png/webp | 6 (CRUD + client + prospect + staff) |
| `intake` | no | 10 MB | pdf/jpeg/png/webp | 2 (INSERT anon + SELECT staff) |
| `office-receptions` | no | 10 MB | pdf/jpeg/png/webp | 2 (INSERT + SELECT, inmutable) |

**Total**: 34 policies, 0 públicas, patrón path-based consistente con
`organization_id` como primer componente.

### 2.2 Hallazgos del diagnóstico (preliminares, por verificar en ETAPA 04)

1. **`clinical-records` y `office-receptions` sin UPDATE/DELETE policies**
   — archivos inmutables por diseño. Validar que esto es correcto y
   no una omisión accidental. Si lo es, documentarlo explícitamente.

2. **Path traversal**: todas las policies parsean `name` con
   `split_part(name, '/', N)` o `storage.foldername(name)[N]`. No está
   claro si Storage filtra `../` o `/` manipulado antes. Requiere test
   con cuenta QA.

3. **`app.try_uuid()` como guard**: extrae UUID del path. Si el path es
   malformado, retorna NULL y los IN `visible_org_ids()` fallan por NULL
   (igual que `anon`). Es seguro pero vale documentar la condición.

4. **Capturer tiene INSERT y DELETE en `claim-documents`**: patrón
   `app.capturer_storage_ok(name)` + `owner = auth.uid()`. Verificar
   que `capturer_storage_ok` restringe también por organization.

5. **`service_request_doc_register`** (detectado en ETAPA 03 PR 4, finding
   #3): endpoint DEFINER anon que registra docs en storage. Verificar
   que la función guard valida bucket + path antes de crear la entry.

### 2.3 Snapshot versionado

Ninguno de los 34 policies de storage está versionado en `supabase/migrations/`.
Un `supabase db reset` local no reproduciría la seguridad del Storage.

## 3. Plan de PRs

| PR | Alcance | Riesgo | Prod |
|---|---|---|---|
| ETAPA 04 PR 1 | Diagnóstico + documento de referencia | ninguno | sin apply |
| ETAPA 04 PR 2 | Snapshot versionado de `storage.buckets` + `storage.objects` policies | ninguno (snapshot-only) | sin apply |
| ETAPA 04 PR 3 | Correcciones identificadas en PR 1 (si aplican) | variable | requiere autorización + ventana |
| ETAPA 04 PR 4 | Cierre + revisión de advisors post-apply | variable | depende de PR 3 |

Si el diagnóstico de PR 1 no encuentra nada que corregir, PR 3 y PR 4
pueden fusionarse en un solo PR de cierre.

## 4. Metodología de audit (PR 1)

Para cada bucket, verificar:

1. **Path-structure**: ¿todas las operaciones (INSERT/SELECT/UPDATE/DELETE)
   usan la misma estructura de path? (p.ej. `{org_id}/{...}`)
2. **Guard consistente**: ¿todas las policies llaman al mismo guard
   `app.*()` para el mismo bucket?
3. **CRUD completo o inmutable explícito**: si faltan UPDATE/DELETE,
   documentar como "intencional (inmutable)" o corregir.
4. **Roles coincidentes**: ¿los roles permitidos en INSERT son un
   superset de los permitidos en SELECT/UPDATE/DELETE? (evita el caso
   "puedo subir pero no puedo leer lo que subí").
5. **Cross-org leak test**: con una cuenta QA desechable de la org A,
   intentar leer un path `orgB/...`. Debe fallar en todos los buckets.
6. **Path traversal test**: intentar `../` y `null\0` en el path.

## 5. Diseño del snapshot (PR 2)

Archivo: `supabase/migrations/20270205000000_core_domain_storage_snapshot.sql`

```sql
-- aplicada-primero: no aplica (snapshot, prod ya lo tiene).

-- 1. Buckets
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('avatars','avatars',false,1048576,ARRAY['image/jpeg','image/png','image/webp']),
  ...
ON CONFLICT (id) DO NOTHING;

-- 2. Policies de storage.objects (34 total, byte-a-byte de pg_get_expr)
DROP POLICY IF EXISTS client_hab_docs_insert ON storage.objects;
CREATE POLICY client_hab_docs_insert ON storage.objects
  AS PERMISSIVE FOR INSERT TO authenticated
  WITH CHECK (<expresión byte-a-byte>);

-- ... 33 bloques más
```

Idempotente (`DROP POLICY IF EXISTS` + `ON CONFLICT DO NOTHING`).
Ejecutar en `supabase db reset` reproduciría el estado prod.

## 6. Riesgos y mitigaciones

| Riesgo | Probabilidad | Impacto | Mitigación |
|---|---|---|---|
| Audit identifica cross-org leak | baja | **crítico** | PR 3 corrige; se usa migración + rollback |
| Path traversal explotable | baja | alto | Test con cuenta QA en PR 1 |
| `service_request_doc_register` escribe fuera de bucket esperado | media | alto | Leer código de la función, verificar `bucket_id` hardcodeado |
| Clinical-records sin UPDATE/DELETE es error | baja | medio | Entrevistar al patrón de uso — si es inmutable, documentar |

## 7. No alcance

- Agregar nuevos buckets
- Cambiar MIME permitidos o límites de tamaño
- Migrar archivos existentes
- Cambios en la UI / `js/services`

## 8. Siguiente paso

Si autorizás la propuesta:

1. **ETAPA 04 PR 1** (diagnóstico): abro inmediatamente. Documenta
   cada bucket contra los 6 criterios de §4. Si todo está OK, PR 1
   se cierra como "nada que corregir, solo versionar".
2. **ETAPA 04 PR 2** (snapshot): abro justo después. Snapshot
   byte-a-byte desde prod.
3. **ETAPA 04 PR 3**: solo si PR 1 encontró algo.
4. **ETAPA 04 PR 4**: cierre.

PR 1 y PR 2 son repo-only, sin cambios en prod. PR 3 (si existe)
requiere tu autorización y ventana.
