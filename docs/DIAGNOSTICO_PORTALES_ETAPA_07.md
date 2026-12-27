# Diagnóstico — ETAPA 07 · Portales anónimos con token

Fecha: 2026-12-27
Alcance: 10 funciones RPC `SECURITY DEFINER` que el advisor de Supabase
marca como `anon_security_definer_function_executable` — RPC invocables
sin JWT que sirven portales públicos autenticados por token.
Análisis estático. Sin cambios en producción.

---

## Universo

Las 10 funciones del advisor:

| Función | Patrón de autorización |
|---|---|
| `portal_view` | Token hex en link (24-64 chars, `[A-Za-z0-9_-]`), SHA-256 en BD |
| `portal_appointment_action` | Token (vía `app.portal_link_by_token`), rate-limit 5/día/link |
| `hold_appointment_slot` | **Requiere JWT** — NO es realmente anon |
| `confirm_held_appointment` | **Requiere JWT** — NO es realmente anon |
| `release_held_slot` | JWT **o** `service_role` claim |
| `service_request_create` | Intake público, honeypot anti-bot, rate-limit 60/día global |
| `service_request_view` | Token de solicitud (vía `app.intake_by_token`) |
| `service_request_doc_register` | Token + validación de path `operator_id/upload_key` |
| `client_document_ars_options` | **Requiere JWT** vía `app.visible_org_ids/can` |
| `client_document_portal_context` | **Requiere JWT** vía `app.can` |

Conclusión: de las 10 "anon-expuestas", **solo 6 son verdaderamente
anónimas por diseño**. Las otras 4 requieren JWT en código aunque
`verify_jwt` de PostgREST no lo exige — son DEFINER-authenticated.

## Análisis por función realmente anon (6)

### `portal_view(p_token text)` — Portal del paciente

- **Validación**: regex `^[A-Za-z0-9_-]+$`, 24-64 chars.
- **Hash**: `token_hash = app.sha256(p_token)` en `patient_portal_links`.
- **Expiración**: `expires_at` (fecha explícita) + `revoked_at` (revocable).
- **Defensa adicional**: `app.portal_subject_ok()` bloquea si el
  paciente está desactivado o la org inactiva (ver SEG-35, v4.7.0).
- **Modo clínico**: bloquea si `clinical_mode = 'desactivada'`.
- **PII mínima**: solo `first_name`, documento enmascarado como
  `••••1234`, pacientes solo ven sus propias citas/órdenes/cargos.
- **Audit**: `patient_portal_access` inserta cada vista; actualiza
  `views` y `last_view_at` en el link.
- **Rate limit**: no explícito; la BD limita por link único.
- **Veredicto**: ✅ Sólido. Token revocable + expirable + PII minimal.

### `portal_appointment_action(p_token, p_appointment, p_action)`

- **Token**: delegado a `app.portal_link_by_token` (valida igual que
  `portal_view`).
- **Scope**: solo citas del paciente dueño del link.
- **Rate limit explícito**: **5 pedidos/día por link**. Hardcoded.
- **Acciones**: `confirmar` o `cambio_cita`.
- **Dedup**: no permite un segundo `cambio_cita` pendiente sobre la
  misma cita.
- **Veredicto**: ✅ Sólido. Rate limit protege contra abuso.

### `service_request_create(p_payload jsonb)`

- **Entrada pública** (sin token, es el formulario inicial).
- **Honeypot**: campo `website` — si lo llena, finge éxito (devuelve
  folio `SOL-0000-0000` con token null). Anti-bot clásico.
- **Validación**: nombre ≥ 3, teléfono ≥ 10 dígitos, consentimiento
  explícito requerido.
- **Rate limit global**: **60 solicitudes/día** (`v_hoy >= 60` →
  mensaje friendly + 22023).
- **Genera**: token de 32 bytes (hex), upload_key de 32 bytes (hex),
  folio incremental.
- **TTL**: `expires_at = now() + 60 days`.
- **Side effects**: crea lead + request + servicios + ARS asociadas +
  evento de auditoría; dispara `app.intake_notify`.
- **Veredicto**: ✅ Sólido. Rate limit + honeypot + consentimiento
  + TTL.

### `service_request_view(p_token text)`

- **Token**: `app.intake_by_token` valida token no vencido.
- **Operación**: read-only.
- **Veredicto**: ✅ Sólido.

### `service_request_doc_register(p_token, p_path, p_name, p_mime, p_size)`

- **Token**: `app.intake_by_token`.
- **Validación de path**: `split_part(p_path, '/', 1) =
  r.operator_id::text` AND `split_part(p_path, '/', 2) =
  r.upload_key`. Evita path traversal y file confusion.
- **Max size**: 10 MB.
- **MIME whitelist**: `pdf`, `jpeg`, `png`, `webp`.
- **Max docs**: **40 por request**.
- **Veredicto**: ✅ Sólido. Validación estricta de path y payload.

### `release_held_slot(p_hold_id uuid)`

- **Acepta JWT válido O `service_role` claim**.
- **Permiso**: dueño del hold, o service_role (cron), o alguien con
  `appointment_can_book` (delegación explícita).
- **Operación**: delete solo si `status = 'held'`.
- **Veredicto**: ✅ Sólido. El acceso service_role está pensado para
  el cron que libera holds expirados.

## Hallazgos ETAPA 07

Sin hallazgos críticos. Observaciones:

1. **Defensa aplicada correctamente** en los 6 endpoints realmente
   anon:
   - Tokens hex largos (32-bytes entropy), guardados como SHA-256.
   - TTL o `expires_at` en todos.
   - Revocables (`revoked_at`) en `patient_portal_links` y
     `service_requests`.
   - Rate limits in-code donde corresponde (portal: 5/día/link;
     intake: 60/día global).
   - Honeypot anti-bot en el único endpoint sin token previo.
   - Validación estricta de path en file registration para evitar
     cross-request file confusion.

2. **Cuatro falsos positivos del advisor**: `hold_appointment_slot`,
   `confirm_held_appointment`, `client_document_ars_options`,
   `client_document_portal_context` requieren JWT en código. El
   advisor solo mira el flag de PostgREST (`EXECUTE` para `anon`),
   no el código.

3. **PII minimization**: `portal_view` solo expone first_name y
   los últimos 4 dígitos del documento. No hay full name, cédula,
   teléfono ni email del paciente.

4. **Falta detectada en ETAPA 05**: `calendario-medico` (edge func)
   usa el mismo patrón de token revocable + SHA-256. Consistente.

## Observaciones no bloqueantes

1. **Rate limit de `service_request_create` es global**, no por IP ni
   por user-agent. Un atacante que lance 60 solicitudes/día desde
   una IP fija agota el canal para todos. Mitigación propuesta
   (futuro): añadir rate limit por hash de IP vía
   `request.headers->>'cf-connecting-ip'` (header de Cloudflare /
   Supabase Edge). **Baja prioridad** — hoy 60/día es razonable
   para el volumen esperado y el ataque tiene coste operativo.

2. **`portal_view` no tiene rate limit explícito** por link. Un
   atacante con el token puede hacer múltiples llamadas por día y
   contar accesos en `patient_portal_access`. Mitigación futura:
   limitar a ~100 vistas/día/link. **Muy baja prioridad** — el
   token ya es la autorización, y abusar de él solo afecta al
   propio paciente.

## Sin acción correctiva

Los 6 endpoints realmente anon están bien diseñados.
Deuda documentada: 2 mejoras futuras de rate limiting, no urgentes.
