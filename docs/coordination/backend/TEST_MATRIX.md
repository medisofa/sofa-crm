# TEST_MATRIX — Matriz de pruebas defensiva de backend

> **Responsable**: Claude · **Etapa**: 01 · **Actualizado**: 2026-12-22
> Qué comprobar para cada cambio de backend, para que ningún cambio (de Claude o de Codex vía servicios) rompa silenciosamente otro flujo.

---

## 1. Dimensiones de la matriz

Toda prueba defensiva se cruza por 4 dimensiones:

- **Rol**: `super_admin`, `admin`, `billing`, `assistant`/`asistente`, `capturer`, `glosas`, `auditor`, `client`
- **Organización**: propia (la del usuario) vs ajena (otra org que no le toca)
- **Módulo**: auth, agenda, pacientes, reclamaciones, facturación, hospital, documentos, comunicaciones, support view
- **Operación**: SELECT, INSERT, UPDATE, DELETE, EXECUTE (sobre funciones), READ/WRITE sobre Storage

## 2. Núcleo mínimo (debe correr en cada PR de backend)

### 2.1 Autenticación y MFA

| Caso | Entrada | Esperado |
|---|---|---|
| T-AUTH-01 | Login con credencial válida | `auth.uid()` no nulo, `role_for_org` devuelve rol correcto |
| T-AUTH-02 | Acceso a endpoint `mfa_fresh=true` sin reautenticar | 42501 / mensaje "requiere MFA reciente" |
| T-AUTH-03 | Equipos de confianza expirados | MFA se re-exige al siguiente endpoint sensible |
| T-AUTH-04 | Usuario inactivo (`is_active=false`) | Todas las policies devuelven 0 filas |
| T-AUTH-05 | Usuario con 2 orgs | `visible_org_ids()` devuelve las 2 |

### 2.2 Aislamiento multi-org (crítico — ya hubo fuga histórica)

| Caso | Entrada | Esperado |
|---|---|---|
| T-ORG-01 | Usuario de org A consulta pacientes de org B | 0 filas, no error |
| T-ORG-02 | Usuario de org A intenta UPDATE sobre fila de org B | 42501 |
| T-ORG-03 | Storage: usuario A lista bucket con path `<orgB>/...` | 0 objetos visibles |
| T-ORG-04 | `super_admin` ve múltiples orgs | Sí, según `visible_org_ids()` |
| T-ORG-05 | Vista `SECURITY DEFINER` consultada por usuario de org A | Solo filas de org A (verificar que la vista hereda RLS) |

### 2.3 Roles duplicados (`assistant` vs `asistente`)

| Caso | Entrada | Esperado |
|---|---|---|
| T-ROLE-01 | Usuario con `role_code='assistant'` accede a módulo donde `app.can(org, ARRAY['assistant'])` se chequea | Sí |
| T-ROLE-02 | Usuario con `role_code='asistente'` (typo) accede al mismo módulo | **Debe comportarse igual** (o decidir cuál es el canónico) |
| T-ROLE-03 | Grep de `js/utils/permissions.js`: ¿`FAMILIAS_ROL` menciona ambos? | Verificar |

**Decisión pendiente**: ¿unificar en `assistant` (inglés) o `asistente` (español)? Dejar coherente con el resto (`administrador`, `cliente`, `capturer` — mezcla ya). Favor Gustavo decide.

### 2.4 Funciones `SECURITY DEFINER` con anon EXECUTE

| Caso | Entrada | Esperado |
|---|---|---|
| T-DEF-01 | Llamada sin JWT a función DEFINER de portal público (ej. `portal_view('invalid-token')`) | Devuelve `null` o error de token, nunca lista filas |
| T-DEF-02 | Llamada sin JWT a función DEFINER interna que exige `auth.uid()` (ej. `confirm_held_appointment`) | 42501 "requires authenticated user" |
| T-DEF-03 | Query advisor `anon_security_definer_function_executable` | ≤ 7 (las legítimas de portal) después de PR #336 completamente aplicado |
| T-DEF-04 | Advisor incluye `app.mfa_fresh()` o `app.require_mfa_fresh()` | **Nuevo hallazgo**: probablemente debería revocarse |

**Hallazgo abierto (reportado en #336)**: a 2026-12-22 las 3 funciones de #336 siguen con anon EXECUTE pese al comentario.

### 2.5 Edge Functions

| Caso | Entrada | Esperado |
|---|---|---|
| T-EDGE-01 | `admin-users`: POST sin JWT | 401 |
| T-EDGE-02 | `admin-users`: POST con JWT de `assistant` | 403 (no es super_admin) |
| T-EDGE-03 | `calendario-medico`: token válido | iCal 200 |
| T-EDGE-04 | `calendario-medico`: token inválido | 404 (no 200 con "empty") |
| T-EDGE-05 | `market-intel`: POST sin JWT | **debe verificarse** (hoy devuelve 200 — ¿expone PII?) |
| T-EDGE-06 | `enviar-correos`: email_queue vacío | OK, 0 enviados, no error |

### 2.6 Storage

Para cada uno de los 7 buckets:

| Caso | Entrada | Esperado |
|---|---|---|
| T-STOR-01 | `insert` con path `<org_propia>/...` | OK |
| T-STOR-02 | `insert` con path `<otra_org>/...` | 42501 |
| T-STOR-03 | `select` lista bucket | solo paths de orgs visibles |
| T-STOR-04 | `download` de objeto de otra org cuando se conoce el path | 42501 |
| T-STOR-05 | `delete` propio | OK |
| T-STOR-06 | `delete` ajeno | 42501 |

## 3. Validación por módulo (dominio × operación)

### 3.1 Agenda

| Rol | Ver citas propias | Ver citas de otro médico misma org | Ver otra org | Crear cita | Modificar cita de otro | Cancelar propia |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| super_admin | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| admin | ✓ | ✓ | ✗ | ✓ | ✓ | ✓ |
| billing | ✓ | ✓ | ✗ | ✗ | ✗ | ✗ |
| assistant | ✓ (de sus providers) | — | ✗ | ✓ | ✗ | ✓ |
| capturer | ✓ (de sus líneas) | — | ✗ | ✗ | ✗ | ✗ |
| client (portal) | ✓ (solo del paciente) | ✗ | ✗ | solo vía portal | ✗ | ✓ (propia del paciente) |

### 3.2 Reclamaciones

| Rol | Listar | Crear borrador | Enviar | Aprobar glosa | Marcar pagada |
|---|:---:|:---:|:---:|:---:|:---:|
| super_admin | ✓ | ✓ | ✓ | ✓ | ✓ |
| billing | ✓ | ✓ | ✓ | ✗ | ✓ |
| glosas | ✓ | ✗ | ✗ | ✓ | ✗ |
| capturer | ✓ (sus líneas) | ✓ | ✗ | ✗ | ✗ |
| client | ✓ (sus propias) | ✗ | ✗ | ✗ | ✗ |

### 3.3 Documentos (Storage)

| Rol | Subir a bucket X | Descargar | Eliminar | Comentar |
|---|:---:|:---:|:---:|:---:|
| super_admin | ✓ | ✓ | ✓ | ✓ |
| billing | ✓ | ✓ | ✗ | ✓ |
| client | ✓ (portal público con token) | ✓ (propio) | ✗ | ✗ |

Completar matriz para los 7 buckets por nombre cuando se tengan los nombres (falta inventario — `BACKEND_INVENTORY.md` §5).

## 4. Pruebas de rendimiento mínimas

Para cualquier PR que toque RLS o joins grandes:

| Prueba | Métrica | Umbral aceptable |
|---|---|---|
| `EXPLAIN ANALYZE` de la query canónica del módulo | tiempo + plan | < 100 ms en dataset sintético de 1 org × 100 citas × 20 reclamaciones |
| `multiple_permissive_policies` advisor | conteo | 0 (post-#337) |
| `anon_security_definer_function_executable` advisor | conteo | ≤ 7 (portal legítimo) |
| Edge Function cold start | tiempo | < 1 s |

## 5. Flujos end-to-end (recomendados para QA manual con cuentas sintéticas)

1. **Super admin crea org nueva → asigna 1 médico + 1 secretaria + 1 cliente → crea cita → recepción marca llegada → sala de espera la ve → consulta termina → historia clínica queda firmada.**
2. **Capturer entra al portal → carga factura → sube documentos → envía reclamación → secretaria ve en bandeja → billing la marca como pagada.**
3. **Cliente recibe link al portal → confirma cita → el día llega → recepción la marca → cliente pasa.**
4. **Médico pide MFA por acción sensible (firma de historia) → reautentica → acción se registra → equipo de confianza se actualiza.**

## 6. Herramientas disponibles para correr esto

| Herramienta | Qué cubre | Estado |
|---|---|---|
| Workflows en `.github/workflows/` | Varios: `migrations-applied-first`, `migrations-view-security-ci`, `version-bump-guard`, `smoke-import-check`, `claim-preaudit-tests`, `sofa-security-harness`, `static-app-ci`, `mvp-v1-ci` | Revisar qué cubre cada uno |
| Scripts en `tests/` (del PR #313) | Agenda context/navigation, clinical RLS, document storage, submissions scope, capture projection | Aún no mergeado |
| Supabase advisors (automático) | `multiple_permissive_policies`, `anon_security_definer_function_executable`, `rls_disabled_in_public`, etc. | Consultable con MCP `get_advisors` |

## 7. Tareas abiertas sobre testing

- [ ] Inventariar qué cubre cada workflow (no documentado).
- [ ] Completar tabla §3 por los 11 módulos del CRM.
- [ ] Unificar scripts de PR #313 con un smoke-test runner único que cualquier PR pueda correr localmente.
- [ ] Corre esta matriz contra el seed sintético cuando exista (PR 4 del roadmap de #346).
