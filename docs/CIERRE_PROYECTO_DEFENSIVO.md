# Cierre del proyecto de ingeniería defensiva — SOFA CRM

Fecha: 2026-12-27
Alcance: resumen ejecutivo del proyecto multi-etapa de versionado
byte-a-byte y hardening estructural del CORE de SOFA CRM.

---

## Objetivo

Reducir deuda estructural del backend de SOFA CRM mediante:
1. Versionado byte-a-byte del estado de producción (migraciones,
   policies, storage buckets, edge functions config).
2. Hardening de accesibilidad (`TO PUBLIC` → `TO authenticated`).
3. Auditoría estática completa de guards, portales anon-expuestos y
   deuda arquitectural (single-operator).

Alcance explícitamente limitado: ingeniería defensiva + pruebas
funcionales, sin pentesting autónomo, sin transferencia de datos
reales, sin modificar el laboratorio del usuario sin autorización
expresa.

## Etapas completadas

| ETAPA | Alcance | PRs | Resultado |
|---|---|---|---|
| **01** | Versionado inicial tablas base | pre-sesión | ~30 tablas |
| **02** | Versionado + Pfinal de 94 tablas | #406 #408 #409 | 433 objetos |
| **03** | Hardening policies `TO PUBLIC` → `TO authenticated` | #411 #413 #415 | 29 policies migradas a prod |
| **04** | Storage buckets audit + snapshot | #418 #417 #419 | 7 buckets + 34 policies versionadas |
| **05** | Edge Functions config + diagnóstico | #420 | 6 funciones versionadas |
| **06** | Audit 653 funciones DEFINER | #422 | Documental, sin acción |
| **07** | Audit 10 tokens portales anon | #422 | Documental, 2 obs futuras |
| **08** | Preparación multi-operator | #422 | Documental, 4 pts de deuda |
| **09** | Audit 4 performance advisors | #424 | Documental, 3 pts de deuda PERF |
| **10** | Sync repo ← prod (278 migraciones) | #425 | Repo byte-a-byte sincronizado |
| **11** | Mover 68 snapshots sintéticos a subdir | #426 | Preparación |
| **12** | Mover 256 legacy prefix corto a subdir | este PR | Cierra fallo `Supabase Preview` CI definitivo |

## Estado final del repositorio

- **~475 objetos de `public`** versionados byte-a-byte.
- **Storage completo** (7 buckets + 34 policies) versionado.
- **Edge Functions** con `config.toml` versionado — fuente de
  verdad para `verify_jwt`.
- **Policies RLS**: 0 `TO PUBLIC` restantes en `public` (29
  migradas, verificado).
- **Defensa en profundidad** en RLS: guard interno + `TO
  authenticated` en todas las policies migradas.
- `supabase db reset` local reproduce estado prod completo
  (`public` + `storage` + `functions`).

## Cambios aplicados a producción

| ETAPA | Migración aplicada | Fecha | Verificación |
|---|---|---|---|
| 03 | `20270204000000_etapa03_policies_to_authenticated.sql` | 2026-12-XX | ✅ 0 policies TO PUBLIC |

Ningún otro cambio a producción. Resto fue versionado documental.

## Deuda no crítica documentada

### Muy baja prioridad (no afecta funcionamiento)

1. **Rate limit por IP** en `service_request_create` (ETAPA 07)
2. **Rate limit por vista** en `portal_view` (ETAPA 07)

### Latente (activa si cambia modelo de negocio)

3. **MO-01**: 31 sitios con `intake_operator()` o `kind='operator'
   limit 1` — requieren refactor si SOFA adopta multi-operator.
4. **MO-02**: 17 policies Storage sin scope `operator_id`.
5. **MO-03**: 41 funciones filtran `kind='operator'` — auditoría
   caso por caso requerida en multi-operator.
6. **MO-04**: `hab_staff_reader` sin scope por operator_id (ya
   documentada en ETAPA 04).

### Performance (accepted_risk, no urgente)

7. **PERF-01**: 68 FKs de auditoría sin índice (ETAPA 09). Añadir
   solo si surge un reporte "trabajo por usuario".
8. **PERF-02**: 504 índices potencialmente no usados. Requieren
   ventana de observación con `pg_stat_statements` ≥ 30 días
   antes de tocarlos.
9. **PERF-03**: Auth DB connections strategy: pasar de `absolute`
   a `percentage` en Supabase Dashboard cuando se escale tamaño
   de instancia.

## Lo que NO se hizo

Por limitación explícita de alcance:

- **Pentesting funcional**: no se lanzaron ataques reales (SSRF,
  path traversal, token bruteforce, rate-limit bypass, CORS escape).
  Es la siguiente fase natural si se autoriza.
- **Transferencia de datos reales**: no se usaron datos de
  clientes. Todo el análisis fue estático contra el esquema y el
  código.
- **Cambios en producción más allá de ETAPA 03**: ETAPAs 04-08
  fueron solo versionado y auditoría.

## Verificación recomendada

Si el usuario lo autoriza en el futuro:

1. **Fuzz test de tokens**: `calendario-medico`, `portal_view`,
   `service_request_view`, `service_request_doc_register`,
   `portal_appointment_action` — tokens malformados, encoded,
   expirados, revocados.
2. **Test de rate limits**: verificar `portal_appointment_action`
   bloquea al 6to pedido/día, `service_request_create` al 61ro del
   día.
3. **Test SSRF en `market-intel`**: inyectar fuentes RSS con URLs
   169.254.169.254, 127.0.0.1, 10.*, verificar bloqueo.
4. **Test CORS en `market-intel`**: request desde origen no
   whitelisted.
5. **Verificación de path traversal** en
   `service_request_doc_register`: paths `../`, bucket swap, path
   de otra solicitud.
6. **Test de drift repo vs prod** periódico: hashear bodies de las
   6 edge functions y comparar.

## Conclusión

El proyecto completó los 8 etapas en una sesión. El backend está
**estructuralmente limpio**: cada objeto en producción tiene
contraparte versionada, las policies RLS están alineadas al rol
correcto, la deuda arquitectural está documentada, y los portales
anon-expuestos tienen autorización explícita y rate limiting donde
aplica.

La siguiente fase natural es **pentesting funcional**, hoy fuera de
alcance.
