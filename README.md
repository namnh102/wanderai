# WanderAI (GoMate) — AI Travel & Social Companion

> Ứng dụng du lịch thông minh kết hợp AI chatbot (Wandy), lập kế hoạch tự động có kiểm chứng nguồn, cộng đồng đánh giá và lên lịch nhóm.

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Mobile | Flutter 3.47+ (stable) + Riverpod 2 + GoRouter |
| Backend | NestJS 10 + Prisma 5 + PostgreSQL 16 (PostGIS + pgvector) |
| AI Service | FastAPI + Gemini (`google-genai`) + pgvector RAG (`paraphrase-multilingual-MiniLM-L12-v2`) |
| Cache | Redis 7 |

## Cấu trúc project

```text
wanderai/
├── apps/
│   ├── backend/          NestJS API Gateway & nghiệp vụ (port 3000)
│   ├── ai-service/       FastAPI AI Planner, Recommender & Wandy RAG (port 8000)
│   └── mobile/           Ứng dụng Flutter (Android / Web / Desktop)
├── data/
│   ├── curated/          Dữ liệu POI Freeze V1/V2 & hồ sơ tri thức W07 Lô 16
│   └── enrichment/       Dữ liệu làm giàu Wikimedia/OSM đã kiểm chứng
├── database/
│   ├── init.sql          Khởi tạo extension PostGIS, pgvector, uuid-ossp
│   └── seed/             Dữ liệu danh mục & điểm đến nền
├── docs/                 Kiến trúc, đặc tả API, nghiên cứu & runbook vận hành
├── scripts/              Công cụ kiểm chứng dữ liệu, checksum, nạp DB CI & đánh giá
├── .env.example          Mẫu biến môi trường ở thư mục gốc repo
└── docker-compose.yml    PostgreSQL 16 (PostGIS + pgvector) + Redis 7
```

---

## Hướng dẫn cài đặt & chạy dự án (từ checkout sạch)

### Yêu cầu môi trường
- **Node.js 22+** & **pnpm 10+**, **Python 3.11**, **Flutter 3.47+ (stable)**, **Git**.
- **PostgreSQL 16** có cài `postgis`, `vector` (`pgvector`) và `uuid-ossp` (chạy qua `docker compose` hoặc PostgreSQL nội bộ chạy trước `database/init.sql`).
- **Android SDK** (`compileSdk 36`, `platform-tools` chứa `adb`) và **JDK 17+** cho Gradle.
  - Nếu `PATH` máy Windows đang trỏ Java 8 cũ, cấu hình JDK đi kèm Android Studio cho Flutter: `flutter config --jdk-dir="<duong-dan-jdk-17-tro-len>"`.
  - Thêm `<ANDROID_SDK>\platform-tools` vào `PATH` (hoặc gọi trực tiếp `<ANDROID_SDK>\platform-tools\adb.exe`).

### 1. Khởi động Database & Redis

```bash
docker compose up -d postgres redis
```
*(Nếu tự tạo DB PostgreSQL ngoài Docker, chạy trước `psql -d <ten_db> -f database/init.sql` để bật `postgis`, `vector`, `uuid-ossp`).*

### 2. Cấu hình `.env` và khóa nội bộ giữa NestJS ↔ FastAPI

Tệp mẫu `.env.example` nằm ở **thư mục gốc repo** (`wanderai/.env.example`). Cả `apps/backend` và `apps/ai-service` đều đọc `.env` trong thư mục làm việc của từng dịch vụ (hoặc biến môi trường tiến trình):

```bash
# Chạy từ thư mục gốc repo (wanderai/)
cp .env.example apps/backend/.env
cp .env.example apps/ai-service/.env
# (Nếu đang đứng trong apps/backend hoặc apps/ai-service thì dùng: cp ../../.env.example .env)
```

**Bắt buộc sinh 3 khóa bí mật riêng biệt (`>= 32` ký tự, `>= 8` ký tự khác nhau, cấm để nguyên `<REPLACE_WITH_...>`):**
- `JWT_SECRET` và `JWT_REFRESH_SECRET`: dùng cho `apps/backend/.env` (NestJS sẽ từ chối khởi động nếu để giá trị mẫu hoặc trùng nhau).
- `AI_INTERNAL_AUTH_SECRET`: khóa ký xác thực nội bộ từ NestJS (`AiProxyService`) sang FastAPI (`/chat`, `/planner`). **Giá trị này phải giống hệt nhau ở cả `apps/backend/.env` và `apps/ai-service/.env`**, đồng thời khác với hai khóa JWT.

Sinh nhanh 3 khóa hợp lệ bằng Node.js:

```bash
node -e "const c=require('crypto'); console.log('JWT_SECRET='+c.randomBytes(32).toString('hex')); console.log('JWT_REFRESH_SECRET='+c.randomBytes(32).toString('hex')); console.log('AI_INTERNAL_AUTH_SECRET='+c.randomBytes(32).toString('hex'));"
```

Điền thêm `DATABASE_URL` vào cả hai tệp `.env` (dạng chuẩn `postgresql://user:pass@127.0.0.1:5432/wanderai`, **không** gắn hậu tố `?schema=public` vào `apps/ai-service/.env` vì `asyncpg` không nhận tham số riêng của Prisma) và `GEMINI_API_KEY` thật vào `apps/ai-service/.env`.

**Chọn `CHAT_MODEL` và `PLANNER_MODEL` (`apps/ai-service/.env`):**
- Mặc định hệ thống dùng `gemini-3.5-flash`.
- Khi dùng khóa Gemini **Free Tier** đã chạm hạn mức 20 lượt/ngày của `gemini-3.5-flash` (lỗi `429 RESOURCE_EXHAUSTED`), đặt cả hai biến sang bản nhẹ trong `apps/ai-service/.env`:
  ```env
  CHAT_MODEL=gemini-3.5-flash-lite
  PLANNER_MODEL=gemini-3.5-flash-lite
  ```

### 3. Cài đặt Backend, chạy đủ 13 Migration và nạp dữ liệu POI / RAG

#### A. Luồng chuẩn cho DB phát triển / demo (`wanderai`, không xóa dữ liệu hiện có)

```bash
# 1. Cài đặt phụ thuộc & áp dụng đủ 13 Prisma migrations (chạy từ thư mục gốc repo)
pnpm --dir apps/backend install --frozen-lockfile
pnpm --dir apps/backend exec prisma migrate deploy

# 2. Nạp danh mục gốc + đồng bộ 759 POI Freeze V2 (Hà Nội, Đà Nẵng, Hạ Long...), place_sources & 60 POI pilot
pnpm --dir apps/backend exec prisma db seed
pnpm --dir apps/backend exec ts-node prisma/reconcile-freeze-v2.ts

# 3. Cài đặt môi trường AI Service & sinh 759 vector RAG OSM (384 chiều) vào bảng documents
pip install -r apps/ai-service/requirements.txt
cd apps/ai-service
python -m app.rag.ingest_osm
cd ../..
```
> **Ghi chú dữ liệu tri thức:**
> - Chỉ chạy `prisma db seed` sẽ **không** có Hạ Long, Bảo tàng Quảng Ninh, Tháp Đồng Hồ, `place_sources` hay dữ liệu RAG trong bảng `documents`. Bắt buộc chạy `reconcile-freeze-v2.ts` + `python -m app.rag.ingest_osm`.
> - Hồ sơ tri thức kiểm chứng W07 Lô 16 (`data/curated/w07/poi_knowledge_acquired_v1.jsonl`) được Backend và AI Service nạp trực tiếp từ đĩa lúc chạy.
> - *(Tùy chọn khi có mạng Internet)* Nạp thêm 10 bài cẩm nang Wikivoyage (`464` chunks): `cd apps/ai-service && python -c "import asyncio; from app.rag.ingestion import WikivoyageIngester; print(asyncio.run(WikivoyageIngester().ingest_pilot_pages()))"`.

#### B. Luồng nạp nhanh cho DB kiểm thử cô lập (`wanderai_ci_*`)
Với DB thử có tên khớp mẫu `^wanderai_ci(_[a-z0-9_]+)?$` (sau khi đã chạy `database/init.sql` và `prisma migrate deploy`), có thể nạp trọn gói 882 POI + 759 nguồn OSM + 759 chunk RAG bằng một lệnh:

```bash
CI=true ALLOW_DESTRUCTIVE_CI_SEED=1 NODE_ENV=test \
  CI_DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:5432/wanderai_ci_demo" \
  python scripts/seed_ci_database.py --include-rag-docs
```

### 4. Khởi chạy Backend & AI Service

```bash
# Terminal 1 — FastAPI AI Service (port 8000)
cd apps/ai-service
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000

# Terminal 2 — NestJS Backend API Gateway (port 3000)
pnpm --dir apps/backend run start:dev
# → Health: http://127.0.0.1:3000/health | Swagger: http://127.0.0.1:3000/api
```

### 5. Build APK Mobile & cấu hình kết nối `adb reverse`

Mọi lưu lượng từ ứng dụng Flutter (bao gồm cả `/ai/chat` và `/trips/:id/ai-plan`) đều đi qua **NestJS Backend** (`API_BASE_URL`); tuyệt đối không trỏ mobile trực tiếp vào FastAPI (`:8000`).

#### A. Build APK kiểm thử cục bộ / Emulator / cáp USB (`--debug`)
Bản `--debug` bật `usesCleartextTraffic="true"` và mặc định biên dịch `API_BASE_URL=http://localhost:3000`:

```bash
cd apps/mobile
flutter pub get
flutter build apk --debug
# → Đầu ra: apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
```

#### B. Kết nối Emulator hoặc máy thật qua `adb reverse` và cài APK
Trên Android Emulator hay điện thoại thật, `localhost:3000` bên trong ứng dụng trỏ vào chính thiết bị Android. Dùng `adb reverse` để ánh xạ cổng `3000` của thiết bị về cổng NestJS trên máy tính:

```bash
# Thay <SERIAL> bằng mã thiết bị từ `adb devices` (VD: emulator-5554) và <BACKEND_PORT> (mặc định 3000)
adb -s <SERIAL> reverse tcp:3000 tcp:3000
adb -s <SERIAL> reverse --list

# Cài đặt và mở ứng dụng GoMate
adb -s <SERIAL> install -r apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
adb -s <SERIAL> shell am start -n com.example.wanderai_mobile/.MainActivity
```
> **Lưu ý:** Cầu nối `adb reverse` sẽ tự xóa khi khởi động lại emulator hoặc rút cáp USB — cần chạy lại lệnh `adb -s <SERIAL> reverse tcp:3000 tcp:3000` sau mỗi lần kết nối lại. Nếu chạy trực tiếp qua `flutter run` trên Android Emulator không dùng `adb reverse`, truyền `--dart-define=API_BASE_URL=http://10.0.2.2:3000`.

#### C. Build APK phát hành (`--release` / `--profile` — bắt buộc HTTPS)
Ở chế độ `--release` hoặc `--profile`, `AppConstants.resolveApiBaseUrl` áp dụng cơ chế fail-closed: **bắt buộc** truyền domain `https://` thật và từ chối mọi địa chỉ `http://`, `localhost`, `127.0.0.1`, `0.0.0.0`, `10.0.2.2`:

```bash
cd apps/mobile
flutter build apk --release --dart-define=API_BASE_URL=https://<YOUR_BACKEND_DOMAIN>
```

---

## Tài liệu chi tiết
- Runbook kỹ thuật & biến môi trường: [docs/w3/developer-runbook.md](docs/w3/developer-runbook.md)
- Runbook nghiệm thu hệ thống & thiết bị thật: [docs/beta/OWNER_ACCEPTANCE_RUNBOOK.md](docs/beta/OWNER_ACCEPTANCE_RUNBOOK.md)
- Kiến trúc RAG & đánh giá truy hồi: [docs/ai/rag-pipeline.md](docs/ai/rag-pipeline.md)

## License

Private — Đồ án tốt nghiệp 2026
