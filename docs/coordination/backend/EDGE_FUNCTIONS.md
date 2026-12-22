# EDGE_FUNCTIONS — SOFA CRM

> **Responsable**: Claude Code · **Actualizado**: 2026-12-22 · **Etapa**: 00
> Inventario de Edge Functions desplegadas en producción. Fuente: Supabase `bpwjhgpzhzhiocoxrvzq`.

---

## 1. Resumen

6 Edge Functions activas. Todas con status `ACTIVE`.

| Slug | verify_jwt | Versión | Último update | Propósito |
|---|:---:|---:|---|---|
| `admin-users` | ✓ | 35 | hace ~2.5 meses | Alta/baja/edición de usuarios (super_admin) |
| `crear-usuario` | ✓ | 31 | hace ~1.3 meses | Onboarding de usuario nuevo con organización |
| `restablecer-clave` | ✓ | 24 | hace ~1.3 meses | Reset de contraseña |
| `enviar-correos` | ✓ | 22 | **hace 1 día** | Puente a Resend para drain de la bandeja email |
| `calendario-medico` | **✗** | 20 | hace ~5.5 meses | Feed iCal público para médicos |
| `market-intel` | **✗** | 25 | hace ~1 mes | Inteligencia externa (sin JWT, revisar riesgo) |

## 2. Por función

### `admin-users` · v35 · verify_jwt=true

- **Propósito**: operaciones privilegiadas sobre `auth.users` que el frontend no puede hacer con la anon key (crear, deshabilitar, cambiar email, etc.).
- **Rol objetivo**: `super_admin`.
- **Repo**: `supabase/functions/admin-users/index.ts` (verificar sincronía con producción).
- **Dependencias**: `SUPABASE_SERVICE_ROLE_KEY` (Vault).
- **Riesgo**: alto si se usa mal — es el único punto donde el service role entra en juego. Revisar su autorización en cada llamada.

### `crear-usuario` · v31 · verify_jwt=true

- **Propósito**: flow de onboarding — crea usuario + organización + rol inicial + envía correo de bienvenida.
- **Rol objetivo**: `super_admin` (para alta de clientes) o auto-registro restringido.
- **Repo**: `supabase/functions/crear-usuario/index.ts`.
- **Hallazgo relacionado**: migración `restrict_privileged_user_registration` revoca `register_new_user` para evitar que `anon` cree super_admins por sí mismo. Verificar que esta Edge Function respete la restricción.

### `restablecer-clave` · v24 · verify_jwt=true

- **Propósito**: flujo de "olvidé mi contraseña".
- **Rol objetivo**: cualquier autenticado (con un token de reset previo).
- **Repo**: `supabase/functions/restablecer-clave/index.ts`.
- **Verificar**: ¿respeta los rate limits de Supabase Auth, o agrega su propio throttling? En producción puede haber abuso.

### `enviar-correos` · v22 · verify_jwt=true · **actualizada ayer**

- **Propósito**: drain de la bandeja `email_queue` (o equivalente) hacia Resend. Dispara el cron job `email-drain-tick` (cada 5 min).
- **Dependencias**: Vault secret `RESEND_API_KEY`, dominio `sofamedica.com` verificado en Resend.
- **Riesgo**: cualquier cambio aquí puede detener todas las notificaciones (recordatorios de citas, portal cliente, etc.).
- **Trabajo reciente**: actualización de hace 1 día — verificar qué cambió y si el frontend necesita acompañar.

### `calendario-medico` · v20 · verify_jwt=**false**

- **Propósito**: feed `iCal` consumible desde Google Calendar / Apple Calendar.
- **Autenticación**: NO verify_jwt. Usa un **token opaco** por médico en la URL.
- **Riesgo**: el token debe ser suficientemente largo y no adivinable. Si el modelo de permisos cambia (p. ej. el médico deja la organización), el token debería invalidarse automáticamente — verificar.
- **Repo**: `supabase/functions/calendario-medico/index.ts`.

### `market-intel` · v25 · verify_jwt=**false**

- **Propósito**: endpoint de "inteligencia de mercado" — probablemente datos agregados anonimizados.
- **Riesgo**: sin JWT significa que cualquier caller puede invocarla. Verificar:
  - ¿Devuelve solo datos ya agregados (no PII, no filas crudas)?
  - ¿Tiene rate-limit propio?
  - ¿Expone el `anon` key en la respuesta?
  - ¿La respuesta depende del caller (por IP, por header) o es genéricamente pública?

## 3. Sincronización repo ↔ producción

**No verificado en este inventario**: si el código versionado en `supabase/functions/` coincide byte-a-byte con lo desplegado en Supabase. El `ezbr_sha256` de cada deploy está disponible — una comparación completa requiere dumpear el source de cada function con `mcp__Supabase__get_edge_function` y diffearlo contra el repo.

**Tarea pendiente**: ver `BACKEND_PENDING.md` §Edge Functions.

## 4. Secretos declarados (por nombre, sin valor)

Los secretos de Edge Functions se gestionan con `supabase secrets` (o el MCP `create_edge_function_secret`). Secretos que sabemos existen (por trabajo previo):

- `RESEND_API_KEY` — usado por `enviar-correos`.
- `SUPABASE_SERVICE_ROLE_KEY` — usado por `admin-users` (y disponible para cualquier función por default).

**No listados aquí** por regla: no copiar credenciales al repo.

## 5. Dependencias externas

| Función | Depende de |
|---|---|
| `enviar-correos` | Resend API (`api.resend.com`), dominio `sofamedica.com` |
| `market-intel` | — (probablemente consultas internas a Supabase) |
| `calendario-medico` | — (genera iCal localmente) |
| `admin-users` | Supabase Auth Admin API |
| `crear-usuario` | Supabase Auth, `enviar-correos` (correo de bienvenida?) |
| `restablecer-clave` | Supabase Auth |

## 6. Trabajo abierto

Ver `BACKEND_PENDING.md` §Edge Functions.
