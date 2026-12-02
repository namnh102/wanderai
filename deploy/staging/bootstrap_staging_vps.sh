#!/usr/bin/env bash
set -euo pipefail

# One-command persistent VPS bootstrap for GoMate Staging (continues running after dev machine turns off)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: Missing ${ENV_FILE}. Copy .env.staging.example to .env and fill secrets first." >&2
  exit 1
fi

set -a
source "${ENV_FILE}"
export BACKEND_GIT_COMMIT="$(git -C "${REPO_ROOT}" rev-parse --short HEAD)"
export AI_GIT_COMMIT="${BACKEND_GIT_COMMIT}"
set +a

echo "[1/5] Starting PostgreSQL (PostGIS + pgvector), Redis, and Mailpit QA Inbox..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" up -d --build postgres redis mailpit

echo "[2/5] Applying Prisma migrations..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" run --rm backend npx prisma migrate deploy

echo "[3/5] Seeding 759 verified POIs + RAG corpus, Batch 1+2 verified media (48/759 POIs, 100 photos), and Hạ Long Batch-1 operational data..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" run --rm --workdir /app ai-service \
  bash -lc "python scripts/seed_ci_database.py --include-rag-docs && python scripts/apply_lo1_verified_media_manifest.py --database-url \"\$DATABASE_URL\" && python scripts/apply_halong_operational_batch1_v1.py --database-url \"\$DATABASE_URL\""

echo "[4/5] Starting AI Service (with RAG embedding prewarm), NestJS Backend, and Caddy Let's Encrypt HTTPS..."
docker compose --env-file "${ENV_FILE}" -f "${SCRIPT_DIR}/docker-compose.staging.yml" up -d --build ai-service backend caddy

echo "[5/5] Verifying HTTPS /health..."
curl -fsS "https://${STAGING_DOMAIN}/health"
echo ""
echo "GoMate Staging is LIVE and persistent at: https://${STAGING_DOMAIN}"
