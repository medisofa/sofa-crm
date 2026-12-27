# Diagnóstico Edge Functions — ETAPA 05

Fecha: 2026-12-27
Alcance: 6 Edge Functions activas en producción (`bpwjhgpzhzhiocoxrvzq`).
Análisis estático del código fuente del repo + verificación de flags en
plataforma.

---

## Inventario

| Slug | Version prod | verify_jwt | Fuente en repo | Rol / Trigger |
|---|---|---|---|---|
| `admin-users` | 35 | true | ✅ | Gestión de usuarios (staff) |
| `crear-usuario` | 31 | true | ✅ | Crear usuarios (staff) |
| `restablecer-clave` | 24 | true | ✅ | Reset de contraseña |
| `enviar-correos` | 22 | true | ✅ | Envío de emails transaccionales |
| `calendario-medico` | 20 | **false** | ✅ | Feed iCal público con token |
| `market-intel` | 25 | **false** | ✅ | Agregación de noticias sector |

6/6 funciones con código fuente versionado en `supabase/functions/`.
0/6 con configuración versionada (el flag `verify_jwt` solo vivía en
la plataforma antes de ETAPA 05).

## Análisis de autorización

### Funciones con `verify_jwt: true` (4)

- `admin-users`, `crear-usuario`, `restablecer-clave`, `enviar-correos`
- Supabase valida JWT antes de invocar. Llamadas anon → 401
  automático a nivel plataforma.
- La lógica dentro de la función puede además validar rol / scope.

### Funciones con `verify_jwt: false` (2)

**`calendario-medico`** — anon legítimo:
- Endpoint: `GET /functions/v1/calendario-medico?t=<token>`
- Autorización por token (32 bytes aleatorios; BD guarda SHA-256).
- Validación: regex `/^[0-9a-f]{64}$/` antes de cualquier query.
- Solo invoca `calendar_feed_ics` RPC (service_role-only, con lógica
  de revocación `calendar_feed_revoke`).
- 404 sin detalles ante token inválido o revocado (no leak).
- Headers de seguridad: `no-store`, `nosniff`, `no-referrer`.
- Contenido lleva iniciales de paciente, nunca PII completa.

**`market-intel`** — anon por canal cron, auth manual en código:
- Endpoint: `POST /functions/v1/market-intel`
- Dos rutas de autorización:
  1. **Cron**: header `x-cron-secret` debe coincidir con secret
     ambiente `CRON_SECRET`. Si no match → 401.
  2. **Manual**: `Authorization: Bearer <JWT>`. La función valida
     con `admin.auth.getUser(jwt)` y requiere rol `super_admin` o
     `admin` en organización `kind='operator'` con MFA (indirect).
- CORS: whitelist `ALLOWED_ORIGINS`, orígenes no autorizados → 403.
- Protección SSRF: `assertPublicRssFeedUrl()` bloquea IPv4/IPv6
  literals, localhost, credentials embebidas, protocolos no-HTTPS.
  Defensa en profundidad del CHECK en BD
  (`20261210_intel_sources_rss_public_https_url.sql`).
- Timeout por fuente de ~12 s; deadline global de 30 s.
- La clave `ANTHROPIC_API_KEY` es opcional (enriquecimiento IA
  de los 20 titulares más relevantes).

**`verify_jwt: false` es necesario** porque Supabase rechaza
llamadas sin JWT a nivel plataforma antes de que la función pueda
inspeccionar el header `x-cron-secret`. Es el patrón canonical para
scheduled tasks.

## Hallazgos

Ninguno crítico ni alto. Hallazgos documentados:

1. **Falta de `supabase/config.toml`** — el flag `verify_jwt` vivía
   solo en la plataforma, no versionado. Un `supabase functions
   deploy` desde el repo habría desplegado funciones con
   `verify_jwt: true` por defecto, rompiendo `calendario-medico` y
   `market-intel`. **Corregido en este PR** con el config.toml
   versionado.

2. **`market-intel` y `calendario-medico` dependen de secrets** no
   versionados (lo cual es correcto):
   - `market-intel`: `ALLOWED_ORIGINS`, `CRON_SECRET`,
     `ANTHROPIC_API_KEY` (opcional), `INTEL_AI_MODEL` (opcional),
     `GOOGLE_NEWS_BASE` (opcional), `ANTHROPIC_BASE_URL` (opcional).
   - Supabase inyecta automáticamente: `SUPABASE_URL`,
     `SUPABASE_SECRET_KEYS` o `SUPABASE_SERVICE_ROLE_KEY`.
   - Documentados en comentario del código, no en repo config.

3. **No hay drift detectado** entre el repo y producción: muestreo
   byte-a-byte de `calendario-medico` match exacto. Tamaños de línea
   coherentes con historial de commits del repo (`market-intel` 343
   líneas en repo, versión 25 en prod — consistente).

4. **Observación**: `market-intel` usa `keyFrom('SUPABASE_SECRET_KEYS',
   'SUPABASE_SERVICE_ROLE_KEY')` — soporta tanto la nueva API de
   claves rotables (`SUPABASE_SECRET_KEYS` JSON) como la legacy
   `SUPABASE_SERVICE_ROLE_KEY`. Resiliente al rebranding de Supabase
   del Q4 2025.

## Conclusión

Edge Functions **no tienen deuda crítica**. La única corrección es
versionar `supabase/config.toml` (incluido en este PR) para que un
`supabase functions deploy` desde el repo preserve los flags
`verify_jwt`.

## Pruebas pendientes (bloqueadas por alcance de ETAPA)

Análisis estático no reemplaza pentesting funcional. Para elevar
garantía:

1. Fuzz test contra `calendario-medico` con tokens inválidos,
   malformados, encoded, uppercase variants.
2. Rate limit test: 1000 requests/min a cada anon endpoint,
   verificar throttling de Supabase o custom.
3. Scheduled task test: disparar `market-intel` con
   `x-cron-secret` incorrecto, incorrecto + válido JWT, válido sin
   JWT, verificar que cada ruta rechaza o permite correctamente.
4. SSRF test: intentar `market-intel` con fuentes RSS apuntando a
   169.254.169.254 (cloud metadata), 127.0.0.1, 10.*, verificar
   bloqueo de `assertPublicRssFeedUrl`.
5. CORS test: request desde origen no whitelisted,
   verificar 403.

Ninguno se ejecutó (respetando override de ETAPA: ingeniería
defensiva, no pentesting autónomo).
