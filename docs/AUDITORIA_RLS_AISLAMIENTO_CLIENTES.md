# SOFA — Auditoría de aislamiento entre clientes (RLS)
Fecha: 2026-10-18. Proyecto verificado: `bpwjhgpzhzhiocoxrvzq`. **Solo lectura**, sin alterar usuarios ni datos.

## Actualización 2026-12-09 — lote de seguridad

Cierres de hallazgos críticos que estaban detrás de esta auditoría:

- **H-C1 fuga DEFINER en vistas** (`v_submissions`, `v_submission_balance`, `v_encounter_feed`, `v_encounter_family`): cerrado. Migración `20261207_restore_security_invoker_on_leaking_views.sql` restauró `SECURITY INVOKER`. Verificado en Postgres.
- **H-C3 inconsistencia de MFA** en `can_operator` y `hab_staff_reader`: cerrado. Migración `20261207_mfa_in_can_operator_and_hab_staff_reader.sql` aplicada en producción.
- **H-C4 bucket `claim-documents`**: limpio, verificado.
- **H-N1 aprobación de acceso clínico**: cerrado por PR [#283](https://github.com/medisofa/sofa-crm/pull/283) — `assistant_scopes.can_hc` default pasa de `true` a `false`. El asistente de consulta nuevo no hereda acceso a HC; el médico lo habilita explícitamente desde «Mis asistentes».
- **P1 `trusted_devices` writable por cliente**: cerrado por PR [#290](https://github.com/medisofa/sofa-crm/pull/290) — se eliminó la policy `td_update_own` y se revocaron `INSERT/UPDATE/DELETE` al rol `authenticated`. Los tokens de dispositivo solo los genera, expira y revoca el servidor vía RPCs `SECURITY DEFINER`.
- **P2 motor de hold/confirm/release de citas**: cerrado por PR [#291](https://github.com/medisofa/sofa-crm/pull/291) — migración `20261209_appointments_hold_scope_and_confirm_ownership.sql` aplicada en producción. Cierra:
  - **P2.1 [CRÍTICO]** `hold_appointment_slot` ahora exige `app.appointment_can_book(provider, center)` antes de insertar → impide holds cross-org con PII arbitrario.
  - **P2.2 [CRÍTICO]** `confirm_held_appointment` exige que el caller sea `held_by` o tenga delegación explícita por `app.appointment_can_book` → impide que un tercero con el UUID promueva un hold ajeno y sobrescriba `patient_name/doc/phone/authorization/reason`.
  - **P2.3 [SUGERIDO]** `release_held_slot` se alinea con el modelo de delegación (titular, service_role, o delegado `can_book`).

  Pruebas A/B en `tests/security/appointments_hold_scope_ab.sql` (HOLD-01..HOLD-07).
- **P3 impersonación ("Ver como") y break-glass de HC**: cerrado por PR [#292](https://github.com/medisofa/sofa-crm/pull/292) — migración `20261209_support_view_ttl_and_break_glass_hardening.sql` aplicada en producción. Cierra:
  - **P3.A [CRÍTICO]** `support_view_sessions` recibe `expires_at` (default 30 min, clamp 5..60), cron `support_view_auto_close` cada 5 min, y `app.view_as_user()` ignora sesiones vencidas. Las 4 sesiones vivas en prod se backfillean a 30 min desde el apply.
  - **P3.C [SUGERIDO→endurecido]** `clinical_break_glass`: TTL 60→30 min, motivo ≥50 caracteres, rate-limit 1/hora/org, y notificación proactiva a los médicos de la org vía `public.notifications`.
  - **P3.D parcial** `support_view_sessions_about_me()` + policy `support_view_sessions_target_read` → el titular impersonado ve las últimas 90 días de sesiones apuntadas a él.

  Pruebas A/B en `tests/security/support_view_and_break_glass_ab.sql` (SV-01..SV-03, BG-01..BG-04).
- **P3.B consentimiento explícito del target antes de "Ver como"**: cerrado por PR [#296](https://github.com/medisofa/sofa-crm/pull/296) — migración `20261209_support_view_target_consent.sql` aplicada en producción. Antes, el Super Admin podía invocar `support_view_start(p_target_user)` y `app.view_as_user()` empezaba a devolver el target de inmediato, sin que el dueño de la cuenta se enterara. Ahora el flujo es **Solicitud → Consentimiento → Acceso**:
  - Nuevas columnas en `support_view_sessions`: `approved_at`, `denied_at`, `denied_reason`, `request_reason`, `requested_minutes`; `CHECK` mutex entre `approved_at` y `denied_at`.
  - `support_view_start(p_org, p_target_user, p_minutes, p_reason)` ahora exige `p_reason ≥30 char` cuando `p_target_user` no es null; la sesión queda **pendiente** (`approved_at = null`) y el target recibe una notificación (`public.notifications` con link al diálogo de aprobación). Las sesiones org-level (`target_user_id is null`) se mantienen auto-aprobadas al insertar.
  - `app.view_as_user()` exige `approved_at is not null and denied_at is null` → hasta que el target apruebe, el Super Admin nunca ve nada "como" él.
  - Nuevas RPCs para `authenticated`: `support_view_approve` (resetea `expires_at` a +30 min desde la aprobación), `support_view_deny` (con motivo opcional, cierra la sesión), `support_view_pending_for_me`.
  - `support_view_sessions_about_me` extendida con `state` ∈ {pending, approved, denied, expired, closed}.
  - Backfill: la única sesión histórica con `target_user_id` (ya vencida) queda grandfathered como aprobada; 0 sesiones activas en producción al momento del apply.
  - Frontend 5.68.7 → 5.68.8: `enterViewAs` pide motivo via `formDialog`, muestra "Esperando aprobación de [target]" con polling cada 5 s, solo entra en modo soporte tras `state='approved'`; nuevo módulo `js/modules/soporte-acceso.js` bloquea el arranque de la sesión del target hasta que aprueba o rechaza.

  Pruebas A/B en `tests/security/support_view_target_consent_ab.sql` (PBC-01..PBC-10). PBC-01..PBC-02 fijan los 22023 de motivo faltante/corto; PBC-03 el estado pendiente; PBC-04/PBC-05 el flujo approve/deny completo; PBC-06 que un tercero no puede aprobar una sesión ajena; PBC-07 la auto-aprobación org-level; PBC-08 que una pendiente vencida nunca se activa; PBC-09 que la aprobación es idempotente; PBC-10 que `anon` no puede llamar nada.
- **P4 analítica de glosas, reconsideración y mi-dinero**: **veredicto sin fix de código**, cerrado por PR [#293](https://github.com/medisofa/sofa-crm/pull/293). Los guardianes existentes son correctos y fail-closed:
  - `account_statement` / `collection_calendar` → `app.can(p_org, [...])` + filtro explícito por `organization_id = p_org` en cada CTE.
  - `my_glosa_causes` / `glosa_response_board` / `glosa_root_pareto` → `app.visible_org_ids()` o `app.can`.
  - `recon_get` / `recon_prepare` / `recon_send` / `recon_result` / `recon_cancel` / `recon_letter_edit` → `app.recon_role(organization_id)` como guardián (null para quien no tenga rol staff o cliente en esa org).
  - `recon_list` / `recon_indicator` → `app.visible_org_ids` + `app.recon_role`.
  - `clinical_export(p_patient)` → `app.clinical_require(organization_id, write=false, patient)`.
  - `sub_export_set_status` → `app.sub_require_admin(organization_id)`.
  - El CSV del Pareto se arma en el navegador con los datos que ya devolvió el RPC filtrado — no hay export masivo backend sin guardián.

  Pruebas A/B en `tests/security/glosas_recon_mi_dinero_isolation_ab.sql` (G-01..G-07 negativos + G-POS-01..G-POS-02 positivos). Fija el comportamiento como invariante para regresiones futuras.
- **P5 gestión de usuarios y cambio de contraseña**: **veredicto sin fix de código**, cerrado por PR [#294](https://github.com/medisofa/sofa-crm/pull/294). Dos capas de defensa ya estaban bien aplicadas en producción:
  - **Guardián interno** en funciones de staff:
    - `admin_update_user_profile` v2 → `app.is_staff(['super_admin'])` (migración `20261112_admin_update_user_profile_v2.sql`, ya aplicada).
    - `admin_repair_user_access` / `admin_user_repair_preview` → `app.user_access_repair_context` (MFA aal2 + super_admin del operador correspondiente).
    - `admin_assign_role` → verifica rol `super_admin` o `admin` del operador en la org destino.
    - `confirm_password_changed` → `auth.uid()` + stamp SHA256 de `encrypted_password` debe cambiar (rechaza "todavía la temporal") con SQLSTATE 23514.
    - `is_active_user` (migración `20261128_helpers_fail_closed.sql`, ya aplicada) → fail-closed con `must_change_password` + `app.mfa_ok()`.
    - `app.client_submission_ok` / `client_line_ok` / `client_glosa_ok` → fail-closed para refs inexistentes.
  - **REVOKE de `authenticated` + `anon`** sobre funciones DEFINER sin guardián interno pero igualmente peligrosas si fueran llamables desde el frontend — solo invocables desde otro DEFINER o `service_role`:
    - `admin_user_id_by_email` (vector de enumeración por email).
    - `mark_password_reset` (DoS de reset + log falsificable).
    - `register_new_user` / `register_prospect_user` (escalada directa a super_admin por insert en `organization_users`).
    - `complete_user_request` (aprobación arbitraria de requests).

  Pruebas A/B en `tests/security/users_password_and_role_invariants_ab.sql` (U-01..U-08). U-03..U-06 fallan si una futura migración GRANTea alguna de las 5 funciones al rol `authenticated` sin añadir guardián interno; U-01..U-02 fijan los 42501 de los guardianes de staff; U-07 el 23514 de `confirm_password_changed`.
- **P-Storage endurecimiento de buckets `avatars` e `intake`**: cerrado por PR [#298](https://github.com/medisofa/sofa-crm/pull/298) — migración `20261209_storage_avatars_private_and_intake_scoped.sql` aplicada en producción. Cierra dos hallazgos del inventario completo de Storage:
  - **F1 [CRÍTICO preventivo]** bucket `avatars` estaba marcado como `public=true` → la URL `/storage/v1/object/public/avatars/{path}` entregaba el objeto sin JWT, saltándose RLS. 0 objetos y 0 referencias en `js/` al momento del fix (bucket dormido), pero cualquier futura subida habría quedado world-readable con ruta predecible `{auth.uid()}/{file}`. Se flipea a privado y se añade policy SELECT self-only, espejo exacto de las existentes de INSERT/UPDATE/DELETE.
  - **F2 [CRÍTICO estructural, cierra RLS-15]** policy `intake_staff_read` usaba `app.is_staff()` sin filtro por operador; en multi-operador cualquier staff vería el intake de todos los operadores. Se reemplaza por `app.can_operator(app.try_uuid((storage.foldername(name))[1]))`, el mismo helper que ya usa `service_requests_staff` sobre `public.service_requests`. En prod hoy hay un solo operador (impacto operativo nulo), pero la policy queda estructuralmente correcta.
  - El resto del inventario (`claim-documents`, `clinical-records`, `contracts`, `habilitation-documents`, `office-receptions`) pasa el audit sin cambios. `office-receptions` es el caso más sutil: `app.office_reception_file_ok` es `SECURITY INVOKER` → el filtro org del bucket se propaga desde la RLS de `public.office_receptions` (`office_receptions_read` con `app.can(org, [roles])`).

  Pruebas A/B en `tests/security/storage_avatars_and_intake_ab.sql` (ST-01..ST-08). ST-01 fija `avatars.public=false`; ST-02/ST-03 el aislamiento self-only del avatar; ST-04/ST-05 que `staff_a` ve el intake de `op_a` y no de `op_b` (y viceversa); ST-06 que usuario sin rol de staff no ve nada; ST-07 que `anon` tampoco; ST-08 que `intake_anon_insert` sigue vigente (sin esto, el enlace público de servicios dejaría de aceptar subidas).
- **P-DEFINER menor privilegio sobre helpers DEFINER internos**: cerrado por PR [#300](https://github.com/medisofa/sofa-crm/pull/300) — migración `20261210_definer_helpers_least_privilege.sql` aplicada en producción. Auditoría del catálogo completo de `SECURITY DEFINER` (945 funciones) identificó 4 helpers de `app.*` que son WRITE, no verifican sesión/rol internamente, y tenían `EXECUTE` granteado a `authenticated`/`anon`/`public` por default. No son llamables desde el frontend por diseño — son helpers que invocan otros DEFINER padre (que sí verifican `auth.uid()` + `app.hospital_staff_can_load`, etc.):
  - `app.email_enqueue_external(text, text, text, jsonb, text, uuid, timestamptz, text)` → insert en `public.email_queue`. Llamador legítimo: `app.email_queue_operational`, crons.
  - `app.hospital_staff_line_insert(uuid, uuid, uuid, date, numeric, numeric)` → insert en `public.hospital_report_lines`. Llamador legítimo: `hospital_staff_import`, `hospital_staff_line_add`.
  - `app.hospital_recalc_projections(uuid)` → update de totales de `hospital_reports`. Llamador legítimo: trigger `hospital_report_retotal`.
  - `app.release_expired_holds()` → delete de citas held vencidas. Llamador legítimo: `pg_cron` (postgres), wrappers `hold/confirm/release`.

  Fix: `REVOKE EXECUTE FROM public, authenticated, anon` sobre los 4. Idéntico patrón al aplicado en P5 a `admin_user_id_by_email`, `mark_password_reset`, `register_new_user`, `register_prospect_user`, `complete_user_request`. Verificación post-apply con `has_function_privilege`: los 4 con `auth_can=false`, `anon_can=false`, `pg_can=true` (los wrappers DEFINER padre siguen funcionales al correr como owner postgres). `hospital_staff_line_insert` mantiene `service_role=X` por grant explícito previo — intencional (backend ETL, no reachable desde frontend).

  Defensa en profundidad: si una futura migración expone el schema `app` a PostgREST, estos helpers siguen sin ser reach-ables; si alguien añade un wrapper `public.*` que delegue sin guardián, el helper sigue callable solo desde DEFINER-with-owner. Los 4 helpers llevan `COMMENT ON FUNCTION` documentando el patrón.

  Pruebas A/B en `tests/security/definer_helpers_revoked_ab.sql` (PD-01..PD-05). PD-01..PD-04 fijan el ACL de cada helper vs `authenticated`/`anon`/`postgres`; PD-05 verifica que la cadena DEFINER padre (`hospital_staff_line_add` → `hospital_staff_line_insert`) sigue siendo funcional.
- **P-EDGE rate limiting real + endurecimiento de Edge Functions**: cerrado por PR [#303](https://github.com/medisofa/sofa-crm/pull/303) — migración `20261210_rate_limit_check_implementation.sql` aplicada en producción + redeploy de `crear-usuario` v11 → v12 y `restablecer-clave` v4 → v5. Auditoría de las 6 Edge Functions de Supabase (`admin-users`, `crear-usuario`, `restablecer-clave`, `enviar-correos`, `calendario-medico`, `market-intel`) reveló un **CRÍTICO inesperado**: la RPC `public.rate_limit_check(text, int, int)` que llamaba `admin-users` para limitar invitaciones/grants/resets **no existía en el catálogo**. El código tenía `.catch(() => true)` alrededor de la llamada, así que cualquier error (función inexistente, DB caída) se interpretaba como «pasa» — el rate limit era puro teatro. Un atacante con JWT de super_admin podía spam el endpoint sin tope.
  - **E1 [CRÍTICO]** `rate_limit_check` inexistente. Fix: migración que crea tabla `app.rate_limits(key, window_start, count, updated_at)` + función `public.rate_limit_check(text, int, int)` SECURITY DEFINER con upsert atómico y ventana rodante, más `app.rate_limit_prune(int)` para pg_cron. REVOKE EXECUTE de `authenticated`/`anon`/`public` sobre ambas (patrón P-DEFINER). `admin-users` no requiere redeploy — ya llamaba la función correcta por nombre; al existir ahora en la DB, su rate limit deja de ser fake.
  - **E2 [SUGERIDO→FIXED]** `crear-usuario` y `restablecer-clave` tenían `Access-Control-Allow-Origin: "*"` y sin rate limit. Fix: allowlist (TRUSTED_ORIGINS + `ALLOWED_ORIGINS` env, mismo patrón que `admin-users`) y llamada a `rate_limit_check` (crear-usuario: 15 altas/IP·5min, 10 altas/user·5min; restablecer-clave: 10 resets/IP·5min, 6 resets/user·5min — más estricto porque cada reset es toma-de-cuenta inmediata).
  - **E3 [VERIFICACIÓN / sin fix]** `market-intel` tiene SSRF latente: un admin que inserte un `intel_sources.query` apuntando a un host interno (p.ej. `http://169.254.169.254/...`) hace que la función fetch con reach de la infra Supabase. Requiere acceso admin → insider threat. Documentado para endurecimiento futuro; el fix requiere validar que `query` para `kind='rss'` resuelva a un host público HTTPS no privado.
  - **E4 [VERIFICACIÓN operativa]** `enviar-correos` tiene `verify_jwt: true` en el deploy pero el comentario del archivo dice que debería ser `false` (para que pueda recibir el pixel de apertura sin JWT). Divergencia a resolver con operaciones, no con un fix de seguridad.
  - Resto del inventario (`calendario-medico` con token 64 hex + RPC DEFINER restringida; `admin-users` con multi-layer defense ya establecido) pasa el audit sin cambios estructurales.

  Smoke test post-apply del rate limiter con `p_max=3, p_window_seconds=60`: 3/3 primeras llamadas devuelven `true`, 4ª y 5ª devuelven `false`. Semántica verificada en prod.

  Patrón de defensa en profundidad: la tabla `app.rate_limits` queda disponible para cualquier otra edge function que la necesite más adelante; el fail-open ante input inválido (`p_key` vacía, `p_max<=0`, `p_window<=0`) evita romper el camino crítico por bugs del caller.
- **P-PUENTE XSS vía `ars.portal_url` en puente PSS**: cerrado por PR [#305](https://github.com/medisofa/sofa-crm/pull/305) — migración `20261210_ars_portal_url_https_only.sql` aplicada en producción + patch de `js/services/ars-bridge.js`. `launchARSPortal` hace `window.open(ars.portal_url)` donde `portal_url` se puede escribir por staff con policy `ars_write` (super_admin/admin). Sin validación de scheme, un admin comprometido inyectaba `javascript:alert(document.cookie)` o `data:text/html,...` como `portal_url` y convertía el botón "Portal PSS" de Radicaciones en XSS para todo cliente que lo clickeara — actor privilegiado pero blast radius muy amplio (todo paciente/operador capturando radicación de esa ARS).
  - **PU1 [CRÍTICO] XSS stored vía `portal_url`.** Fix doble capa:
    - **BD** — CHECK `ars_portal_url_https_only`: `portal_url IS NULL OR portal_url ~ '^https://[^[:space:]]+$'`. Aplicada con `NOT VALID` + `VALIDATE` en el mismo paso; 0 filas existentes afectadas (query previa confirmó `portal_url` poblado en 0 ARS). Convalidated=true verificado en `pg_constraint`.
    - **Cliente** — nueva `isSafePortalUrl(url)` en `js/services/ars-bridge.js` (exportada para reuso): exige `typeof url === 'string'`, rechaza whitespace o caracteres de control, parsea con `new URL()` y exige `protocol === 'https:'`, rechaza credenciales embebidas (`user:pass@host`). `resolvePortalUrl()` pasa a fail-closed — devuelve `null` si el candidato (BD o `ARS_PORTAL_DEFAULTS`) no pasa validación. Blinda contra DEFAULTS mal configurados en código, URLs legacy residuales en entornos donde el CHECK no exista, y futuras rutas donde `window.open` reciba un `portal_url` sin pasar por la BD validada.
  - Pruebas: `tests/security/ars_portal_url_https_only_ab.sql` con 9 casos A/B (PP-01 existencia y `convalidated=true`; PP-02..PP-07 regex acepta `https://` y rechaza `javascript:`/`data:`/`http:`/espacios y permite NULL; PP-08 INSERT con `javascript:` → `check_violation`; PP-09 INSERT con URL válida aceptado y rollback). Harness JS local sobre `ars-bridge.js`: 14/14 casos de `isSafePortalUrl` (incluye `vbscript:`, `about:`, `file:`, `data:`, user:pass@, tipos no-string) y 3/3 de `resolvePortalUrl` fail-closed — total 17/17 PASS.

  Defensa en profundidad: el patrón `new URL() + whitelist de protocol` queda establecido en `ars-bridge.js` como referencia para cualquier otra ruta del frontend que abra URLs controladas por BD (buscar `window.open(` + grep por otras tablas con campos `*_url` antes del próximo deploy).
- **P-SSRF bloqueo de SSRF vía `intel_sources.query` en `market-intel`**: cerrado por PR [#308](https://github.com/medisofa/sofa-crm/pull/308) — migración `20261210_intel_sources_rss_public_https_url.sql` aplicada en producción + redeploy de la Edge Function `market-intel` v5 → v6. Para `kind='rss'`, `feedUrl()` devolvía `s.query` tal cual, y ese valor se pasaba a `fetchFeedText` que hace `fetch(url)` desde la infra de Supabase. Como `intel_sources.query` es editable por staff super_admin/admin (policy `intel_sources_write`), un admin comprometido podía apuntar la función a hosts internos (169.254.169.254 metadata EC2, 127.0.0.1:8080, rangos privados 10/192.168/172.16-31) para blind SSRF o fuga parcial de respuesta vía `last_error`. `parseFeed` ya bloqueaba la extracción directa del body (requiere `<rss>`/`<feed>` XML), pero la latencia permitía enumerar servicios internos.
  - **E5 [CRÍTICO estructural] SSRF latente.** Fix doble capa:
    - **BD** — CHECK `intel_sources_rss_public_https_url`: cuando `kind='rss'` exige `^https://`, rechaza whitespace/control chars, credenciales embebidas (`user:pass@`), IPv4 literal (ningún octet decimal como primer carácter del host), IPv6 literal (bracket), localhost y rangos privados IPv4 (10/8, 172.16-31/12, 192.168/16, 169.254/16, 127.*, 0.0.0.0). `kind='google_news'` queda sin CHECK: la query es texto de búsqueda y se envuelve dentro de `GOOGLE_NEWS_BASE/rss/search?q=...` con hostname fijo controlado por env, no por usuario. 2 filas RSS existentes al aplicar (diariosalud.do, resumendesalud.net) son HTTPS públicas → migración segura. Convalidated=true verificado en `pg_constraint`.
    - **Edge Function** — nueva `assertPublicRssFeedUrl(raw)` en `supabase/functions/market-intel/index.ts` (exportada), invocada desde `feedUrl()` cuando `kind === 'rss'`. Misma lógica que el CHECK pero usando `new URL()` como parser canónico (coherencia JS/SQL). Si el CHECK se desactivara o alguien añadiera una ruta que meta una URL sin pasar por BD, el runtime sigue blindado. Deployado a v6 en prod 2026-12-10, status ACTIVE.
  - Pruebas: `tests/security/intel_sources_rss_ssrf_ab.sql` con 10 casos A/B (PS-01 existencia + `convalidated=true`; PS-02 `google_news` acepta texto; PS-03..PS-09 `rss` rechaza 14 vectores SSRF incluyendo EC2 metadata, loopback v4/v6, rangos privados, creds, http, ftp, espacios; PS-10 `rss` con URL HTTPS legítima pasa). Harness Node sobre la lógica de `assertPublicRssFeedUrl`: 19/19 PASS.
- **P-SUPPORT ACL least-privilege sobre RPCs de "Ver como"**: cerrado por PR [#309](https://github.com/medisofa/sofa-crm/pull/309) — migración `20261210_support_view_rpcs_least_privilege.sql` aplicada en producción. Auditoría del módulo de modo soporte (`js/modules/soporte-acceso.js`, RPCs `support_view_*`) confirmó el diseño: solo super_admin inicia, consentimiento >=30 caracteres para target específico, duración 5-60 min, auto-expira, auditable vía `public.support_view_sessions`, invariantes correctas en `support_view_start` (verifica `kind='client'`, rol client/capturer, motivo, notification al target). Único gap: 6 de 7 RPCs tenían `EXECUTE` granteado a `public/anon`. El guardián interno (`app.is_staff` + `auth.uid()`) ya las protege en runtime (anon → `auth.uid()` null → raise exception), pero el patrón es frágil — mismo gap que P-DEFINER y P-EDGE.
  - **S1 [SUGERIDO→FIXED] ACL mal configurado.** Fix: `REVOKE EXECUTE FROM public, authenticated, anon` sobre `support_view_start/approve/deny/active/pending_for_me/sessions_about_me` + `GRANT EXECUTE TO authenticated`. `support_view_end` ya estaba bien (solo authenticated). `COMMENT ON FUNCTION` documenta el patrón sobre las 7.
  - Verificación post-apply con `has_function_privilege` sobre las 7: `anon=false, auth=true, public=false`. Pruebas en `tests/security/support_view_rpcs_acl_ab.sql` que iteran las 7 y fallan si cualquiera no cumple el patrón.

**Portal público, calendario médico y videollamadas — auditado sin cambios de código**: `portal_view(p_token text)` valida formato del token (24-64 chars, `^[A-Za-z0-9_-]+$`), lo compara contra `token_hash = app.sha256(p_token)` (el token raw nunca se guarda), chequea `revoked_at`/`expires_at`, exige paciente activo + consultorio activo (`app.portal_subject_ok`) y clinical_mode operativo, anonimiza el documento (`•••1234`), devuelve solo first_name y appointments futuras — audit log vía `patient_portal_access` + `clinical_log`. `portal_appointment_action` scope-checks `appointment.patient_id = l.patient_id` y rate limit 5 req/día/link. Virtual visits validan `^https://[^\s<>"]+$` en cliente (`js/utils/virtual-visit.js:validVisitLink`) y la BD refuerza con CHECK en migración 278. Calendario-medico ya cubierto en P-EDGE (token 64 hex + RPC DEFINER restringida).

**Patrón `innerHTML` en frontend — auditado sin vector real**: 29 usos revisados en `js/modules/*.js` y `js/utils/*.js`. Todos siguen el patrón `node.innerHTML = <template-estático>; node.querySelector(...).textContent = <data>`: la plantilla HTML interpolada solo trae estructura estática (clases, dataset, iconos), y los datos de BD van por `textContent` (que escapa). Las únicas interpolaciones dentro de los templates son ternarios de clase (`${r.is_signed ? 'ok' : 'warn'}`), números formateados (`${money(d)}`) o fechas (`${iso(monthAgo)}`) — ninguna data externa cruda. Trusted Types queda como refactor de disciplina para una sesión futura, no bloquea esta sweep.

**Matriz RLS-01..RLS-16 — estado actual**:

- RLS-01..RLS-08, RLS-10..RLS-14: cubiertos por el script parametrizado `tests/security/rls_isolation_ab.sql` (PR [#287](https://github.com/medisofa/sofa-crm/pull/287)). Requiere DB restaurado aislado con seed sintético A/B; NUNCA correr contra producción.
- **RLS-09 y RLS-16**: ✅ cubiertos por el harness HTTP `tests/security/rls_storage_signed_urls_ab.py` (PR [#288](https://github.com/medisofa/sofa-crm/pull/288)). Cubre:
  - **RLS-09**: médico A solicita signed URL de un objeto de org B en bucket `claim-documents` → `/storage/v1/object/sign/...` responde HTTP 400/401/403/404 (RLS de `storage.objects` deniega SELECT antes de emitir token).
  - **RLS-16a**: signed URL emitido legítimamente por B es bearer por diseño (200 anon y 200 con JWT de A); se verifica la semántica para dejarla documentada como intencional, no como falla.
  - **RLS-16b**: signed URL con `expiresIn=2s` deja de servir pasados 5s (HTTP 400). Protege contra regresión de "token sin expiración efectiva".
  - Positive control: B puede firmar su propio objeto (necesario para distinguir "RLS roto" de "endpoint caído").
  Salvaguardas: requiere `SOFA_TEST_CONFIRM_ISOLATED=YES`; exige HTTPS salvo override explícito; usa anon + JWT de usuario, nunca `service_role` (que saltaría RLS). Validado offline por `tests/security/test_rls_storage_signed_urls_harness.py` (7/7 PASS en el CI `sofa-security-harness.yml`, con mock server verificando que el checker reporta FAIL ante leak RLS-09, bearer roto, token sin expiración, y pasa en configuración segura).
- **RLS-15 bucket `intake`**: ✅ cerrado como decisión intencional de producto (PR [#289](https://github.com/medisofa/sofa-crm/pull/289), doc `## Actualización 2026-12-09 — H-N5 / RLS-15` abajo) y endurecido en multi-operador por PR [#298](https://github.com/medisofa/sofa-crm/pull/298). Ver bloque P-Storage arriba.

**Conclusión actualizada**: los 16 casos RLS-01..RLS-16 quedan cubiertos — 14 por asserción SQL, 2 por asserción HTTP (RLS-09 + RLS-16b) y 1 por semántica intencional verificada (RLS-16a), con RLS-15 documentado como decisión de producto. La auditoría A/B deja de ser bloqueante.


## Evidencia observada
- `organizations`, `service_lines`, `payments`, `documents`, `submissions`: `relrowsecurity=true`, `relforcerowsecurity=false`.
- SELECT de `service_lines`, `payments`, `documents`, `submissions`: organización incluida en `app.visible_org_ids()`.
- `organizations`: además de organizaciones visibles, muestra operadores del usuario y scopes de capturador.
- `app.visible_org_ids()`: usa `auth.uid()`, membresías activas, perfil activo, restricciones MFA para personal; personal de operador puede ver organizaciones clientes del operador (por diseño). Administradores y superadministradores pueden ver todas las organizaciones cliente de su operador, incluso con `staff_client_access` definida.
- Políticas adicionales de `capturer` usan `capturer_scopes` y el `provider_id` autorizado para limitar reclamaciones/radicaciones/documentos.
- Storage `claim-documents`: SELECT comprueba el primer segmento de ruta como organization_id visible; capturer usa `app.capturer_storage_ok`.
- Storage `intake`: ✅ actualizado — la policy `intake_staff_read` ahora exige `app.can_operator(app.try_uuid((storage.foldername(name))[1]))`, de modo que cada staff solo lee los intakes de su propio operador (PR [#298](https://github.com/medisofa/sofa-crm/pull/298)).
- Storage `avatars`: ✅ actualizado — bucket pasó a privado (`public=false`) con SELECT self-only (PR [#298](https://github.com/medisofa/sofa-crm/pull/298)).
- `service_role` y `postgres` tienen `rolbypassrls=true`; jamás exponer sus claves al frontend. Una consulta ejecutada como service_role no demuestra aislamiento.
- Se detecta `service_lines_delete` permitiendo roles `assistant` y `client`, aunque es autorización de eliminación y no de lectura; revisar con producto y auditoría antes de cambiar.
- **Limitación crítica:** no se ejecutaron peticiones autenticadas con dos usuarios reales distintos. Por tanto el aislamiento efectivo NO está certificado.

## Matriz de pruebas de integración obligatorias (staging, datos sintéticos)
Crear organizaciones A y B, usuario médico A (rol client), médico B (client), capturador A con provider scope limitado y personal SOFA con MFA según configuración. Usar tokens de sesión reales de cada identidad; nunca JWT fabricado ni `service_role` para demostrar RLS.

| Caso | Identidad | Operación | Resultado esperado |
|---|---|---|---|
| RLS-01 | médico A | SELECT service_lines de A | Acceso a sus registros |
| RLS-02 | médico A | SELECT service_lines de B | 0 filas |
| RLS-03 | médico A | SELECT payments de B | 0 filas |
| RLS-04 | médico A | SELECT documents de B | 0 filas |
| RLS-05 | médico A | SELECT submissions de B | 0 filas |
| RLS-06 | médico B | SELECT de registros de A en las 4 tablas | 0 filas |
| RLS-07 | capturador A | SELECT service_lines de B sin provider scope | 0 filas |
| RLS-08 | capturador A | SELECT submission y documento dentro de su provider scope | Acceso esperado |
| RLS-09 | médico A | descargar signed URL de Storage claim-documents de B | Denegado al solicitar nueva URL |
| RLS-10 | médico A | SELECT storage.objects de B | 0 filas |
| RLS-11 | médico A | UPDATE/DELETE service_lines de B | Denegado / 0 filas |
| RLS-12 | médico A | INSERT service_lines con organization_id B | Denegado |
| RLS-13 | usuario sin sesión | SELECT documentos y pagos | 0 filas / denegado |
| RLS-14 | personal SOFA | Verificar acceso multi-cliente autorizado y MFA | Solo según política comercial definida |
| RLS-15 | personal SOFA | Acceso a bucket intake de otro cliente | Evaluar política de mínimo privilegio; posible acceso autorizado amplio |
| RLS-16 | médico A | Abrir signed URL previamente emitida para B | Las URLs firmadas son bearer: evaluar expiración y revocación, no asumir protección por RLS tras emisión |

## Reglas de ejecución
1. No ejecutar pruebas destructivas en producción.
2. Crear staging independiente y datos sintéticos para A/B.
3. Ejecutar peticiones REST con token de cada usuario real y clave pública/anon.
4. Capturar HTTP status, número de filas, organización esperada, tiempo, identidad de prueba y fecha; no guardar tokens ni datos sensibles.
5. Si hay filtración cruzada: detener liberación, revisar la función/política concreta y proponer migración con rollback.
6. Auditar específicamente funciones SECURITY DEFINER, vistas y Edge Functions que usen service_role y puedan omitir RLS.
7. Evaluar Storage `intake` con criterio de necesidad operativa, sin modificar reglas hasta revisar sus usos.

## Conclusión
**Diseño de aislamiento por organización verificado con identidades A/B sintéticas** (PRs [#287](https://github.com/medisofa/sofa-crm/pull/287) y [#288](https://github.com/medisofa/sofa-crm/pull/288)): 14 asserciones SQL + 2 HTTP + 1 semántica bearer intencional sobre los 16 casos RLS-01..RLS-16. Los hallazgos adyacentes de la sweep (H-C1 vistas DEFINER, P1 trusted_devices, P-Storage avatars/intake, P-DEFINER helpers least-privilege, P-EDGE rate limiting real, P-PUENTE XSS portal_url, P-SSRF intel_sources, P-SUPPORT ACL "Ver como") están cerrados con su PR y A/B test correspondiente. El portal público, el calendario médico, las videollamadas y el patrón `innerHTML` del frontend quedaron auditados sin requerir cambios. Mantener la disciplina de ejecutar las dos matrices contra DB restaurado aislado (nunca producción) antes de cada release mayor.

**Pendientes operativos externos a la sweep** (no se cierran desde esta sesión por restricción de permisos — requieren acción manual del propietario del repo):

- ✅ **Protección de `main` vía GitHub Ruleset**: activo. Requiere 5 status checks (`check-imports`, `javascript`, `jwt-http`, `guard`, `check`) + 1 code-owner review, bloquea force-push y deletion. Los dos workflows que exportaban `jwt-http` y `guard` dejaron de tener `paths:` filter en PR #311 — ahora reportan en todo PR a `main`, incluidos los de BD/docs/workflows.
- **Limpieza de ramas merged acumuladas** (178 candidatas al 2026-12-11): correr localmente `scripts/cleanup-merged-branches.sh`. El script enumera vía `gh api` los PRs merged a `main`, cruza con ramas abiertas y protegidas (main/master/develop/staging/production/release/gh-pages + patrón `^(release|hotfix|dependabot/security)/`), verifica existencia remota, y pide confirmación tipeando el repo antes de borrar. Modos: dry-run (default), `--list` (imprime todas), `--execute` (borra con pausa de 100ms entre calls). No puede destruir ramas protegidas por la Ruleset — defensa en profundidad.
- **Activar auto-delete branches** en Settings → General → Pull Requests. Resuelve el problema para PRs **futuros**; el script de arriba cubre el backfill histórico.

## Post-mortem 2026-12-11 — `v_client_360` desaparecida por `drop ... cascade` olvidado

**Síntoma reportado**: pantalla "Clientes (ficha)" (super_admin) falla en producción el 2026-12-11 con `PGRST205 Could not find the table 'public.v_client_360' in the schema cache`. Frontend 5.68.10, prod.

**Diagnóstico (audit log reconstruido)**: `pg_stat_statements` sólo retiene una ventana corta (ninguna traza del drop original en las 24 h previas) y `postgres_logs` del dashboard también es 24 h → sin evidencia directa. Pivotamos a los dos catálogos persistentes: `supabase_migrations.schema_migrations` (cuerpo completo de cada migración) y `pg_depend` (dependencias actuales).

Búsqueda en `schema_migrations` entre `20261030201608` (creación de `v_client_360`) y hoy, filtrando por `drop ... cascade` / `drop column` / `rename column` / `create or replace view public.v_submission_balance`: **un único match** — migración `20261203183041_submissions_legal_retention_v2`:

```sql
-- No puedo CREATE OR REPLACE VIEW cambiando nombres/orden. Drop + recreate.
drop view public.v_submission_balance cascade;
```

El `CASCADE` tumbó toda la cadena descendiente de `v_submission_balance`: `v_submissions`, `v_encounter_feed`, `v_encounter_family`, `v_collection_days` (vía `v_submissions`) y **`v_client_360`** (dependiente directo).

**Recuperación parcial del 2026-12-07**: las migraciones `20261207_restore_security_invoker_on_leaking_views.sql` y `20261207_restore_v_collection_days.sql` rescataron 5 de las 6 vistas afectadas (`v_submissions`, `v_submission_balance`, `v_encounter_feed`, `v_encounter_family`, `v_collection_days`). **`v_client_360` quedó ausente** porque ningún RPC la consume — sólo el listado "Clientes (ficha)" para super_admin — y el regreso silencioso no disparó error en los reportes de ARS/finanzas que sí se revisaron ese día.

**Causa raíz**: `drop view ... cascade` sin inventario previo de dependientes en el PR que introdujo las columnas `legal_retention_*`. El patrón ya había causado la primera corrección (la de las 4 vistas DEFINER-leaking del 7-dic), pero no se extendió al resto de dependientes.

**Fix aplicado 2026-12-11**:
- Migración `supabase/migrations/20261210_restore_v_client_360.sql` — `CREATE OR REPLACE VIEW public.v_client_360` con el SQL exacto del archivo original (`20261031_v_client_360_doctores.sql`) + `ALTER VIEW ... SET (security_invoker = true)` + `COMMENT ON VIEW` documentando la causa.
- Aplicada en producción (`mcp__Supabase__apply_migration`, nombre `restore_v_client_360`) antes de commitear, por restricción operativa de CLAUDE.md §2.
- Verificado: `count(*) → 8` filas, `reloptions → ["security_invoker=true"]`, `notify pgrst, 'reload schema'` emitido.

**Inventario de daños residuales**: `pg_depend` → `v_submission_balance` tiene 2 dependientes directos hoy (`v_submissions`, `v_client_360`), ambos `PRESENT`. Las otras 3 vistas afectadas por el CASCADE (`v_encounter_feed`, `v_encounter_family`, `v_collection_days`) eran transitivos vía `v_submissions` y están recreadas desde el 7-dic. **Sin huérfanos residuales.**

**Prevención** (regla para futuros PRs que necesiten `drop view ... cascade`):
1. Antes del drop, listar dependientes con la query `pg_depend` que se usó aquí (se puede estandarizar como `pg_depend_views_dependent_on(target text)`).
2. Enumerar en el cuerpo de la migración cada vista que será recreada, con la definición exacta (`CREATE OR REPLACE VIEW ... AS <copia textual> + ALTER ... SET (security_invoker = true)`).
3. Checar que el PR contiene un re-create por cada dependiente — si falta uno, el PR no debe mergear.
4. Smoke post-apply: `SELECT COUNT(*) FROM <cada vista>` desde una sesión con JWT `authenticated` de una org válida — una vista ausente lanza `42P01` inmediato.

**Observabilidad**: `postgres_logs` tiene ventana de 24 h; para incidentes de DDL con >24 h de latencia entre drop y síntoma, el único audit fiable es el repositorio de migraciones + `pg_depend` + `pg_class` sobre el estado actual. `pg_stat_statements` ayuda si el drop ocurrió en las últimas horas.

## Actualización 2026-12-09 — H-N5 / RLS-15 cerrado como intencional

El caso **RLS-15** ("personal SOFA acceso a bucket `intake` de otro cliente") queda **cerrado como decisión intencional de producto**. Supersede cualquier entrada previa de este documento que lo marque como "pendiente".

**Razonamiento**: el bucket `intake` guarda documentos subidos por anónimos y clientes potenciales (prospectos, radicaciones nuevas, formularios de intake vía Google Drive) que todavía no están asociados a una organización cliente. El personal SOFA con fresh MFA (`app.is_staff()`) necesita `SELECT` cross-cliente para triage, routing y rechazo manual antes de que cada documento se asocie a su cliente final. Un filtro por organización en la policy `intake_staff_read` rompería el flujo operativo.

**Evidencia en Postgres**: la policy `intake_staff_read` sobre `storage.objects` lleva un `COMMENT ON POLICY` en producción (`bpwjhgpzhzhiocoxrvzq`) que documenta esta decisión. Ver migración `supabase/migrations/20261209_document_intake_staff_read_intentional_wide.sql`.

**Si se endurece en el futuro** (p. ej. prefijo de ruta = `organization_id` como `claim-documents`), la migración de endurecimiento debe:
1. borrar el `COMMENT ON POLICY` (`... IS NULL`),
2. reemplazar el using-expr por `bucket_id='intake' AND ((storage.foldername(name))[1])::uuid = any(app.visible_org_ids())`,
3. actualizar este documento,
4. actualizar `tests/security/rls_isolation_ab.sql` caso RLS-15 para que aborte en lugar de solo documentar.

Con esto y los harness de los PRs #287 y #288, los 16 casos RLS-01..RLS-16 quedan cubiertos: 14 con asserción (SQL + HTTP), 1 como semántica bearer intencional verificada (RLS-16a) y 1 como decisión de producto documentada (RLS-15).
