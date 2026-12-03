import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wanderai_mobile/core/network/network_reachability_probe.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/widgets/app_state_banner.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/auth/data/auth_models.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/presentation/login_screen.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _StatefulIdempotentTripRepo extends TripRepository {
  TripModel currentTrip;
  final AiPlanPreviewModel previewPlan;
  int generatePlanCalls = 0;
  int bulkSaveCalls = 0;
  final List<String?> receivedIdempotencyKeys = <String?>[];
  final Map<String, TripModel> _savedByKey = <String, TripModel>{};

  bool failSaveOffline = false;
  bool commitThenDropResponseOnce = false;

  _StatefulIdempotentTripRepo({
    required this.currentTrip,
    required this.previewPlan,
  }) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => currentTrip;

  @override
  Future<List<TripModel>> getMyTrips() async => <TripModel>[currentTrip];

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    generatePlanCalls++;
    return previewPlan;
  }

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    bulkSaveCalls++;
    final effectiveKey = idempotencyKey ?? request.clientRequestId;
    receivedIdempotencyKeys.add(effectiveKey);

    if (failSaveOffline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$tripId/itinerary/bulk'),
        type: DioExceptionType.connectionError,
        error: const SocketException('Network is unreachable'),
      );
    }

    TripModel persisted;
    if (effectiveKey != null && _savedByKey.containsKey(effectiveKey)) {
      persisted = _savedByKey[effectiveKey]!;
    } else {
      // Simulate backend persistence (even if replaceExisting were false, idempotencyKey
      // + replaceExisting=true prevents duplicating items)
      final builtDays = <ItineraryModel>[];
      for (final rawDay in request.days) {
        final dayNum = rawDay['dayNumber'] as int? ?? 1;
        final rawItems = rawDay['items'] as List<dynamic>? ?? const [];
        final builtItems = <ItineraryItemModel>[];
        for (var i = 0; i < rawItems.length; i++) {
          final m = rawItems[i] as Map<String, dynamic>;
          builtItems.add(
            ItineraryItemModel(
              id: 'item_${dayNum}_${i + 1}',
              itineraryId: 'itin_day_$dayNum',
              orderIndex: m['orderIndex'] as int? ?? (i + 1),
              activity: m['activity'] as String? ?? '',
              startTime: m['startTime'] as String?,
              endTime: m['endTime'] as String?,
              placeId: m['placeId'] as String?,
              notes: m['notes'] as String?,
              estimatedCost: m['estimatedCost'] as int?,
              transportMode: m['transportMode'] as String?,
            ),
          );
        }
        builtDays.add(
          ItineraryModel(
            id: 'itin_day_$dayNum',
            tripId: tripId,
            dayNumber: dayNum,
            title: rawDay['title'] as String? ?? 'Ngày $dayNum',
            items: builtItems,
          ),
        );
      }

      persisted = TripModel(
        id: currentTrip.id,
        userId: currentTrip.userId,
        title: currentTrip.title,
        destinationId: currentTrip.destinationId,
        destinationName: currentTrip.destinationName,
        totalBudget: request.totalBudget ?? currentTrip.totalBudget,
        currency: currentTrip.currency,
        status: 'PLANNED',
        itineraries: request.replaceExisting
            ? builtDays
            : <ItineraryModel>[...currentTrip.itineraries, ...builtDays],
      );
      currentTrip = persisted;
      if (effectiveKey != null) {
        _savedByKey[effectiveKey] = persisted;
      }
    }

    if (commitThenDropResponseOnce) {
      commitThenDropResponseOnce = false;
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$tripId/itinerary/bulk'),
        type: DioExceptionType.receiveTimeout,
        message: 'Connection dropped after server committed',
      );
    }

    return persisted;
  }
}

class _LoginErrorSimAuthRepo extends AuthRepository {
  DioException? nextLoginError;

  _LoginErrorSimAuthRepo() : super(Dio());

  @override
  Future<bool> restoreSession() async => false;

  @override
  Future<AuthTokens> login(LoginRequest request) async {
    if (nextLoginError != null) {
      throw nextLoginError!;
    }
    return const AuthTokens(
      accessToken: 'valid-access',
      refreshToken: 'valid-refresh',
    );
  }
}

void main() {
  group('WANDY-MOB-01 & Budget Extraction', () {
    test(
      'WandyPlanningContext.extractFromPrompt does NOT misread "1 trẻ em" as 1.000.000đ budget while still extracting explicit "3 triệu"',
      () {
        final ctxNoBudget = WandyPlanningContext.extractFromPrompt(
          'Lập lịch buổi chiều từ 14:00 đến 17:30 đi Cáp treo Nữ Hoàng Sunworld cho 2 người lớn và 1 trẻ em cao 1m2.',
        );
        expect(ctxNoBudget, isNotNull);
        expect(ctxNoBudget!.partySize, 3);
        expect(ctxNoBudget.partyDescription, '2 người lớn + 1 trẻ em');
        expect(ctxNoBudget.timeWindowStart, '14:00');
        expect(ctxNoBudget.timeWindowEnd, '17:30');
        expect(ctxNoBudget.totalBudget, isNull);

        final ctxWithExplicitBudget = WandyPlanningContext.extractFromPrompt(
          'Lập lịch trình đi Sunworld cho 2 người lớn và 1 trẻ em với ngân sách 3 triệu.',
        );
        expect(ctxWithExplicitBudget, isNotNull);
        expect(ctxWithExplicitBudget!.partySize, 3);
        expect(ctxWithExplicitBudget.totalBudget, 3000000);
      },
    );

    testWidgets(
      'WANDY-MOB-01: Offline on Áp dụng keeps Preview itinerary/costs/conditions intact; restoring network & lost-response retry saves once with 0 AI re-calls and 0 duplicate items',
      (tester) async {
        const initialTrip = TripModel(
          id: 'trip-sunworld-01',
          userId: 'user-owner-01',
          title: 'Chuyến Hạ Long Gia Đình',
          destinationName: 'Hạ Long',
          totalBudget: 3000000,
          currency: 'VND',
          status: 'DRAFT',
          itineraries: <ItineraryModel>[],
        );

        final previewPlan = AiPlanPreviewModel.fromJson(const {
          'requestId': 'req-sunworld-preview-001',
          'tripId': 'trip-sunworld-01',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'dayCountSource': 'EXPLICIT_SINGLE_SESSION',
          'isDefaultDayCount': false,
          'overview': 'Lịch trình buổi chiều tham quan Sunworld Hạ Long.',
          'bestTimeToVisit': '14:00 - 17:30',
          'preservedContext': {
            'partySize': 3,
            'partyDescription': '2 người lớn + 1 trẻ em',
            'timeWindowStart': '14:00',
            'timeWindowEnd': '17:30',
            'totalBudget': 3000000,
            'interests': <String>[],
          },
          'budgetAnalysis': {
            'totalBudget': 3000000,
            'estimatedCost': 1040000,
            'knownCostTotal': 1040000,
            'unknownCostItemCount': 0,
            'costStatus': 'VERIFIED',
            'hasSufficientBudgetBasis': true,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': 1960000,
            'summaryText': 'Đã xác minh 1.040.000đ',
            'costProvenanceBreakdown': {
              'verifiedPlaceCostTotal': 1040000,
              'verifiedPlaceCostItemCount': 1,
              'verifiedFreeItemCount': 0,
              'unverifiedAiEstimatedCostTotal': 0,
              'unverifiedAiEstimatedItemCount': 0,
              'unknownCostItemCount': 0,
            },
          },
          'scheduleViolations': <dynamic>[],
          'hasScheduleViolations': false,
          'canApply': true,
          'days': [
            {
              'dayNumber': 1,
              'title': 'Ngày 1: Cáp treo Nữ Hoàng Sunworld',
              'dayCost': 1040000,
              'unknownCostItemCount': 0,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '14:00',
                  'endTime': '17:30',
                  'activity': 'Trải nghiệm Cáp treo Nữ Hoàng Sunworld',
                  'placeId': '1a95430d-289d-4663-91b8-ae64ede4f9a4',
                  'placeName': 'Sunworld',
                  'estimatedCost': 1040000,
                  'costStatus': 'VERIFIED',
                  'costSourceVerified': true,
                  'notes': '[Nguồn giá đã xác minh: 2NL x 380.000đ + 1TE x 280.000đ]',
                },
              ],
            },
          ],
        });

        final tripRepo = _StatefulIdempotentTripRepo(
          currentTrip: initialTrip,
          previewPlan: previewPlan,
        );

        final container = ProviderContainer(
          overrides: [
            tripRepositoryProvider.overrideWithValue(tripRepo),
            currentTripViewerIdProvider.overrideWithValue('user-owner-01'),
          ],
        );
        addTearDown(container.dispose);

        // Trigger Wandy -> Preview handoff
        container.read(pendingWandyPlanHandoffProvider.notifier).state =
            const PendingWandyPlanHandoff(
          tripId: 'trip-sunworld-01',
          rawPrompt:
              'Từ 14:00 đến 17:30 đi Cáp treo Nữ Hoàng Sunworld cho 2 người lớn và 1 trẻ em cao 1m2.',
          initialChatReply: 'Gợi ý lịch trình Sunworld.',
          planningContext: WandyPlanningContext(
            rawPrompt:
                'Từ 14:00 đến 17:30 đi Cáp treo Nữ Hoàng Sunworld cho 2 người lớn và 1 trẻ em cao 1m2.',
            partySize: 3,
            partyDescription: '2 người lớn + 1 trẻ em',
            timeWindowStart: '14:00',
            timeWindowEnd: '17:30',
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-sunworld-01'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Preview modal opened from single AI plan call
        expect(tripRepo.generatePlanCalls, 1);
        expect(find.text('Lịch trình từ Wandy AI'), findsOneWidget);
        expect(
          find.text('Trải nghiệm Cáp treo Nữ Hoàng Sunworld'),
          findsOneWidget,
        );
        expect(find.textContaining('2 người lớn + 1 trẻ em'), findsWidgets);
        expect(find.textContaining('1.040.000'), findsWidgets);
        // Item 3: Verify 3.000.000đ budget + verified cost + remaining balance on Preview
        expect(
          tester
              .widget<Text>(find.byKey(const Key('ai_plan_total_budget_text')))
              .data,
          'Ngân sách chuyến: 3.000.000đ',
        );
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('ai_plan_budget_status_text')))
              .data,
          'Còn dư 1.960.000đ',
        );
        expect(
          tester
              .widget<Text>(find.byKey(
                  const Key('ai_plan_c4_budget_summary_line')))
              .data,
          'Đã xác minh 1.040.000đ',
        );

        // 1) Network drops right when user taps "Áp dụng vào chuyến đi"
        tripRepo.failSaveOffline = true;
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        // Preview MUST remain open with full itinerary, costs, and conditions!
        expect(find.text('Lịch trình từ Wandy AI'), findsOneWidget);
        expect(
          find.byKey(const Key('ai_plan_preview_apply_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Trải nghiệm Cáp treo Nữ Hoàng Sunworld'),
          findsOneWidget,
        );
        expect(find.textContaining('2 người lớn + 1 trẻ em'), findsWidgets);
        expect(find.textContaining('1.040.000'), findsWidgets);
        expect(tripRepo.generatePlanCalls, 1); // Zero extra AI calls!

        // 2) Network recovers partially: backend commits DB, then phone loses HTTP response!
        tripRepo.failSaveOffline = false;
        tripRepo.commitThenDropResponseOnce = true;
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        // Backend already saved once, phone saw timeout -> Preview STILL stays open for safe retry!
        expect(tripRepo.currentTrip.itineraries.length, 1);
        expect(tripRepo.currentTrip.itineraries.single.items.length, 1);
        expect(find.text('Lịch trình từ Wandy AI'), findsOneWidget);
        expect(
          find.byKey(const Key('ai_plan_preview_apply_error_banner')),
          findsOneWidget,
        );

        // 3) User taps "Áp dụng vào chuyến đi" again -> succeeds WITHOUT calling AI and WITHOUT duplicating items!
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(tripRepo.generatePlanCalls, 1); // NEVER re-invoked AI planner!
        expect(tripRepo.bulkSaveCalls, 3);
        // All 3 apply attempts used the EXACT same idempotency key!
        expect(tripRepo.receivedIdempotencyKeys.toSet().length, 1);
        expect(
          tripRepo.receivedIdempotencyKeys.first,
          'c4_apply_trip-sunworld-01_req-sunworld-preview-001',
        );

        // Preview modal closed cleanly and TripDetailScreen shows exactly 1 saved item (zero duplicates!)
        expect(find.text('Lịch trình từ Wandy AI'), findsNothing);
        expect(find.text('Đã áp dụng lịch trình AI thành công!'), findsOneWidget);
        final savedTrip = container.read(tripDetailProvider).trip!;
        expect(savedTrip.totalBudget, 3000000);
        expect(savedTrip.itineraries.length, 1);
        expect(savedTrip.itineraries.single.items.length, 1);
        expect(
          savedTrip.itineraries.single.items.single.activity,
          'Trải nghiệm Cáp treo Nữ Hoàng Sunworld',
        );
        // Item 3: Verify 3.000.000đ budget + verified cost + remaining balance ALSO preserved on Saved Trip!
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('saved_trip_budget_header_text')))
              .data,
          'Ngân sách chuyến: 3.000.000đ',
        );
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('saved_trip_budget_balance_text')))
              .data,
          'Còn dư 1.960.000đ',
        );
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('trip_saved_cost_provenance_summary')))
              .data,
          'Đã xác minh 1.040.000đ',
        );
      },
    );

    testWidgets(
      'Saved Trip clearly distinguishes all 4 money categories: Ngân sách chuyến, Đã xác minh, Tạm tính, and khoản chưa biết giá',
      (tester) async {
        const mixedSavedTrip = TripModel(
          id: 'trip-mixed-cost-01',
          userId: 'user-owner-01',
          title: 'Hạ Long 4 nhóm chi phí',
          destinationId: 'dest-hl',
          destinationName: 'Hạ Long',
          totalBudget: 3000000,
          currency: 'VND',
          status: 'PLANNED',
          itineraries: [
            ItineraryModel(
              id: 'itin-1',
              tripId: 'trip-mixed-cost-01',
              dayNumber: 1,
              title: 'Ngày 1',
              items: [
                ItineraryItemModel(
                  id: 'it-1',
                  itineraryId: 'itin-1',
                  orderIndex: 1,
                  activity: 'Cáp treo Nữ Hoàng Sunworld',
                  startTime: '14:00',
                  endTime: '16:00',
                  estimatedCost: 1040000,
                  notes: '[Nguồn giá đã xác minh]',
                ),
                ItineraryItemModel(
                  id: 'it-2',
                  itineraryId: 'itin-1',
                  orderIndex: 2,
                  activity: 'Ăn vặt buổi chiều',
                  startTime: '16:15',
                  endTime: '17:00',
                  estimatedCost: 150000,
                  notes: '[Chi phí tạm tính]',
                ),
                ItineraryItemModel(
                  id: 'it-3',
                  itineraryId: 'itin-1',
                  orderIndex: 3,
                  activity: 'Tham quan Tháp Đồng Hồ',
                  startTime: '17:15',
                  endTime: '18:00',
                  estimatedCost: null,
                ),
              ],
            ),
          ],
        );

        final dummyPreview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip-mixed-cost-01',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'budgetSummary': {'totalBudget': 3000000, 'currency': 'VND'},
          'days': const [],
        });

        final tripRepo = _StatefulIdempotentTripRepo(
          currentTrip: mixedSavedTrip,
          previewPlan: dummyPreview,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(tripRepo),
              currentTripViewerIdProvider.overrideWithValue('user-owner-01'),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-mixed-cost-01'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('saved_trip_budget_header_text')))
              .data,
          'Ngân sách chuyến: 3.000.000đ',
        );
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('saved_trip_budget_balance_text')))
              .data,
          'Chưa đủ căn cứ tính tiền dư',
        );
        expect(
          tester
              .widget<Text>(
                  find.byKey(const Key('trip_saved_cost_provenance_summary')))
              .data,
          'Đã xác minh 1.040.000đ · Tạm tính 150.000đ · 1 khoản chưa biết giá',
        );
      },
    );
  });

  group('WANDY-MOB-03 LoginScreen Offline vs Server DNS Error', () {
    test(
      'DefaultNetworkReachabilityProbe detects live TCP endpoint vs unreachable endpoint',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);

        final onlineProbe = DefaultNetworkReachabilityProbe(
          allowInFlutterTest: true,
          tcpTargets: [('127.0.0.1', server.port)],
          dnsCanaryHosts: const [],
          timeout: const Duration(milliseconds: 500),
        );
        expect(await onlineProbe.hasInternetAccess(), isTrue);

        const offlineProbe = DefaultNetworkReachabilityProbe(
          allowInFlutterTest: true,
          tcpTargets: [],
          dnsCanaryHosts: [],
          timeout: Duration(milliseconds: 200),
        );
        expect(await offlineProbe.hasInternetAccess(), isFalse);
      },
    );

    testWidgets(
      'LoginScreen Scenario A (Device Offline) shows "Không có kết nối mạng." whereas Scenario B (Device Online + Server DNS failure) shows "Không thể kết nối tới máy chủ. Vui lòng thử lại sau."',
      (tester) async {
        var simulatedDeviceHasInternet = false;
        final authRepo = _LoginErrorSimAuthRepo();

        final probe = _MutableReachabilityProbe(
          () => simulatedDeviceHasInternet,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(authRepo),
              networkReachabilityProbeProvider.overrideWithValue(probe),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const LoginScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('login_email_input')),
          'qa@gomate.vn',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_input')),
          'Password123!',
        );

        // Scenario A: Device is offline (Wi-Fi/4G off -> getaddrinfo fails & probe is false)
        simulatedDeviceHasInternet = false;
        authRepo.nextLoginError = DioException(
          requestOptions: RequestOptions(path: '/auth/login'),
          type: DioExceptionType.connectionError,
          error: const SocketException(
            "Failed host lookup: 'dead-tunnel.trycloudflare.com'",
          ),
        );

        await tester.tap(find.byKey(const Key('login_submit_button')));
        await tester.pumpAndSettle();

        final offlineBanner = tester.widget<AppStateBanner>(
          find.byKey(const Key('login_error_banner')),
        );
        expect(offlineBanner.tone, AppStateBannerTone.warning);
        expect(find.text('Không có kết nối mạng.'), findsOneWidget);
        expect(find.text('Thử lại'), findsOneWidget);

        // Scenario B: Device HAS internet (Wi-Fi/4G on -> probe is true), but server hostname fails DNS!
        simulatedDeviceHasInternet = true;
        await tester.tap(find.text('Thử lại'));
        await tester.pumpAndSettle();

        final dnsBanner = tester.widget<AppStateBanner>(
          find.byKey(const Key('login_error_banner')),
        );
        expect(dnsBanner.tone, AppStateBannerTone.warning);
        expect(
          find.text('Không thể kết nối tới máy chủ. Vui lòng thử lại sau.'),
          findsOneWidget,
        );
        expect(find.text('Không có kết nối mạng.'), findsNothing);
        expect(find.text('Thử lại'), findsOneWidget);
      },
    );
  });
}

class _MutableReachabilityProbe implements NetworkReachabilityProbe {
  final bool Function() _getter;
  const _MutableReachabilityProbe(this._getter);

  @override
  Future<bool> hasInternetAccess() async => _getter();
}
