# Cierre ETAPA 04 - Storage buckets audit + versionado

Fecha: 2026-12-27
Estado: ETAPA 04 cerrada. Diagnóstico completado, snapshot versionado,
cero correcciones requeridas en prod.

---

## Resumen de ejecución

| PR | Acción | Estado |
|---|---|---|
| #416 | Propuesta técnica (en draft) | documentación |
| #418 | PR 1 — Diagnóstico de los 7 buckets | ✅ merged |
| #417 | PR 2 — Snapshot versionado (7 buckets + 34 policies) | ✅ merged |
| PR 3 | Correcciones en prod | **no se requirió** |
| este PR | PR 4 — Cierre documental | pendiente de tu merge |

## Diagnóstico (resumido)

Análisis estático de los 7 buckets contra 6 criterios (path-structure,
guards, CRUD completo, roles coincidentes, cross-org leak, path
traversal). Detalle completo en `docs/DIAGNOSTICO_STORAGE_ETAPA_04.md`.

**Resultado**: 6 de 7 buckets sin observaciones. 1 hallazgo bajo
(deuda técnica latente activable solo si SOFA se vuelve
multi-operator) + 3 observaciones de diseño documentadas.

**Sin hallazgos críticos ni altos.** PR 3 no se requirió.

## Snapshot versionado

`supabase/migrations/20270205000000_core_domain_storage_snapshot.sql`
contiene byte-a-byte el estado actual de prod:
- 7 buckets (`storage.buckets`) con sus MIME types y límites
- 34 policies (`storage.objects`)

Idempotente: `ON CONFLICT DO NOTHING` + `DROP POLICY IF EXISTS` +
`CREATE POLICY`. Envuelto en `BEGIN/COMMIT`.

`supabase db reset` local ahora reproduce el estado completo del
Storage.

## Pruebas pendientes para fase futura (si aplica)

Análisis estático no reemplaza test funcional. Si ops decide elevar
la garantía más allá del análisis, los siguientes 5 tests requieren
cuenta QA desechable y ventana de mantenimiento:

1. Cross-org leak: subir archivo a path de otra org, verificar rechazo.
2. Path traversal: intentar nombres con `../` y `null\0`.
3. Bypass de `clinical_patient_ok` rama single-medico.
4. Cross-operator en habilitation-documents (requiere crear segundo
   operator, solo relevante si SOFA cambia modelo).
5. Cross-provider en capturer_storage_ok.

## Acumulado del proyecto de versionado (ETAPAS 01-04)

| ETAPA | Alcance | Objetos versionados |
|---|---|---|
| 01 | Versionado inicial de tablas base | ~30 tablas |
| 02 | Versionado + Pfinal de 94 tablas | 433 objetos |
| 03 | Hardening policies `TO PUBLIC` → `TO authenticated` | 29 policies migradas en prod |
| 04 | Storage buckets audit + snapshot | 7 buckets + 34 policies |

**Total post-ETAPA 04**: ~475 objetos del esquema versionados +
Storage completamente snapshot + policies de `public` y `storage`
hardenizadas a defensa en profundidad.

## Posibles ETAPAS futuras

Candidatos documentados a lo largo del recorrido, no empezados:

1. **ETAPA 05 — Edge Functions**: versionado + hardening. Las edge
   functions nunca han sido snapshot. Es la última capa sin control
   de versiones en el stack.
2. **Audit caso-por-caso de 544 funciones `SECURITY DEFINER`** en el
   schema `public` (listado en cierre de ETAPA 03). Trabajo grande,
   requiere muestreo + revisión por bloques funcionales.
3. **Audit de tokens de los 10 portales públicos** anon-DEFINER
   (identificados en ETAPA 03 PR 4): validar TTL, uso único, rate
   limiting.
4. **Hardening multi-operator preparatorio** para
   `hab_staff_reader` y otras funciones que asumen single-operator
   (hallazgo bajo de ETAPA 04).

Cada uno requiere alcance, propuesta técnica y PRs separados
siguiendo el patrón establecido.

## Cierre

ETAPA 04 cerrada sin apply a producción. Storage ahora está
versionado y auditado estáticamente. La deuda técnica identificada
queda documentada y priorizada.
