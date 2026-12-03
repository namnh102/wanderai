import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _ScriptedChatRepository extends ChatRepository {
  final Future<ChatResponse> Function(ChatRequest request, int callIndex)
      handler;
  final List<ChatRequest> capturedRequests = <ChatRequest>[];
  final List<String> clearedSessions = <String>[];

  _ScriptedChatRepository(this.handler) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) {
    final idx = capturedRequests.length;
    capturedRequests.add(request);
    return handler(request, idx);
  }

  @override
  Future<void> clearSession(String sessionId) async {
    clearedSessions.add(sessionId);
  }
}

class _StubAuthRepository extends AuthRepository {
  bool loggedOut = false;

  _StubAuthRepository() : super(Dio());

  @override
  Future<void> logout() async {
    loggedOut = true;
  }

  @override
  Future<bool> restoreSession() async => !loggedOut;
}

class _StubPlaceRepository extends PlaceRepository {
  final Map<String, PlaceModel> places;

  _StubPlaceRepository(this.places) : super(Dio());

  @override
  Future<PlaceModel> getPlaceById(String id) async {
    final found = places[id];
    if (found == null) {
      throw StateError('Unknown place $id');
    }
    return found;
  }
}

DioException _httpError({
  required int statusCode,
  Map<String, dynamic>? body,
  Map<String, List<String>>? headers,
}) {
  final requestOptions = RequestOptions(path: '/ai/chat');
  return DioException(
    requestOptions: requestOptions,
    type: DioExceptionType.badResponse,
    response: Response<dynamic>(
      requestOptions: requestOptions,
      statusCode: statusCode,
      data: body ?? <String, dynamic>{'statusCode': statusCode},
      headers: Headers.fromMap(headers ?? const <String, List<String>>{}),
    ),
  );
}

DioException _offlineError([DioExceptionType type = DioExceptionType.connectionError]) {
  return DioException(
    requestOptions: RequestOptions(path: '/ai/chat'),
    type: type,
    error: const SocketException('Failed host lookup: api.gomate.vn'),
  );
}

PlaceModel _makePlace({
  required String id,
  required String name,
  required String destination,
}) {
  return PlaceModel.fromJson({
    'id': id,
    'name': name,
    'address': 'Số 1 Đường Trần Quốc Nghiễn, $destination',
    'latitude': 20.9515,
    'longitude': 107.0812,
    'rating': 4.7,
    'reviewCount': 12,
    'reviews': const <dynamic>[],
    'isVerified': true,
    'provenanceCount': 2,
    'category': {'name': 'museum'},
    'destination': {'name': destination},
    'source': {
      'name': 'Cổng thông tin du lịch',
      'sourceId': 'poi/$id',
      'canonicalUrl': 'https://example.org/places/$id',
    },
  });
}

void main() {
  group('1 & 2. Error mapping, Retry-After rule, and Support Logs vs UI text', () {
    test(
      'Maps offline, 401, 429 (with & without Retry-After), and 502/503/504 without leaking raw technical codes to UI',
      () async {
        late DioException nextFailure;
        final chatRepo = _ScriptedChatRepository((req, _) async {
          throw nextFailure;
        });
        final authRepo = _StubAuthRepository();

        final container = ProviderContainer(
          overrides: [
            chatRepositoryProvider.overrideWithValue(chatRepo),
            authRepositoryProvider.overrideWithValue(authRepo),
          ],
        );
        addTearDown(container.dispose);

        container.read(authProvider.notifier);
        final notifier = container.read(chatProvider.notifier);

        // (a) Offline / connection error -> guides user to check network connection
        nextFailure = _offlineError(DioExceptionType.connectionError);
        await notifier.sendMessage('Hỏi khi mất mạng');
        var state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.network);
        expect(
          state.errorMessage,
          'Không có kết nối mạng. Vui lòng kiểm tra kết nối rồi bấm Thử lại.',
        );
        expect(state.retryAfterSeconds, isNull);
        expect(notifier.recentSupportLogs.last.dioType, 'connectionError');

        // (b) Connection timeout -> also treated as network connectivity loss, NOT slow AI
        nextFailure = _offlineError(DioExceptionType.connectionTimeout);
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.network);
        expect(state.errorMessage, contains('kiểm tra kết nối'));

        // (c) Unknown DioException wrapping SocketException -> treated as connectivity loss
        nextFailure = _offlineError(DioExceptionType.unknown);
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.network);
        expect(state.errorMessage, contains('kiểm tra kết nối'));

        // (d) 503 AI unavailable WITHOUT Retry-After -> keeps question, NO wait duration invented, NO raw 503/PROVIDER_UNAVAILABLE in UI
        nextFailure = _httpError(
          statusCode: 503,
          body: const {
            'statusCode': 503,
            'errorCode': 'PROVIDER_UNAVAILABLE',
            'message': 'Dịch vụ mô hình AI tạm thời không khả dụng.',
          },
        );
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.aiInterrupted);
        expect(
          state.errorMessage,
          'Trợ lý Wandy tạm thời gián đoạn. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.',
        );
        expect(state.retryAfterSeconds, isNull);
        expect(state.errorMessage, isNot(contains('503')));
        expect(state.errorMessage, isNot(contains('PROVIDER_UNAVAILABLE')));
        expect(state.errorMessage, isNot(contains('giây')));
        expect(notifier.recentSupportLogs.last.statusCode, 503);
        expect(
          notifier.recentSupportLogs.last.errorCode,
          'PROVIDER_UNAVAILABLE',
        );

        // (e) 429 WITHOUT Retry-After -> NO wait duration invented, NO "(429)" in UI
        nextFailure = _httpError(
          statusCode: 429,
          body: const {
            'statusCode': 429,
            'errorCode': 'PROVIDER_QUOTA_EXCEEDED',
            'message': 'Too Many Requests',
          },
        );
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.rateLimited);
        expect(
          state.errorMessage,
          'Trợ lý Wandy đang nhận nhiều yêu cầu. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.',
        );
        expect(state.retryAfterSeconds, isNull);
        expect(state.errorMessage, isNot(contains('429')));
        expect(state.errorMessage, isNot(contains('giây')));

        // (f) 429 WITH Retry-After HTTP header -> shows exact server-supplied wait duration
        nextFailure = _httpError(
          statusCode: 429,
          headers: const {
            'Retry-After': ['15'],
          },
          body: const {
            'statusCode': 429,
            'errorCode': 'RATE_LIMITED',
          },
        );
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.rateLimited);
        expect(state.retryAfterSeconds, 15);
        expect(
          state.errorMessage,
          'Trợ lý Wandy đang nhận nhiều yêu cầu. Câu hỏi đã được giữ lại, vui lòng thử lại sau 15 giây.',
        );
        expect(state.errorMessage, isNot(contains('429')));
        expect(notifier.recentSupportLogs.last.retryAfterSeconds, 15);

        // (g) 503 WITH retry_after_seconds in JSON body -> shows formatted wait duration
        nextFailure = _httpError(
          statusCode: 503,
          body: const {
            'statusCode': 503,
            'retry_after_seconds': 90,
          },
        );
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.retryAfterSeconds, 90);
        expect(state.errorMessage, contains('1 phút 30 giây'));
        // Still only ONE user bubble across all 7 failed attempts!
        expect(state.visibleMessages.length, 1);
        expect(state.visibleMessages.single.content, 'Hỏi khi mất mạng');

        // (h) 401 session expired -> logs out and guides user to log in again
        nextFailure = _httpError(statusCode: 401);
        await notifier.retryLastMessage();
        state = container.read(chatProvider);
        expect(state.errorKind, WandyErrorKind.sessionExpired);
        expect(
          state.errorMessage,
          'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại để tiếp tục.',
        );
        expect(authRepo.loggedOut, isTrue);
      },
    );
  });

  group('3. QA-FE7E-06 Retry & Single-Flight Protection', () {
    test(
      'Retrying after failure reuses exact message, sessionId, and placeId, blocks rapid double-tap, and produces 1 question + 1 answer',
      () async {
        const placeId = '8f2b5a69-1293-4efe-8fc5-3a74193edd0f';
        const placeName = 'Bảo tàng Quảng Ninh';
        final retryCompleter = Completer<ChatResponse>();

        final chatRepo = _ScriptedChatRepository((req, idx) async {
          if (idx == 0) {
            return const ChatResponse(
              reply: 'Câu trả lời mở đầu.',
              sessionId: 'sess-btqn-001',
              retrievalStatus: RetrievalStatus.ok,
            );
          }
          if (idx == 1) {
            throw _httpError(statusCode: 502);
          }
          return retryCompleter.future;
        });

        final container = ProviderContainer(
          overrides: [
            chatRepositoryProvider.overrideWithValue(chatRepo),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(chatProvider.notifier);
        notifier.selectPlaceForChat(placeId, placeName: placeName);

        // Turn 1 succeeds and establishes sessionId = 'sess-btqn-001'
        await notifier.sendMessage('Bảo tàng mở cửa mấy giờ?');
        expect(container.read(chatProvider).sessionId, 'sess-btqn-001');
        expect(container.read(chatProvider).visibleMessages.length, 2);

        // Turn 2 fails with 502
        await notifier.sendMessage('Giá vé người lớn và trẻ em bao nhiêu?');
        final failedState = container.read(chatProvider);
        expect(failedState.hasError, isTrue);
        expect(failedState.visibleMessages.length, 3); // [Q1, A1, Q2]

        // Rapid double-tap on Thử lại + accidental duplicate sendMessage while in-flight
        final retryFuture1 = notifier.retryLastMessage();
        final retryFuture2 = notifier.retryLastMessage();
        final duplicateSendFuture =
            notifier.sendMessage('Giá vé người lớn và trẻ em bao nhiêu?');

        // Only ONE network request (index 2) was dispatched!
        expect(chatRepo.capturedRequests.length, 3);
        final retriedReq = chatRepo.capturedRequests[2];
        expect(retriedReq.message, 'Giá vé người lớn và trẻ em bao nhiêu?');
        expect(retriedReq.sessionId, 'sess-btqn-001');
        expect(retriedReq.placeId, placeId);
        expect(retriedReq.placeName, placeName);

        retryCompleter.complete(
          const ChatResponse(
            reply: 'Người lớn 40.000đ/lượt, trẻ em dưới 1,2m miễn phí.',
            sessionId: 'sess-btqn-001',
            retrievalStatus: RetrievalStatus.ok,
          ),
        );
        await Future.wait([retryFuture1, retryFuture2, duplicateSendFuture]);

        final recoveredState = container.read(chatProvider);
        expect(recoveredState.hasError, isFalse);
        expect(recoveredState.status, ChatStatus.success);
        // Strictly [Q1, A1, Q2, A2] -> zero duplicated user bubbles!
        expect(recoveredState.visibleMessages.length, 4);
        expect(
          recoveredState.visibleMessages
              .where(
                (m) =>
                    m.isUser &&
                    m.content == 'Giá vé người lớn và trẻ em bao nhiêu?',
              )
              .length,
          1,
        );
        expect(
          recoveredState.visibleMessages.last.content,
          'Người lớn 40.000đ/lượt, trẻ em dưới 1,2m miễn phí.',
        );
      },
    );
  });

  group('4. Real User Journeys (Ways A & B, Keyboard + Offline Recovery, Place A -> B Isolation)', () {
    testWidgets(
      'Way A (/ai tab, no place): open keyboard -> lose network while sending -> restore network -> tap Thử lại -> 1 question & 1 answer',
      (tester) async {
        bool isOnline = false;
        final chatRepo = _ScriptedChatRepository((req, _) async {
          if (!isOnline) {
            throw _offlineError();
          }
          return const ChatResponse(
            reply: 'Thời tiết Hạ Long hôm nay nắng đẹp, khoảng 24–27°C.',
            sessionId: 'sess-general-way-a',
            retrievalStatus: RetrievalStatus.empty,
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatRepositoryProvider.overrideWithValue(chatRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) {
                // Simulate open soft keyboard (280 dp bottom inset)
                final mq = MediaQuery.of(context);
                return MediaQuery(
                  data: mq.copyWith(
                    viewInsets: const EdgeInsets.only(bottom: 280),
                  ),
                  child: child!,
                );
              },
              home: const AiChatScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Way A: no active place banner
        expect(
          find.byKey(const Key('ai_chat_active_place_banner')),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const Key('ai_chat_input_field')),
          'Thời tiết Hạ Long hôm nay thế nào?',
        );
        await tester.tap(find.byKey(const Key('ai_chat_send_button')));
        await tester.pumpAndSettle();

        // Network failed -> actionable Vietnamese network prompt + Thử lại button
        expect(chatRepo.capturedRequests.single.placeId, isNull);
        expect(
          find.text(
            'Không có kết nối mạng. Vui lòng kiểm tra kết nối rồi bấm Thử lại.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('ai_chat_retry_button')), findsOneWidget);
        expect(
          find.text('Thời tiết Hạ Long hôm nay thế nào?'),
          findsOneWidget,
        );

        // Restore network and tap Thử lại
        isOnline = true;
        await tester.tap(find.byKey(const Key('ai_chat_retry_button')));
        await tester.pumpAndSettle();

        expect(chatRepo.capturedRequests.length, 2);
        expect(
          chatRepo.capturedRequests[1].message,
          'Thời tiết Hạ Long hôm nay thế nào?',
        );
        expect(chatRepo.capturedRequests[1].placeId, isNull);
        expect(find.byKey(const Key('ai_chat_error_banner')), findsNothing);
        // Strictly 1 user question bubble + 1 assistant reply bubble!
        expect(
          find.text('Thời tiết Hạ Long hôm nay thế nào?'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Thời tiết Hạ Long hôm nay nắng đẹp'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '401 expired session renders Đăng nhập lại CTA on error banner and navigates to /login',
      (tester) async {
        final chatRepo = _ScriptedChatRepository((_, __) async {
          throw _httpError(statusCode: 401);
        });
        final authRepo = _StubAuthRepository();

        final router = GoRouter(
          initialLocation: '/ai',
          routes: [
            GoRoute(
              path: '/ai',
              builder: (_, __) => const AiChatScreen(),
            ),
            GoRoute(
              path: '/login',
              builder: (_, __) =>
                  const Scaffold(body: Text('MAN_HINH_DANG_NHAP')),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatRepositoryProvider.overrideWithValue(chatRepo),
              authRepositoryProvider.overrideWithValue(authRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('ai_chat_input_field')),
          'Cho mình hỏi lịch trình Đà Nẵng',
        );
        await tester.tap(find.byKey(const Key('ai_chat_send_button')));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại để tiếp tục.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('ai_chat_relogin_button')), findsOneWidget);
        expect(find.byKey(const Key('ai_chat_retry_button')), findsNothing);

        await tester.tap(find.byKey(const Key('ai_chat_relogin_button')));
        await tester.pumpAndSettle();
        expect(find.text('MAN_HINH_DANG_NHAP'), findsOneWidget);
      },
    );

    testWidgets(
      'Way B: Leave Place A while A response is still pending -> open Place B via Hỏi Wandy: preserves per-place drafts, keeps B send button enabled, and never leaks A late reply onto B',
      (tester) async {
        final placeA = _makePlace(
          id: 'poi-place-a',
          name: 'Bảo tàng Quảng Ninh',
          destination: 'Hạ Long',
        );
        final placeB = _makePlace(
          id: 'poi-place-b',
          name: 'Chợ Hạ Long I',
          destination: 'Hạ Long',
        );

        final completerA = Completer<ChatResponse>();
        final completerB = Completer<ChatResponse>();

        final chatRepo = _ScriptedChatRepository((req, _) {
          if (req.placeId == placeA.id) {
            return completerA.future;
          }
          return completerB.future;
        });

        final router = GoRouter(
          initialLocation: '/places/${placeA.id}',
          routes: [
            GoRoute(
              path: '/places/:id',
              builder: (_, state) =>
                  PlaceDetailScreen(placeId: state.pathParameters['id']!),
            ),
            GoRoute(
              path: '/wandy-chat',
              builder: (_, __) => const AiChatScreen(),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _StubPlaceRepository({
                  placeA.id: placeA,
                  placeB.id: placeB,
                }),
              ),
              chatRepositoryProvider.overrideWithValue(chatRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open Place A -> tap Hỏi Wandy
        await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
        await tester.pumpAndSettle();
        expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsOneWidget);

        // Send question on Place A (stays pending!)
        await tester.enterText(
          find.byKey(const Key('ai_chat_input_field')),
          'Câu hỏi đang chờ của Bảo tàng A',
        );
        await tester.tap(find.byKey(const Key('ai_chat_send_button')));
        await tester.pump();

        expect(find.text('Wandy đang suy nghĩ...'), findsOneWidget);

        // User also types a follow-up unsent draft on Place A before leaving
        await tester.enterText(
          find.byKey(const Key('ai_chat_input_field')),
          'Bản nháp riêng của A chưa gửi',
        );
        await tester.pump();

        // 2. Leave Place A while A is still pending -> navigate to Place B -> tap Hỏi Wandy
        await tester.tap(find.byKey(const Key('ai_chat_back')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        router.go('/places/${placeB.id}');
        await tester.pumpAndSettle();
        expect(find.text('Chợ Hạ Long I'), findsWidgets);

        await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Đang hỏi về: Chợ Hạ Long I'), findsOneWidget);

        // Check (a): Place B has Place B's own suggested draft, NOT Place A's draft!
        final inputOnB = tester.widget<TextField>(
          find.byKey(const Key('ai_chat_input_field')),
        );
        expect(
          inputOnB.controller!.text,
          'Gợi ý thông tin và lịch trình ghé thăm Chợ Hạ Long I tại Hạ Long.',
        );

        // Check (b): Send button on Place B is ENABLED (not locked by A's pending request), and A's loading spinner is NOT shown on B!
        final sendBtnOnB = tester.widget<IconButton>(
          find.byKey(const Key('ai_chat_send_button')),
        );
        expect(sendBtnOnB.onPressed, isNotNull);
        expect(find.text('Wandy đang suy nghĩ...'), findsNothing);
        expect(find.text('Câu hỏi đang chờ của Bảo tàng A'), findsNothing);

        // Check (c): Place A's late response arrives NOW while user is still viewing Place B!
        completerA.complete(
          const ChatResponse(
            reply: 'PHAN_HOI_MUON_CUA_DIA_DIEM_A',
            sessionId: 'sess-place-a',
            retrievalStatus: RetrievalStatus.ok,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Place A's late response MUST NOT appear on Place B!
        expect(find.text('PHAN_HOI_MUON_CUA_DIA_DIEM_A'), findsNothing);
        expect(find.text('Câu hỏi đang chờ của Bảo tàng A'), findsNothing);

        // Send Place B's question and verify Place B gets its own clean session and answer
        await tester.tap(find.byKey(const Key('ai_chat_send_button')));
        await tester.pump();

        expect(chatRepo.capturedRequests.length, 2);
        expect(chatRepo.capturedRequests[1].placeId, placeB.id);
        expect(chatRepo.capturedRequests[1].sessionId, isNull);

        completerB.complete(
          const ChatResponse(
            reply: 'PHAN_HOI_DUNG_CUA_DIA_DIEM_B',
            sessionId: 'sess-place-b',
            retrievalStatus: RetrievalStatus.ok,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PHAN_HOI_DUNG_CUA_DIA_DIEM_B'), findsOneWidget);
        expect(find.text('PHAN_HOI_MUON_CUA_DIA_DIEM_A'), findsNothing);

        // 3. Re-open Place A via Hỏi Wandy -> both A's completed answer AND A's custom draft are intact!
        await tester.tap(find.byKey(const Key('ai_chat_back')));
        await tester.pumpAndSettle();
        router.go('/places/${placeA.id}');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
        await tester.pumpAndSettle();

        expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsOneWidget);
        expect(find.text('Câu hỏi đang chờ của Bảo tàng A'), findsOneWidget);
        expect(find.text('PHAN_HOI_MUON_CUA_DIA_DIEM_A'), findsOneWidget);
        expect(find.text('PHAN_HOI_DUNG_CUA_DIA_DIEM_B'), findsNothing);

        final restoredInputOnA = tester.widget<TextField>(
          find.byKey(const Key('ai_chat_input_field')),
        );
        expect(restoredInputOnA.controller!.text, 'Bản nháp riêng của A chưa gửi');
      },
    );
  });
}
