#!/usr/bin/env bash
# Prueba de cartera histórica sobre una instancia efímera, sin red ni puertos.
set -euo pipefail
cd "$(dirname "$0")/.."
container=$(docker run --pull=never --rm --network none -d -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine)
trap 'docker stop -t 1 "$container" >/dev/null' EXIT
for attempt in {1..30}; do
  if docker exec "$container" pg_isready -U postgres >/dev/null; then break; fi
  sleep 1
done
for file in tests/security/opening-history-fixture.sql \
            supabase/migrations/20261103073607_opening_claims_payment_audit.sql \
            tests/security/opening-history-regression.sql; do
  docker exec -i "$container" psql -U postgres -qAt -v ON_ERROR_STOP=1 < "$file" >/dev/null
done
SOFA_OPENING_DB_CONTAINER="$container" node tests/browser/opening-history.mjs
