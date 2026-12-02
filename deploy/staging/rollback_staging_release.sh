#!/usr/bin/env bash
set -euo pipefail

# G9: Deterministic Application Rollback Procedure for GoMate Staging
# Usage: bash deploy/staging/rollback_staging_release.sh <TARGET_GIT_SHA> [OPTIONAL_SQL_BACKUP_TO_RESTORE]

TARGET_SHA="${1:?Usage: rollback_staging_release.sh <TARGET_GIT_SHA> [OPTIONAL_SQL_BACKUP]}"
OPTIONAL_DUMP="${2:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

set -a
source "${ENV_FILE}"
set +a

echo "[1/4] Taking safety snapshot before rollback..."
bash "${SCRIPT_DIR}/backup_and_restore_staging.sh" "${SCRIPT_DIR}/backups"

echo "[2/4] Checking out target application commit ${TARGET_SHA}..."
cd "${REPO_ROOT}"
git fetch --all --tags
git checkout "${TARGET_SHA}"

if [[ -n "${OPTIONAL_DUMP}" ]]; then
  echo "[2b/4] Restoring database from ${OPTIONAL_DUMP}..."
  docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" stop backend ai-service
  docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
    psql -U "${POSTGRES_USER:-postgres}" -d postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS \"${POSTGRES_DB}\";" \
    -c "CREATE DATABASE \"${POSTGRES_DB}\";"
  docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" exec -T postgres \
    psql -U "${POSTGRES_USER:-postgres}" -d "${POSTGRES_DB}" -v ON_ERROR_STOP=1 < "${OPTIONAL_DUMP}" >/dev/null
fi

echo "[3/4] Rebuilding and restarting Backend & AI Service pinned to ${TARGET_SHA}..."
export BACKEND_GIT_COMMIT="${TARGET_SHA}"
export AI_GIT_COMMIT="${TARGET_SHA}"
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" up -d --build ai-service backend caddy

echo "[4/4] Verifying /health after rollback..."
sleep 5
curl -fsS "https://${STAGING_DOMAIN}/health"
echo ""
echo "Rollback to ${TARGET_SHA} completed."
