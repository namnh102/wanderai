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
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _StubChatRepo extends ChatRepository {
  final ChatResponse response;
  _StubChatRepo(this.response) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async => response;
}

class _StubTripRepo extends TripRepository {
  final AiPlanPreviewModel previewPlan;
  TripModel currentTrip = const TripModel(
    id: 'trip_pr131_6cases',
    userId: 'user_qa',
    title: 'Chuyến Đà Nẵng QA',
    destinationName: 'Đà Nẵng',
    itineraries: [],
  );

  _StubTripRepo(this.previewPlan) : super(Dio());

  @override
  Future<List<TripModel>> getMyTrips() async => [currentTrip];

  @override
  Future<TripModel> getTripDetail(String id) async => currentTrip;

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async =>
      previewPlan;
}

Future<void> _pumpChatAndOpenPreview(
  WidgetTester tester, {
  required String prompt,
  required ChatResponse chatResponse,
  required AiPlanPreviewModel previewPlan,
  String? pinnedPlaceId,
  String? pinnedPlaceName,
}) async {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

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
      chatRepositoryProvider.overrideWithValue(_StubChatRepo(chatResponse)),
      tripRepositoryProvider.overrideWithValue(_StubTripRepo(previewPlan)),
    ],
  );
  addTearDown(container.dispose);

  if (pinnedPlaceId != null) {
    container.read(chatProvider.notifier).selectPlaceForChat(
          pinnedPlaceId,
          placeName: pinnedPlaceName,
          placeCity: 'Đà Nẵng',
        );
  }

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

  await tester.enterText(find.byType(TextField), prompt);
  await tester.tap(find.byIcon(Icons.send_rounded));
  await tester.pumpAndSettle();

  await tester.tap(find.text('Lập lịch cho chuyến đi'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Chuyến Đà Nẵng QA'));
  await tester.pumpAndSettle();
}

void main() {
  const museumId = 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3';
  const marketId = 'a302989c-08f1-5ca2-8022-a84c1a424018';

  group('PR #131 — 6 ca đối chiếu giờ gợi ý Chat / ngữ cảnh với Xem trước', () {
    testWidgets(
      'Ca 1 (Giữ giờ): Chat có dòng giờ mở cửa 08:00–17:00, khách chọn 14:00–16:30, Xem trước vẫn là 14:00–16:30 -> KHÔNG báo đổi giờ giả',
      (tester) async {
        const prompt =
            'Mình là 1 sinh viên, chiều nay muốn ghé Bảo tàng Đà Nẵng từ 14:00 đến 16:30.';
        final chatResp = ChatResponse.fromJson({
          'reply':
              '**Bảo tàng Đà Nẵng** có giờ mở cửa **08:00–17:00** hàng ngày, vé ưu đãi sinh viên **20.000đ**.\n'
              'Bạn có thể bấm Lập lịch cho chuyến đi để lưu lịch tham quan chiều nay.',
          'session_id': 'sess_case1_keep',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn'],
          'can_plan_trip': true,
          'planning_context': {
            'raw_prompt': prompt,
            'party_size': 1,
            'party_description': '1 sinh viên',
            'place_id': museumId,
            'place_name': 'Bảo tàng Đà Nẵng',
            'time_window_start': '14:00',
            'time_window_end': '16:30',
          },
        });
        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_pr131_6cases',
          'destination': 'Đà Nẵng',
          'totalDays': 1,
          'overview': 'Tham quan Bảo tàng Đà Nẵng buổi chiều.',
          'bestTimeToVisit': '14:00 - 16:30',
          'preservedContext': {
            'partySize': 1,
            'partyDescription': '1 sinh viên',
            'contextPlaceId': museumId,
            'contextPlaceName': 'Bảo tàng Đà Nẵng',
            'timeWindowStart': '14:00',
            'timeWindowEnd': '16:30',
          },
          'budgetAnalysis': {
            'estimatedCost': 20000,
            'knownCostTotal': 20000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'currency': 'VND',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Chiều tại Bảo tàng Đà Nẵng',
              'dayCost': 20000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '14:00',
                  'endTime': '16:30',
                  'activity': 'Tham quan Bảo tàng Đà Nẵng',
                  'placeId': museumId,
                  'placeName': 'Bảo tàng Đà Nẵng',
                  'estimatedCost': 20000,
                  'costStatus': 'VERIFIED',
                },
              ],
            },
          ],
        });

        await _pumpChatAndOpenPreview(
          tester,
          prompt: prompt,
          chatResponse: chatResp,
          previewPlan: preview,
          pinnedPlaceId: museumId,
          pinnedPlaceName: 'Bảo tàng Đà Nẵng',
        );

        expect(
          find.textContaining('đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat'),
          findsNothing,
        );
        expect(
          find.byKey(const Key('ai_preview_item_time_change_1_1')),
          findsNothing,
        );
        expect(find.textContaining('14:00 - 16:30'), findsWidgets);
      },
    );

    testWidgets(
      'Ca 2 (Đổi giờ bắt đầu): Đề xuất đổi 08:30–10:00 -> 08:00–10:00 tại Bảo tàng Đà Nẵng -> hiện đúng địa điểm, giờ cũ 08:30 và giờ mới 08:00',
      (tester) async {
        const prompt =
            'Mình là 1 sinh viên, sáng nay muốn ghé Bảo tàng Đà Nẵng và Chợ Cồn.';
        final chatResp = ChatResponse.fromJson({
          'reply':
              '1. **08:30–10:00** · **Bảo tàng Đà Nẵng** · Vé: **20.000đ**\n'
              '2. **10:30–12:00** · **Chợ Cồn** · Chi phí: **Chưa biết giá**',
          'session_id': 'sess_case2_start_shift',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn'],
          'can_plan_trip': true,
          'planning_context': {
            'raw_prompt': prompt,
            'party_size': 1,
            'party_description': '1 sinh viên',
            'recommended_place_ids': [museumId, marketId],
          },
        });
        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_pr131_6cases',
          'destination': 'Đà Nẵng',
          'totalDays': 1,
          'overview': 'Lịch trình Bảo tàng Đà Nẵng và Chợ Cồn.',
          'bestTimeToVisit': 'Buổi sáng',
          'budgetAnalysis': {
            'estimatedCost': 20000,
            'knownCostTotal': 20000,
            'unknownCostItemCount': 1,
            'costStatus': 'PARTIAL_UNKNOWN',
            'currency': 'VND',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Khám phá Đà Nẵng',
              'dayCost': 20000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '10:00',
                  'activity': 'Tham quan Bảo tàng Đà Nẵng',
                  'placeId': museumId,
                  'placeName': 'Bảo tàng Đà Nẵng',
                  'estimatedCost': 20000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '12:00',
                  'activity': 'Khám phá Chợ Cồn',
                  'placeId': marketId,
                  'placeName': 'Chợ Cồn',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
              ],
            },
          ],
        });

        await _pumpChatAndOpenPreview(
          tester,
          prompt: prompt,
          chatResponse: chatResp,
          previewPlan: preview,
        );

        expect(
          find.textContaining('đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat'),
          findsOneWidget,
        );
        final stop1Diff = find.byKey(const Key('ai_preview_item_time_change_1_1'));
        expect(stop1Diff, findsOneWidget);
        final stop1Text = tester.widget<Text>(stop1Diff).data ?? '';
        expect(stop1Text, contains('Bảo tàng Đà Nẵng'));
        expect(stop1Text, contains('08:30'));
        expect(stop1Text, contains('08:00'));

        // Chợ Cồn kept 10:30–12:00 -> NO diff badge on stop 2!
        expect(
          find.byKey(const Key('ai_preview_item_time_change_1_2')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Ca 3 (Đổi giờ kết thúc): Khách chọn 14:00–16:30 nhưng Xem trước đổi giờ kết thúc thành 14:00–16:00 -> hiện đúng địa điểm, giờ cũ 16:30 và giờ mới 16:00',
      (tester) async {
        const prompt =
            'Chiều nay cho 1 sinh viên ghé Bảo tàng Đà Nẵng từ 14:00 đến 16:30.';
        final chatResp = ChatResponse.fromJson({
          'reply':
              '1. **14:00–16:30** · **Bảo tàng Đà Nẵng** · Giờ mở cửa: 08:00–17:00 · Vé: **20.000đ**',
          'session_id': 'sess_case3_end_shift',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn'],
          'can_plan_trip': true,
          'planning_context': {
            'raw_prompt': prompt,
            'party_size': 1,
            'party_description': '1 sinh viên',
            'place_id': museumId,
            'place_name': 'Bảo tàng Đà Nẵng',
            'time_window_start': '14:00',
            'time_window_end': '16:30',
          },
        });
        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_pr131_6cases',
          'destination': 'Đà Nẵng',
          'totalDays': 1,
          'overview': 'Tham quan Bảo tàng Đà Nẵng.',
          'bestTimeToVisit': '14:00 - 16:00',
          'budgetAnalysis': {
            'estimatedCost': 20000,
            'knownCostTotal': 20000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'currency': 'VND',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Bảo tàng Đà Nẵng',
              'dayCost': 20000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '14:00',
                  'endTime': '16:00',
                  'activity': 'Tham quan Bảo tàng Đà Nẵng',
                  'placeId': museumId,
                  'placeName': 'Bảo tàng Đà Nẵng',
                  'estimatedCost': 20000,
                  'costStatus': 'VERIFIED',
                },
              ],
            },
          ],
        });

        await _pumpChatAndOpenPreview(
          tester,
          prompt: prompt,
          chatResponse: chatResp,
          previewPlan: preview,
          pinnedPlaceId: museumId,
          pinnedPlaceName: 'Bảo tàng Đà Nẵng',
        );

        expect(
          find.textContaining('đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat'),
          findsOneWidget,
        );
        final diffFinder = find.byKey(const Key('ai_preview_item_time_change_1_1'));
        expect(diffFinder, findsOneWidget);
        final diffText = tester.widget<Text>(diffFinder).data ?? '';
        expect(diffText, contains('Bảo tàng Đà Nẵng'));
        expect(diffText, contains('16:30'));
        expect(diffText, contains('16:00'));
      },
    );

    testWidgets(
      'Ca 4 (Hai chặng đổi thứ tự): Chat gợi ý 1. Bảo tàng (08:30–10:00), 2. Chợ Cồn (10:30–12:00); Xem trước đảo 1. Chợ Cồn (10:30–12:00), 2. Bảo tàng (14:00–15:30) -> ghép theo đúng địa điểm, không ghép nhầm theo thứ tự',
      (tester) async {
        const prompt =
            'Mình là 1 sinh viên, hôm nay muốn ghé Bảo tàng Đà Nẵng và Chợ Cồn.';
        final chatResp = ChatResponse.fromJson({
          'reply':
              '1. **08:30–10:00** · **Bảo tàng Đà Nẵng** · Vé: **20.000đ**\n'
              '2. **10:30–12:00** · **Chợ Cồn** · Chi phí: **Chưa biết giá**',
          'session_id': 'sess_case4_reorder',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn', 'https://danangfantasticity.com'],
          'can_plan_trip': true,
          'planning_context': {
            'raw_prompt': prompt,
            'party_size': 1,
            'party_description': '1 sinh viên',
            'recommended_place_ids': [museumId, marketId],
          },
        });
        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_pr131_6cases',
          'destination': 'Đà Nẵng',
          'totalDays': 1,
          'overview': 'Đảo thứ tự Chợ Cồn trước, Bảo tàng Đà Nẵng chiều.',
          'bestTimeToVisit': 'Cả ngày',
          'budgetAnalysis': {
            'estimatedCost': 20000,
            'knownCostTotal': 20000,
            'unknownCostItemCount': 1,
            'costStatus': 'PARTIAL_UNKNOWN',
            'currency': 'VND',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Chợ Cồn & Bảo tàng Đà Nẵng',
              'dayCost': 20000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '10:30',
                  'endTime': '12:00',
                  'activity': 'Ăn trưa và dạo Chợ Cồn',
                  'placeId': marketId,
                  'placeName': 'Chợ Cồn',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 2,
                  'startTime': '14:00',
                  'endTime': '15:30',
                  'activity': 'Tham quan Bảo tàng Đà Nẵng',
                  'placeId': museumId,
                  'placeName': 'Bảo tàng Đà Nẵng',
                  'estimatedCost': 20000,
                  'costStatus': 'VERIFIED',
                },
              ],
            },
          ],
        });

        await _pumpChatAndOpenPreview(
          tester,
          prompt: prompt,
          chatResponse: chatResp,
          previewPlan: preview,
        );

        // Chợ Cồn (stop 1 in Preview) kept its exact Chat slot 10:30–12:00 -> NO diff!
        expect(
          find.byKey(const Key('ai_preview_item_time_change_1_1')),
          findsNothing,
        );

        // Bảo tàng Đà Nẵng (stop 2 in Preview) shifted from 08:30–10:00 to 14:00–15:30 -> matched to museum!
        final stop2Diff = find.byKey(const Key('ai_preview_item_time_change_1_2'));
        expect(stop2Diff, findsOneWidget);
        final stop2Text = tester.widget<Text>(stop2Diff).data ?? '';
        expect(stop2Text, contains('Bảo tàng Đà Nẵng'));
        expect(stop2Text, contains('08:30'));
        expect(stop2Text, contains('14:00'));
      },
    );

    testWidgets(
      'Ca 5 (Chat chỉ nêu giờ mở cửa): Chat chỉ có Giờ mở cửa 08:00–17:00 không có giờ lịch gợi ý đáng tin cậy -> chỉ hiện giờ để duyệt, KHÔNG báo cảnh báo đổi giờ',
      (tester) async {
        const prompt = 'Chiều mai hai vợ chồng mình ghé tham quan ở đây một buổi.';
        final chatResp = ChatResponse.fromJson({
          'reply':
              '1. **Giờ mở cửa đã xác minh:** **08:00–17:00 hàng ngày (mở cả 7 ngày/tuần)**.\n'
              '2. **Chi phí vé dự kiến (2 người lớn):** **100.000đ**.\n'
              'Bạn bấm **Lập lịch cho chuyến đi** bên dưới để xem bản Xem trước.',
          'session_id': 'sess_case5_only_opening_hours',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn'],
          'can_plan_trip': true,
          'planning_context': {
            'raw_prompt': prompt,
            'party_size': 2,
            'party_description': '2 người lớn',
            'place_id': museumId,
            'place_name': 'Bảo tàng Đà Nẵng',
            'session_scope': 'afternoon',
            'session_label_vi': '1 buổi chiều',
            'time_window_status': 'PROPOSED_PENDING_PREVIEW',
          },
        });
        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_pr131_6cases',
          'destination': 'Đà Nẵng',
          'totalDays': 1,
          'overview': 'Buổi chiều tại Bảo tàng Đà Nẵng.',
          'bestTimeToVisit': '14:00 - 16:30',
          'budgetAnalysis': {
            'estimatedCost': 100000,
            'knownCostTotal': 100000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'currency': 'VND',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Chiều tại Bảo tàng Đà Nẵng',
              'dayCost': 100000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '14:00',
                  'endTime': '16:30',
                  'activity': 'Tham quan Bảo tàng Đà Nẵng',
                  'placeId': museumId,
                  'placeName': 'Bảo tàng Đà Nẵng',
                  'estimatedCost': 100000,
                  'costStatus': 'VERIFIED',
                },
              ],
            },
          ],
        });

        await _pumpChatAndOpenPreview(
          tester,
          prompt: prompt,
          chatResponse: chatResp,
          previewPlan: preview,
          pinnedPlaceId: museumId,
          pinnedPlaceName: 'Bảo tàng Đà Nẵng',
        );

        expect(
          find.textContaining('đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat'),
          findsNothing,
        );
        expect(
          find.byKey(const Key('ai_preview_item_time_change_1_1')),
          findsNothing,
        );
        expect(find.textContaining('14:00 - 16:30'), findsWidgets);
      },
    );

    testWidgets(
      'Ca 6 (Câu hỏi dữ kiện không lập lịch): Hỏi giờ mở cửa & giá vé (can_plan_trip: false) -> KHÔNG hiện nút Lập lịch và KHÔNG gắn nhãn giờ gợi ý lập lịch',
      (tester) async {
        final chatResp = ChatResponse.fromJson({
          'reply':
              '**Bảo tàng Đà Nẵng** mở cửa **08:00–17:00 hàng ngày**, giá vé tiêu chuẩn **50.000đ/lượt**, sinh viên **20.000đ/lượt**.',
          'session_id': 'sess_case6_fact_only',
          'retrieval_status': 'ok',
          'sources': ['https://baotangdanang.vn'],
          'can_plan_trip': false,
          'planning_context': null,
        });

        final container = ProviderContainer(
          overrides: [
            chatRepositoryProvider.overrideWithValue(_StubChatRepo(chatResp)),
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
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField),
          'Bảo tàng Đà Nẵng mở cửa mấy giờ và vé bao nhiêu?',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        expect(find.text('Lập lịch cho chuyến đi'), findsNothing);
        expect(
          find.textContaining('Giờ trong Chat là gợi ý ban đầu'),
          findsNothing,
        );
      },
    );
  });
}
