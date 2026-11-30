# GoMate / WanderAI Mobile (`apps/mobile`)

Ứng dụng di động Flutter cho hệ thống du lịch thông minh GoMate / WanderAI.

## Yêu cầu công cụ
- **Flutter 3.47+ (channel stable)**, Dart 3.13+
- **Android SDK** (`compileSdk = 36`, `targetSdk = 36`, `minSdk = 21`) & `platform-tools` (`adb`)
- **JDK 17+** cho Gradle (`flutter config --jdk-dir="<path-to-jdk>"` nếu `PATH` mặc định của máy đang trỏ Java 8)

## Quy tắc kết nối Backend (`API_BASE_URL`)
- Toàn bộ kết nối mạng của ứng dụng (kể cả Wandy `/ai/chat` và lập lịch `/trips/:id/ai-plan`) đều đi qua **NestJS Backend** (`API_BASE_URL`). Không kết nối trực tiếp tới cổng nội bộ của FastAPI (`:8000`).
- Ở chế độ **debug**, khi không truyền `--dart-define=API_BASE_URL=...`, ứng dụng mặc định dùng `http://localhost:3000` và cho phép cleartext HTTP (`android/app/src/debug/AndroidManifest.xml`).
- Ở chế độ **`--release` / `--profile`**, `AppConstants.resolveApiBaseUrl` bắt buộc `https://<domain>` hợp lệ và chặn cứng `http://`, `localhost`, `127.0.0.1`, `0.0.0.0`, `10.0.2.2`.

## Kiểm tra mã nguồn & chạy test

```bash
flutter pub get
flutter analyze
flutter test
```

## Đóng gói APK & cài đặt lên Emulator / Thiết bị thật

### 1. Bản `--debug` (kiểm thử với Backend local qua `adb reverse`)

```bash
flutter pub get
flutter build apk --debug
# Đầu ra: build/app/outputs/flutter-apk/app-debug.apk
```

Ánh xạ cổng `localhost:3000` bên trong thiết bị Android về cổng NestJS trên máy chủ (mặc định `3000`, cần chạy lại sau mỗi lần khởi động lại emulator hoặc cắm lại cáp USB):

```bash
adb -s <SERIAL> reverse tcp:3000 tcp:3000
adb -s <SERIAL> reverse --list
adb -s <SERIAL> install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s <SERIAL> shell am start -n com.example.wanderai_mobile/.MainActivity
```

*(Hoặc chạy trực tiếp trên Android Emulator chuẩn không cần `adb reverse`: `flutter run -d <SERIAL> --dart-define=API_BASE_URL=http://10.0.2.2:3000`).*

### 2. Bản `--release` (môi trường HTTPS thực tế)

```bash
flutter build apk --release \
  --dart-define=API_BASE_URL=https://<YOUR_BACKEND_DOMAIN> \
  --dart-define=GOOGLE_SERVER_CLIENT_ID=<YOUR_WEB_CLIENT_ID>.apps.googleusercontent.com
```
