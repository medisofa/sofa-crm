# Diagnóstico de Storage — ETAPA 04 PR 1

Fecha: 2026-12-26
Alcance: 7 buckets, 34 policies, 16 funciones guard. Análisis estático
contra producción (`bpwjhgpzhzhiocoxrvzq`).

Metodología: para cada bucket, análisis contra 6 criterios:
1. Path-structure consistente
2. Guard interno consistente
3. CRUD completo o inmutabilidad explícita
4. Roles coincidentes INSERT↔SELECT↔UPDATE↔DELETE
5. Cross-org leak (análisis de guard, sin pentesting)
6. Path traversal (análisis de `try_uuid` + path parsing)

**No se intentó explotación** en prod (override de ETAPA: ingeniería
defensiva, no pentesting autónomo). Donde el análisis estático deja
duda se marca como "requiere test manual con cuenta QA".

---

## Resumen ejecutivo

| Bucket | Policies | Verdict | Severidad máxima |
|---|---|---|---|
| `avatars` | 4 (CRUD) | ✅ OK | — |
| `claim-documents` | 8 (CRUD + capturer + operations + 2 RESTRICTIVE) | ✅ OK | — |
| `clinical-records` | 2 (INSERT + SELECT, inmutable) | ✅ OK con nota | observación |
| `contracts` | 6 (CRUD por rol, sin UPDATE) | ✅ OK | — |
| `habilitation-documents` | 7 (CRUD + client + prospect + staff) | ⚠️ 1 hallazgo bajo | bajo |
| `intake` | 2 (INSERT anon + SELECT staff) | ✅ OK | — |
| `office-receptions` | 2 (INSERT + SELECT, inmutable) | ✅ OK con nota | observación |

**Sin hallazgos críticos ni altos**. Un hallazgo bajo + tres notas de
diseño. **Nada que corregir en PR 3**. ETAPA 04 puede cerrarse con
solo el snapshot versionado (PR 2) y el documento de cierre (PR 4).

## Diagnóstico por bucket

### 1. `avatars`

| Policy | CMD | Guard |
|---|---|---|
| `sofa_avatars_insert` | INSERT | `(storage.foldername(name))[1] = auth.uid()::text` |
| `sofa_avatars_select` | SELECT | idem |
| `sofa_avatars_update` | UPDATE | idem |
| `sofa_avatars_delete` | DELETE | idem |

- **Path**: `{auth.uid()}/{file}`. Cada usuario tiene su propia carpeta.
- **Guard**: idéntico en los 4 verbos. Compara el primer segmento del path
  con `auth.uid()`.
- **CRUD**: completo.
- **Roles**: no aplica rol-based (solo owner).
- **Cross-org**: N/A (bucket personal por usuario).
- **Path traversal**: `storage.foldername(name)[1]` retorna el primer
  segmento tras normalización interna de Supabase. `../` no escaparía
  a la raíz del bucket.

**Verdict: ✅ OK**

### 2. `claim-documents`

| Policy | CMD | Permissive | Guard |
|---|---|---|---|
| `sofa_claim_docs_insert` | INSERT | ✅ | `app.can(org, [super_admin,admin,billing,glosas,assistant,client])` |
| `sofa_claim_docs_insert_operations` | INSERT | ✅ | `app.can(org, [operations])` |
| `sofa_claim_docs_insert_capturer` | INSERT | ✅ | `app.capturer_storage_ok(name)` |
| `sofa_claim_docs_select` | SELECT | ✅ | `org IN app.visible_org_ids()` |
| `sofa_claim_docs_select_capturer` | SELECT | ✅ | `app.capturer_storage_ok(name)` |
| `sofa_claim_docs_delete` | DELETE | ✅ | `app.can(org, [super_admin,admin])` |
| `sofa_claim_docs_delete_capturer` | DELETE | ✅ | `owner = auth.uid() AND app.capturer_storage_delete_ok(name)` |
| `sofa_claim_docs_clinica_subir` | INSERT | ❌ RESTRICTIVE | cliente limitado: `claim_file_lot_ok(name)` |
| `sofa_claim_docs_clinica_ver` | SELECT | ❌ RESTRICTIVE | idem, para SELECT |

- **Path**: `{org_id}/{submission_id}/...`.
- **Guard**: `app.try_uuid((storage.foldername(name))[1])` extrae org;
  `IN visible_org_ids()` o `app.can(org, roles)` filtra. Capturer tiene
  ruta separada vía `capturer_storage_ok` que valida
  `submissions.organization_id = path[1] AND submissions.provider_id IN capturer_providers()`.
- **CRUD**: Insert (3 permissives + 1 restrictive), Select (2 + 1 restrictive),
  Delete (2). **No hay UPDATE**. Los archivos no se sobrescriben; se borran
  y re-suben.
- **Roles**: Insert permite super_admin, admin, billing, glosas, assistant,
  client, operations, capturer. Select permite la org entera +
  capturer. Delete solo super_admin/admin + capturer sobre lo que subió
  (con guard adicional de status editable).
- **Cross-org**: `visible_org_ids()` filtra correctamente. Capturer
  queda limitado a submissions cuyo `organization_id` coincide con
  `path[1]` Y cuyo `provider_id` está en su lista autorizada.
- **Path traversal**: `try_uuid(path[1])` retorna NULL si no es UUID.
  NULL `IN (SELECT ...)` → siempre false → acceso denegado. Safe.

**Verdict: ✅ OK**. Patrón robusto, multi-capa.

### 3. `clinical-records`

| Policy | CMD | Guard |
|---|---|---|
| `sofa_clinical_files_insert` | INSERT | `clinical_role(org)='medico' AND clinical_mfa_ok(org) AND clinical_patient_ok(org,patient) AND EXISTS patient` |
| `sofa_clinical_files_select` | SELECT | `clinical_role(org) IS NOT NULL AND clinical_mfa_ok(org) AND clinical_patient_ok(org,patient)` |

- **Path**: `{org_id}/{patient_id}/...`.
- **Guard**: cadena de 3 funciones: rol clínico válido en la org, MFA
  verificado (aal2 si `clinical_settings.require_mfa = true`), y
  relación médico-paciente establecida (via appointments o clinical_notes).
- **CRUD**: **solo INSERT + SELECT**. No hay UPDATE ni DELETE. Archivos
  clínicos **inmutables**.

  **Nota regulatoria**: la inmutabilidad es consistente con normativa
  de expediente médico (NOM-024 equivalente RD / SISALRIL). Un
  archivo cargado no se puede modificar ni borrar vía API. Ajuste o
  corrección requiere operación admin manual directa a Storage,
  idealmente auditada. Confirmar con ops que este es el patrón deseado.
- **Roles**: Insert solo para rol clínico `'medico'`. Select acepta
  `'medico'`, `'asistente'` (con `can_hc`) o `'emergencia'`
  (super_admin con `clinical_emergency_access` vigente).
- **Cross-org**: `clinical_role(p_org)` llama a `role_for_org(p_org)`
  que respeta el modelo del CORE (organización del user o cliente del
  operator con MFA). Correcto.
- **Path traversal**: `try_uuid(path[1])` y `try_uuid(path[2])` →
  NULL si malformed → `clinical_role(NULL)` retorna NULL (primera
  branch del CASE) → acceso denegado. Safe.

**Observación de diseño** (no es bug): `clinical_patient_ok` tiene
la rama:
```
when not exists (select 1 from public.providers x
                   where x.organization_id = p_org and x.user_id is not null)
then true
```
Es decir, si la organización no tiene ningún `providers.user_id`
enlazado (consultorio de un solo médico sin usuario propio), la
función retorna `true` incondicionalmente para cualquier paciente de
la org. Esto es por diseño ("CRM del pequeño médico individual") pero
si un atacante ya tiene rol clínico en una org Y esa org tiene
providers con user_id, podría intentar manipular `providers.user_id`
para activar esta rama. Es un gating indirecto que descansa en la
integridad de la tabla `providers`.

**Verdict: ✅ OK con observación**. Nada que corregir, documentar como
assumption del modelo.

### 4. `contracts`

| Policy | CMD | Guard |
|---|---|---|
| `sofa_contracts_insert` | INSERT | `app.can(org, [super_admin,admin])` |
| `sofa_contracts_insert_capturer` | INSERT | `app.can(org, [capturer])` |
| `sofa_contracts_insert_client` | INSERT | `app.can(org, [client])` |
| `sofa_contracts_insert_comercial` | INSERT | `app.can(org, [assistant,operations])` |
| `sofa_contracts_select` | SELECT | `org IN app.visible_org_ids()` |
| `sofa_contracts_select_capturer` | SELECT | `app.can(org, [capturer])` |
| `sofa_contracts_delete` | DELETE | `app.can(org, [super_admin])` |

- **Path**: `{org_id}/...`.
- **CRUD**: Insert (4 permissives), Select (2), Delete (1). **No hay UPDATE**.
- **Cross-org**: filter correcto vía `visible_org_ids` o `can`.
- **Roles**: Insert cubre super_admin, admin, capturer, client, assistant,
  operations. Select permite la org visible + capturer. Delete solo
  super_admin.

**Verdict: ✅ OK**.

### 5. `habilitation-documents`

| Policy | CMD | Guard |
|---|---|---|
| `sofa_hab_docs_insert` | INSERT | `app.can(org, [super_admin,admin,assistant])` |
| `client_hab_docs_insert` | INSERT | `clients/{org}/... AND role_for_org(org)='client'` |
| `prospect_hab_docs_insert` | INSERT | `prospects/{item}/... AND hab_prospect_doc_ok(name)` |
| `sofa_hab_docs_select` | SELECT | `app.can(org, [super_admin,admin,assistant,billing,auditor,client])` |
| `sofa_hab_client_docs_select` | SELECT | `clients/{org}/... AND app.hab_staff_reader()` |
| `client_hab_docs_select` | SELECT | `clients/{org}/... AND role_for_org(org)='client'` |
| `prospect_hab_docs_select` | SELECT | `prospects/{item}/... AND hab_prospect_doc_ok(name)` |
| `sofa_hab_docs_delete` | DELETE | `app.can(org, [super_admin,admin])` |

- **Path dual**: `clients/{org_id}/...` o `prospects/{item_id}/...`.
- **CRUD**: Insert (3), Select (4), Delete (1). No UPDATE.
- **Cross-org**: la mayoría usa `app.can(org, roles)` con org extraída
  de `(storage.foldername(name))[1]`. Correcto.

**⚠ HALLAZGO BAJO — `sofa_hab_client_docs_select` + `hab_staff_reader`**:

La policy `sofa_hab_client_docs_select` lee:
```sql
((bucket_id = 'habilitation-documents') 
 AND (split_part(name, '/', 1) = 'clients') 
 AND app.hab_staff_reader())
```

Y `hab_staff_reader()`:
```sql
exists (
  select 1 from organization_users ou
    join profiles p on p.id=ou.user_id and p.is_active and not p.must_change_password
   where ou.user_id = auth.uid() and ou.is_active
     and ou.role_code in ('assistant','operations','admin','super_admin','auditor','billing','glosas')
     and app.mfa_ok())
```

**El guard NO verifica que el staff pertenezca al operator cuyos
clientes son del `org_id` del path**. Es decir, cualquier staff
activo (con MFA) puede leer cualquier documento de habilitación de
cualquier organización cliente.

**Riesgo actual (modelo single-operator MEDISOFA)**: bajo. Todo el
staff de SOFA CRM pertenece al único operator que hay en el sistema,
y todas las orgs cliente son de ese operator. Entonces el acceso
cruzado dentro del mismo operator es el modelo de negocio esperado.

**Riesgo si el modelo cambia a multi-operator** (varios operadores
atendiendo clínicas distintas con sus propios staff): **alto**. Un
staff del operator A podría leer documentos de habilitación de
clínicas del operator B.

**Recomendación**: agregar filtro por `operator_id` en
`hab_staff_reader()` cuando SOFA se prepare para multi-operator.
Mientras el sistema sea single-operator, no es necesario corregir.

**Severidad**: **baja**. Documentado como deuda técnica que activa el
día que el modelo cambie.

**Verdict: ⚠️ OK con hallazgo bajo**.

### 6. `intake`

| Policy | CMD | Guard |
|---|---|---|
| `intake_anon_insert` | INSERT | `app.intake_puede_subir(name)` (anon-friendly) |
| `intake_staff_read` | SELECT | `app.can_operator(path[1], [...])` |

- **Path**: `{operator_id}/{upload_key}/...`.
- **CRUD**: Insert (anon permitido con token) + Select (staff con MFA).
- **Guard anon** (`intake_puede_subir`):
  ```
  exists (select 1 from service_requests r
           where r.upload_key = path[2]
             and r.operator_id::text = path[1]
             and r.expires_at > now()
             and r.status not in ('convertida','descartada'))
  ```
  Valida token + path consistency + TTL + estado.
- **Guard staff** (`can_operator`): valida que el user tiene rol en el
  operator del path, con MFA y profile activo.
- **No hay UPDATE/DELETE**: archivos intake inmutables.

**Verdict: ✅ OK**.

**Nota sobre `service_request_doc_register`** (endpoint anon DEFINER
identificado en ETAPA 03): verifica de forma independiente:
- `intake_by_token(p_token)` valida token
- `path[1] = r.operator_id::text` y `path[2] = r.upload_key` validan path
- Tamaño ≤ 10 MB, MIME en whitelist, max 40 archivos por request
- Bucket hardcodeado como `'intake'`

Dos capas (policy + DEFINER) con validación independiente. Robusto.

### 7. `office-receptions`

| Policy | CMD | Guard |
|---|---|---|
| `office_reception_files_insert` | INSERT | `app.office_reception_file_ok(name, true)` |
| `office_reception_files_read` | SELECT | `app.office_reception_file_ok(name, false)` |

- **Path**: `{org_id}/{reception_id}/...`.
- **CRUD**: Insert + Select. No UPDATE/DELETE.
- **Guard** (`office_reception_file_ok`, `SECURITY INVOKER`):
  ```
  exists(select 1 from office_receptions r
     where r.id = try_uuid(split[2])
       and r.organization_id = try_uuid(split[1])
       and (not p_write or (status='recibida' AND can(org, roles))))
  ```
- **Nota**: la función es `SECURITY INVOKER`, no DEFINER. Depende del
  RLS de `office_receptions` (que tras ETAPA 03 es
  `TO authenticated`). El EXISTS solo es true si el caller puede leer
  la fila de `office_receptions`, lo que requiere el guard
  `office_receptions_clinica_propio` (RESTRICTIVE) ya migrado.

**Verdict: ✅ OK**.

## Resumen de hallazgos

| # | Severidad | Bucket | Descripción | Acción |
|---|---|---|---|---|
| 1 | baja | habilitation-documents | `hab_staff_reader` no filtra por operator_id — riesgo latente si SOFA se vuelve multi-operator | documentar, no corregir ahora |
| 2 | observación | clinical-records | `clinical_patient_ok` tiene rama single-medico que da acceso incondicional si no hay `providers.user_id` | documentado como assumption |
| 3 | observación | clinical-records, office-receptions | sin UPDATE/DELETE — archivos inmutables | documentar como diseño regulatorio |
| 4 | observación | claim-documents, contracts | sin UPDATE — archivos no se sobrescriben | documentar como diseño |

**Nada crítico, nada alto**. PR 3 (correcciones en prod) **no se requiere**.

## Pruebas no ejecutadas (bloqueadas por alcance de ETAPA)

Los siguientes tests requerirían **cuenta QA desechable** y acceso
funcional a Storage. Quedan para una fase futura si se desea
elevación de garantía:

1. Cross-org leak test: subir archivo a `{orgA}/...` desde cuenta de
   orgB, verificar rechazo 403.
2. Path traversal test: subir con `name = '../other-org/leaked.pdf'`.
3. Clinical single-medico bypass: en org con providers.user_id, asumir
   rol clínico, intentar subir archivo a patient fuera de las
   relaciones autorizadas.
4. Habilitation cross-operator (requiere crear segundo operator en
   prod): staff del op1 intentar leer `habilitation-documents/clients/{org-op2}/...`.
5. Capturer cross-provider: capturer autorizado para provider X,
   intentar subir a path cuyo submission pertenece a provider Y.

Ninguno se intentó por respeto al override de ETAPA ("no ejecutes
pentesting autónomo"). Si ops quiere elevar la garantía más allá del
análisis estático, estos son los tests a hacer con cuenta QA en una
ventana de mantenimiento.

## Siguiente paso

**ETAPA 04 PR 2 — Snapshot versionado**: byte-a-byte de los 7 buckets +
34 policies para que `supabase db reset` reproduzca el estado prod.
PR repo-only, sin apply.

**ETAPA 04 PR 3**: **innecesaria**. No hay correcciones que hacer.

**ETAPA 04 PR 4 — Cierre**: documentación final de ETAPA 04 con este
diagnóstico + snapshot + decisión de no apply.
