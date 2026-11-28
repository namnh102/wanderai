import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _RegressionTripRepo extends TripRepository {
  TripModel currentTrip;
  AiPlanPreviewModel previewToReturn;
  BulkSaveItineraryRequest? lastBulkRequest;

  _RegressionTripRepo({
    required this.currentTrip,
    required this.previewToReturn,
  }) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => currentTrip;

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async =>
      previewToReturn;

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    lastBulkRequest = request;
    final savedItins = request.days.asMap().entries.map((entry) {
      final idx = entry.key;
      final d = entry.value;
      final rawDate = d['date'] as String?;
      final rawItems = d['items'] as List<dynamic>? ?? const [];
      return ItineraryModel(
        id: 'itin_${idx + 1}',
        tripId: tripId,
        dayNumber: d['dayNumber'] as int,
        date: rawDate != null ? DateTime.tryParse(rawDate) : null,
        title: d['title'] as String?,
        items: rawItems.asMap().entries.map((ie) {
          final im = ie.value as Map<String, dynamic>;
          return ItineraryItemModel(
            id: 'item_${idx + 1}_${ie.key + 1}',
            itineraryId: 'itin_${idx + 1}',
            orderIndex: im['orderIndex'] as int,
            activity: im['activity'] as String,
            startTime: im['startTime'] as String?,
            endTime: im['endTime'] as String?,
            estimatedCost: im['estimatedCost'] as int?,
          );
        }).toList(),
      );
    }).toList();

    currentTrip = TripModel(
      id: currentTrip.id,
      userId: currentTrip.userId,
      title: currentTrip.title,
      destinationId: currentTrip.destinationId,
      destinationName: currentTrip.destinationName,
      startDate: currentTrip.startDate,
      endDate: currentTrip.endDate,
      totalBudget: currentTrip.totalBudget,
      currency: currentTrip.currency,
      status: 'PLANNED',
      itineraries: savedItins,
    );
    return currentTrip;
  }
}

void main() {
  group('AiPlanDayModel.toBulkDayJson & Preview-to-Saved UI consistency', () {
    test('omits non-ISO LLM day labels like "Ngày 1" while preserving YYYY-MM-DD', () {
      const datelessDay = AiPlanDayModel(
        dayNumber: 1,
        date: 'Ngày 1',
        title: 'Dấu ấn Văn hóa bên Vịnh Kỳ quan',
        items: [
          AiPlanItemModel(
            orderIndex: 1,
            activity: 'Tham quan Bảo tàng Quảng Ninh',
            startTime: '09:00',
            endTime: '10:15',
            estimatedCost: 80000,
          ),
        ],
      );
      final datelessJson = datelessDay.toBulkDayJson();
      expect(datelessJson.containsKey('date'), isFalse);

      const datedDay = AiPlanDayModel(
        dayNumber: 1,
        date: '2026-12-10',
        title: 'Khám phá Hạ Long',
      );
      final datedJson = datedDay.toBulkDayJson();
      expect(datedJson['date'], '2026-12-10');
    });

    testWidgets(
      'Regression 1 (Dated trip): preserves exact dates in Preview, bulk payload, and Saved Itinerary UI',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = _RegressionTripRepo(
          currentTrip: TripModel(
            id: 'trip_dated_01',
            userId: 'u1',
            title: 'Chuyến Hạ Long Đã Có Ngày',
            destinationName: 'Hạ Long',
            startDate: DateTime.utc(2026, 12, 10),
            endDate: DateTime.utc(2026, 12, 11),
            totalBudget: 1500000,
          ),
          previewToReturn: const AiPlanPreviewModel(
            tripId: 'trip_dated_01',
            destination: 'Hạ Long',
            totalDays: 2,
            overview: 'Lịch trình 2 ngày đúng ngày đã chọn.',
            bestTimeToVisit: 'Tháng 12',
            budgetAnalysis: BudgetAnalysisModel(
              totalBudget: 1500000,
              estimatedCost: 80000,
              knownCostTotal: 80000,
              unknownCostItemCount: 0,
            ),
            canApply: true,
            days: [
              AiPlanDayModel(
                dayNumber: 1,
                date: '2026-12-10',
                title: 'Khám phá Bảo tàng',
                dayCost: 80000,
                items: [
                  AiPlanItemModel(
                    orderIndex: 1,
                    startTime: '09:00',
                    endTime: '10:30',
                    activity: 'Tham quan Bảo tàng Quảng Ninh',
                    estimatedCost: 80000,
                  ),
                ],
              ),
              AiPlanDayModel(
                dayNumber: 2,
                date: '2026-12-11',
                title: 'Dạo biển Bãi Cháy',
                dayCost: 0,
                items: [
                  AiPlanItemModel(
                    orderIndex: 1,
                    startTime: '08:30',
                    endTime: '10:00',
                    activity: 'Tắm biển Bãi Cháy',
                    estimatedCost: 0,
                  ),
                ],
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [tripRepositoryProvider.overrideWithValue(repo)],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_dated_01'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Preview displays exact dates & normalized "Ngày k: ..." headers
        expect(find.text('Ngày 1: Khám phá Bảo tàng'), findsOneWidget);
        expect(find.byKey(const Key('preview_day_date_1')), findsOneWidget);
        expect(find.text('10/12/2026'), findsOneWidget);
        expect(find.text('Ngày 2: Dạo biển Bãi Cháy'), findsOneWidget);
        expect(find.byKey(const Key('preview_day_date_2')), findsOneWidget);
        expect(find.text('11/12/2026'), findsOneWidget);

        // Apply -> bulk request carries exact ISO dates and Saved Itinerary displays the exact same headers & dates
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(repo.lastBulkRequest!.days[0]['date'], '2026-12-10');
        expect(repo.lastBulkRequest!.days[1]['date'], '2026-12-11');
        expect(find.text('Ngày 1: Khám phá Bảo tàng'), findsOneWidget);
        expect(find.byKey(const Key('saved_day_date_1')), findsOneWidget);
        expect(find.text('10/12/2026'), findsOneWidget);
        expect(find.text('Ngày 2: Dạo biển Bãi Cháy'), findsOneWidget);
        expect(find.byKey(const Key('saved_day_date_2')), findsOneWidget);
        expect(find.text('11/12/2026'), findsOneWidget);
      },
    );

    testWidgets(
      'Regression 2 (Dateless trip): Preview and Saved Itinerary both stay dateless with identical day titles',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = _RegressionTripRepo(
          currentTrip: const TripModel(
            id: 'trip_dateless_01',
            userId: 'u1',
            title: 'Chuyến Hạ Long Chưa Chọn Ngày',
            destinationName: 'Hạ Long',
            startDate: null,
            endDate: null,
          ),
          previewToReturn: const AiPlanPreviewModel(
            tripId: 'trip_dateless_01',
            destination: 'Hạ Long',
            totalDays: 1,
            overview: 'Lịch trình cho chuyến chưa chọn ngày.',
            bestTimeToVisit: 'Quanh năm',
            budgetAnalysis: BudgetAnalysisModel(
              estimatedCost: 80000,
              knownCostTotal: 80000,
              unknownCostItemCount: 1,
            ),
            canApply: true,
            days: [
              AiPlanDayModel(
                dayNumber: 1,
                date: 'Ngày 1',
                title: 'Khám phá Văn hóa và Kiến trúc Hạ Long',
                dayCost: 80000,
                unknownCostItemCount: 1,
                items: [
                  AiPlanItemModel(
                    orderIndex: 1,
                    startTime: '09:00',
                    endTime: '10:15',
                    activity: 'Tham quan Bảo tàng Quảng Ninh',
                    estimatedCost: 80000,
                  ),
                ],
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [tripRepositoryProvider.overrideWithValue(repo)],
            child: const MaterialApp(
              home: TripDetailScreen(tripId: 'trip_dateless_01'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chưa chọn'), findsOneWidget);

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        // Preview shows "Ngày 1: Khám phá Văn hóa và Kiến trúc Hạ Long" and NO date label
        expect(
          find.text('Ngày 1: Khám phá Văn hóa và Kiến trúc Hạ Long'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('preview_day_date_1')), findsNothing);

        // Apply -> omits date in payload, Saved Itinerary renders the exact same header and NO date label
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(repo.lastBulkRequest!.days[0].containsKey('date'), isFalse);
        expect(
          find.text('Ngày 1: Khám phá Văn hóa và Kiến trúc Hạ Long'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('saved_day_date_1')), findsNothing);
        expect(find.text('Chưa chọn'), findsOneWidget);
      },
    );
  });
}
