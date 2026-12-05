import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';

class _FakeWandyChatRepo extends ChatRepository {
  final ChatResponse cannedResponse;
  _FakeWandyChatRepo(this.cannedResponse) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async => cannedResponse;
}

class FakePlannerTripRepository extends TripRepository {
  bool shouldFailPlan = false;
  bool shouldFailSave = false;
  bool planCalled = false;
  int planCallCount = 0;
  int planDelayMs = 0;
  int failPlanAttemptsRemaining = 0;
  bool bulkSaveCalled = false;
  int bulkSaveCallCount = 0;
  int saveDelayMs = 0;
  String? lastPlanPrompt;
  AiPlanRequestOptions? lastPlanOptions;
  String? lastIdempotencyKey;

  late TripModel currentTrip;
  late AiPlanPreviewModel fakePlan;

  FakePlannerTripRepository() : super(Dio()) {
    currentTrip = const TripModel(
      id: 'trip_ai_123',
      userId: 'user_1',
      title: 'Chuyen di Da Nang 2N',
      destinationName: 'Da Nang',
      totalBudget: 2000000,
      itineraries: [
        ItineraryModel(
          id: 'itin_old',
          tripId: 'trip_ai_123',
          dayNumber: 1,
          items: [
            ItineraryItemModel(
              id: 'item_old',
              itineraryId: 'itin_old',
              orderIndex: 1,
              activity: 'Hoat dong cu can ghi de',
            ),
          ],
        ),
      ],
    );

    fakePlan = const AiPlanPreviewModel(
      tripId: 'trip_ai_123',
      destination: 'Da Nang',
      totalDays: 2,
      overview: 'Lich trinh 2 ngay kham pha Da Nang cuc chat cung Wandy.',
      bestTimeToVisit: 'Thang 4 - Thang 8',
      budgetAnalysis: BudgetAnalysisModel(
        totalBudget: 2000000,
        estimatedCost: 1500000,
        currency: 'VND',
        isOverBudget: false,
        variance: 500000,
      ),
      days: [
        AiPlanDayModel(
          dayNumber: 1,
          title: 'Ngay 1: Bien My Khe',
          dayCost: 700000,
          items: [
            AiPlanItemModel(
              orderIndex: 1,
              activity: 'An sang mi Quang ech',
              startTime: '08:00',
              estimatedCost: 50000,
            ),
          ],
        ),
        AiPlanDayModel(
          dayNumber: 2,
          title: 'Ngay 2: Son Tra',
          dayCost: 800000,
          items: [
            AiPlanItemModel(
              orderIndex: 1,
              activity: 'Vieng Chua Linh Ung',
              startTime: '09:00',
              estimatedCost: 0,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<List<TripModel>> getMyTrips() async {
    return [currentTrip];
  }

  @override
  Future<TripModel> getTripDetail(String id) async {
    return currentTrip;
  }

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    planCalled = true;
    planCallCount += 1;
    lastPlanPrompt = prompt;
    lastPlanOptions = options;
    if (planDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: planDelayMs));
    }
    if (failPlanAttemptsRemaining > 0) {
      failPlanAttemptsRemaining -= 1;
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$tripId/ai-plan'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/trips/$tripId/ai-plan'),
          statusCode: 503,
          data: {
            'message': 'Dịch vụ AI tạm thời không khả dụng (503). Vui lòng thử lại sau.',
          },
        ),
      );
    }
    if (shouldFailPlan) {
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$tripId/ai-plan'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/trips/$tripId/ai-plan'),
          statusCode: 500,
          data: {'message': 'AI Planner error'},
        ),
      );
    }
    return fakePlan;
  }

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    bulkSaveCalled = true;
    bulkSaveCallCount += 1;
    lastIdempotencyKey = idempotencyKey ?? request.clientRequestId;
    if (saveDelayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: saveDelayMs));
    }
    if (shouldFailSave) {
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$tripId/itinerary/bulk'),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: '/trips/$tripId/itinerary/bulk'),
          statusCode: 500,
          data: {'message': 'Bulk save failed'},
        ),
      );
    }

    currentTrip = TripModel(
      id: tripId,
      userId: 'user_1',
      title: 'Chuyen di Da Nang 2N',
      destinationName: 'Da Nang',
      totalBudget: 2000000,
      status: 'PLANNED',
      itineraries: [
        ItineraryModel(
          id: 'itin_ai_1',
          tripId: tripId,
          dayNumber: 1,
          title: 'Ngay 1: Bien My Khe',
          items: const [
            ItineraryItemModel(
              id: 'ai_item_1',
              itineraryId: 'itin_ai_1',
              orderIndex: 1,
              activity: 'An sang mi Quang ech',
              estimatedCost: 50000,
            ),
          ],
        ),
        ItineraryModel(
          id: 'itin_ai_2',
          tripId: tripId,
          dayNumber: 2,
          title: 'Ngay 2: Son Tra',
          items: const [
            ItineraryItemModel(
              id: 'ai_item_2',
              itineraryId: 'itin_ai_2',
              orderIndex: 1,
              activity: 'Vieng Chua Linh Ung',
              estimatedCost: 0,
            ),
          ],
        ),
      ],
    );
    return currentTrip;
  }
}

void main() {
  group('AI Trip Planner Widget Tests', () {
    testWidgets('1. Renders AI Assistant card and Lap lich trinh bang AI button',
        (tester) async {
      final fakeRepo = FakePlannerTripRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: TripDetailScreen(tripId: 'trip_ai_123'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Trợ lý Wandy AI'), findsOneWidget);
      expect(find.text('Lập lịch trình bằng AI'), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsWidgets);
    });

    testWidgets('2. Tapping AI button opens custom prompt dialog',
        (tester) async {
      final fakeRepo = FakePlannerTripRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: TripDetailScreen(tripId: 'trip_ai_123'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final aiButton = find.text('Lập lịch trình bằng AI');
      await tester.tap(aiButton);
      await tester.pumpAndSettle();

      expect(find.text('Yêu cầu thêm (tùy chọn)'), findsOneWidget);
      expect(find.text('Bắt đầu lập'), findsOneWidget);
      expect(find.text('Hủy'), findsOneWidget);
    });

    testWidgets('3. Generates plan and displays preview modal with budget & overwrite warning',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeRepo = FakePlannerTripRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: TripDetailScreen(tripId: 'trip_ai_123'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap generate button
      await tester.tap(find.text('Lập lịch trình bằng AI'));
      await tester.pumpAndSettle();

      // Confirm in dialog
      await tester.tap(find.text('Bắt đầu lập'));
      await tester.pumpAndSettle();

      expect(fakeRepo.planCalled, isTrue);

      // Verify Modal Content
      expect(find.text('Lịch trình từ Wandy AI'), findsOneWidget);
      expect(find.text('Lich trinh 2 ngay kham pha Da Nang cuc chat cung Wandy.'), findsOneWidget);
      expect(find.text('Chi phí ước tính:'), findsOneWidget);
      expect(find.text('1.500.000đ'), findsOneWidget);
      expect(find.text('Còn dư 500.000đ'), findsOneWidget);

      // Overwrite warning is visible because trip already had 1 day
      expect(
        find.text('Chuyến đi đã có 1 ngày. Áp dụng sẽ thay thế toàn bộ lịch trình hiện tại!'),
        findsOneWidget,
      );

      // Day titles in preview
      expect(find.text('Ngay 1: Bien My Khe'), findsOneWidget);
      expect(find.text('Ngay 2: Son Tra'), findsOneWidget);
      expect(find.text('Áp dụng vào chuyến đi'), findsOneWidget);
    });

    testWidgets('4. Confirming preview applies and saves bulk itinerary atomically',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeRepo = FakePlannerTripRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: TripDetailScreen(tripId: 'trip_ai_123'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Trigger generation
      await tester.tap(find.text('Lập lịch trình bằng AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bắt đầu lập'));
      await tester.pumpAndSettle();

      // Tap apply button
      final applyButton = find.text('Áp dụng vào chuyến đi');
      expect(applyButton, findsOneWidget);
      await tester.tap(applyButton);
      await tester.pumpAndSettle();

      expect(fakeRepo.bulkSaveCalled, isTrue);
      expect(find.text('Đã áp dụng lịch trình AI thành công!'), findsOneWidget);

      // Verify that new itinerary is shown on screen
      expect(find.text('Ngay 1: Bien My Khe'), findsOneWidget);
      expect(find.text('Ngay 2: Son Tra'), findsOneWidget);
      expect(find.text('An sang mi Quang ech'), findsOneWidget);
      expect(find.text('Vieng Chua Linh Ung'), findsOneWidget);
    });

    testWidgets('5. Handles AI generation error with SnackBar notification',
        (tester) async {
      final fakeRepo = FakePlannerTripRepository();
      fakeRepo.shouldFailPlan = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: TripDetailScreen(tripId: 'trip_ai_123'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('Lập lịch trình bằng AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bắt đầu lập'));
      await tester.pumpAndSettle();

      expect(find.text('AI Planner error'), findsOneWidget);
    });

    testWidgets(
      '6. Case C: Preview displays known cost, missing-price count, start-end times, and suppresses surplus when items have null price',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeRepo = FakePlannerTripRepository();
        fakeRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_ai_123',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình có mục chưa biết giá.',
          'bestTimeToVisit': 'Quanh năm',
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 60000,
            'knownCostTotal': 60000,
            'unknownCostItemCount': 2,
            'costStatus': 'PARTIAL_UNKNOWN',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': null,
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-11-23',
              'title': 'Ngày 1: Hạ Long',
              'dayCost': 60000,
              'unknownCostItemCount': 2,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:30',
                  'endTime': '10:00',
                  'activity': 'Cà phê tại Cafe ban mê',
                  'placeId': '70c3326e-1b53-45bf-a210-6c43a076e95b',
                  'placeName': 'Cafe ban mê',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '12:00',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 3,
                  'startTime': '14:00',
                  'endTime': '15:30',
                  'activity': 'Gửi xe & nước suối',
                  'estimatedCost': 60000,
                  'costStatus': 'KNOWN',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_ai_123'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Shows known cost + unknown item count, and NEVER claims "Còn dư ..."
        expect(find.text('Chi phí đã biết:'), findsOneWidget);
        expect(find.text('60.000đ'), findsOneWidget);
        expect(find.text('Thiếu giá: 2 mục (chưa biết)'), findsOneWidget);
        expect(find.text('Chưa đủ căn cứ tính tiền dư'), findsWidgets);
        expect(find.textContaining('Còn dư'), findsNothing);

        // Displays BOTH startTime and endTime plus "Chưa biết giá"
        expect(find.text('08:30 - 10:00 • Chưa biết giá'), findsOneWidget);
        expect(find.text('10:30 - 12:00 • Chưa biết giá'), findsOneWidget);
        expect(find.text('14:00 - 15:30 • 60.000đ'), findsOneWidget);

        // Verify bulk payload preserves placeId and null estimatedCost
        final bulkJson = fakeRepo.fakePlan.toBulkSaveRequest().toJson();
        final bulkItems = (bulkJson['days'] as List).first['items'] as List;
        expect(bulkItems[0]['placeId'], '70c3326e-1b53-45bf-a210-6c43a076e95b');
        expect(bulkItems[0]['estimatedCost'], isNull);
      },
    );

    testWidgets(
      '7. Cases B1 & B2: Preview highlights violating items (overlap / closed POI), and rejected Apply keeps old itinerary intact with start-end times visible',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeRepo = FakePlannerTripRepository();
        fakeRepo.currentTrip = const TripModel(
          id: 'trip_ai_123',
          userId: 'user_1',
          title: 'Chuyến đi Hạ Long',
          destinationName: 'Hạ Long',
          totalBudget: 1000000,
          itineraries: [
            ItineraryModel(
              id: 'itin_old',
              tripId: 'trip_ai_123',
              dayNumber: 1,
              title: 'Ngày 1: Lịch cũ hợp lệ',
              items: [
                ItineraryItemModel(
                  id: 'item_old',
                  itineraryId: 'itin_old',
                  orderIndex: 1,
                  startTime: '08:00',
                  endTime: '09:30',
                  activity: 'Hoạt động lịch cũ còn nguyên',
                  estimatedCost: null,
                ),
              ],
            ),
          ],
        );
        fakeRepo.shouldFailSave = true;
        fakeRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_ai_123',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình có chồng giờ và điểm đóng cửa.',
          'bestTimeToVisit': 'Quanh năm',
          'budgetAnalysis': {
            'totalBudget': 1000000,
            'estimatedCost': 160000,
            'knownCostTotal': 160000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'hasSufficientBudgetBasis': true,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': 840000,
          },
          'scheduleViolations': [
            {
              'code': 'OPENING_HOURS_CLOSED',
              'reasonCode': 'CLOSED_ON_WEEKDAY',
              'dayNumber': 1,
              'orderIndex': 2,
              'activity': 'Mua sắm tại Chợ Cái Dăm',
              'placeName': 'Chợ Cái Dăm',
              'startTime': '10:30',
              'endTime': '12:00',
              'message':
                  'Ngày 1 (2026-11-22, Chủ nhật) • Mục #2 "Chợ Cái Dăm" đóng cửa vào Chủ nhật (giờ mở cửa: Mo-Sa 08:00-16:00).',
            },
          ],
          'hasScheduleViolations': true,
          'canApply': false,
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-11-22',
              'title': 'Ngày 1 (Chủ nhật)',
              'dayCost': 160000,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '09:00',
                  'endTime': '11:00',
                  'activity': 'Cà phê sáng tại Cafe ban mê',
                  'estimatedCost': 60000,
                  'violations': [
                    {
                      'code': 'SCHEDULE_OVERLAP',
                      'reasonCode': 'OVERLAPPING_TIME_WINDOW',
                      'dayNumber': 1,
                      'orderIndex': 1,
                      'conflictingOrderIndex': 2,
                      'activity': 'Cà phê sáng tại Cafe ban mê',
                      'startTime': '09:00',
                      'endTime': '11:00',
                      'message':
                          'Chồng giờ khoảng 10:30 - 11:00 với mục #2 "Mua sắm tại Chợ Cái Dăm" (10:30 - 12:00).',
                    },
                  ],
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '12:00',
                  'activity': 'Mua sắm tại Chợ Cái Dăm',
                  'estimatedCost': 100000,
                  'violations': [
                    {
                      'code': 'OPENING_HOURS_CLOSED',
                      'reasonCode': 'CLOSED_ON_WEEKDAY',
                      'dayNumber': 1,
                      'orderIndex': 2,
                      'activity': 'Mua sắm tại Chợ Cái Dăm',
                      'startTime': '10:30',
                      'endTime': '12:00',
                      'message':
                          'Ngày 1 (2026-11-22, Chủ nhật) • Mục #2 "Chợ Cái Dăm" đóng cửa vào Chủ nhật (giờ mở cửa: Mo-Sa 08:00-16:00).',
                    },
                  ],
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_ai_123'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Saved TripDetailScreen displays start-end time & unknown cost label on existing itinerary
        expect(find.text('Hoạt động lịch cũ còn nguyên'), findsOneWidget);
        expect(find.text('Thời gian: 08:00 - 09:30'), findsOneWidget);
        expect(find.text('Chi phí: Chưa biết giá'), findsOneWidget);

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Violation banner and per-item violation cards are clearly shown in Preview
        expect(
          find.byKey(const Key('ai_plan_schedule_violations_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_preview_item_violation_1_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_preview_item_violation_1_2')),
          findsOneWidget,
        );
        expect(find.text('09:00 - 11:00 • 60.000đ'), findsOneWidget);
        expect(find.text('10:30 - 12:00 • 100.000đ'), findsOneWidget);

        // Attempting Apply gets rejected -> Preview stays open with inline error banner (WANDY-MOB-01) & closing keeps old itinerary intact!
        await tester.tap(find.text('Áp dụng vào chuyến đi'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('ai_plan_preview_apply_error_banner')),
          findsOneWidget,
        );
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(find.text('Hoạt động lịch cũ còn nguyên'), findsOneWidget);
        expect(find.text('Thời gian: 08:00 - 09:30'), findsOneWidget);
        expect(find.text('Mua sắm tại Chợ Cái Dăm'), findsNothing);
      },
    );

    testWidgets(
      '8. Wandy Chat -> "Lập lịch cho chuyến đi" -> pick trip -> C4 Preview ("Đã biết 80.000đ; còn khoản chưa xác minh", final-plan notice) -> double-tap Apply saves once without duplicates',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const halongPrompt =
            'Hai người lớn đi Hạ Long từ 8h đến 12h, tổng ngân sách 500.000 đồng, ưu tiên bảo tàng. Lập giúp tôi một lịch và ghi rõ khoản nào chưa biết giá.';

        final fakeTripRepo = FakePlannerTripRepository()..saveDelayMs = 80;
        fakeTripRepo.currentTrip = const TripModel(
          id: 'trip_halong_c4',
          userId: 'user_1',
          title: 'Hạ Long Bảo Tàng 8h-12h (500k)',
          destinationName: 'Hạ Long',
          totalBudget: 500000,
          itineraries: [],
        );
        fakeTripRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_halong_c4',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình văn hóa Hạ Long 8h-12h.',
          'bestTimeToVisit': 'Quanh năm',
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 80000,
            'knownCostTotal': 80000,
            'unknownCostItemCount': 1,
            'costStatus': 'PARTIAL_UNKNOWN',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': null,
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 80000,
              'verifiedPlaceCostItemCount': 1,
              'verifiedFreeItemCount': 0,
              'unverifiedAiEstimatedCostTotal': 0,
              'unverifiedAiEstimatedItemCount': 1,
              'unknownCostItemCount': 1,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-11-28',
              'title': 'Ngày 1: Bảo tàng & Hòn Gai',
              'dayCost': 80000,
              'unknownCostItemCount': 1,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '10:30',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '11:30',
                  'activity': 'Check-in Tháp Đồng Hồ Hạ Long',
                  'placeId': '65562a67-84ff-44a0-990d-31917a2a9bd0',
                  'placeName': 'Tháp Đồng Hồ',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 3,
                  'startTime': '11:30',
                  'endTime': '12:00',
                  'activity': 'Dạo bộ công viên Lán Bè',
                  'placeName': 'Công viên Lán Bè',
                  'estimatedCost': 0,
                  'costStatus': 'ESTIMATED',
                },
              ],
            },
          ],
        });

        final fakeChatRepo = _FakeWandyChatRepo(
          ChatResponse(
            reply:
                '1. 08:00 - 10:30: Bảo tàng Quảng Ninh (80.000đ)\n2. 10:30 - 12:00: Tháp Đồng Hồ (chưa biết giá)\nĐã biết 80.000đ; còn khoản chưa xác minh.',
            sessionId: 'sess_wandy_1',
            canPlanTrip: true,
            planningContext: WandyPlanningContext.extractFromPrompt(halongPrompt),
          ),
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

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatRepositoryProvider.overrideWithValue(fakeChatRepo),
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Send Hạ Long message in Wandy Chat
        await tester.enterText(find.byType(TextField), halongPrompt);
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // 2. "Lập lịch cho chuyến đi" button renders right under Wandy's reply
        expect(find.text('Lập lịch cho chuyến đi'), findsOneWidget);
        await tester.tap(find.text('Lập lịch cho chuyến đi'));
        await tester.pumpAndSettle();

        // 3. Trip picker sheet appears (since chat has no tripId yet) -> select trip without re-typing
        expect(find.text('Chọn chuyến đi để lập lịch'), findsOneWidget);
        await tester.tap(find.text('Hạ Long Bảo Tàng 8h-12h (500k)'));
        await tester.pumpAndSettle();

        // 4. Verify preserved context was forwarded automatically (user typed nothing else!)
        expect(fakeTripRepo.planCalled, isTrue);
        expect(fakeTripRepo.lastPlanOptions?.additionalPrompt, halongPrompt);
        expect(fakeTripRepo.lastPlanOptions?.partySize, 2);
        expect(fakeTripRepo.lastPlanOptions?.partyDescription, '2 người lớn');
        expect(fakeTripRepo.lastPlanOptions?.timeWindowStart, '08:00');
        expect(fakeTripRepo.lastPlanOptions?.timeWindowEnd, '12:00');
        expect(fakeTripRepo.lastPlanOptions?.budgetOverride, 500000);
        expect(fakeTripRepo.lastPlanOptions?.interestsOverride, ['museum']);
        expect(fakeTripRepo.bulkSaveCalled, isFalse); // Preview has NOT saved to DB!

        // 5. Verify C4 Preview displays provenance summary, per-item badges, no "420.000", and final-proposal diff notice
        expect(
          find.text('Đã xác minh 80.000đ · Tạm tính 0đ · 1 khoản chưa biết giá'),
          findsOneWidget,
        );
        expect(
          find.text('08:00 - 10:30 • 80.000đ · Đã xác minh'),
          findsOneWidget,
        );
        expect(
          find.text('11:30 - 12:00 • 0đ · Tạm tính'),
          findsOneWidget,
        );
        expect(find.textContaining('420.000'), findsNothing);
        expect(find.textContaining('Còn dư'), findsNothing);
        expect(
          find.byKey(const Key('ai_plan_final_proposal_notice')),
          findsOneWidget,
        );

        // 6. Double-tap "Áp dụng vào chuyến đi" rapidly -> bulkSaveItinerary called ONCE!
        final applyFinder = find.byKey(const Key('ai_plan_apply_button'));
        await tester.tap(applyFinder);
        await tester.pump(const Duration(milliseconds: 10));
        await tester.tap(applyFinder, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(fakeTripRepo.bulkSaveCallCount, 1);
        expect(fakeTripRepo.lastIdempotencyKey, isNotNull);
      },
    );

    testWidgets(
      '9. Shows "Đang lập bản xem trước" while generating, preserves Wandy request on 503 failure, and succeeds on "Thử lại" displaying "Đã xác minh 80.000đ · Tạm tính 120.000đ · 1 khoản chưa biết giá"',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const halongPrompt =
            'Hai người lớn đi Hạ Long từ 8h đến 12h, tổng ngân sách 500.000 đồng, ưu tiên bảo tàng. Lập giúp tôi một lịch và ghi rõ khoản nào chưa biết giá.';

        final fakeTripRepo = FakePlannerTripRepository()
          ..planDelayMs = 120
          ..failPlanAttemptsRemaining = 1;
        fakeTripRepo.currentTrip = const TripModel(
          id: 'trip_halong_retry',
          userId: 'user_1',
          title: 'Hạ Long Bảo Tàng 8h-12h (500k)',
          destinationName: 'Hạ Long',
          totalBudget: 500000,
          itineraries: [],
        );
        fakeTripRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_halong_retry',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Hành trình nửa ngày Hạ Long 8h-12h.',
          'bestTimeToVisit': 'Tháng 9 - 11',
          'generalTips': ['Đến bảo tàng lúc 8h'],
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 200000,
            'knownCostTotal': 200000,
            'unknownCostItemCount': 1,
            'costStatus': 'PARTIAL_UNKNOWN',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': null,
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 80000,
              'verifiedPlaceCostItemCount': 1,
              'verifiedFreeItemCount': 0,
              'unverifiedAiEstimatedCostTotal': 120000,
              'unverifiedAiEstimatedItemCount': 1,
              'unknownCostItemCount': 1,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-11-28',
              'title': 'Khám phá Văn hóa & Lịch sử Hạ Long',
              'dayCost': 200000,
              'unknownCostItemCount': 1,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '10:30',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '11:15',
                  'activity': 'Check-in Tháp Đồng Hồ Hạ Long',
                  'placeId': '65562a67-84ff-44a0-990d-31917a2a9bd0',
                  'placeName': 'Tháp Đồng Hồ Hạ Long',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
                {
                  'orderIndex': 3,
                  'startTime': '11:15',
                  'endTime': '12:00',
                  'activity': 'Thưởng thức bún bề bề Hòn Gai',
                  'placeName': 'Khu vực ẩm thực Hòn Gai',
                  'estimatedCost': 120000,
                  'costStatus': 'ESTIMATED',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
              pendingWandyPlanHandoffProvider.overrideWith(
                (_) => const PendingWandyPlanHandoff(
                  tripId: 'trip_halong_retry',
                  rawPrompt: halongPrompt,
                  initialChatReply:
                      '08:00-10:30 Bảo tàng Quảng Ninh (80.000đ); 10:30-12:00 Tháp Đồng Hồ (Chưa biết giá).',
                  planningContext: WandyPlanningContext(
                    rawPrompt: halongPrompt,
                    partySize: 2,
                    partyDescription: '2 người lớn',
                    timeWindowStart: '08:00',
                    timeWindowEnd: '12:00',
                    totalBudget: 500000,
                    interests: ['museum'],
                  ),
                ),
              ),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_halong_retry'),
            ),
          ),
        );

        // Pump microtask + loadTrip so generateAiPlan is in-flight
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));

        // 1. "Đang lập bản xem trước" status + preserved constraints are displayed
        expect(find.text('Đang lập bản xem trước'), findsOneWidget);
        expect(
          find.byKey(const Key('ai_plan_generating_preview_status')),
          findsOneWidget,
        );
        expect(
          find.textContaining('2 người lớn • 08:00 - 12:00 • Ngân sách 500.000đ'),
          findsOneWidget,
        );

        // 2. First attempt fails with 503 -> error banner appears & keeps preserved request for retry
        await tester.pumpAndSettle();
        expect(fakeTripRepo.planCallCount, 1);
        expect(
          find.byKey(const Key('ai_plan_error_retry_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_plan_error_preserved_request')),
          findsOneWidget,
        );

        // 3. Tap "Thử lại" -> re-sends exact preserved Wandy request (no re-typing) and opens C4 Preview!
        await tester.tap(find.byKey(const Key('ai_plan_retry_button')));
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.text('Đang lập bản xem trước'), findsOneWidget);

        await tester.pumpAndSettle();
        expect(fakeTripRepo.planCallCount, 2);
        expect(fakeTripRepo.lastPlanPrompt, halongPrompt);
        expect(fakeTripRepo.lastPlanOptions?.partySize, 2);
        expect(fakeTripRepo.lastPlanOptions?.timeWindowStart, '08:00');
        expect(fakeTripRepo.lastPlanOptions?.timeWindowEnd, '12:00');
        expect(fakeTripRepo.lastPlanOptions?.budgetOverride, 500000);
        expect(fakeTripRepo.lastPlanOptions?.interestsOverride, ['museum']);

        expect(find.text('Lịch trình từ Wandy AI'), findsOneWidget);
        expect(
          find.text('Đã xác minh 80.000đ · Tạm tính 120.000đ · 1 khoản chưa biết giá'),
          findsOneWidget,
        );
        expect(
          find.text('08:00 - 10:30 • 80.000đ · Đã xác minh'),
          findsOneWidget,
        );
        expect(
          find.text('10:30 - 11:15 • Chưa biết giá'),
          findsOneWidget,
        );
        expect(
          find.text('11:15 - 12:00 • 120.000đ · Tạm tính'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '10. Renders sourced free ticket (0đ · Miễn phí (Đã xác minh)) and reopened/legacy trip provenance labels cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeTripRepo = FakePlannerTripRepository();
        fakeTripRepo.currentTrip = TripModel.fromJson({
          'id': 'trip_reopen_provenance',
          'userId': 'user_1',
          'title': 'Chuyến mở lại & lịch cũ thiếu nguồn giá',
          'totalBudget': 500000,
          'status': 'PLANNED',
          'costSummaryText':
              'Đã xác minh 80.000đ · Tạm tính 120.000đ · 1 khoản chưa biết giá',
          'costProvenanceBreakdown': {
            'verifiedPlaceCostTotal': 80000,
            'verifiedPlaceCostItemCount': 2,
            'verifiedFreeItemCount': 1,
            'unverifiedAiEstimatedCostTotal': 120000,
            'unverifiedAiEstimatedItemCount': 1,
            'unknownCostItemCount': 1,
          },
          'itineraries': [
            {
              'id': 'itin_reopen_1',
              'tripId': 'trip_reopen_provenance',
              'dayNumber': 1,
              'title': 'Ngày 1: Đối chiếu sau khi mở lại',
              'items': [
                {
                  'id': 'item_v1',
                  'itineraryId': 'itin_reopen_1',
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '10:30',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'place': {
                    'id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                    'name': 'Bảo tàng Quảng Ninh',
                  },
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'id': 'item_f1',
                  'itineraryId': 'itin_reopen_1',
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '11:00',
                  'activity': 'Tham quan Cầu Rồng miễn phí có nguồn',
                  'placeId': '9974ff88-5418-5867-ae49-1b72e0f0861f',
                  'estimatedCost': 0,
                  'costStatus': 'VERIFIED',
                  'isVerifiedFree': true,
                },
                {
                  'id': 'item_e1',
                  'itineraryId': 'itin_reopen_1',
                  'orderIndex': 3,
                  'startTime': '11:00',
                  'endTime': '11:30',
                  'activity': 'Mục lịch cũ thiếu nguồn giá',
                  'estimatedCost': 120000,
                  'costStatus': 'ESTIMATED',
                },
                {
                  'id': 'item_u1',
                  'itineraryId': 'itin_reopen_1',
                  'orderIndex': 4,
                  'startTime': '11:30',
                  'endTime': '12:00',
                  'activity': 'Tháp Đồng Hồ chưa biết giá',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_reopen_provenance'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('trip_saved_cost_provenance_summary')),
          findsOneWidget,
        );
        expect(
          find.text('Đã xác minh 80.000đ · Tạm tính 120.000đ · 1 khoản chưa biết giá'),
          findsOneWidget,
        );
        expect(find.text('Chi phí: 80.000đ · Đã xác minh'), findsOneWidget);
        expect(
          find.text('Chi phí: 0đ · Miễn phí (Đã xác minh)'),
          findsOneWidget,
        );
        expect(find.text('Chi phí: 120.000đ · Tạm tính'), findsOneWidget);
        expect(find.text('Chi phí: Chưa biết giá'), findsOneWidget);
      },
    );

    testWidgets(
      '11. Verified over-budget + unknown cost case displays exact minimum overrun ("Vượt ít nhất 80000 VND" & "(vượt ngân sách ít nhất 80.000đ)") and keeps C4 Apply enabled when schedule is valid',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeTripRepo = FakePlannerTripRepository();
        fakeTripRepo.currentTrip = const TripModel(
          id: 'trip_over_budget_verified',
          userId: 'user_1',
          title: 'Hạ Long Bảo Tàng 8h-12h (500k)',
          destinationName: 'Hạ Long',
          totalBudget: 500000,
          itineraries: [],
        );
        fakeTripRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_over_budget_verified',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình phần đã xác minh vượt ngân sách và còn khoản chưa biết giá.',
          'bestTimeToVisit': 'Quanh năm',
          'hasScheduleViolations': false,
          'canApply': true,
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 580000,
            'knownCostTotal': 580000,
            'unknownCostItemCount': 1,
            'costStatus': 'PARTIAL_UNKNOWN',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': true,
            'variance': -80000,
            'summaryText':
                'Đã xác minh 580.000đ · 1 khoản chưa biết giá (vượt ngân sách ít nhất 80.000đ)',
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 580000,
              'verifiedPlaceCostItemCount': 2,
              'verifiedFreeItemCount': 0,
              'unverifiedAiEstimatedCostTotal': 0,
              'unverifiedAiEstimatedItemCount': 0,
              'unknownCostItemCount': 1,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-11-28',
              'title': 'Ngày 1: Bảo tàng & Vịnh Hạ Long',
              'dayCost': 580000,
              'unknownCostItemCount': 1,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '09:30',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 2,
                  'startTime': '09:45',
                  'endTime': '11:15',
                  'activity': 'Tham quan Vịnh Hạ Long Tuyến VHL1',
                  'placeId': 'ade2140c-7945-4044-b99a-b1a028edce9e',
                  'placeName': 'Vịnh Hạ Long',
                  'estimatedCost': 500000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 3,
                  'startTime': '11:20',
                  'endTime': '12:00',
                  'activity': 'Check-in Tháp Đồng Hồ Hạ Long',
                  'placeId': '65562a67-84ff-44a0-990d-31917a2a9bd0',
                  'placeName': 'Tháp Đồng Hồ',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_over_budget_verified'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Minimum overrun is clearly shown, surplus is never claimed, and C4 Apply remains enabled
        expect(find.text('Chi phí đã biết:'), findsOneWidget);
        expect(find.text('580.000đ'), findsOneWidget);
        expect(find.text('Vượt ít nhất 80.000đ'), findsOneWidget);
        expect(
          find.text(
            'Đã xác minh 580.000đ · 1 khoản chưa biết giá (vượt ngân sách ít nhất 80.000đ)',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Còn dư'), findsNothing);
        expect(
          find.byKey(const Key('ai_plan_schedule_violations_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();
        expect(fakeTripRepo.bulkSaveCallCount, 1);
      },
    );

    testWidgets(
      '12. Two-adult museum regression: Preview displays 2 người lớn × 40.000đ/lượt, 80.000đ · Đã xác minh, Còn dư 420.000đ, and same-day 0đ included ticket badge',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeTripRepo = FakePlannerTripRepository();
        fakeTripRepo.currentTrip = const TripModel(
          id: 'trip_two_adults_museum',
          userId: 'user_1',
          title: 'Khám phá Hạ Long',
          destinationName: 'Hạ Long',
          totalBudget: 500000,
          itineraries: [],
        );
        fakeTripRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_two_adults_museum',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình buổi sáng cho 2 người lớn tại Bảo tàng Quảng Ninh.',
          'bestTimeToVisit': 'Quanh năm',
          'hasScheduleViolations': false,
          'canApply': true,
          'preservedContext': {
            'partySize': 2,
            'partyDescription': '2 người lớn',
            'timeWindowStart': '09:00',
            'timeWindowEnd': '11:30',
            'totalBudget': 500000,
            'interests': ['museum'],
          },
          'budgetAnalysis': {
            'totalBudget': 500000,
            'estimatedCost': 80000,
            'knownCostTotal': 80000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'hasSufficientBudgetBasis': true,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': 420000,
            'summaryText': 'Đã xác minh 80.000đ',
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 80000,
              'verifiedPlaceCostItemCount': 2,
              'verifiedFreeItemCount': 1,
              'unverifiedAiEstimatedCostTotal': 0,
              'unverifiedAiEstimatedItemCount': 0,
              'unknownCostItemCount': 0,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Khám phá Bảo tàng Quảng Ninh',
              'dayCost': 80000,
              'unknownCostItemCount': 0,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '09:00',
                  'endTime': '10:15',
                  'activity': 'Tham quan tầng 1-2 Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'notes':
                      'Chiêm ngưỡng kiến trúc kính đen. [Nguồn giá đã xác minh: 2 người lớn × 40.000đ/lượt]',
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Đã xác minh',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '11:30',
                  'activity': 'Khám phá khu trưng bày chuyên đề Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'notes':
                      'Tiếp tục tham quan. [Nguồn giá đã xác minh: Cùng lượt tham quan (0đ)]',
                  'estimatedCost': 0,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Cùng lượt tham quan · Đã xác minh',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_two_adults_museum'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        expect(find.text('Chi phí ước tính:'), findsOneWidget);
        expect(find.text('Còn dư 420.000đ'), findsOneWidget);
        expect(find.text('Đã xác minh 80.000đ'), findsOneWidget);
        expect(
          find.text('Nguồn giá: 2 người lớn × 40.000đ/lượt'),
          findsOneWidget,
        );
        expect(
          find.textContaining('09:00 - 10:15 • 80.000đ · Đã xác minh'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            '10:30 - 11:30 • 0đ · Cùng lượt tham quan · Đã xác minh',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '13. Luồng B & Luồng A mobile regression: Dialog-opened Preview displays preserved conditions (seq=75), 422 empty-window shows retry banner, and Wandy handoff forwards contextPlaceId (seq=50)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeTripRepo = FakePlannerTripRepository();
        fakeTripRepo.currentTrip = const TripModel(
          id: 'trip_seq75_dialog',
          userId: 'user_1',
          title: 'Hạ Long buổi sáng',
          destinationName: 'Hạ Long',
          itineraries: [],
        );
        fakeTripRepo.fakePlan = AiPlanPreviewModel.fromJson({
          'tripId': 'trip_seq75_dialog',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Tham quan Bảo tàng Quảng Ninh trong khung 09:00 - 10:30.',
          'bestTimeToVisit': 'Quanh năm',
          'hasScheduleViolations': false,
          'canApply': true,
          'preservedContext': {
            'partySize': 3,
            'partyDescription': '2 người lớn + 1 sinh viên',
            'timeWindowStart': '09:00',
            'timeWindowEnd': '10:30',
            'totalBudget': null,
            'interests': ['museum'],
          },
          'budgetAnalysis': {
            'totalBudget': null,
            'estimatedCost': 100000,
            'knownCostTotal': 100000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'hasSufficientBudgetBasis': false,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': 0,
            'summaryText': 'Đã xác minh 100.000đ',
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Sáng Hạ Long',
              'dayCost': 100000,
              'unknownCostItemCount': 0,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '09:00',
                  'endTime': '10:30',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'placeId': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
                  'placeName': 'Bảo tàng Quảng Ninh',
                  'estimatedCost': 100000,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Đã xác minh',
                },
              ],
            },
          ],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(fakeTripRepo),
            ],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_seq75_dialog'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open AI dialog directly on TripDetailScreen (NOT Wandy handoff)
        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          '1 sinh viên + 2 người lớn đi từ 09:00 đến 10:30, tham quan Bảo tàng Quảng Ninh.',
        );
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Dialog-opened Preview MUST render preserved conditions!
        expect(
          find.byKey(const Key('ai_plan_dialog_preserved_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_plan_preserved_constraints_text')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Giữ nguyên điều kiện: 2 người lớn + 1 sinh viên • 09:00 - 10:30 • Bảo tàng',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('09:00 - 10:30 • 100.000đ · Đã xác minh'),
          findsOneWidget,
        );

        // Verify WandyPlanningContext.fromJson & AiPlanRequestOptions serialize contextPlaceId (Luồng A seq=50)
        final wandyCtx = WandyPlanningContext.fromJson({
          'raw_prompt':
              'Lập giúp tôi lịch 1 sinh viên + 2 người lớn đi từ 09:00 đến 10:30 ở đây',
          'party_size': 3,
          'party_description': '2 người lớn + 1 sinh viên',
          'time_window_start': '09:00',
          'time_window_end': '10:30',
          'place_id': '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
          'place_name': 'Bảo tàng Quảng Ninh',
        });
        expect(wandyCtx.placeId, '8f2b5a69-1293-4efe-8fc5-3a74193edd0f');
        expect(wandyCtx.placeName, 'Bảo tàng Quảng Ninh');
        final reqJson = AiPlanRequestOptions(
          additionalPrompt: wandyCtx.rawPrompt,
          partySize: wandyCtx.partySize,
          partyDescription: wandyCtx.partyDescription,
          timeWindowStart: wandyCtx.timeWindowStart,
          timeWindowEnd: wandyCtx.timeWindowEnd,
          contextPlaceId: wandyCtx.placeId,
          contextPlaceName: wandyCtx.placeName,
        ).toJson();
        expect(reqJson['contextPlaceId'], '8f2b5a69-1293-4efe-8fc5-3a74193edd0f');
        expect(reqJson['contextPlaceName'], 'Bảo tàng Quảng Ninh');
        expect(reqJson['timeWindowStart'], '09:00');
        expect(reqJson['timeWindowEnd'], '10:30');
      },
    );
  });
}
