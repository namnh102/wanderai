import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';

/// Fake repository for predictable, isolated AI chat testing without network calls.
class FakeChatRepository extends ChatRepository {
  bool shouldFail = false;
  int failStatusCode = 503;
  int delayMs = 0;
  Completer<ChatResponse>? pendingCompleter;
  final List<ChatRequest> sentRequests = [];
  final List<String> clearedSessions = [];
  String nextReply = 'Xin chao, minh la Wandy!';

  FakeChatRepository() : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    sentRequests.add(request);
    if (pendingCompleter != null) {
      return pendingCompleter!.future;
    }
    if (delayMs > 0) {
      await Future.delayed(Duration(milliseconds: delayMs));
    }
    if (shouldFail) {
      throw DioException(
        requestOptions: RequestOptions(path: '/ai/chat'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/ai/chat'),
          statusCode: failStatusCode,
          data: {'message': 'AI Service error'},
        ),
      );
    }
    return ChatResponse(
      reply: nextReply,
      sessionId: request.sessionId ?? 'session_123',
    );
  }

  @override
  Future<void> clearSession(String sessionId) async {
    clearedSessions.add(sessionId);
  }
}

class FakeAuthRepository extends AuthRepository {
  bool loggedOut = false;
  FakeAuthRepository() : super(Dio());

  @override
  Future<void> logout() async {
    loggedOut = true;
  }

  @override
  Future<bool> restoreSession() async => true;
}

void main() {
  group('ChatNotifier & ChatRepository Unit Tests', () {
    test('1. Empty message is rejected and not sent', () async {
      final fakeRepo = FakeChatRepository();
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('');
      await notifier.sendMessage('   ');

      expect(container.read(chatProvider).messages, isEmpty);
      expect(fakeRepo.sentRequests, isEmpty);
    });

    test('2 & 3. User message and AI response appear in conversation', () async {
      final fakeRepo = FakeChatRepository();
      fakeRepo.nextReply = 'Da Nang co cau Rong rat dep!';
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Goi y Da Nang');

      final state = container.read(chatProvider);
      expect(state.messages.length, 2);
      expect(state.messages[0].isUser, true);
      expect(state.messages[0].content, 'Goi y Da Nang');
      expect(state.messages[1].isAssistant, true);
      expect(state.messages[1].content, 'Da Nang co cau Rong rat dep!');
      expect(state.status, ChatStatus.success);
      expect(state.sessionId, 'session_123');
    });

    test('4. Loading state appears while waiting for AI', () async {
      final fakeRepo = FakeChatRepository()..delayMs = 100;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      final future = notifier.sendMessage('Dang hoi...');

      // State immediately transitions to loading with user message present
      final loadingState = container.read(chatProvider);
      expect(loadingState.isLoading, true);
      expect(loadingState.messages.length, 1);
      expect(loadingState.messages.first.content, 'Dang hoi...');

      await future;

      // After completion, loading is false
      final doneState = container.read(chatProvider);
      expect(doneState.isLoading, false);
      expect(doneState.messages.length, 2);
    });

    test('5. API error produces error state and preserves user message', () async {
      final fakeRepo = FakeChatRepository()..shouldFail = true;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Cau hoi bi loi');

      final state = container.read(chatProvider);
      expect(state.hasError, true);
      expect(state.errorMessage, isNotNull);
      expect(state.lastFailedMessage, 'Cau hoi bi loi');
      expect(state.messages.length, 1); // User message still visible
    });

    test('6. Retry works for the failed message', () async {
      final fakeRepo = FakeChatRepository()..shouldFail = true;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Cau hoi can thu lai');
      expect(container.read(chatProvider).hasError, true);

      // Now service recovers
      fakeRepo.shouldFail = false;
      fakeRepo.nextReply = 'Tra loi thanh cong sau khi thu lai!';
      await notifier.retryLastMessage();

      final state = container.read(chatProvider);
      expect(state.hasError, false);
      expect(state.status, ChatStatus.success);
      expect(state.messages.length, 2);
      expect(state.messages.where((m) => m.isUser).length, 1);
      expect(state.messages.any((m) => m.content == 'Tra loi thanh cong sau khi thu lai!'), true);
    });

    test('7. Conversation preserves session ID and message history order', () async {
      final fakeRepo = FakeChatRepository();
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Cau 1');
      await notifier.sendMessage('Cau 2');

      final state = container.read(chatProvider);
      expect(state.messages.length, 4);
      expect(state.messages[0].content, 'Cau 1');
      expect(state.messages[1].isAssistant, true);
      expect(state.messages[2].content, 'Cau 2');
      expect(state.messages[3].isAssistant, true);

      // Verify second request sent the session ID
      expect(fakeRepo.sentRequests[1].sessionId, 'session_123');
    });

    test('Clear conversation resets messages, sessionId, and syncs remote delete', () async {
      final fakeRepo = FakeChatRepository();
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Tin nhan sap bi xoa');
      expect(container.read(chatProvider).messages.isNotEmpty, true);
      expect(container.read(chatProvider).sessionId, 'session_123');

      notifier.clearConversation();
      expect(container.read(chatProvider).messages, isEmpty);
      expect(container.read(chatProvider).sessionId, isNull);
      expect(fakeRepo.clearedSessions, ['session_123']);
    });

    test('401 unauthorized error triggers logout on AuthNotifier and clears sessionId', () async {
      final fakeChatRepo = FakeChatRepository();
      final fakeAuthRepo = FakeAuthRepository();

      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeChatRepo),
          authRepositoryProvider.overrideWithValue(fakeAuthRepo),
        ],
      );

      container.read(authProvider.notifier);
      final notifier = container.read(chatProvider.notifier);

      // Establish session first
      await notifier.sendMessage('Tin nhan dau tien');
      expect(container.read(chatProvider).sessionId, 'session_123');

      // Configure 401 error on second call
      fakeChatRepo.shouldFail = true;
      fakeChatRepo.failStatusCode = 401;
      await notifier.sendMessage('Thử gọi khi token hết hạn');

      expect(container.read(chatProvider).hasError, true);
      expect(container.read(chatProvider).errorMessage, contains('hết hạn'));
      expect(container.read(chatProvider).sessionId, isNull);
      expect(fakeAuthRepo.loggedOut, true);
      expect(container.read(authProvider).status, AuthStatus.unauthenticated);
    });

    test('403 forbidden clears sessionId via clearSessionId=true so retry starts fresh', () async {
      final fakeRepo = FakeChatRepository();
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Tin nhan 1');
      expect(container.read(chatProvider).sessionId, 'session_123');

      // Simulate 403 ownership mismatch
      fakeRepo.shouldFail = true;
      fakeRepo.failStatusCode = 403;
      await notifier.sendMessage('Tin nhan bi 403');

      final state = container.read(chatProvider);
      expect(state.hasError, true);
      expect(state.sessionId, isNull);
      expect(state.errorMessage, contains('không hợp lệ'));
    });

    test('429 rate limit surfaces friendly message without assistant bubble', () async {
      final fakeRepo = FakeChatRepository()
        ..shouldFail = true
        ..failStatusCode = 429;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      await notifier.sendMessage('Hoi khi AI 429');

      final state = container.read(chatProvider);
      expect(state.hasError, true);
      expect(state.errorKind, WandyErrorKind.rateLimited);
      expect(state.errorMessage, contains('Câu hỏi đã được giữ lại'));
      expect(state.errorMessage, isNot(contains('429')));
      expect(notifier.recentSupportLogs.last.statusCode, 429);
      expect(state.messages.length, 1);
      expect(state.messages.single.isUser, true);
    });

    test('Late in-flight response is dropped if session epoch advances during clear/logout', () async {
      final completer = Completer<ChatResponse>();
      final fakeRepo = FakeChatRepository()..pendingCompleter = completer;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );

      final notifier = container.read(chatProvider.notifier);
      final pendingSend = notifier.sendMessage('Tin nhan truoc khi logout');
      expect(container.read(chatProvider).isLoading, true);

      // User clears / logs out while request is still in-flight
      notifier.resetForAuthTransition();
      expect(container.read(chatProvider).messages, isEmpty);

      // Now the stale request resolves
      completer.complete(
        const ChatResponse(
          reply: 'Tin nhan cu khong duoc phep hien thi',
          sessionId: 'stale_session_999',
        ),
      );
      await pendingSend;

      final afterState = container.read(chatProvider);
      expect(afterState.messages, isEmpty);
      expect(afterState.sessionId, isNull);
    });
  });

  group('AiChatScreen Widget Tests', () {
    testWidgets('Renders empty state with suggestions when no messages', (tester) async {
      final fakeRepo = FakeChatRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(home: AiChatScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('Wandy'), findsOneWidget);
      expect(find.text('Xin chào, mình là Wandy!'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(ActionChip), findsWidgets);
    });

    testWidgets('8. Send button sends message and displays bubbles', (tester) async {
      final fakeRepo = FakeChatRepository();
      fakeRepo.nextReply = 'Wandy xin chao ban!';

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(home: AiChatScreen()),
        ),
      );
      await tester.pump();

      // Enter text and tap send
      await tester.enterText(find.byType(TextField), 'Xin chao Wandy');
      await tester.tap(find.byType(IconButton).last); // Send icon
      await tester.pump(); // Start send

      // User bubble should be visible immediately
      expect(find.text('Xin chao Wandy'), findsOneWidget);

      await tester.pump(); // Finish future
      await tester.pumpAndSettle();

      // Assistant response should now be visible
      expect(find.text('Wandy xin chao ban!'), findsOneWidget);
      // Input text field should be cleared
      expect(find.text('Xin chao Wandy'), findsOneWidget); // In message bubble only
    });

    testWidgets('Error banner with retry button appears on failure', (tester) async {
      final fakeRepo = FakeChatRepository()..shouldFail = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(home: AiChatScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Tin gay loi');
      await tester.tap(find.byType(IconButton).last);
      await tester.pump();
      await tester.pumpAndSettle();

      // Error banner and retry button should be visible
      expect(find.text('Thử lại'), findsOneWidget);
    });

    test('9. Retry reuses failed user bubble without duplicating and blocks double-tap send', () async {
      final completer = Completer<ChatResponse>();
      final fakeRepo = FakeChatRepository()..pendingCompleter = completer;
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      final notifier = container.read(chatProvider.notifier);

      // Double tap while in flight -> only 1 request dispatched
      final f1 = notifier.sendMessage('Hoi 1 lan');
      final f2 = notifier.sendMessage('Hoi 1 lan');
      expect(fakeRepo.sentRequests.length, 1);
      expect(container.read(chatProvider).messages.length, 1);

      completer.completeError(
        DioException(
          requestOptions: RequestOptions(path: '/ai/chat'),
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(path: '/ai/chat'),
            statusCode: 503,
            data: {
              'errorCode': 'AI_SERVICE_UNREACHABLE',
              'message': 'AI down',
            },
          ),
        ),
      );
      await Future.wait([f1, f2]);

      final errState = container.read(chatProvider);
      expect(errState.hasError, true);
      expect(errState.errorKind, WandyErrorKind.aiInterrupted);
      expect(errState.errorMessage, contains('gián đoạn'));
      expect(errState.messages.length, 1);

      // Retry succeeds -> exactly 1 user bubble and 1 assistant bubble
      fakeRepo.pendingCompleter = null;
      fakeRepo.shouldFail = false;
      fakeRepo.nextReply = 'Phan hoi sau khi phuc hoi!';
      await notifier.retryLastMessage();

      final okState = container.read(chatProvider);
      expect(okState.hasError, false);
      expect(okState.messages.length, 2);
      expect(okState.messages[0].isUser, true);
      expect(okState.messages[0].content, 'Hoi 1 lan');
      expect(okState.messages[1].isAssistant, true);
      expect(okState.messages[1].content, 'Phan hoi sau khi phuc hoi!');
    });

    test('10. 429 shows wait seconds ONLY when retryAfterSeconds is supplied by server', () async {
      final fakeRepo = FakeChatRepository();
      final container = ProviderContainer(
        overrides: [
          chatRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      final notifier = container.read(chatProvider.notifier);

      // 429 without retryAfterSeconds -> no fabricated second count
      fakeRepo.pendingCompleter = Completer<ChatResponse>()
        ..completeError(
          DioException(
            requestOptions: RequestOptions(path: '/ai/chat'),
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: RequestOptions(path: '/ai/chat'),
              statusCode: 429,
              data: {'errorCode': 'PROVIDER_RATE_LIMITED'},
            ),
          ),
        );
      await notifier.sendMessage('Cau 429 khong co giay');
      final stateNoSec = container.read(chatProvider);
      final msgNoSec = stateNoSec.errorMessage!;
      expect(stateNoSec.errorKind, WandyErrorKind.rateLimited);
      expect(msgNoSec, contains('nhiều yêu cầu'));
      expect(msgNoSec.contains('giây'), false);

      // 429 with retryAfterSeconds=35 -> shows 35 giây
      notifier.clearConversation(syncRemote: false);
      fakeRepo.pendingCompleter = Completer<ChatResponse>()
        ..completeError(
          DioException(
            requestOptions: RequestOptions(path: '/ai/chat'),
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: RequestOptions(path: '/ai/chat'),
              statusCode: 429,
              data: {
                'errorCode': 'PROVIDER_RATE_LIMITED',
                'retryAfterSeconds': 35,
              },
            ),
          ),
        );
      await notifier.sendMessage('Cau 429 co giay');
      final msgWithSec = container.read(chatProvider).errorMessage!;
      expect(msgWithSec, contains('35 giây'));
    });

    test('11. WANDY-BE-02 mobile extractFromPrompt ignores tre em and 1m2 while keeping 1 tr / 1 trieu', () {
      expect(
        WandyPlanningContext.extractFromPrompt(
          'Lập lịch chiều nay cho 2 người lớn + 1 trẻ em',
        )?.totalBudget,
        isNull,
      );
      expect(
        WandyPlanningContext.extractFromPrompt(
          'Lập lịch chiều nay cho bé cao 1m2',
        )?.totalBudget,
        isNull,
      );
      expect(
        WandyPlanningContext.extractFromPrompt(
          'Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, bé cao 1m2',
        )?.totalBudget,
        isNull,
      );
      expect(
        WandyPlanningContext.extractFromPrompt(
          'Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, ngân sách 1 tr',
        )?.totalBudget,
        1000000,
      );
      expect(
        WandyPlanningContext.extractFromPrompt(
          'Lập lịch chiều nay cho 2 người lớn + 1 trẻ em, ngân sách 1 triệu',
        )?.totalBudget,
        1000000,
      );
    });
  });
}
