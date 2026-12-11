#!/usr/bin/env bash
# SOFA · cleanup-merged-branches.sh
#
# Borra ramas remotas en medisofa/sofa-crm cuyo PR fue fusionado a `main`.
#
# Por qué un script y no "Settings → auto-delete branches": la Ruleset de
# `main` activa auto-delete *desde ahora*, pero el histórico (cerca de 271
# ramas acumuladas antes del cleanup del 2026-12-10) queda. Este script
# hace ese backfill una sola vez.
#
# Protecciones de seguridad:
#   1. Hardcoded a medisofa/sofa-crm. Cambiar el OWNER_REPO abajo para
#      reusar en otro repo.
#   2. Nunca toca ramas de la lista PROTECTED (main, master, staging, etc.),
#      ni cualquier rama cuyo nombre matchee los patrones PROTECTED_RE.
#   3. Sólo considera PRs con `merged_at != null` (fusionados), nunca
#      PRs cerrados sin fusionar — su rama puede tener trabajo vivo.
#   4. Verifica que NO exista un PR abierto sobre la misma rama (si hay
#      uno abierto además del merged, la rama sigue en uso).
#   5. Verifica que la rama exista aún en el remoto (puede ya estar
#      borrada por auto-delete o manual).
#   6. Dry-run por defecto. Pide confirmación tipeando el repo para
#      el modo --execute.
#   7. Pausa de 100ms entre borrados para no saturar la API.
#
# Dependencias: gh (autenticado), jq, bash >=4.
#
# Uso:
#   scripts/cleanup-merged-branches.sh               # dry-run (default)
#   scripts/cleanup-merged-branches.sh --list        # imprime solo la lista
#   scripts/cleanup-merged-branches.sh --execute     # borra de verdad
#
# Salida esperada típica (dry-run con ~271 ramas candidatas):
#   PRs fusionados a main               : 400
#   PRs abiertos                        : 3
#   Candidatas tras cruce + protegidas  : 265
#   Existen en remoto → a borrar        : 262
#
# El script no modifica nada sin --execute + confirmación explícita.

set -euo pipefail

# ─── Configuración ────────────────────────────────────────────────────────
OWNER_REPO="medisofa/sofa-crm"
DEFAULT_BRANCH="main"

# Ramas que NUNCA se borran por nombre exacto (incluso si tienen PR merged).
PROTECTED=(
  main
  master
  develop
  staging
  production
  release
  gh-pages
)

# Regex de ramas protegidas (nombres que empiezan con…). Útil para ramas
# long-lived cuyo prefijo las distingue (release/*, hotfix/*, etc.).
PROTECTED_RE='^(release|hotfix|dependabot/security)/'

# ─── Argumentos ───────────────────────────────────────────────────────────
MODE="dry-run"
case "${1:-}" in
  --execute) MODE="execute" ;;
  --list)    MODE="list" ;;
  --dry-run|"") MODE="dry-run" ;;
  -h|--help)
    sed -n '2,36p' "$0"
    exit 0
    ;;
  *)
    echo "Argumento no reconocido: $1. Usá --dry-run (default), --list o --execute." >&2
    exit 2
    ;;
esac

# ─── Dependencias ─────────────────────────────────────────────────────────
command -v gh >/dev/null 2>&1 || { echo "gh CLI no encontrado. Instalar: https://cli.github.com/" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "jq no encontrado. brew/apt install jq" >&2; exit 1; }

# Verificar auth (acepta tanto `gh auth login` como env vars GH_TOKEN/GITHUB_TOKEN).
if ! gh api user >/dev/null 2>&1; then
  echo "gh no puede autenticar contra GitHub." >&2
  echo "  Opciones:" >&2
  echo "    - gh auth login" >&2
  echo "    - export GH_TOKEN=\$(gh auth token) o export GITHUB_TOKEN=<pat>" >&2
  exit 1
fi

# ─── Banner ───────────────────────────────────────────────────────────────
echo "SOFA · cleanup-merged-branches sobre ${OWNER_REPO}"
case "$MODE" in
  execute) echo "Modo: EXECUTE (borra de verdad)" ;;
  list)    echo "Modo: list (imprime solo la lista, no borra)" ;;
  dry-run) echo "Modo: dry-run (sólo cuenta y muestra; pasá --execute para aplicar)" ;;
esac
echo

# ─── 1) PRs fusionados ────────────────────────────────────────────────────
echo "[1/4] Enumerando PRs fusionados hacia ${DEFAULT_BRANCH}..."
merged_tmp=$(mktemp)
trap 'rm -f "$merged_tmp"' EXIT

gh api --paginate \
  "repos/${OWNER_REPO}/pulls?state=closed&per_page=100&base=${DEFAULT_BRANCH}" \
  > "$merged_tmp"

# `gh api --paginate` concatena arrays JSON; aplanar con jq -s.
merged_json=$(jq -s 'flatten | map(select(.merged_at != null) | {number, head_ref: .head.ref, merged_at})' "$merged_tmp")
merged_count=$(echo "$merged_json" | jq 'length')
echo "    → ${merged_count} PR(s) fusionado(s)."

# ─── 2) PRs abiertos ──────────────────────────────────────────────────────
echo
echo "[2/4] Enumerando PRs abiertos..."
open_tmp=$(mktemp)
trap 'rm -f "$merged_tmp" "$open_tmp"' EXIT

gh api --paginate \
  "repos/${OWNER_REPO}/pulls?state=open&per_page=100" \
  > "$open_tmp"
open_refs=$(jq -rs 'flatten | map(.head.ref) | unique | .[]' "$open_tmp")
open_count=$(echo "$open_refs" | grep -c . || true)
echo "    → ${open_count} PR(s) abierto(s)."

# ─── 3) Candidatas tras filtrar protegidas y PRs abiertos ─────────────────
echo
echo "[3/4] Aplicando filtros (abiertos, protegidas)..."

merged_refs=$(echo "$merged_json" | jq -r '.[].head_ref' | sort -u)

# Filtrar refs de PRs abiertos.
candidates=$(comm -23 <(echo "$merged_refs") <(echo "$open_refs" | sort -u))

# Filtrar lista exacta de protegidas.
protected_pattern=""
for p in "${PROTECTED[@]}"; do
  protected_pattern+="^${p}\$|"
done
protected_pattern="${protected_pattern%|}"

candidates=$(echo "$candidates" | grep -vE "$protected_pattern" || true)
candidates=$(echo "$candidates" | grep -vE "$PROTECTED_RE" || true)

cand_count=$(echo "$candidates" | grep -c . || true)
echo "    → ${cand_count} rama(s) candidata(s) tras filtros."

# ─── 4) Verificar existencia en el remoto ─────────────────────────────────
echo
echo "[4/4] Verificando existencia en el remoto..."
branches_tmp=$(mktemp)
trap 'rm -f "$merged_tmp" "$open_tmp" "$branches_tmp"' EXIT

gh api --paginate \
  "repos/${OWNER_REPO}/branches?per_page=100" \
  > "$branches_tmp"
existing_remote=$(jq -rs 'flatten | map(.name) | unique | .[]' "$branches_tmp")

# Intersección: candidata ∩ existing_remote.
to_delete=$(echo "$candidates" | grep -Fxf <(echo "$existing_remote") || true)
delete_count=$(echo "$to_delete" | grep -c . || true)

# ─── Resumen ──────────────────────────────────────────────────────────────
echo
echo "========================================"
echo "RESUMEN"
echo "========================================"
printf "  PRs fusionados a %-18s : %d\n" "$DEFAULT_BRANCH" "$merged_count"
printf "  PRs abiertos                        : %d\n" "$open_count"
printf "  Candidatas tras filtros             : %d\n" "$cand_count"
printf "  Existen en remoto → a borrar        : %d\n" "$delete_count"
echo "========================================"

if [ "$delete_count" -eq 0 ]; then
  echo
  echo "Nada que borrar. Fin."
  exit 0
fi

# ─── Modo --list: imprimir y salir ────────────────────────────────────────
if [ "$MODE" = "list" ]; then
  echo
  echo "$to_delete"
  exit 0
fi

# ─── Modo dry-run o execute: mostrar primeras 20 ──────────────────────────
echo
echo "Primeras 20 ramas a borrar:"
echo "$to_delete" | head -20 | sed 's/^/  - /'
if [ "$delete_count" -gt 20 ]; then
  echo "  ... y $((delete_count - 20)) más (correr con --list para ver todas)."
fi

if [ "$MODE" = "dry-run" ]; then
  echo
  echo "Modo dry-run. Para borrar: $0 --execute"
  echo "Para ver la lista completa: $0 --list"
  exit 0
fi

# ─── Confirmación explícita antes de borrar ───────────────────────────────
echo
echo "⚠  Vas a BORRAR ${delete_count} ramas remotas de ${OWNER_REPO}."
echo "   Es una operación destructiva (las ramas se podrían recrear desde"
echo "   los commits, que siguen alcanzables por los PRs merged, pero"
echo "   no hay \"undo\" directo)."
echo
read -r -p "Escribí '${OWNER_REPO}' para confirmar: " answer
if [ "$answer" != "$OWNER_REPO" ]; then
  echo "Confirmación incorrecta. Aborta sin cambios."
  exit 1
fi

# ─── Borrado ──────────────────────────────────────────────────────────────
echo
echo "Borrando ${delete_count} ramas..."
deleted=0
failed=0
skipped=0
i=0

while IFS= read -r branch; do
  [ -z "$branch" ] && continue
  i=$((i + 1))
  # Defensa en profundidad: re-check PROTECTED en cada iteración.
  for p in "${PROTECTED[@]}"; do
    if [ "$branch" = "$p" ]; then
      skipped=$((skipped + 1))
      printf "  [%d/%d] ⊘ %s (protegida)\n" "$i" "$delete_count" "$branch"
      continue 2
    fi
  done
  if echo "$branch" | grep -qE "$PROTECTED_RE"; then
    skipped=$((skipped + 1))
    printf "  [%d/%d] ⊘ %s (prefijo protegido)\n" "$i" "$delete_count" "$branch"
    continue
  fi

  # URL-encode: GitHub acepta `/` crudo dentro de `git/refs/heads/...`.
  if gh api -X DELETE "repos/${OWNER_REPO}/git/refs/heads/${branch}" >/dev/null 2>&1; then
    deleted=$((deleted + 1))
    printf "  [%d/%d] ✓ %s\n" "$i" "$delete_count" "$branch"
  else
    failed=$((failed + 1))
    printf "  [%d/%d] ✗ %s (falló; probablemente ya no existe o es protegida en server)\n" \
      "$i" "$delete_count" "$branch" >&2
  fi

  # Pausa suave para no saturar la API (5000/h = ~1.4/s; 0.1s margin).
  sleep 0.1
done <<< "$to_delete"

echo
echo "Hecho."
printf "  Borradas : %d\n" "$deleted"
printf "  Fallidas : %d\n" "$failed"
printf "  Skipped  : %d\n" "$skipped"
