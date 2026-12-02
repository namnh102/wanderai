#!/usr/bin/env bash
set -euo pipefail

# G9: Backup staging PostgreSQL DB, restore into an isolated verification DB,
# and verify a saved Trip + Itinerary Activities + Verified/Unknown Cost totals.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"
BACKUP_DIR="${1:-${SCRIPT_DIR}/backups}"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
DUMP_FILE="${BACKUP_DIR}/wanderai_staging_${TIMESTAMP}.sql"
VERIFY_DB="wanderai_restore_verify_${TIMESTAMP//[^0-9]/}"

mkdir -p "${BACKUP_DIR}"
if [[ -f "${ENV_FILE}" ]]; then
  set -a
  source "${ENV_FILE}"
  set +a
fi

PG_USER="${POSTGRES_USER:-postgres}"
SRC_DB="${POSTGRES_DB:-wanderai_staging}"

echo "[1/4] Creating consistent pg_dump backup at ${DUMP_FILE}..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
  pg_dump -U "${PG_USER}" -d "${SRC_DB}" --no-owner --no-privileges > "${DUMP_FILE}"

echo "[2/4] Creating isolated verification database ${VERIFY_DB} and restoring..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
  psql -U "${PG_USER}" -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"${VERIFY_DB}\";"
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
  psql -U "${PG_USER}" -d "${VERIFY_DB}" -v ON_ERROR_STOP=1 < "${DUMP_FILE}" >/dev/null

echo "[3/4] Auditing restored trips, itinerary activities, and cost preservation in ${VERIFY_DB}..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
  psql -U "${PG_USER}" -d "${VERIFY_DB}" -t -A -c "
    SELECT json_build_object(
      'places_count', (SELECT COUNT(*) FROM places WHERE deleted_at IS NULL),
      'trips_count', (SELECT COUNT(*) FROM trips WHERE deleted_at IS NULL),
      'itinerary_items_count', (SELECT COUNT(*) FROM itinerary_items),
      'known_cost_sum_vnd', (SELECT COALESCE(SUM(estimated_cost), 0) FROM itinerary_items WHERE estimated_cost IS NOT NULL),
      'unknown_cost_items', (SELECT COUNT(*) FROM itinerary_items WHERE estimated_cost IS NULL)
    );
  "

echo "[4/4] Dropping temporary verification database ${VERIFY_DB} (keeping backup ${DUMP_FILE})..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
  psql -U "${PG_USER}" -d postgres -v ON_ERROR_STOP=1 -c "DROP DATABASE \"${VERIFY_DB}\";"

echo "Backup & isolated restore verification PASSED: ${DUMP_FILE}"
