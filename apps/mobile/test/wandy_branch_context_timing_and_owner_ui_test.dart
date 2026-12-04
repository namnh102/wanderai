import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/widgets/verified_place_photo_box.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/auth/data/auth_social_port.dart';
import 'package:wanderai_mobile/features/auth/presentation/login_screen.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';
import 'package:wanderai_mobile/features/profile/presentation/preferences_screen.dart';
import 'package:wanderai_mobile/features/profile/providers/profile_provider.dart';

const _hcmMuseumDaNangId = 'c573cb9b-3ec8-5b59-9d5c-8b3737add5e7';
const _btqnHaLongId = '7f6d9e01-2222-4444-8888-abcdef123456';

final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _StubBackendAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> chatRequests = [];
  Completer<Map<String, dynamic>>? holdNextChatForPlaceA;
  int simulatedNetworkDelayMs = 0;
  bool failNextChatOffline = false;

  @override
  void close({bool force = false}) {}

  ResponseBody _json(int status, Map<String, dynamic> payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final method = options.method.toUpperCase();

    if (method == 'GET' && path == '/places/$_hcmMuseumDaNangId') {
      return _json(200, {
        'success': true,
        'data': {
          'id': _hcmMuseumDaNangId,
          'name': 'Bảo tàng Hồ Chí Minh',
          'slug': 'bao-tang-ho-chi-minh-da-nang',
          'description': 'Chi nhánh Quân khu 5 tại Đà Nẵng.',
          'address': '62 Duy Tân, Hải Châu, Đà Nẵng',
          'latitude': 16.0512,
          'longitude': 108.2156,
          'isVerified': true,
          'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
          'category': {'id': 'cat-museum', 'name': 'museum'},
          'images': ['https://upload.wikimedia.org/commons/hcm-dn.jpg'],
          'source': {
            'name': 'OpenStreetMap',
            'canonicalUrl': 'https://www.openstreetmap.org/way/123456789',
          },
        },
      });
    }

    if (method == 'GET' && path == '/places/$_btqnHaLongId') {
      return _json(200, {
        'success': true,
        'data': {
          'id': _btqnHaLongId,
          'name': 'Bảo tàng Quảng Ninh',
          'slug': 'bao-tang-quang-ninh',
          'description': 'Bảo tàng bên bờ vịnh Hạ Long.',
          'address': 'Trần Quốc Nghiễn, Hồng Gai, Hạ Long',
          'latitude': 20.9515,
          'longitude': 107.0812,
          'isVerified': true,
          'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
          'category': {'id': 'cat-museum', 'name': 'museum'},
          'images': ['https://upload.wikimedia.org/commons/btqn.jpg'],
          'source': {
            'name': 'Bảo tàng Quảng Ninh',
            'canonicalUrl': 'https://baotangthuvienquangninh.vn/gia-ve',
          },
        },
      });
    }

    if (method == 'GET' && path.endsWith('/reviews')) {
      return _json(200, {'success': true, 'data': <dynamic>[]});
    }

    if (method == 'GET' && path.contains('youtube')) {
      return _json(200, {'success': true, 'data': <dynamic>[]});
    }

    if (method == 'GET' && path == '/users/me') {
      return _json(200, {
        'success': true,
        'data': {
          'id': 'u-1',
          'email': 'qa.demo@wanderai.test',
          'fullName': 'QA Demo',
          'travelPreferences': {
            'travelStyle': 'COMFORT',
            'budgetMin': 0,
            'budgetMax': 10000000,
            'preferredGroup': 'COUPLE',
            'interests': ['culture_history'],
            'avoidances': <String>[],
            'dietaryNeeds': <String>[],
          },
        },
      });
    }

    if (method == 'POST' && path == '/ai/chat') {
      Map<String, dynamic> rawBody = <String, dynamic>{};
      if (options.data is Map) {
        rawBody = Map<String, dynamic>.from(options.data as Map);
      } else if (requestStream != null) {
        final rawText = await utf8.decoder.bind(requestStream).join();
        if (rawText.isNotEmpty) {
          rawBody = Map<String, dynamic>.from(
            jsonDecode(rawText) as Map<dynamic, dynamic>,
          );
        }
      }
      chatRequests.add(rawBody);

      if (failNextChatOffline) {
        failNextChatOffline = false;
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'Failed host lookup',
        );
      }

      if (simulatedNetworkDelayMs > 0) {
        await Future<void>.delayed(
          Duration(milliseconds: simulatedNetworkDelayMs),
        );
      }

      if (rawBody['place_id'] == _hcmMuseumDaNangId &&
          holdNextChatForPlaceA != null) {
        final held = await holdNextChatForPlaceA!.future;
        return _json(201, {'success': true, 'data': held});
      }

      final msg = (rawBody['message'] as String? ?? '').toLowerCase();
      if (rawBody['place_id'] == _hcmMuseumDaNangId) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Mô hình hội thoại AI đang có lượng truy cập cao tạm thời; dưới đây là **thông tin đã xác minh trong kho dữ liệu GoMate** cho **Bảo tàng Hồ Chí Minh** (Đà Nẵng) *(ngày kiểm tra/cập nhật dữ liệu: **27/11/2026**)*:\n\n'
                '* **Địa chỉ:** 62 Duy Tân, Hải Châu, Đà Nẵng\n'
                '* **Giờ mở cửa:** **07:30 - 11:30, 13:30 - 16:30**\n'
                '* **Giá vé / chi phí:** Chưa có thông tin giá đã xác minh (không tự suy đoán).\n'
                '* **Đánh giá của khách trong hệ thống:** 0 đánh giá xác thực.\n'
                '* **Nguồn đối chiếu:** OpenStreetMap (https://www.openstreetmap.org/way/123456789) — ngày kiểm tra/cập nhật: **27/11/2026**.',
            'session_id': 'sess-hcm-dn',
            'retrieval_status': 'ok',
            'sources': ['https://www.openstreetmap.org/way/123456789'],
            'photo_status': 'ok',
            'photo_place_id': _hcmMuseumDaNangId,
            'photo_place_name': 'Bảo tàng Hồ Chí Minh',
            'photos': [
              {
                'image_url': 'https://upload.wikimedia.org/commons/hcm-dn.jpg',
                'caption': 'Khuôn viên Bảo tàng Hồ Chí Minh tại Đà Nẵng',
                'source_name': 'Wikimedia Commons',
                'source_url': 'https://commons.wikimedia.org/wiki/File:HCM_DN.jpg',
                'place_id': _hcmMuseumDaNangId,
                'place_name': 'Bảo tàng Hồ Chí Minh',
              },
            ],
          },
        });
      }

      if (rawBody['place_id'] == _btqnHaLongId) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                '* **Giờ mở cửa:** **08:00 - 17:00** *(Nguồn: [Bảo tàng Quảng Ninh](https://baotangthuvienquangninh.vn/gia-ve) · Ngày kiểm: 27/11/2026)*',
            'session_id': 'sess-btqn-hl',
            'retrieval_status': 'ok',
            'sources': ['https://baotangthuvienquangninh.vn/gia-ve'],
          },
        });
      }

      if (msg.contains('huế')) {
        return _json(201, {
          'success': true,
          'data': {
            'reply':
                'Tại **Huế**, bạn có thể tham khảo Đại Nội Huế, chùa Thiên Mụ và Bảo tàng Hồ Chí Minh · Huế (7 Lê Lợi).',
            'session_id': 'sess-area-hue',
            'retrieval_status': 'ok',
            'sources': ['https://www.openstreetmap.org/relation/hue'],
          },
        });
      }

      return _json(201, {
        'success': true,
        'data': {
          'reply': 'Đã xử lý câu hỏi tiếp theo.',
          'session_id': rawBody['session_id'] ?? 'sess-gen',
          'retrieval_status': 'ok',
          'sources': <String>[],
        },
      });
    }

    return _json(200, {'success': true, 'data': <String, dynamic>{}});
  }
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void main() {
  testWidgets(
    'Item 1 & Item 3: PlaceDetail -> Wandy shows "Bảo tàng Hồ Chí Minh · Đà Nẵng" across header, banner, source/photo cards, narrow 360dp + keyboard open, collapses 4 chips after send, puts answer + source/check-date first, and Back returns to PlaceDetail',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(720, 1600); // 360x800 @ 2.0 DPR
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      final backend = _StubBackendAdapter();
      final router = GoRouter(
        initialLocation: '/places/$_hcmMuseumDaNangId',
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

      final container = ProviderContainer(
        overrides: [
          placeDetailPollIntervalProvider.overrideWithValue(null),
          placePhotoProviderBuilderProvider.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester, 10);

      // Open Wandy from PlaceDetailScreen
      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await _pumpFrames(tester, 8);

      // 1a. Header and active banner both display "Bảo tàng Hồ Chí Minh · Đà Nẵng"
      expect(
        find.byKey(const Key('ai_chat_header_context_label')),
        findsOneWidget,
      );
      expect(
        container.read(chatProvider).activePlaceDisplayLabel,
        'Bảo tàng Hồ Chí Minh · Đà Nẵng',
      );
      expect(find.text('Bảo tàng Hồ Chí Minh'), findsWidgets);
      expect(find.text('Đang hỏi về: Bảo tàng Hồ Chí Minh'), findsOneWidget);
      expect(find.text(' · Đà Nẵng'), findsNWidgets(2)); // header + banner
      // Before sending, 4 suggestion chips are shown
      expect(
        find.byKey(const Key('ai_chat_place_suggestions_strip')),
        findsOneWidget,
      );

      // 1b. Narrow 360dp + keyboard open -> branch suffix " · Đà Nẵng" stays visible in header & banner!
      tester.view.viewInsets = const FakeViewPadding(bottom: 560);
      await _pumpFrames(tester, 6);
      expect(tester.takeException(), isNull);
      expect(find.text(' · Đà Nẵng'), findsNWidgets(2));
      for (final el in find.text(' · Đà Nẵng').evaluate()) {
        final box = el.renderObject! as RenderBox;
        expect(box.size.width, greaterThan(20));
      }

      // Ask about hours, price, and photos while keyboard is open
      await tester.tap(find.byKey(const Key('ai_chat_clear_input_button')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Giờ mở cửa, giá vé và xem ảnh ở đây?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      // Close keyboard -> 4 suggestion chips STAY COLLAPSED once conversation has messages!
      tester.view.resetViewInsets();
      await _pumpFrames(tester, 6);
      expect(
        find.byKey(const Key('ai_chat_place_suggestions_strip')),
        findsNothing,
      );

      // Item 3: Answer-first! Hours & "Chưa xác minh" price appear BEFORE address, with source & check date adjacent!
      final assistantMsg = container
          .read(chatProvider)
          .visibleMessages
          .firstWhere((m) => m.isAssistant);
      final reordered = reorderWandyReplyAnswerFirst(
        assistantMsg.content,
        userPrompt: assistantMsg.sourceUserPrompt,
      );
      expect(reordered.startsWith('* **Giờ mở cửa:**'), isTrue);
      expect(reordered, contains('27/11/2026'));
      expect(reordered, contains('**Chưa xác minh**'));
      final hoursIdx = reordered.indexOf('Giờ mở cửa');
      final priceIdx = reordered.indexOf('Giá vé');
      final addrIdx = reordered.indexOf('Địa chỉ');
      expect(hoursIdx, lessThan(addrIdx));
      expect(priceIdx, lessThan(addrIdx));

      // Item 1c: Photo card & source card also show "Bảo tàng Hồ Chí Minh" + " · Đà Nẵng"
      final photoPlaceText = tester.widget<Text>(
        find.byKey(Key('wandy_photo_place_${assistantMsg.id}_0')),
      );
      expect(photoPlaceText.data, 'Bảo tàng Hồ Chí Minh');
      final sourceHeaderText = tester.widget<Text>(
        find.byKey(Key('wandy_source_place_header_${assistantMsg.id}')),
      );
      expect(sourceHeaderText.data, contains('Bảo tàng Hồ Chí Minh'));
      // header + banner + photo card + source header = 4 visible " · Đà Nẵng" branch suffixes + source chip!
      expect(find.text(' · Đà Nẵng'), findsNWidgets(4));
      expect(find.textContaining('OpenStreetMap · Đà Nẵng'), findsOneWidget);

      // Item 1d: Back navigation returns directly to PlaceDetailScreen of Bảo tàng Hồ Chí Minh
      await tester.tap(find.byKey(const Key('ai_chat_back')));
      await _pumpFrames(tester, 8);
      expect(find.byType(PlaceDetailScreen), findsOneWidget);
      expect(find.text('Bảo tàng Hồ Chí Minh'), findsWidgets);
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets(
    'Item 2 & Item 4: Switching A -> B while A pending binds "ở đây" to B & isolates late A reply; proactive switch to Huế updates label & next turn; timing milestones + single-flight retry',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = _StubBackendAdapter()
        ..holdNextChatForPlaceA = Completer<Map<String, dynamic>>();

      final container = ProviderContainer(
        overrides: [
          wandyPhotoImageProviderBuilder.overrideWithValue(
            (_) => MemoryImage(_tinyPng),
          ),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const AiChatScreen(),
          ),
        ),
      );
      await _pumpFrames(tester, 6);

      final notifier = container.read(chatProvider.notifier);

      // 1. Start on Place A ("Bảo tàng Hồ Chí Minh · Đà Nẵng") and send question (held in flight)
      notifier.selectPlaceForChat(
        _hcmMuseumDaNangId,
        placeName: 'Bảo tàng Hồ Chí Minh',
        placeCity: 'Đà Nẵng',
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Giá vé ở đây thế nào?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await tester.pump(const Duration(milliseconds: 20));

      // Rapid second send attempt while A is loading -> ignored (no 2nd bubble or 2nd request!)
      unawaited(notifier.sendMessage('Giá vé ở đây thế nào?'));
      await tester.pump(const Duration(milliseconds: 20));
      expect(backend.chatRequests, hasLength(1));

      // 2. While A is still pending, user switches screen to Place B ("Bảo tàng Quảng Ninh · Hạ Long") and asks "ở đây"
      notifier.selectPlaceForChat(
        _btqnHaLongId,
        placeName: 'Bảo tàng Quảng Ninh',
        placeCity: 'Hạ Long',
      );
      await tester.pump();
      expect(
        find.text('Đang hỏi về: Bảo tàng Quảng Ninh'),
        findsOneWidget,
      );
      expect(find.text(' · Hạ Long'), findsNWidgets(2));

      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Ở đây mở cửa mấy giờ?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      // Request #2 MUST carry Place B's place_id
      expect(backend.chatRequests[1]['place_id'], _btqnHaLongId);
      expect(find.textContaining('08:00 - 17:00'), findsOneWidget);

      // 3. Now Place A's late response arrives -> MUST NOT appear in Place B!
      backend.holdNextChatForPlaceA!.complete({
        'reply': 'Phản hồi muộn riêng của Bảo tàng Hồ Chí Minh Đà Nẵng.',
        'session_id': 'sess-late-a',
        'retrieval_status': 'ok',
        'sources': <String>[],
      });
      backend.holdNextChatForPlaceA = null;
      await _pumpFrames(tester, 6);

      expect(
        find.textContaining('Phản hồi muộn riêng của Bảo tàng Hồ Chí Minh'),
        findsNothing,
      );

      // Switch back to Place A -> A's late reply IS in A!
      notifier.selectPlaceForChat(
        _hcmMuseumDaNangId,
        placeName: 'Bảo tàng Hồ Chí Minh',
        placeCity: 'Đà Nẵng',
      );
      await _pumpFrames(tester, 6);
      expect(
        find.textContaining('Phản hồi muộn riêng của Bảo tàng Hồ Chí Minh'),
        findsOneWidget,
      );

      // 4. Customer proactively switches to Huế inside Place A's conversation!
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Còn ở Huế có gì chơi?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);

      // Label immediately switches to "Đang hỏi theo khu vực: Huế", and request was NOT pinned to Đà Nẵng!
      expect(
        find.text('Đang hỏi theo khu vực: Huế'),
        findsOneWidget,
      );
      expect(backend.chatRequests[2]['place_id'], isNull);
      expect(backend.chatRequests[2]['session_id'], 'sess-late-a');

      // Next turn ("lượt tiếp theo") without repeating "Huế" MUST follow Huế context!
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Ở đó ăn tối quán nào ngon?',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 8);
      expect(backend.chatRequests[3]['place_id'], isNull);
      expect(backend.chatRequests[3]['session_id'], 'sess-area-hue');
      expect(
        backend.chatRequests[3]['message'],
        'Ở đó ăn tối quán nào ngon? (tại Huế)',
      );
      // User bubble still shows clean text without internal suffix
      expect(find.text('Ở đó ăn tối quán nào ngon?'), findsOneWidget);

      // 5. Item 4: Slow network + offline -> Thử lại timing & single bubble guarantee
      backend.failNextChatOffline = true;
      await tester.enterText(
        find.byKey(const Key('ai_chat_input_field')),
        'Gợi ý thêm buổi sáng ở Huế',
      );
      await tester.tap(find.byKey(const Key('ai_chat_send_button')));
      await _pumpFrames(tester, 6);

      expect(find.byKey(const Key('ai_chat_retry_button')), findsOneWidget);
      final userBubblesBeforeRetry = container
          .read(chatProvider)
          .visibleMessages
          .where((m) => m.content == 'Gợi ý thêm buổi sáng ở Huế')
          .length;
      expect(userBubblesBeforeRetry, 1);

      backend.simulatedNetworkDelayMs = 80;
      await tester.tap(find.byKey(const Key('ai_chat_retry_button')));
      await tester.pump(const Duration(milliseconds: 10));
      // Rapid second retry tap while in flight -> ignored!
      unawaited(notifier.retryLastMessage());
      await tester.pump(const Duration(milliseconds: 120));
      await _pumpFrames(tester, 8);

      final userBubblesAfterRetry = container
          .read(chatProvider)
          .visibleMessages
          .where((m) => m.content == 'Gợi ý thêm buổi sáng ở Huế')
          .length;
      expect(userBubblesAfterRetry, 1);

      final timings = notifier.recentTimingRecords;
      final retryTiming = timings.lastWhere((r) => r.mode == 'retry');
      expect(retryTiming.outcome, 'useful_answer');
      expect(retryTiming.tapToAckMs, greaterThanOrEqualTo(1));
      expect(
        retryTiming.tapToUsefulMs!,
        greaterThanOrEqualTo(retryTiming.tapToAckMs),
      );
    },
  );

  testWidgets(
    'Item 5: LoginScreen hides unconfigured social buttons; PreferencesScreen shows "Từ"/"Đến" dot-formatted VND and honest REC-A1 scope copy',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = _StubBackendAdapter();

      // 5a. LoginScreen with neither Google nor Facebook configured -> completely hidden
      final unconfiguredContainer = ProviderContainer(
        overrides: [
          authSocialPortProvider.overrideWithValue(
            SdkAuthSocialPort(
              googleServerClientId: '',
              facebookAppId: '',
              platformOverride: TargetPlatform.android,
            ),
          ),
          apiClientProvider.overrideWith((ref) {
            final dio = Dio(BaseOptions(baseUrl: 'http://localhost:3000'))
              ..httpClientAdapter = backend;
            return dio;
          }),
        ],
      );
      addTearDown(unconfiguredContainer.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: unconfiguredContainer,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const LoginScreen(),
          ),
        ),
      );
      await _pumpFrames(tester, 6);
      expect(find.byKey(const Key('login_google_button')), findsNothing);
      expect(find.byKey(const Key('login_facebook_button')), findsNothing);
      expect(find.text('Hoặc tiếp tục với'), findsNothing);

      // 5b & 5c. PreferencesScreen budget "Từ" / "Đến" + dot thousands + REC-A1 copy
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: unconfiguredContainer,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const PreferencesScreen(),
          ),
        ),
      );
      await _pumpFrames(tester, 8);

      expect(find.text('Từ'), findsOneWidget);
      expect(find.text('Đến'), findsOneWidget);
      expect(find.text('Ngân sách tối thiểu (VND)'), findsNothing);
      expect(find.text('10.000.000'), findsOneWidget);
      expect(
        find.text('Đang chọn: 0đ – 10.000.000đ'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('preferences_rec_scope_description')),
        findsOneWidget,
      );
      expect(
        find.textContaining('xếp hạng địa điểm dựa trên các Sở thích du lịch'),
        findsOneWidget,
      );

      // Live formatting while typing new max budget
      await tester.enterText(
        find.byKey(const Key('preferences_budget_max_input')),
        '5500000',
      );
      await tester.pump();
      expect(find.text('5.500.000'), findsOneWidget);
      expect(
        unconfiguredContainer.read(profileProvider).formPreferences.budgetMax,
        5500000,
      );
      expect(
        find.text('Đang chọn: 0đ – 5.500.000đ'),
        findsOneWidget,
      );
    },
  );
}
