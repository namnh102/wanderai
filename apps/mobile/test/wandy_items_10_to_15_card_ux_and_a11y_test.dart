import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _StubChatRepo extends ChatRepository {
  int failCountRemaining;
  final ChatResponse Function(ChatRequest req) onSend;

  _StubChatRepo({this.failCountRemaining = 0, required this.onSend})
      : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    if (failCountRemaining > 0) {
      failCountRemaining--;
      throw DioException(
        requestOptions: RequestOptions(path: '/ai/chat'),
        type: DioExceptionType.connectionError,
        message: 'Simulated offline error',
      );
    }
    return onSend(request);
  }
}

class _StubTripRepo extends TripRepository {
  AiPlanRequestOptions? lastPlanOptions;
  int bulkSaveCalls = 0;
  TripModel currentTrip = const TripModel(
    id: 'trip_cho_con_1015',
    userId: 'u_sv',
    title: 'SV Đà Nẵng 2 điểm',
    destinationName: 'Đà Nẵng',
    itineraries: [],
  );
  final AiPlanPreviewModel previewPlan;

  _StubTripRepo({required this.previewPlan}) : super(Dio());

  @override
  Future<List<TripModel>> getMyTrips() async => [currentTrip];

  @override
  Future<TripModel> getTripDetail(String id) async => currentTrip;

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    lastPlanOptions = options;
    return previewPlan;
  }

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    bulkSaveCalls++;
    final rawItems =
        (request.days.first['items'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final placeNameById = <String, String>{
      for (final d in previewPlan.days)
        for (final it in d.items)
          if (it.placeId != null && it.placeName != null)
            it.placeId!: it.placeName!,
    };
    currentTrip = TripModel(
      id: tripId,
      userId: 'u_sv',
      title: currentTrip.title,
      destinationName: currentTrip.destinationName,
      status: 'PLANNED',
      itineraries: [
        ItineraryModel(
          id: 'itin_1015',
          tripId: tripId,
          dayNumber: 1,
          title: 'Bảo tàng Đà Nẵng & Chợ Cồn',
          items: rawItems
              .map(
                (item) => ItineraryItemModel(
                  id: 'item_${item['orderIndex']}',
                  itineraryId: 'itin_1015',
                  orderIndex: (item['orderIndex'] as num?)?.toInt() ?? 1,
                  activity: (item['activity'] as String?) ?? '',
                  startTime: item['startTime'] as String?,
                  endTime: item['endTime'] as String?,
                  placeId: item['placeId'] as String?,
                  placeName: placeNameById[item['placeId'] as String? ?? ''],
                  estimatedCost: (item['estimatedCost'] as num?)?.toInt(),
                ),
              )
              .toList(),
        ),
      ],
    );
    return currentTrip;
  }
}

const String _raw76498f3MultiPoiReply = '''
Dưới đây là đề xuất lịch trình nhiều điểm tại **Đà Nẵng** ngày **08/12/2026** cho **1 sinh viên** dựa trên dữ liệu đã xác minh của GoMate:

1. **08:30–10:00** · **Bảo tàng Đà Nẵng** · Đ/c: 31 Đường Trần Phú (tổ hợp 42–44 Bạch Đằng & 31 Trần Phú), Phường Hải Châu, Quận Hải Châu, TP. Đà Nẵng
   * **Giờ mở cửa:** 08:00–17:00 hàng ngày (mở cả 7 ngày/tuần) *(theo [Bảo tàng Đà Nẵng](https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/))*
   * **Chi phí / Vé:** **1 sinh viên × 20.000đ = 20.000đ → 20.000đ**

2. **10:30–12:00** · **Chợ Cồn** · Đ/c: Số 290 Đường Hùng Vương (ngã tư Ông Ích Khiêm – Hùng Vương), Quận Hải Châu, TP. Đà Nẵng
   * **Giờ mở cửa:** 07:00–19:30 hàng ngày (Food Court trong nhà 07:00–16:00; Khu ẩm thực ngoài trời 16:00–19:30, sau 19:00 các quầy dọn hàng) *(theo Cổng Du lịch TP. Đà Nẵng (Danang Fantasticity): https://danangfantasticity.com)*
   * **Chi phí / Vé:** **Chưa có giá xác minh** (giữ trạng thái UNKNOWN / Chưa biết giá — chưa có biểu giá cố định đã xác minh, không tự gán 0đ)

* **Tổng hợp chi phí (quy tắc C4):** Số tiền đã biết có căn cứ là **20.000đ** (1 sinh viên × 20.000đ = 20.000đ); **còn khoản Chưa có giá xác minh (giữ trạng thái UNKNOWN, không tự cộng 0đ)**: chi phí tại Chợ Cồn chưa có bảng giá xác minh (trạng thái UNKNOWN).

* **Nguồn đối chiếu đã xác minh:** https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/, https://www.openstreetmap.org/way/1368599361, https://danangfantasticity.com — Kiểm tra ngày 27/11/2026.

Bạn bấm **Lập lịch cho chuyến đi** bên dưới để mở màn **Xem trước (Preview)** kiểm tra khung giờ và tổng chi phí trước khi lưu vào chuyến.
''';

AiPlanPreviewModel _build2StopPreview() {
  return AiPlanPreviewModel.fromJson({
    'destination': 'Đà Nẵng',
    'totalDays': 1,
    'summary': 'Buổi sáng Bảo tàng Đà Nẵng và Chợ Cồn cho 1 sinh viên.',
    'preservedContext': {
      'partySize': 1,
      'partyDescription': '1 sinh viên',
    },
    'budgetAnalysis': {
      'estimatedCost': 20000,
      'knownCostTotal': 20000,
      'unknownCostItemCount': 1,
      'costStatus': 'PARTIAL_UNKNOWN',
      'hasSufficientBudgetBasis': false,
      'currency': 'VND',
      'isOverBudget': false,
      'summaryText': 'Đã xác minh 20.000đ · 1 khoản chưa biết giá',
    },
    'days': [
      {
        'dayNumber': 1,
        'date': '2026-12-08',
        'title': 'Bảo tàng Đà Nẵng & Chợ Cồn',
        'dayCost': 20000,
        'unknownCostCount': 1,
        'items': [
          {
            'orderIndex': 1,
            'startTime': '08:00',
            'endTime': '09:30',
            'activity': 'Tham quan Bảo tàng Đà Nẵng',
            'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            'placeName': 'Bảo tàng Đà Nẵng',
            'estimatedCost': 20000,
            'costStatus': 'VERIFIED',
            'notes': '[Nguồn giá đã xác minh: 1 sinh viên × 20.000đ/lượt]',
          },
          {
            'orderIndex': 2,
            'startTime': '09:45',
            'endTime': '11:15',
            'activity': 'Dạo Chợ Cồn',
            'placeId': 'a302989c-08f1-5ca2-8022-a84c1a424018',
            'placeName': 'Chợ Cồn',
            'estimatedCost': null,
            'costStatus': 'UNKNOWN',
          },
        ],
      },
    ],
  });
}

void main() {
  group('Items 10–15 Wandy Card Layout, Clean Prose, Time-Diff Badge & 360dp/TalkBack', () {
    testWidgets(
      'Items 10, 11, 12, 13 & 15: Orders 2-stop schedule -> concise cost -> Plan CTA before expandable titled place hours & sources; scrubs UNKNOWN/C4/raw URLs/*; shows "Giờ bắt đầu đổi từ 08:30 sang 08:00"; does not lock pinned museum to 1 stop',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final chatRepo = _StubChatRepo(
          onSend: (_) => ChatResponse.fromJson({
            'reply': _raw76498f3MultiPoiReply,
            'session_id': 'sess_10_15',
            'retrieval_status': 'ok',
            'sources': [
              'https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/',
              'https://danangfantasticity.com',
            ],
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt':
                  'Minh la mot sinh vien co the sinh vien, hom nay muon ghe Bao tang Da Nang va Cho Con.',
              'party_size': 1,
              'party_description': '1 sinh viên',
              'is_party_complete': true,
              'destination': 'Đà Nẵng',
              'city': 'Đà Nẵng',
              'days': 1,
              'recommended_place_ids': [
                'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                'a302989c-08f1-5ca2-8022-a84c1a424018',
              ],
              'can_plan_trip': true,
            },
          }),
        );
        final tripRepo = _StubTripRepo(previewPlan: _build2StopPreview());

        final router = GoRouter(
          initialLocation: '/ai',
          routes: [
            GoRoute(path: '/ai', builder: (_, __) => const AiChatScreen()),
            GoRoute(
              path: '/trips/:id',
              builder: (_, st) =>
                  TripDetailScreen(tripId: st.pathParameters['id']!),
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            chatRepositoryProvider.overrideWithValue(chatRepo),
            tripRepositoryProvider.overrideWithValue(tripRepo),
          ],
        );
        addTearDown(container.dispose);

        // Simulate Item 15 starting from pinned Bảo tàng Đà Nẵng detail screen
        container.read(chatProvider.notifier).selectPlaceForChat(
              'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              placeName: 'Bảo tàng Đà Nẵng',
              placeCity: 'Đà Nẵng',
            );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField),
          'Minh la mot sinh vien co the sinh vien, hom nay muon ghe Bao tang Da Nang va Cho Con.',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Item 10 & 12: Lead shows 2-stop schedule + short clean cost, BEFORE Plan CTA, BEFORE expand toggle!
        final leadFinder = find.textContaining(
          'Vé Bảo tàng Đà Nẵng cho 1 sinh viên: 20.000đ. Chi phí tại Chợ Cồn chưa được xác minh.',
        );
        final ctaFinder = find.text('Lập lịch cho chuyến đi');
        final expandToggleFinder =
            find.text('Xem giờ mở cửa, địa chỉ & nguồn ▾');

        expect(leadFinder, findsOneWidget);
        expect(ctaFinder, findsOneWidget);
        expect(expandToggleFinder, findsOneWidget);

        expect(
          tester.getRect(leadFinder).top,
          lessThan(tester.getRect(ctaFinder).top),
        );
        expect(
          tester.getRect(ctaFinder).bottom,
          lessThan(tester.getRect(expandToggleFinder).top),
        );

        // Item 12: Zero technical tokens in rendered view (both collapsed and expanded)
        expect(find.textContaining('UNKNOWN'), findsNothing);
        expect(find.textContaining('quy tắc C4'), findsNothing);
        expect(find.textContaining('→ 20.000đ'), findsNothing);
        expect(find.textContaining('https://'), findsNothing);

        // Item 10 & 11: Tap expand -> separate titled place blocks bind 08:00–17:00 to Bảo tàng Đà Nẵng & 07:00–19:30 to Chợ Cồn
        await tester.tap(expandToggleFinder);
        await tester.pumpAndSettle();

        expect(find.textContaining('UNKNOWN'), findsNothing);
        expect(find.textContaining('quy tắc C4'), findsNothing);
        expect(find.textContaining('https://'), findsNothing);
        expect(find.textContaining('08:00–17:00 hàng ngày'), findsOneWidget);
        expect(find.textContaining('07:00–19:30 hàng ngày'), findsOneWidget);
        expect(find.textContaining('27/11/2026'), findsOneWidget);
        // Two Chỉ đường buttons in expanded multi-POI card are visually AND TalkBack-distinguishable!
        expect(
          find.text('Chỉ đường đến Bảo tàng Đà Nẵng'),
          findsOneWidget,
        );
        expect(
          find.text('Chỉ đường đến Chợ Cồn'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Chỉ đường đến Bảo tàng Đà Nẵng'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Chỉ đường đến Chợ Cồn'),
          findsOneWidget,
        );

        // Item 13 & 15: Tap Plan CTA -> contextPlaceId is NOT locked to 1 place -> Preview shows exact "Giờ bắt đầu đổi từ 08:30 sang 08:00"
        await tester.tap(ctaFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text('SV Đà Nẵng 2 điểm'));
        await tester.pumpAndSettle();

        expect(tripRepo.lastPlanOptions?.contextPlaceId, isNull);
        expect(
          find.text(
            'Bảo tàng Đà Nẵng: khung giờ đổi từ 08:30–10:00 sang 08:00–09:30',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'Chợ Cồn: khung giờ đổi từ 10:30–12:00 sang 09:45–11:15',
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();
        expect(find.text('Thời gian: 08:00 - 09:30'), findsOneWidget);
        expect(find.text('Thời gian: 09:45 - 11:15'), findsOneWidget);
        // Saved TripDetailScreen ALSO distinguishes the two Chỉ đường buttons for both customer and TalkBack!
        expect(
          find.text('Chỉ đường đến Bảo tàng Đà Nẵng'),
          findsOneWidget,
        );
        expect(
          find.text('Chỉ đường đến Chợ Cồn'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Chỉ đường đến Bảo tàng Đà Nẵng'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Chỉ đường đến Chợ Cồn'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Item 14: 360dp at 1.0x and 1.3x font scale, keyboard open, retry after error, source expansion, back button, and TalkBack reading order (place -> cost -> action)',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        final chatRepo = _StubChatRepo(
          failCountRemaining: 1, // First send fails -> test Retry after error!
          onSend: (_) => ChatResponse.fromJson({
            'reply': _raw76498f3MultiPoiReply,
            'session_id': 'sess_360dp_a11y',
            'retrieval_status': 'ok',
            'sources': [
              'https://baotangdanang.vn/thong-bao-muc-thu-phi-tham-quan-tai-bao-tang-da-nang-va-bao-tang-di-tich-quang-nam/',
              'https://danangfantasticity.com',
            ],
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt':
                  'Minh la mot sinh vien co the sinh vien, hom nay muon ghe Bao tang Da Nang va Cho Con.',
              'party_size': 1,
              'party_description': '1 sinh viên',
              'is_party_complete': true,
              'destination': 'Đà Nẵng',
              'city': 'Đà Nẵng',
              'days': 1,
              'recommended_place_ids': [
                'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                'a302989c-08f1-5ca2-8022-a84c1a424018',
              ],
              'can_plan_trip': true,
            },
          }),
        );
        final tripRepo = _StubTripRepo(previewPlan: _build2StopPreview());

        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(
              path: '/home',
              builder: (ctx, _) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => ctx.push('/ai'),
                    child: const Text('Open Wandy'),
                  ),
                ),
              ),
            ),
            GoRoute(path: '/ai', builder: (_, __) => const AiChatScreen()),
            GoRoute(
              path: '/trips/:id',
              builder: (_, st) =>
                  TripDetailScreen(tripId: st.pathParameters['id']!),
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            chatRepositoryProvider.overrideWithValue(chatRepo),
            tripRepositoryProvider.overrideWithValue(tripRepo),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Wandy'));
        await tester.pumpAndSettle();

        // Simulate soft keyboard open at 360dp + 1.3x
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField),
          'Minh la mot sinh vien co the sinh vien, hom nay muon ghe Bao tang Da Nang va Cho Con.',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // First send failed -> while keyboard is open (bottom inset 240 -> visible height 500),
        // Back ("Quay lại"), Retry ("Thử lại"), and Send ("Gửi tin nhắn") are ALL unobstructed & TalkBack-labeled!
        final retryBtn = find.byKey(const Key('ai_chat_retry_button'));
        final sendBtn = find.byKey(const Key('ai_chat_send_button'));
        final backBtn = find.byKey(const Key('ai_chat_back'));
        expect(retryBtn, findsOneWidget);
        expect(sendBtn, findsOneWidget);
        expect(backBtn, findsOneWidget);
        expect(tester.getRect(backBtn).bottom, lessThanOrEqualTo(500));
        expect(tester.getRect(retryBtn).bottom, lessThanOrEqualTo(500));
        expect(tester.getRect(sendBtn).bottom, lessThanOrEqualTo(500));
        expect(find.bySemanticsLabel(RegExp('Quay lại')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Thử lại')), findsWidgets);
        expect(find.bySemanticsLabel(RegExp('Gửi tin nhắn')), findsOneWidget);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        // Dismiss keyboard and check 360dp + 1.3x layout: card text & CTA are strictly above input bar!
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();

        final inputFieldRect =
            tester.getRect(find.byKey(const Key('ai_chat_input_field')));
        final ctaRect = tester.getRect(find.text('Lập lịch cho chuyến đi'));
        expect(ctaRect.bottom, lessThan(inputFieldRect.top));

        // Verify TalkBack / Semantics traversal order: Place names -> Cost -> Plan Action!
        final semanticsLabels = <String>[];
        void collectSemantics(SemanticsNode node) {
          final lbl = node.label.trim();
          if (lbl.isNotEmpty) {
            semanticsLabels.add(lbl);
          }
          node.visitChildren((child) {
            collectSemantics(child);
            return true;
          });
        }

        final rootSem = tester.getSemantics(find.byType(MaterialApp));
        collectSemantics(rootSem);
        final joinedOrder = semanticsLabels.join(' || ');
        final placePos = joinedOrder.indexOf('Bảo tàng Đà Nẵng');
        final costPos = joinedOrder.indexOf('20.000đ');
        final actionPos = joinedOrder.indexOf('Lập lịch cho chuyến đi');
        expect(placePos, greaterThanOrEqualTo(0));
        expect(costPos, greaterThan(placePos));
        expect(actionPos, greaterThan(costPos));

        // Expand hours & sources at 360dp 1.3x, scroll to card bottom -> not covered by input bar!
        final chatScrollable = find
            .descendant(
              of: find.byKey(const Key('ai_chat_conversation_viewport')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Xem giờ mở cửa, địa chỉ & nguồn ▾'),
          90,
          scrollable: chatScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Xem giờ mở cửa, địa chỉ & nguồn ▾'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Xem 2 nguồn'),
          120,
          scrollable: chatScrollable,
        );
        await tester.pumpAndSettle();
        final sourceChipRect = tester.getRect(find.text('Xem 2 nguồn'));
        expect(sourceChipRect.bottom, lessThan(inputFieldRect.top));
        await tester.tap(find.text('Xem 2 nguồn'));
        await tester.pumpAndSettle();

        // Back button returns cleanly
        await tester.tap(find.byKey(const Key('ai_chat_back')));
        await tester.pumpAndSettle();
        expect(find.text('Open Wandy'), findsOneWidget);
        semanticsHandle.dispose();
      },
    );
  });
}
