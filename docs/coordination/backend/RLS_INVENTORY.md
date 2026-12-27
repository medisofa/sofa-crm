# RLS_INVENTORY — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Inventario de políticas de Row Level Security. Sensibilidad alta: ya hubo precedente de fuga entre organizaciones.

---

## 1. Resumen

| Schema | Políticas |
|---|---:|
| `public` | **375** |
| `app` | **10** |
| **Total** | **385** |

## 2. Modelo de autorización (reconstruido desde funciones del CORE)

SOFA no evalúa `auth.uid()` directamente en las políticas: toda policy delega en **funciones del CORE** que calculan el acceso en base a:

- Organizaciones visibles al usuario (`visible_org_ids(uid)`)
- Rol del usuario en una organización concreta (`role_for_org(uid, org_id)`)
- Capacidad de ver pacientes clínicos (`clinical_role(uid, org_id)` + `patient_access(...)`)
- Freshness de MFA (`mfa_ok()`, `mfa_fresh()`, `require_mfa_fresh()`)

Estas 11 funciones son el **núcleo del modelo de seguridad** y están documentadas en `MIGRATION_STATUS.md` §4.4. **No están versionadas en el repo** — hallazgo crítico.

## 3. Patrón canónico de RLS en SOFA

```sql
-- Patrón más común (cliente/staff viendo datos de su organización):
create policy <nombre> on <tabla>
for select using (
  organization_id = any(public.visible_org_ids(auth.uid()))
);

-- Con exigencia de rol:
create policy <nombre> on <tabla>
for update using (
  public.role_for_org(auth.uid(), organization_id) in ('admin','billing')
);

-- Clínico (requiere clinical_role):
create policy <nombre> on <tabla>
for select using (
  public.patient_access(auth.uid(), patient_id)
);

-- Para endpoints sensibles (MFA):
create policy <nombre> on <tabla>
for update using (
  public.mfa_fresh() AND public.role_for_org(auth.uid(), organization_id) = 'super_admin'
);
```

## 4. Hallazgos durante inventario

### 4.1 Divergencia `assistant` vs `asistente`

El schema tiene usuarios con ambos `role_code`. Verificar si las políticas que filtran por `role_for_org(...) = 'assistant'` también cubren `'asistente'`, o si estamos silenciosamente excluyendo a un usuario.

**Tarea para QA**: `select ... where role_for_org(auth.uid(), org_id) = 'assistant'` ejecutado como usuario con `role_code = 'asistente'` ¿devuelve filas o no? Si no, hay una fuga de permisos (falta acceso) o una convención inconsistente.

### 4.2 Fusiones de políticas múltiples (`multiple_permissive_policies`)

El PR [#337](https://github.com/medisofa/sofa-crm/pull/337) (abierto, autoría Claude) propone fusionar 20 `multiple_permissive_policies` en 7 tablas. La causa raíz es tener dos `FOR SELECT USING (...)` sobre la misma tabla para cubrir dos casos distintos — Postgres evalúa las dos en cada query, lo que degrada performance sin aportar seguridad.

**Pendiente**: revisar PR antes de merge. Dos lentes:
- ¿Las dos políticas fusionadas son realmente equivalentes al `OR` lógico?
- ¿Alguna es `TO authenticated` y la otra `TO anon`? Si sí, no son fusionables sin cuidado.

### 4.3 Revocación de EXECUTE a `anon` en funciones DEFINER internas

El PR [#336](https://github.com/medisofa/sofa-crm/pull/336) revoca EXECUTE a `anon` para 3 funciones `SECURITY DEFINER` que no debían ser llamables sin auth.

**Pendiente**: identificar cuántas más de las 948 funciones `SECURITY DEFINER` tienen `GRANT EXECUTE TO anon` sin justificación. Query sugerida:

```sql
SELECT n.nspname, p.proname
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prosecdef = true
  AND n.nspname IN ('public', 'app')
  AND has_function_privilege('anon', p.oid, 'EXECUTE');
```

### 4.4 Vistas y RLS

Las 46 vistas de `public` **no tienen RLS propia** (Postgres no soporta RLS sobre vistas regulares). La seguridad depende de:

1. Que la vista sea `SECURITY INVOKER` (default) y herede la RLS de las tablas subyacentes.
2. O que el acceso a la vista esté restringido por `GRANT` explícito.

**Riesgo**: una vista `SECURITY DEFINER` sobre tablas con RLS **bypassea la RLS**. El workflow `.github/workflows/migrations-view-security-ci.yml` ya existe en el repo — verificar qué cubre.

## 5. Buckets de Storage y sus políticas

Hay **7 buckets privados**. Cada uno tiene políticas en `storage.objects` que deben coincidir con los patrones de §3. **Esta es el área donde ya hubo una fuga** (ver `CLAUDE.md` §1).

**Trabajo pendiente para completar este inventario**:

- Listar los 7 buckets por nombre.
- Documentar qué rol puede `SELECT` / `INSERT` / `UPDATE` / `DELETE` en cada uno.
- Verificar que el path pattern (`<org_id>/...`) esté validado en cada policy.

No se completa aquí por evitar query innecesaria sin coordinación con Codex (él puede nombrar qué buckets sabe de uso en frontend).

## 6. Riesgos conocidos

| Riesgo | Impacto | Mitigación actual |
|---|---|---|
| Fuga entre orgs por vista mal definida | Alto | Workflow `migrations-view-security-ci.yml` |
| Fuga por bucket con policy mal pattern | Alto | Ninguna automatizada; revisión manual |
| `SECURITY DEFINER` sin `search_path` fijado | Alto (RCE) | Ninguna automatizada |
| `GRANT TO anon` no intencional | Alto (data leak) | PR #336 parcial |
| `multiple_permissive_policies` | Medio (perf) | PR #337 parcial |
| Funciones CORE no versionadas | Alto (reproducibilidad) | PR 3 del roadmap de #346 |

## 7. Tareas abiertas

Ver `BACKEND_PENDING.md` §RLS.
