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
import 'package:wanderai_mobile/features/recommendations/data/recommendation_repository.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _RecordingChatRepo extends ChatRepository {
  final ChatResponse Function(ChatRequest request) responder;
  final List<ChatRequest> requests = [];

  _RecordingChatRepo(this.responder) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    requests.add(request);
    return responder(request);
  }
}

class _S09BTripRepo extends TripRepository {
  int generatePlanCalls = 0;
  int bulkSaveCalls = 0;
  String? lastPlanPrompt;
  AiPlanRequestOptions? lastPlanOptions;
  BulkSaveItineraryRequest? lastBulkSaveRequest;

  TripModel currentTrip = const TripModel(
    id: 'trip_s09b_dn',
    userId: 'user_qa',
    title: 'Buổi chiều Đà Nẵng',
    destinationName: 'Đà Nẵng',
    itineraries: [],
  );

  final AiPlanPreviewModel previewPlan;

  _S09BTripRepo({required this.previewPlan}) : super(Dio());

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
    generatePlanCalls += 1;
    lastPlanPrompt = prompt;
    lastPlanOptions = options;
    return previewPlan;
  }

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    bulkSaveCalls += 1;
    lastBulkSaveRequest = request;
    final rawItems =
        (request.days.first['items'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    currentTrip = TripModel(
      id: tripId,
      userId: 'user_qa',
      title: currentTrip.title,
      destinationName: currentTrip.destinationName,
      status: 'PLANNED',
      itineraries: [
        ItineraryModel(
          id: 'itin_s09b_1',
          tripId: tripId,
          dayNumber: 1,
          title: 'Buổi chiều tại Bảo tàng Đà Nẵng',
          items: rawItems
              .map(
                (item) => ItineraryItemModel(
                  id: 'saved_item_${item['orderIndex']}',
                  itineraryId: 'itin_s09b_1',
                  orderIndex: (item['orderIndex'] as num?)?.toInt() ?? 1,
                  activity: (item['activity'] as String?) ?? '',
                  startTime: item['startTime'] as String?,
                  endTime: item['endTime'] as String?,
                  placeId: item['placeId'] as String?,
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

void main() {
  group('S09B single-source canPlanTrip, Preview constraints & hours/price answer-first', () {
    testWidgets(
      '1. Natural sentence WITHOUT "lập lịch" ("Mình chỉ có một buổi chiều ở Đà Nẵng cho hai người lớn") renders "Lập lịch cho chuyến đi", preserves museum + 2 adults + 1 afternoon + proposed-hours badge in Preview, and ONLY saves on "Áp dụng"',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const naturalPrompt =
            'Mình chỉ có một buổi chiều ở Đà Nẵng cho hai người lớn';
        expect(naturalPrompt.toLowerCase().contains('lập lịch'), isFalse);

        final chatRepo = _RecordingChatRepo(
          (_) => ChatResponse.fromJson({
            'reply':
                '**Bảo tàng Đà Nẵng** mở cửa **08:00 - 17:00**, giá vé **50.000đ/người lớn** (**100.000đ** cho **2 người lớn** · Đã xác minh).\n'
                'Bạn có thể dành trọn 1 buổi chiều tham quan không gian trưng bày lịch sử Đà Nẵng.',
            'session_id': 'sess_s09b_dn',
            'retrieval_status': 'ok',
            'sources': ['https://baotangdanang.vn'],
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt': naturalPrompt,
              'party_size': 2,
              'party_description': '2 người lớn',
              'place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'place_name': 'Bảo tàng Đà Nẵng',
              'session_scope': 'afternoon',
              'session_label_vi': '1 buổi chiều',
              'proposed_time_window_start': '14:00',
              'proposed_time_window_end': '16:30',
              'time_window_status': 'PROPOSED_PENDING_PREVIEW',
            },
          }),
        );

        final tripRepo = _S09BTripRepo(
          previewPlan: AiPlanPreviewModel.fromJson({
            'tripId': 'trip_s09b_dn',
            'requestId': 'req_s09b_1',
            'destination': 'Đà Nẵng',
            'totalDays': 1,
            'dayCountSource': 'PROMPT_EXPLICIT',
            'dayCountNoticeVi':
                'Số ngày lập lịch: 1 ngày (theo đúng yêu cầu của bạn). • Giờ đề xuất 14:00 - 16:30 trong cùng 1 buổi chiều (do hệ thống tự đề xuất, vui lòng xác nhận trước khi áp dụng).',
            'overview': 'Lịch trình tham quan Bảo tàng Đà Nẵng trong 1 buổi chiều.',
            'bestTimeToVisit': 'Buổi chiều 14:00 - 16:30',
            'preservedContext': {
              'partySize': 2,
              'partyDescription': '2 người lớn',
              'contextPlaceId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'contextPlaceName': 'Bảo tàng Đà Nẵng',
            },
            'budgetAnalysis': {
              'totalBudget': null,
              'estimatedCost': 100000,
              'knownCostTotal': 100000,
              'verifiedCostTotal': 100000,
              'estimatedOnlyCostTotal': 0,
              'unknownCostItemCount': 0,
              'costStatus': 'ALL_KNOWN',
              'hasSufficientBudgetBasis': false,
              'currency': 'VND',
              'isOverBudget': false,
              'variance': null,
              'summaryText': 'Đã xác minh 100.000đ',
            },
            'days': [
              {
                'dayNumber': 1,
                'title': 'Buổi chiều tại Bảo tàng Đà Nẵng',
                'dayCost': 100000,
                'unknownCostItemCount': 0,
                'items': [
                  {
                    'orderIndex': 1,
                    'startTime': '14:00',
                    'endTime': '16:30',
                    'activity': 'Tham quan Bảo tàng Đà Nẵng',
                    'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                    'placeName': 'Bảo tàng Đà Nẵng',
                    'estimatedCost': 100000,
                    'costStatus': 'VERIFIED',
                    'notes': '[Nguồn giá đã xác minh: 2 người lớn × 50.000đ]',
                  },
                ],
              },
            ],
          }),
        );

        final router = GoRouter(
          initialLocation: '/ai',
          routes: [
            GoRoute(path: '/ai', builder: (_, __) => const AiChatScreen()),
            GoRoute(
              path: '/trips/:id',
              builder: (_, state) =>
                  TripDetailScreen(tripId: state.pathParameters['id']!),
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
        container.read(chatProvider.notifier).selectPlaceForChat(
              'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              placeName: 'Bảo tàng Đà Nẵng',
              placeCity: 'Đà Nẵng',
              placeAddress: '24 Trần Phú, Đà Nẵng',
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

        // Send natural prompt without "lập lịch"
        await tester.enterText(find.byType(TextField), naturalPrompt);
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // CTA MUST appear because Backend confirmed can_plan_trip + planning_context
        final planCta = find.text('Lập lịch cho chuyến đi');
        expect(planCta, findsOneWidget);

        // Tap exact CTA -> select trip -> Preview opens
        await tester.tap(planCta);
        await tester.pumpAndSettle();
        expect(find.text('Chọn chuyến đi để lập lịch'), findsOneWidget);
        await tester.tap(find.text('Buổi chiều Đà Nẵng'));
        await tester.pumpAndSettle();

        // Verify handoff options sent to /trips/:id/ai-plan
        expect(tripRepo.generatePlanCalls, 1);
        expect(
          tripRepo.lastPlanOptions?.contextPlaceId,
          'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
        );
        expect(tripRepo.lastPlanOptions?.contextPlaceName, 'Bảo tàng Đà Nẵng');
        expect(tripRepo.lastPlanOptions?.partySize, 2);
        expect(tripRepo.lastPlanOptions?.partyDescription, '2 người lớn');

        // Preview MUST preserve museum, 2 adults, 1 afternoon, and proposed-hours label
        expect(
          find.text(
            'Giữ nguyên điều kiện: Bảo tàng Đà Nẵng • 2 người lớn • 1 buổi chiều',
          ),
          findsOneWidget,
        );
        expect(find.text('Đà Nẵng • 1 buổi chiều'), findsOneWidget);
        expect(find.text('Tham quan Bảo tàng Đà Nẵng'), findsOneWidget);
        expect(
          find.byKey(const Key('ai_preview_proposed_hours_badge_1_1')),
          findsOneWidget,
        );
        expect(find.text('Giờ đề xuất'), findsOneWidget);
        expect(
          find.text('14:00 - 16:30 • 100.000đ · Đã xác minh'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Giờ đề xuất 14:00 - 16:30 trong cùng 1 buổi chiều'),
          findsOneWidget,
        );

        // MUST NOT save before customer taps "Áp dụng"
        expect(tripRepo.bulkSaveCalls, 0);
        expect(tripRepo.currentTrip.itineraries, isEmpty);

        // Closing Preview via "Hủy" leaves trip unsaved (0 bulkSave calls)
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(tripRepo.bulkSaveCalls, 0);
        expect(tripRepo.currentTrip.itineraries, isEmpty);

        // Re-open from Wandy CTA and tap "Áp dụng vào chuyến đi" -> saves once!
        router.go('/ai');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lập lịch cho chuyến đi'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(tripRepo.bulkSaveCalls, 1);
        expect(tripRepo.currentTrip.itineraries.length, 1);
        expect(
          tripRepo.currentTrip.itineraries.first.items.first.placeId,
          'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
        );
      },
    );

    testWidgets(
      '2. Pure hours or price question (can_plan_trip: false) prioritizes direct answer at top and NEVER shows "Lập lịch cho chuyến đi" even if reply mentions afternoon hours',
      (tester) async {
        tester.view.physicalSize = const Size(420, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final chatRepo = _RecordingChatRepo(
          (_) => ChatResponse.fromJson({
            'reply':
                '**Giờ mở cửa Bảo tàng Đà Nẵng:** **08:00 - 17:00** (Đã xác minh) · **Giá vé:** **50.000đ/người lớn**.\n'
                '• Buổi sáng 08:00 - 11:30 hoặc buổi chiều 14:00 - 16:30 đều thuận tiện tham quan.',
            'session_id': 'sess_hours_price_only',
            'retrieval_status': 'ok',
            'sources': ['https://baotangdanang.vn'],
            'can_plan_trip': false,
            'planning_context': null,
          }),
        );

        final container = ProviderContainer(
          overrides: [chatRepositoryProvider.overrideWithValue(chatRepo)],
        );
        addTearDown(container.dispose);
        container.read(chatProvider.notifier).selectPlaceForChat(
              'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              placeName: 'Bảo tàng Đà Nẵng',
              placeCity: 'Đà Nẵng',
            );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const AiChatScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField),
          'Ở đây mở cửa mấy giờ và giá vé bao nhiêu?',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Direct answer is rendered right away; NO duplicate Mobile keyword rule triggers Plan CTA
        expect(
          find.textContaining('Giờ mở cửa Bảo tàng Đà Nẵng:'),
          findsOneWidget,
        );
        expect(find.text('Lập lịch cho chuyến đi'), findsNothing);
      },
    );

    testWidgets(
      '3. Narrow 360dp + 1.3x large font on Ca 7 ("Chiều mai hai vợ chồng...") keeps "Lập lịch cho chuyến đi" visible above fold without hours/price burying it, and transfers place + 2 adults + tomorrow date to Preview',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const coupleTomorrowPrompt =
            'Chiều mai hai vợ chồng mình ghé tham quan ở đây khoảng một buổi thì đi thế nào cho hợp lý?';

        final chatRepo = _RecordingChatRepo(
          (_) => ChatResponse.fromJson({
            'reply':
                '1. **Giờ mở cửa đã xác minh:** **08:00–17:00 hàng ngày (mở cả 7 ngày/tuần)** *(theo Bảo tàng Đà Nẵng)*.\n\n'
                '2. **Chi phí vé dự kiến (2 người lớn):** **100.000đ** (đã xác minh) *(Vé tiêu chuẩn: 50.000đ/lượt; Ưu đãi SV: 20.000đ/lượt; Trẻ <16 tuổi & NCT >=60 tuổi: 0đ)*.\n\n'
                '3. **Khung giờ trong 1 buổi chiều:** Đang để ở trạng thái **đề xuất** cho tới khi bạn mở màn **Xem trước (Preview)** để kiểm tra và xác nhận.\n\n'
                '* **Địa chỉ đã ghi nhận:** 31 Đường Trần Phú (tổ hợp 42–44 Bạch Đằng & 31 Trần Phú), Phường Hải Châu, Quận Hải Châu, TP. Đà Nẵng.\n\n'
                'Bạn bấm **Lập lịch cho chuyến đi** bên dưới để xem bản **Preview** trước khi lưu vào chuyến.',
            'session_id': 'sess_ca7_step4',
            'retrieval_status': 'ok',
            'sources': ['https://baotangdanang.vn'],
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt': coupleTomorrowPrompt,
              'party_size': 2,
              'party_description': '2 người lớn',
              'place_id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'place_name': 'Bảo tàng Đà Nẵng',
              'session_scope': 'afternoon',
              'session_label_vi': '1 buổi chiều',
              'time_window_status': 'PROPOSED_PENDING_PREVIEW',
            },
          }),
        );

        final tripRepo = _S09BTripRepo(
          previewPlan: AiPlanPreviewModel.fromJson({
            'tripId': 'trip_s09b_dn',
            'requestId': 'req_ca7_step4',
            'destination': 'Đà Nẵng',
            'totalDays': 1,
            'dayCountSource': 'EXPLICIT_SINGLE_SESSION',
            'dayCountNoticeVi':
                'Số ngày lập lịch: 1 ngày (theo đúng yêu cầu của bạn). • Giờ đề xuất 14:00 - 16:30 trong cùng 1 buổi chiều (do hệ thống tự đề xuất, vui lòng xác nhận trước khi áp dụng).',
            'overview': 'Phương án chiều mai tại Bảo tàng Đà Nẵng.',
            'bestTimeToVisit': 'Buổi chiều',
            'preservedContext': {
              'partySize': 2,
              'partyDescription': '2 người lớn',
              'contextPlaceId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
              'contextPlaceName': 'Bảo tàng Đà Nẵng',
            },
            'budgetAnalysis': {
              'estimatedCost': 100000,
              'knownCostTotal': 100000,
              'unknownCostItemCount': 0,
              'costStatus': 'COMPLETE',
              'currency': 'VND',
              'summaryText': 'Đã xác minh 100.000đ',
            },
            'days': [
              {
                'dayNumber': 1,
                'date': '2026-12-06',
                'title': 'Ngày 1: Chiều mai tại Bảo tàng Đà Nẵng',
                'dayCost': 100000,
                'unknownCostItemCount': 0,
                'items': [
                  {
                    'orderIndex': 1,
                    'startTime': '14:00',
                    'endTime': '16:30',
                    'activity': 'Tham quan Bảo tàng Đà Nẵng',
                    'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                    'placeName': 'Bảo tàng Đà Nẵng',
                    'estimatedCost': 100000,
                    'costStatus': 'VERIFIED',
                    'notes': '[Nguồn giá đã xác minh: 2 người lớn × 50.000đ]',
                  },
                ],
              },
            ],
          }),
        );

        final router = GoRouter(
          initialLocation: '/ai',
          routes: [
            GoRoute(path: '/ai', builder: (_, __) => const AiChatScreen()),
            GoRoute(
              path: '/trips/:id',
              builder: (_, state) =>
                  TripDetailScreen(tripId: state.pathParameters['id']!),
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

        await tester.enterText(find.byType(TextField), coupleTomorrowPrompt);
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Even at 360dp width + 1.3x font scale, Plan CTA is visible above input bar without scrolling!
        final planBtn = find.text('Lập lịch cho chuyến đi');
        expect(planBtn, findsOneWidget);
        final btnRect = tester.getRect(planBtn);
        expect(btnRect.bottom, lessThanOrEqualTo(680));
        expect(find.text('Xem đầy đủ giờ, giá & địa chỉ ▾'), findsOneWidget);

        await tester.tap(planBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buổi chiều Đà Nẵng'));
        await tester.pumpAndSettle();

        expect(find.text('Áp dụng vào chuyến đi'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('06/12/2026'),
          140,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('06/12/2026'), findsOneWidget);
      },
    );

    test(
      '4. Server DNS / tunnel rotation failure maps to server-unreachable instead of falsely blaming local network',
      () {
        final dnsErr = DioException(
          requestOptions: RequestOptions(path: '/places/recommendations'),
          type: DioExceptionType.connectionError,
          error: const SocketException(
            "Failed host lookup: 'old-tunnel.trycloudflare.com'",
          ),
        );
        expect(
          RecommendationRepository.mapRecommendationError(dnsErr),
          'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.',
        );
      },
    );

    testWidgets(
      '5. Chat proposes 08:30 while Preview shifts to 08:00 (Bảo tàng Đà Nẵng + Chợ Cồn): labels Chat hour as initial suggestion, clarifies final Preview hours, and saves 08:00 matching Preview on Áp dụng',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const studentPrompt =
            'Mình là một sinh viên có thẻ sinh viên, hôm nay muốn ghé Bảo tàng Đà Nẵng và Chợ Cồn.';

        final chatRepo = _RecordingChatRepo(
          (_) => ChatResponse.fromJson({
            'reply':
                '1. **08:30–10:00** · **Bảo tàng Đà Nẵng** · Vé: **20.000đ**\n'
                '2. **10:30–12:00** · **Chợ Cồn** · Chi phí: **Chưa biết giá**',
            'session_id': 'sess_cho_con_0812',
            'retrieval_status': 'ok',
            'sources': ['https://baotangdanang.vn', 'https://danangfantasticity.com'],
            'can_plan_trip': true,
            'planning_context': {
              'raw_prompt': studentPrompt,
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

        final tripRepo = _S09BTripRepo(
          previewPlan: AiPlanPreviewModel.fromJson({
            'destination': 'Đà Nẵng',
            'totalDays': 1,
            'summary': 'Lịch trình 1 sinh viên ghé Bảo tàng Đà Nẵng và Chợ Cồn.',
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
                    'activity': 'Dạo Chợ Cồn và ăn trưa',
                    'placeId': 'a302989c-08f1-5ca2-8022-a84c1a424018',
                    'placeName': 'Chợ Cồn',
                    'estimatedCost': null,
                    'costStatus': 'UNKNOWN',
                  },
                ],
              },
            ],
          }),
        );

        final router = GoRouter(
          initialLocation: '/ai',
          routes: [
            GoRoute(path: '/ai', builder: (_, __) => const AiChatScreen()),
            GoRoute(
              path: '/trips/:id',
              builder: (_, state) =>
                  TripDetailScreen(tripId: state.pathParameters['id']!),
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
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), studentPrompt);
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // 1. Chat explicitly labels 08:30 as initial suggestion before Preview
        expect(
          find.text(
            'Giờ trong Chat là gợi ý ban đầu · Xem trước để kiểm tra và chốt giờ lưu',
          ),
          findsOneWidget,
        );

        // 2. Open Preview -> notice explicitly clarifies hours shifted from Chat suggestion (08:30 -> 08:00) and badges items as Giờ đề xuất
        await tester.tap(find.text('Lập lịch cho chuyến đi'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buổi chiều Đà Nẵng'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Khung giờ bên dưới là bản chốt để lưu (đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat). Chỉ khi bấm Áp dụng thì lịch mới lưu vào chuyến đi.',
          ),
          findsOneWidget,
        );
        expect(find.text('Giờ đề xuất'), findsNWidgets(2));
        expect(find.text('08:00 - 09:30 • 20.000đ · Đã xác minh'), findsOneWidget);
        expect(find.text('09:45 - 11:15 • Chưa biết giá'), findsOneWidget);

        // 3. Tap Áp dụng -> saved hours match Preview (08:00 - 09:30 & 09:45 - 11:15), NOT Chat's 08:30
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(tripRepo.bulkSaveCalls, 1);
        final savedItems = tripRepo.currentTrip.itineraries.first.items;
        expect(savedItems[0].startTime, '08:00');
        expect(savedItems[0].endTime, '09:30');
        expect(savedItems[1].startTime, '09:45');
        expect(savedItems[1].endTime, '11:15');
        expect(find.text('Thời gian: 08:00 - 09:30'), findsOneWidget);
        expect(find.text('Thời gian: 09:45 - 11:15'), findsOneWidget);
      },
    );
  });
}
