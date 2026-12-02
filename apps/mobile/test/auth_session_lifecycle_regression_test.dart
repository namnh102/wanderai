import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/router/app_router.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/widgets/app_state_banner.dart';
import 'package:wanderai_mobile/features/auth/data/auth_social_port.dart';
import 'package:wanderai_mobile/features/auth/presentation/forgot_password_screen.dart';
import 'package:wanderai_mobile/features/auth/presentation/login_screen.dart';
import 'package:wanderai_mobile/features/auth/presentation/reset_password_screen.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/home/presentation/home_screen.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/profile/providers/profile_provider.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_list_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

String _makeJwt(String sub, String email, {int tv = 0, String tag = 'v1'}) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(
    utf8.encode(
      jsonEncode({
        'sub': sub,
        'email': email,
        'type': 'access',
        'tv': tv,
        'tag': tag,
      }),
    ),
  );
  return '$header.$payload.sig_${sub}_${tv}_$tag';
}

class _StubLocationService extends LocationService {
  @override
  Future<bool> isServiceEnabled() async => false;

  @override
  Future<LocationPermissionState> checkPermission() async =>
      LocationPermissionState.denied;

  @override
  Future<LocationPermissionState> requestPermission() async =>
      LocationPermissionState.denied;

  @override
  Future<LocationFix> currentFix() async => throw StateError('No GPS in test');

  @override
  Future<bool> openLocationSettings() async => false;

  @override
  Future<bool> openAppSettings() async => false;
}

class _RealPathBackendSimulator implements HttpClientAdapter {
  bool isOffline = false;
  Completer<ResponseBody>? pendingLoginForUserA;
  bool failLoginUserBWrongPasswordOnce = false;
  bool failForgotPasswordOfflineOnce = false;

  int userATokenVersion = 0;
  int userBTokenVersion = 0;

  final Set<String> expiredAccessTokens = <String>{};
  final List<(String method, String path, String? authHeader)> recordedCalls =
      [];

  String currentAccessA({String tag = 'v1'}) =>
      _makeJwt('user-a', 'a@gomate.vn', tv: userATokenVersion, tag: tag);
  String currentRefreshA({String tag = 'v1'}) =>
      'refresh_user-a_tv${userATokenVersion}_$tag';

  String currentAccessB({String tag = 'v1'}) =>
      _makeJwt('user-b', 'b@gomate.vn', tv: userBTokenVersion, tag: tag);
  String currentRefreshB({String tag = 'v1'}) =>
      'refresh_user-b_tv${userBTokenVersion}_$tag';

  String? _resolveAuthenticatedUser(String? authHeader) {
    if (authHeader == null || !authHeader.startsWith('Bearer ')) {
      return null;
    }
    final token = authHeader.substring('Bearer '.length).trim();
    if (expiredAccessTokens.contains(token)) {
      return null;
    }
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final decoded =
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final map = jsonDecode(decoded) as Map<String, dynamic>;
      final sub = map['sub'] as String?;
      final tv = map['tv'] as int? ?? 0;
      final expectedSigPrefix = 'sig_${sub}_$tv';
      if (!parts[2].startsWith(expectedSigPrefix)) {
        return null;
      }
      if (sub == 'user-a' && tv == userATokenVersion) return 'user-a';
      if (sub == 'user-b' && tv == userBTokenVersion) return 'user-b';
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final method = options.method.toUpperCase();
    final path = options.path;
    final auth = options.headers['Authorization'] as String?;
    recordedCalls.add((method, path, auth));

    if (isOffline) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        message: 'Network unreachable',
      );
    }

    final body = options.data is Map
        ? Map<String, dynamic>.from(options.data as Map)
        : const <String, dynamic>{};

    if (method == 'POST' && path == '/auth/login') {
      final email = (body['email'] as String? ?? '').trim().toLowerCase();
      final password = body['password'] as String? ?? '';

      if (email == 'a@gomate.vn') {
        if (pendingLoginForUserA != null) {
          return pendingLoginForUserA!.future;
        }
        if (password != 'PassA123!') {
          return _json(401, {
            'success': false,
            'statusCode': 401,
            'errorCode': 'INVALID_CREDENTIALS',
            'message': 'Email hoặc mật khẩu không đúng',
          });
        }
        return _json(200, {
          'success': true,
          'data': {
            'access_token': currentAccessA(),
            'refresh_token': currentRefreshA(),
          },
        });
      }

      if (email == 'b@gomate.vn') {
        if (failLoginUserBWrongPasswordOnce || password != 'PassB123!') {
          failLoginUserBWrongPasswordOnce = false;
          return _json(401, {
            'success': false,
            'statusCode': 401,
            'errorCode': 'INVALID_CREDENTIALS',
            'message': 'Email hoặc mật khẩu không đúng',
          });
        }
        return _json(200, {
          'success': true,
          'data': {
            'access_token': currentAccessB(),
            'refresh_token': currentRefreshB(),
          },
        });
      }

      return _json(401, {
        'success': false,
        'statusCode': 401,
        'errorCode': 'INVALID_CREDENTIALS',
        'message': 'Email hoặc mật khẩu không đúng',
      });
    }

    if (method == 'POST' && path == '/auth/refresh') {
      final rt = (body['refresh_token'] as String? ?? '').trim();
      if (rt.isEmpty || rt.length > 4096) {
        return _json(400, {
          'success': false,
          'statusCode': 400,
          'message': 'refresh_token không hợp lệ',
        });
      }
      if (rt == currentRefreshA(tag: 'v1') ||
          rt == currentRefreshA(tag: 'refreshed')) {
        return _json(200, {
          'success': true,
          'data': {
            'access_token': currentAccessA(tag: 'refreshed'),
            'refresh_token': currentRefreshA(tag: 'refreshed'),
          },
        });
      }
      if (rt == currentRefreshB(tag: 'v1') ||
          rt == currentRefreshB(tag: 'refreshed')) {
        return _json(200, {
          'success': true,
          'data': {
            'access_token': currentAccessB(tag: 'refreshed'),
            'refresh_token': currentRefreshB(tag: 'refreshed'),
          },
        });
      }
      return _json(401, {
        'success': false,
        'statusCode': 401,
        'errorCode': 'INVALID_CREDENTIALS',
        'message': 'Refresh token đã bị thu hồi hoặc không hợp lệ',
      });
    }

    if (method == 'POST' && path == '/auth/forgot-password') {
      if (failForgotPasswordOfflineOnce) {
        failForgotPasswordOfflineOnce = false;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'Offline during forgot-password',
        );
      }
      return _json(200, {
        'success': true,
        'data': {
          'sent': true,
          'expiresInMinutes': 30,
          'message':
              'Nếu email tồn tại trong hệ thống, hướng dẫn đặt lại mật khẩu đã được gửi.',
        },
      });
    }

    if (method == 'POST' && path == '/auth/reset-password') {
      final tok = (body['token'] as String? ?? '').trim();
      if (tok == 'raw-reset-tok-999') {
        userBTokenVersion++;
        return _json(200, {
          'success': true,
          'data': {
            'reset': true,
            'message': 'Đặt lại mật khẩu thành công.',
          },
        });
      }
      return _json(400, {
        'success': false,
        'statusCode': 400,
        'errorCode': 'RESET_TOKEN_INVALID',
        'message': 'Liên kết đặt lại mật khẩu không hợp lệ.',
      });
    }

    // Public discovery endpoints
    if (method == 'GET' && path == '/destinations') {
      return _json(200, {
        'success': true,
        'data': {
          'items': [
            {
              'id': '11111111-1111-4111-8111-111111111111',
              'name': 'Hạ Long',
              'slug': 'ha-long',
              'region': 'north',
              'isPopular': true,
              'placeCount': 12,
            },
          ],
        },
      });
    }
    if (method == 'GET' && (path == '/places' || path == '/places/trending')) {
      return _json(200, {
        'success': true,
        'data': {'items': <dynamic>[], 'total': 0},
      });
    }

    // Protected endpoints require valid active session
    final userId = _resolveAuthenticatedUser(auth);
    if (userId == null) {
      return _json(401, {
        'success': false,
        'statusCode': 401,
        'message': 'Unauthorized',
      });
    }

    if (method == 'GET' && path == '/users/me') {
      final isA = userId == 'user-a';
      return _json(200, {
        'success': true,
        'data': {
          'id': userId,
          'email': isA ? 'a@gomate.vn' : 'b@gomate.vn',
          'profile': {
            'displayName': isA ? 'Trần Văn A' : 'Nguyễn Thị B',
          },
          'preferences': {
            'travelStyle': 'COMFORT',
            'interests': isA
                ? <String>['culture_history']
                : <String>['beach_island'],
          },
        },
      });
    }

    if (method == 'GET' && path == '/trips') {
      final isA = userId == 'user-a';
      return _json(200, {
        'success': true,
        'data': [
          {
            'id': isA ? 'trip-a-1' : 'trip-b-1',
            'title':
                isA ? 'Chuyến Hà Giang của A' : 'Chuyến Đà Nẵng của B',
            'status': 'PLANNED',
            'currency': 'VND',
          },
        ],
      });
    }

    if (method == 'GET' && path == '/notifications') {
      return _json(200, {
        'success': true,
        'data': {'items': <dynamic>[], 'unreadCount': 0},
      });
    }

    return _json(200, {'success': true, 'data': <String, dynamic>{}});
  }

  ResponseBody _json(int code, Map<String, dynamic> payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      code,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

ProviderContainer _buildRealPathContainer(
  _RealPathBackendSimulator backend, {
  AuthSocialPort? socialPort,
}) {
  return ProviderContainer(
    overrides: [
      locationServiceProvider.overrideWithValue(_StubLocationService()),
      if (socialPort != null)
        authSocialPortProvider.overrideWithValue(socialPort),
      apiClientProvider.overrideWith((ref) {
        final epoch = ref.read(sessionEpochControllerProvider);
        return createApiClient(
          baseUrlOverride: 'http://localhost:3000',
          sessionEpoch: epoch,
          onSessionExpired: () {
            ref.read(authSessionExpiredSignalProvider.notifier).state++;
          },
        )..httpClientAdapter = backend;
      }),
    ],
  );
}

Widget _buildRealApp(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      theme: AppTheme.lightTheme,
      routerConfig: container.read(appRouterProvider),
    ),
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('Ca A — Late Account A login response after Account B started new session', () {
    testWidgets(
      'Delayed 200 OK from Account A never overwrites Account B display name, API token, or trips — both live and after reopening app',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final lateLoginA = Completer<ResponseBody>();
        final backend = _RealPathBackendSimulator()
          ..pendingLoginForUserA = lateLoginA;

        final container1 = _buildRealPathContainer(backend);
        addTearDown(container1.dispose);

        await tester.pumpWidget(_buildRealApp(container1));
        await _pumpFrames(tester);
        expect(find.byType(LoginScreen), findsOneWidget);

        // 1. Start login as Account A — network response is delayed in-flight.
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'a@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassA123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 2);

        // 2. User aborts slow login A on the real LoginScreen UI and signs in as Account B.
        expect(
          find.byKey(const Key('login_abort_inflight_button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('login_abort_inflight_button')));
        await _pumpFrames(tester, 2);

        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassB123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);

        // 3. Account A's delayed 200 OK login response arrives NOW after B's session is active!
        lateLoginA.complete(
          backend._json(200, {
            'success': true,
            'data': {
              'access_token': backend.currentAccessA(),
              'refresh_token': backend.currentRefreshA(),
            },
          }),
        );
        await _pumpFrames(tester, 6);

        // Verify Invariant 1 (Display name), Invariant 2 (API auth header & viewerId), Invariant 3 (Trips list) all belong to B!
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(find.textContaining('Trần Văn A'), findsNothing);
        expect(container1.read(currentTripViewerIdProvider), 'user-b');

        final prefsAfterLateA = await SharedPreferences.getInstance();
        expect(
          prefsAfterLateA.getString('access_token'),
          backend.currentAccessB(),
        );
        expect(
          prefsAfterLateA.getString('refresh_token'),
          backend.currentRefreshB(),
        );

        backend.recordedCalls.clear();
        await tester.tap(find.text('Chuyến đi'));
        await _pumpFrames(tester, 8);

        expect(find.byType(TripListScreen), findsOneWidget);
        expect(find.text('Chuyến Đà Nẵng của B'), findsOneWidget);
        expect(find.text('Chuyến Hà Giang của A'), findsNothing);

        final tripApiCalls = backend.recordedCalls
            .where((c) => c.$2 == '/trips')
            .toList();
        expect(tripApiCalls, isNotEmpty);
        expect(
          tripApiCalls.every((c) => c.$3 == 'Bearer ${backend.currentAccessB()}'),
          isTrue,
        );

        container1.read(profileProvider);
        await _pumpFrames(tester, 4);
        expect(
          container1.read(profileProvider).user?.displayName,
          'Nguyễn Thị B',
        );

        // 4. Close and reopen the app (cold-start fresh ProviderContainer + Router over persisted SharedPreferences).
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        backend.pendingLoginForUserA = null;
        backend.recordedCalls.clear();
        final container2 = _buildRealPathContainer(backend);
        addTearDown(container2.dispose);

        await tester.pumpWidget(_buildRealApp(container2));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(find.textContaining('Trần Văn A'), findsNothing);
        expect(container2.read(currentTripViewerIdProvider), 'user-b');

        await tester.tap(find.text('Chuyến đi'));
        await _pumpFrames(tester, 8);
        expect(find.text('Chuyến Đà Nẵng của B'), findsOneWidget);
        expect(find.text('Chuyến Hà Giang của A'), findsNothing);
        expect(
          backend.recordedCalls
              .where((c) => c.$2 == '/users/me' || c.$2 == '/trips')
              .every((c) => c.$3 == 'Bearer ${backend.currentAccessB()}'),
          isTrue,
        );
      },
    );

    testWidgets(
      'BUG-02 regression: when A cancels login and user is typing B on LoginScreen, late A response (200 OK or 401) is ignored including on error banner, while B wrong-password still displays B error properly',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final lateLoginA200 = Completer<ResponseBody>();
        final backend = _RealPathBackendSimulator()
          ..pendingLoginForUserA = lateLoginA200;

        final container = _buildRealPathContainer(backend);
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester);
        expect(find.byType(LoginScreen), findsOneWidget);

        // 1. Start login A -> cancel -> begin typing Account B while staying on LoginScreen
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'a@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassA123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 2);
        await tester.tap(find.byKey(const Key('login_abort_inflight_button')));
        await _pumpFrames(tester, 2);

        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'WrongPassForB!',
        );
        await _pumpFrames(tester, 1);

        // 2. Late 200 OK response for cancelled Account A arrives while typing B -> ZERO banner & stays on LoginScreen
        lateLoginA200.complete(
          backend._json(200, {
            'success': true,
            'data': {
              'access_token': backend.currentAccessA(),
              'refresh_token': backend.currentRefreshA(),
            },
          }),
        );
        await _pumpFrames(tester, 6);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byKey(const Key('login_error_banner')), findsNothing);
        expect(find.text('Đăng nhập thất bại.'), findsNothing);
        expect(container.read(authProvider).status, AuthStatus.unauthenticated);
        expect(container.read(authProvider).errorMessage, isNull);

        // 3. Also verify late 401 failure from cancelled Account A while typing B -> ZERO banner
        final lateLoginA401 = Completer<ResponseBody>();
        backend.pendingLoginForUserA = lateLoginA401;
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'a@gomate.vn',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 2);
        await tester.tap(find.byKey(const Key('login_abort_inflight_button')));
        await _pumpFrames(tester, 2);

        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'WrongPassForB!',
        );

        lateLoginA401.complete(
          backend._json(401, {
            'success': false,
            'statusCode': 401,
            'errorCode': 'INVALID_CREDENTIALS',
            'message': 'Email hoặc mật khẩu không đúng',
          }),
        );
        await _pumpFrames(tester, 6);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byKey(const Key('login_error_banner')), findsNothing);
        expect(container.read(authProvider).errorMessage, isNull);

        // 4. Now Account B actually submits with a wrong password -> B's error banner MUST appear!
        backend.pendingLoginForUserA = null;
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 6);

        expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
        expect(
          find.textContaining('Email hoặc mật khẩu không'),
          findsOneWidget,
        );

        // 5. Account B fixes password and logs in cleanly
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassB123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
      },
    );

    testWidgets(
      'Account A -> Logout -> Login Account B updates display name, API identity, and trips cleanly before and after app reopen',
      (tester) async {
        final backend = _RealPathBackendSimulator();
        SharedPreferences.setMockInitialValues({
          'access_token': backend.currentAccessA(),
          'refresh_token': backend.currentRefreshA(),
        });

        final container1 = _buildRealPathContainer(backend);
        addTearDown(container1.dispose);

        await tester.pumpWidget(_buildRealApp(container1));
        await _pumpFrames(tester, 10);

        expect(find.textContaining('Xin chào, Trần Văn A'), findsOneWidget);
        await tester.tap(find.text('Chuyến đi'));
        await _pumpFrames(tester, 8);
        expect(find.text('Chuyến Hà Giang của A'), findsOneWidget);

        // Return to Home & tap Logout
        await tester.tap(find.text('Trang chủ'));
        await _pumpFrames(tester, 6);
        await tester.tap(find.byKey(const Key('home_logout_button')));
        await _pumpFrames(tester, 8);
        expect(find.byType(LoginScreen), findsOneWidget);

        // Sign in as Account B
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassB123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 10);

        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(find.textContaining('Trần Văn A'), findsNothing);
        await tester.tap(find.text('Chuyến đi'));
        await _pumpFrames(tester, 8);
        expect(find.text('Chuyến Đà Nẵng của B'), findsOneWidget);
        expect(find.text('Chuyến Hà Giang của A'), findsNothing);

        // Close & reopen app
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        final container2 = _buildRealPathContainer(backend);
        addTearDown(container2.dispose);
        await tester.pumpWidget(_buildRealApp(container2));
        await _pumpFrames(tester, 10);

        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        await tester.tap(find.text('Chuyến đi'));
        await _pumpFrames(tester, 8);
        expect(find.text('Chuyến Đà Nẵng của B'), findsOneWidget);
        expect(find.text('Chuyến Hà Giang của A'), findsNothing);
      },
    );
  });

  group('Ca B — Close & reopen app across valid, refresh-needed, corrupted, revoked, and offline states', () {
    testWidgets(
      '1. Reopen with valid session (phiên còn hạn) restores Home & Trips without refresh',
      (tester) async {
        final backend = _RealPathBackendSimulator();
        SharedPreferences.setMockInitialValues({
          'access_token': backend.currentAccessB(),
          'refresh_token': backend.currentRefreshB(),
        });

        final container = _buildRealPathContainer(backend);
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(
          backend.recordedCalls.where((c) => c.$2 == '/auth/refresh'),
          isEmpty,
        );
      },
    );

    testWidgets(
      '2. Reopen with expired or missing access token + valid refresh token (phiên cần làm mới) refreshes and persists rotated tokens',
      (tester) async {
        final backend = _RealPathBackendSimulator();
        final oldAccess = backend.currentAccessB(tag: 'v1');
        backend.expiredAccessTokens.add(oldAccess);

        SharedPreferences.setMockInitialValues({
          'access_token': oldAccess,
          'refresh_token': backend.currentRefreshB(tag: 'v1'),
        });

        final container1 = _buildRealPathContainer(backend);
        addTearDown(container1.dispose);

        await tester.pumpWidget(_buildRealApp(container1));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(
          backend.recordedCalls.where((c) => c.$2 == '/auth/refresh'),
          hasLength(1),
        );

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('access_token'),
          backend.currentAccessB(tag: 'refreshed'),
        );
        expect(
          prefs.getString('refresh_token'),
          backend.currentRefreshB(tag: 'refreshed'),
        );

        // Also verify reopen when access_token was missing and only refresh_token remained.
        await prefs.remove('access_token');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        final container2 = _buildRealPathContainer(backend);
        addTearDown(container2.dispose);
        await tester.pumpWidget(_buildRealApp(container2));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
      },
    );

    testWidgets(
      '3. Reopen with corrupted tokens (token hỏng: control bytes & tampered JWT) clears storage and lands on LoginScreen cleanly',
      (tester) async {
        final backend = _RealPathBackendSimulator();

        // 3a: Control/newline bytes that would crash raw HTTP headers if unsanitized
        SharedPreferences.setMockInitialValues({
          'access_token': 'corrupted\ntoken\x00value',
          'refresh_token': 'bad\r\nrefresh',
        });

        final container1 = _buildRealPathContainer(backend);
        addTearDown(container1.dispose);

        await tester.pumpWidget(_buildRealApp(container1));
        await _pumpFrames(tester, 8);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
        final prefs1 = await SharedPreferences.getInstance();
        expect(prefs1.getString('access_token'), isNull);
        expect(prefs1.getString('refresh_token'), isNull);

        // 3b: Header-safe but tampered JWT + corrupted refresh token
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        SharedPreferences.setMockInitialValues({
          'access_token': 'eyJhbGciOiJIUzI1NiJ9.tampered.bad_sig',
          'refresh_token': 'tampered_refresh_token',
        });

        final container2 = _buildRealPathContainer(backend);
        addTearDown(container2.dispose);
        await tester.pumpWidget(_buildRealApp(container2));
        await _pumpFrames(tester, 8);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
        final prefs2 = await SharedPreferences.getInstance();
        expect(prefs2.getString('access_token'), isNull);
        expect(prefs2.getString('refresh_token'), isNull);
      },
    );

    testWidgets(
      '4. Reopen with revoked session (phiên đã bị thu hồi: tokenVersion incremented) clears tokens without leaving HomeScreen active',
      (tester) async {
        final backend = _RealPathBackendSimulator();
        final staleAccessB = backend.currentAccessB();
        final staleRefreshB = backend.currentRefreshB();

        // Revoke B's session server-side (e.g. password reset incremented tokenVersion)
        backend.userBTokenVersion++;

        SharedPreferences.setMockInitialValues({
          'access_token': staleAccessB,
          'refresh_token': staleRefreshB,
        });

        final container = _buildRealPathContainer(backend);
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester, 8);

        expect(find.byType(HomeScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(
          find.textContaining('Phiên đăng nhập đã hết hạn'),
          findsOneWidget,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('access_token'), isNull);
        expect(prefs.getString('refresh_token'), isNull);
      },
    );

    testWidgets(
      '5. Reopen & Login while offline (mất mạng) show clear message + Thử lại button and recover when connectivity returns',
      (tester) async {
        final backend = _RealPathBackendSimulator()..isOffline = true;
        final expiredAccess = backend.currentAccessB(tag: 'v1');
        backend.expiredAccessTokens.add(expiredAccess);

        SharedPreferences.setMockInitialValues({
          'access_token': expiredAccess,
          'refresh_token': backend.currentRefreshB(tag: 'v1'),
        });

        final container = _buildRealPathContainer(backend);
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester, 10);

        // Tokens preserved while offline, clear network message + 'Thử lại' rendered
        expect(container.read(authProvider).status, AuthStatus.authenticated);
        expect(container.read(authProvider).isOfflineUnverified, isTrue);
        expect(find.text('Không có kết nối mạng'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        final prefsOffline = await SharedPreferences.getInstance();
        expect(prefsOffline.getString('access_token'), expiredAccess);

        // Restore connectivity and tap 'Thử lại' -> refreshes token & hydrates B's Home
        backend.isOffline = false;
        await tester.tap(find.text('Thử lại'));
        await _pumpFrames(tester, 10);

        expect(container.read(authProvider).isOfflineUnverified, isFalse);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
        expect(
          prefsOffline.getString('access_token'),
          backend.currentAccessB(tag: 'refreshed'),
        );

        // Now logout, go offline, try logging in -> verify LoginScreen network warning + 'Thử lại'
        await tester.tap(find.byKey(const Key('home_logout_button')));
        await _pumpFrames(tester, 8);
        expect(find.byType(LoginScreen), findsOneWidget);

        backend.isOffline = true;
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'PassB123!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 6);

        final bannerFinder = find.byKey(const Key('login_error_banner'));
        expect(bannerFinder, findsOneWidget);
        expect(
          tester.widget<AppStateBanner>(bannerFinder).tone,
          AppStateBannerTone.warning,
        );
        expect(find.text('Không có kết nối mạng.'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        backend.isOffline = false;
        await tester.tap(find.text('Thử lại'));
        await _pumpFrames(tester, 10);

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.textContaining('Xin chào, Nguyễn Thị B'), findsOneWidget);
      },
    );
  });

  group('Wrong password, Forgot/Reset password, and unconfigured Google/Facebook buttons', () {
    testWidgets(
      'Wrong password shows clear error, ForgotPassword retries after offline, and ResetPassword accepts pasted full URL',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final backend = _RealPathBackendSimulator()
          ..failLoginUserBWrongPasswordOnce = true
          ..failForgotPasswordOfflineOnce = true;

        final container = _buildRealPathContainer(backend);
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester, 6);

        // 1. Wrong password
        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'b@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'WrongPass!',
        );
        await tester.tap(find.byKey(const Key('login_submit_button')));
        await _pumpFrames(tester, 6);

        expect(find.text('Email hoặc mật khẩu không đúng'), findsOneWidget);

        // 2. Forgot password -> offline warning + 'Thử lại' -> success -> paste full reset URL
        await tester
            .tap(find.byKey(const Key('login_forgot_password_button')));
        await _pumpFrames(tester, 6);
        expect(find.byType(ForgotPasswordScreen), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('forgot_email_input')),
          'b@gomate.vn',
        );
        await tester.tap(find.byKey(const Key('forgot_submit_button')));
        await _pumpFrames(tester, 6);

        expect(find.byKey(const Key('forgot_result_banner')), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        await tester.tap(find.text('Thử lại'));
        await _pumpFrames(tester, 6);
        expect(find.textContaining('Nếu email tồn tại'), findsOneWidget);

        await tester.tap(find.byKey(const Key('forgot_go_reset_button')));
        await _pumpFrames(tester, 6);
        expect(find.byType(ResetPasswordScreen), findsOneWidget);

        // Paste full deep-link URL into manual token field
        await tester.enterText(
          find.byKey(const Key('reset_token_input')),
          'wanderai://reset-password?token=raw-reset-tok-999',
        );
        await tester.enterText(
          find.byKey(const Key('reset_password_input')),
          'PassB123!',
        );
        await tester.enterText(
          find.byKey(const Key('reset_confirm_password_input')),
          'PassB123!',
        );
        await tester.tap(find.byKey(const Key('reset_submit_button')));
        await _pumpFrames(tester, 6);

        expect(find.byKey(const Key('reset_go_login_button')), findsOneWidget);
      },
    );

    testWidgets(
      'Unconfigured Google & Facebook buttons on Android show clear Vietnamese guidance instead of raw SDK codes or broken 0000000000000000 page',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final backend = _RealPathBackendSimulator();
        final unconfiguredSdkPort = SdkAuthSocialPort(
          googleServerClientId: '',
          facebookAppId: '0000000000000000',
          platformOverride: TargetPlatform.android,
        );

        final container = _buildRealPathContainer(
          backend,
          socialPort: unconfiguredSdkPort,
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(_buildRealApp(container));
        await _pumpFrames(tester, 6);

        await tester.ensureVisible(find.byKey(const Key('login_google_button')));
        await tester.tap(find.byKey(const Key('login_google_button')));
        await _pumpFrames(tester, 4);

        expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
        expect(
          find.textContaining('Đăng nhập Google chưa được cấu hình'),
          findsOneWidget,
        );

        await tester
            .ensureVisible(find.byKey(const Key('login_facebook_button')));
        await tester.tap(find.byKey(const Key('login_facebook_button')));
        await _pumpFrames(tester, 4);

        expect(
          find.textContaining('Đăng nhập Facebook chưa được cấu hình'),
          findsOneWidget,
        );
      },
    );
  });
}
