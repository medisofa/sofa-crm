# RECOVERY_PLAN — Backup y recuperación de SOFA

> **Responsable**: Claude · **Etapa**: 01 · **Actualizado**: 2026-12-22
> Qué está cubierto hoy, qué no, y cómo restaurar sin depender de que el tarball/ZIP del código sea suficiente.

---

## 1. Qué cubre el baseline 5.72.1

**El tarball + tag `recovery-baseline-20261222` que se entregaron esta semana cubren únicamente el código**:

- Módulos JS, CSS, HTML
- Migraciones SQL versionadas (`supabase/migrations/*.sql`)
- Edge Functions (código en `supabase/functions/`)
- Documentación
- Workflows de GitHub Actions
- Service Worker

**NO cubren**:

- Estado real de la base de datos (filas, secuencias, auth.users)
- Estado real de Supabase Storage (archivos subidos)
- Secretos del Vault
- Configuración externa (Resend, Supabase Secrets de Edge Functions)
- Valores exactos de variables del proyecto Supabase (URL, keys, URL de confirmación de email, etc.)

## 2. Componentes a respaldar (matriz completa)

| Componente | Qué contiene | Cobertura actual | Frecuencia ideal | Herramienta |
|---|---|---|---|---|
| **Código del repo** | 834 archivos | ✅ tag + tarball + Git | Continuo (Git) | GitHub + tarball offline |
| **Schema de Postgres** | DDL de 325 tablas, 385 policies, 1286 funciones | ⚠️ parcial: 275 migraciones en repo, resto no versionado | Diario | `pg_dump --schema-only` (PR 3 de #346 lo convierte en reproducible) |
| **Datos de Postgres** | Filas de aplicación | ❌ no en nuestro control | **Depende del plan de Supabase** (PITR si habilitado, snapshot diario si no) | — |
| **auth.users / auth.identities** | Credenciales + MFA + sesiones | ❌ no respaldado localmente | Diario | Snapshot de Supabase (depende del plan) |
| **Storage (7 buckets)** | Objetos subidos (documentos, imágenes) | ❌ no respaldado localmente | Diario | `supabase storage download` manual, o lifecycle rules a S3 |
| **Secretos del Vault** | API keys, tokens | ❌ no respaldado — están solo en Supabase | Ad-hoc | Rotar + re-crear si se pierden |
| **Edge Function env vars** | `RESEND_API_KEY`, `SUPABASE_SERVICE_ROLE_KEY` | ❌ no respaldado | Ad-hoc | Rotar + re-crear |
| **Configuración externa (Resend)** | Dominio verificado, API keys | ❌ no respaldado | Al cambiar | Mantener registro offline de qué dominios están verificados |
| **Configuración del proyecto Supabase** | Site URLs, redirect URLs, email templates | ❌ no respaldado | Al cambiar | Capturas periódicas + descripción textual |
| **Cron jobs (pg_cron)** | 32 jobs activos | ⚠️ 5 versionados en repo, 27 solo en prod | Diario | Query `select * from cron.job` + exportar (PR 3 de #346) |

## 3. Procedimiento propuesto (pendiente de aprobación de Gustavo)

### 3.1 Backup diario automatizado

Dado que no contratamos plan de pago extra de Supabase, **el objetivo es un backup lógico diario que se guarde en un lugar externo** (iCloud/Drive/S3). Propuesta:

```bash
# Script backup-sofa-daily.sh — se corre en la laptop de Gustavo o cron en servidor casero
#!/usr/bin/env bash
set -e
DATE=$(date -u +%Y%m%d)
BACKUP_DIR="$HOME/sofa-backups/$DATE"
mkdir -p "$BACKUP_DIR"

# 1. Schema completo (idempotente, siempre refleja el estado actual)
pg_dump --schema-only --no-owner --no-privileges \
  "postgresql://.../postgres" > "$BACKUP_DIR/schema.sql"

# 2. Datos (solo tablas de aplicación, NO auth ni storage)
pg_dump --data-only --no-owner --no-privileges \
  --exclude-schema='auth|storage|realtime|supabase_functions|graphql|graphql_public|pgbouncer|pgsodium|pgsodium_masks|vault|net|cron|extensions' \
  "postgresql://.../postgres" > "$BACKUP_DIR/data.sql"

# 3. Lista de usuarios auth (sin passwords, solo metadatos recuperables)
psql ... -c "COPY (SELECT id, email, created_at, last_sign_in_at FROM auth.users) TO STDOUT" \
  > "$BACKUP_DIR/auth-users.csv"

# 4. Listado de cron jobs
psql ... -c "COPY (SELECT * FROM cron.job) TO STDOUT WITH CSV HEADER" \
  > "$BACKUP_DIR/cron-jobs.csv"

# 5. Lista de objetos de Storage (sin descargar — solo paths para auditoría)
psql ... -c "COPY (SELECT bucket_id, name, created_at, metadata->>'size' as size_bytes FROM storage.objects) TO STDOUT WITH CSV HEADER" \
  > "$BACKUP_DIR/storage-objects.csv"

# 6. Cifrar todo el directorio
tar -czf "$BACKUP_DIR.tar.gz" "$BACKUP_DIR"
gpg --encrypt --recipient "gustavo@..." "$BACKUP_DIR.tar.gz"
shred -u "$BACKUP_DIR.tar.gz"
rm -rf "$BACKUP_DIR"

# 7. Subir a cloud
rclone copy "$BACKUP_DIR.tar.gz.gpg" remote:sofa-backups/
```

**Retención**: 30 días en cloud + 90 días en pendrive externo (rotación mensual).

### 3.2 Backup de Storage

Es el talón de Aquiles: 7 buckets con archivos de pacientes. Sin plan de pago de Supabase, la única vía es descarga activa:

```bash
# Script backup-storage-weekly.sh — se corre cada domingo
BUCKETS=$(supabase storage buckets list | tail -n +2 | awk '{print $1}')
for b in $BUCKETS; do
  supabase storage download "$b" "$HOME/sofa-storage/$DATE/$b/" --recursive
done
tar -czf "sofa-storage-$DATE.tar.gz" "$HOME/sofa-storage/$DATE/"
gpg --encrypt --recipient "gustavo@..." "sofa-storage-$DATE.tar.gz"
```

**Tamaño estimado**: desconocido (query pendiente — ver `BACKEND_PENDING.md`).

### 3.3 Restore en entorno limpio

Para restaurar:

```bash
# 1. Crear proyecto Supabase nuevo
supabase projects create sofa-restore-XXX

# 2. Aplicar schema
psql "postgresql://.../postgres" < schema.sql

# 3. Aplicar datos
psql "postgresql://.../postgres" < data.sql

# 4. Volver a crear usuarios auth
# NOTA: passwords NO se restauran, cada usuario recibe un reset.
# Para cada usuario del CSV auth-users.csv:
#   supabase auth admin create-user --email <email> --email-confirmed true

# 5. Re-subir storage
for b in <bucket-list>; do
  supabase storage upload --bucket "$b" "$HOME/sofa-storage/$DATE/$b/"
done

# 6. Re-crear secretos del Vault manualmente (desde la nota offline)

# 7. Re-configurar cron jobs (desde cron-jobs.csv, re-ejecutar cron.schedule por cada uno)

# 8. Re-desplegar Edge Functions con sus secrets

# 9. Verificar con suite de pruebas de TEST_MATRIX.md
```

### 3.4 Objetivos (propuestos, pendientes de aprobación)

| Objetivo | Propuesta | Límite plan actual |
|---|---|---|
| **RPO** (Recovery Point Objective — máximo de datos perdidos) | 24 horas | PITR solo con plan Pro |
| **RTO** (Recovery Time Objective — tiempo máximo hasta estar operativo) | 4 horas con backup del día | depende de velocidad de restore |
| **Retención** | 30 días online + 90 días offline | — |
| **Cifrado en reposo** | GPG con clave de Gustavo | — |

## 4. Ensayo de restauración (pendiente)

Según el brief ETAPA 01 §E, **un ensayo de restore con datos sintéticos** debe cumplirse. Propuesta:

1. Levantar Supabase local (`supabase start`).
2. Usar un dump reciente (sanitizado — ningún PII) para `db reset`.
3. Levantar frontend apuntando a ese local.
4. Correr smoke tests de la §5 de TEST_MATRIX.md.
5. Medir tiempo total.
6. Documentar diferencias entre schema del dump y schema real de prod.

**No ejecutable hoy** porque:
- No tenemos `pg_dump` del backend productivo en esta sesión (y al usuario le quedaría la responsabilidad de ejecutarlo en su laptop y compartirlo encriptado).
- El dump es el entregable del PR 3 del roadmap de #346 — está planificado, no ejecutado.

## 5. Mitigaciones inmediatas (sin esperar al plan completo)

Mientras el plan maduro se aprueba:

1. **Documentar manualmente los secretos del Vault** (nombres, no valores) en un documento offline — ya está parcialmente en `EDGE_FUNCTIONS.md` §4.
2. **Capturar lista de cron jobs activos** (ya lo tenemos en `BACKEND_INVENTORY.md` §7).
3. **Guardar la lista de buckets con sus policies** cuando se complete el ítem R5 de `BACKEND_PENDING.md`.
4. **El tarball ya entregado** cubre el código — es el 20% más barato de restaurar. El 80% restante (schema + datos) requiere el plan maduro.

## 6. Riesgos aceptados mientras no haya plan de Supabase Pro

- **Pérdida de hasta 24h de datos** si Supabase tiene incidente mayor.
- **Pérdida de passwords de usuarios** (requieren reset tras restore).
- **Pérdida silenciosa de archivos de Storage** si no se corre el backup semanal.

Estos riesgos son **aceptables mientras SOFA esté en etapa MVP con clientes pequeños**, pero **inaceptables antes de onboardear clientes empresariales**. Decisión de negocio.

## 7. Decisiones pendientes de Gustavo

| # | Decisión |
|---|---|
| R-D1 | ¿Contratamos Supabase Pro para PITR + backups automáticos? |
| R-D2 | ¿Dónde corre el script diario? (laptop, servidor casero, VPS pequeño) |
| R-D3 | ¿Cuál es el cloud destino encriptado? (iCloud, Drive, S3 propio, B2) |
| R-D4 | ¿Quién tiene la clave GPG de desencriptación? (solo Gustavo, o también Claude de emergencia) |
| R-D5 | Cuándo hacemos el primer ensayo de restore (fecha concreta) |
