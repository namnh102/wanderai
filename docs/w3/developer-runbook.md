# Developer Runbook

## Prerequisites
- **Node 22 + pnpm 10**, **Python 3.11**, **Flutter 3.47+ (stable)**, **Git**.
- **PostgreSQL 16** with `postgis`, `vector` (`pgvector`), and `uuid-ossp` extensions (`docker compose up -d postgres redis`, or run `psql -d <db> -f database/init.sql` on a local PostgreSQL 16 instance).
- **Android Toolchain (for APK builds & device runs):** Android SDK (`compileSdk 36`, `platform-tools` containing `adb` on `PATH` or invoked via `<ANDROID_SDK>/platform-tools/adb`) and **JDK 17+** (`flutter config --jdk-dir="<path-to-jdk>"` if system `PATH` points to legacy Java 8).

## Git / line endings
`.gitattributes` forces LF; you do not need to change `core.autocrlf`. Do not run mass `git add --renormalize`.
Freeze V1/V2 and W05–W07 research receipts are immutable — never edit them. Verify with `python -m scripts.freeze_checksum --skip-missing-prefix=data/restricted/`.

## Environment variables & Internal Service Auth
`.env.example` lives at the **repository root** (`wanderai/.env.example`), NOT inside `apps/`. Copy it from the repo root into both service directories (real keys stay out of Git):

```bash
cp .env.example apps/backend/.env
cp .env.example apps/ai-service/.env
```

Generate three strong, mutually distinct secrets (`>= 32` characters, `>= 8` distinct characters, never leaving `<REPLACE_WITH_...>` placeholders):

```bash
node -e "const c=require('crypto'); console.log('JWT_SECRET='+c.randomBytes(32).toString('hex')); console.log('JWT_REFRESH_SECRET='+c.randomBytes(32).toString('hex')); console.log('AI_INTERNAL_AUTH_SECRET='+c.randomBytes(32).toString('hex'));"
```

| Variable | Read by | Required |
|---|---|---|
| `DATABASE_URL` | backend (Prisma), ai-service | yes — use clean `postgresql://user:pass@host:port/db` (omit Prisma-only `?schema=public` in `apps/ai-service/.env` because `asyncpg` rejects unknown DSN params) |
| `JWT_SECRET`, `JWT_REFRESH_SECRET` (+ `*_EXPIRES_IN`) | backend | yes — `>= 32` chars each, distinct, non-placeholder |
| `AI_SERVICE_URL` | backend | yes (default `http://localhost:8000`) |
| `AI_INTERNAL_AUTH_SECRET` | backend, ai-service | yes — `>= 32` chars, distinct from JWT secrets, **MUST be byte-identical in `apps/backend/.env` and `apps/ai-service/.env`** for signed NestJS-to-FastAPI assertions |
| `GEMINI_API_KEY` / `LLM_PROVIDER` / `OPENAI_API_KEY` | ai-service | live key required for live chat/planner; dummy value is enough to import the service, run unit tests, and export OpenAPI |
| `CHAT_MODEL`, `PLANNER_MODEL` | ai-service | optional (default `gemini-3.5-flash`; set both to `gemini-3.5-flash-lite` when a Free Tier key hits the 20 req/day quota on `gemini-3.5-flash`) |
| `PLANNER_MAX_OUTPUT_TOKENS`, `PLANNER_TIMEOUT_MS` | ai-service | optional (`16384`, `55000`) |
| `REDIS_HOST`, `REDIS_PORT` | backend, ai-service | where Redis is used |
| `HOST`, `PORT`, `BACKEND_CORS_ORIGINS`, `CORS_ORIGINS`, `AI_PORT`, `NODE_ENV`, `WEATHER_API_URL` | backend / ai-service | optional in dev; `BACKEND_CORS_ORIGINS` / `CORS_ORIGINS` (HTTPS, non-wildcard) required in production |

## Database Migration & POI / RAG Seeding

### A. Standard Dev / Demo Database (`wanderai`, non-destructive upsert)
Run from the **repo root** after PostgreSQL extensions (`database/init.sql`) are active:

```bash
# 1. Apply all 13 Prisma migrations
pnpm --dir apps/backend install --frozen-lockfile
pnpm --dir apps/backend exec prisma migrate deploy

# 2. Seed base categories/destinations + reconcile all 759 Freeze V2 POIs, place_sources & 60-POI Wikimedia pilot
pnpm --dir apps/backend exec prisma db seed
pnpm --dir apps/backend exec ts-node prisma/reconcile-freeze-v2.ts

# 3. Generate 759 OSM pgvector RAG chunks (384-dim) in `documents`
cd apps/ai-service && python -m app.rag.ingest_osm && cd ../..
```
*(Note: W07 Lô 16 structured POI dossiers in `data/curated/w07/poi_knowledge_acquired_v1.jsonl` are loaded directly from disk at runtime by Backend `PlacesService` and FastAPI `TravelAgent`. Optional online Wikivoyage ingestion: `cd apps/ai-service && python -c "import asyncio; from app.rag.ingestion import WikivoyageIngester; print(asyncio.run(WikivoyageIngester().ingest_pilot_pages()))"`).*

### B. Dedicated Scratch / CI Database (`wanderai_ci_*` only)
For an isolated test DB matching `^wanderai_ci(_[a-z0-9_]+)?$` (after `database/init.sql` + `prisma migrate deploy`):

```bash
CI=true ALLOW_DESTRUCTIVE_CI_SEED=1 NODE_ENV=test \
  CI_DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:5432/wanderai_ci_demo" \
  python scripts/seed_ci_database.py --include-rag-docs
```

## Verification & Build Commands
Backend (`apps/backend`):
```bash
pnpm install --frozen-lockfile
pnpm exec prisma generate
pnpm run typecheck
pnpm run lint:check        # non-mutating (pnpm run lint auto-fixes!)
pnpm run build
pnpm test
pnpm run test:e2e          # needs PostgreSQL (+ running AI service for ai-chat/planner e2e)
```
AI service / data (repo root):
```bash
pip install -r apps/ai-service/requirements-dev.txt
ruff check .
python scripts/export_openapi_ai.py --check
python scripts/verify_w06_historical_and_live_boundaries.py --include-ai-service-preflight
python -m scripts.freeze_checksum --skip-missing-prefix=data/restricted/
cd apps/ai-service && python -m pytest tests -q
```
Mobile (`apps/mobile`): `flutter pub get && flutter analyze && flutter test`.

### Mobile APK Build & API Target Configuration (`--dart-define=API_BASE_URL=...`)
All Flutter mobile traffic routes exclusively through the NestJS backend (`API_BASE_URL`). Never point `API_BASE_URL` at the internal FastAPI service (`:8000`).

- **Build Debug APK for local / emulator / USB device testing (`API_BASE_URL` defaults to `http://localhost:3000`, cleartext allowed):**
  ```bash
  cd apps/mobile
  flutter pub get
  flutter build apk --debug
  # Output: apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
  ```
- **Connect Emulator or USB Android device to host NestJS Backend via `adb reverse` (required for default `app-debug.apk`; re-run after emulator reboot or USB reconnect):**
  ```bash
  adb -s <SERIAL> reverse tcp:3000 tcp:<HOST_BACKEND_PORT>   # default 3000
  adb -s <SERIAL> reverse --list
  adb -s <SERIAL> install -r apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
  adb -s <SERIAL> shell am start -n com.example.wanderai_mobile/.MainActivity
  ```
- **Alternative `flutter run` without `adb reverse`:**
  - Local desktop / web debug: `flutter run --dart-define=API_BASE_URL=http://localhost:3000`
  - Android Emulator (AVD host loopback `10.0.2.2`): `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000`
  - Physical Android device over Wi-Fi LAN (`HOST=0.0.0.0` on NestJS): `flutter run --dart-define=API_BASE_URL=http://<DEV_MACHINE_LAN_IP>:3000`
- **Release / Profile builds (HTTPS mandatory; fails closed if omitted or if HTTP/localhost/`10.0.2.2` is supplied):**
  ```bash
  flutter build apk --release --dart-define=API_BASE_URL=https://<YOUR_BACKEND_DOMAIN>
  ```

## CI
`.github/workflows/ci.yml`: 4 required jobs (`backend`, `ai-service`, `mobile`, `data-contract`), including PostgreSQL 16 PostGIS/pgvector integration, W06 dual-scope boundary checks (`33b44cb2` + live HEAD), OpenAPI drift checks, and pinned ViHoRec v2.0 verification.
