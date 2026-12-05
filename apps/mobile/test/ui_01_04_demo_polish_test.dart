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
import 'package:wanderai_mobile/features/groups/data/group_models.dart';
import 'package:wanderai_mobile/features/groups/data/group_repository.dart';
import 'package:wanderai_mobile/features/groups/presentation/group_list_screen.dart';
import 'package:wanderai_mobile/features/recommendations/data/recommendation_models.dart';
import 'package:wanderai_mobile/features/recommendations/data/recommendation_repository.dart';
import 'package:wanderai_mobile/features/recommendations/presentation/recommendation_screen.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _StubGroupRepo extends GroupRepository {
  List<GroupModel> groups = [];
  CreateGroupRequest? lastCreateRequest;
  Map<String, dynamic>? lastCreatePayload;

  _StubGroupRepo() : super(Dio());

  @override
  Future<List<GroupModel>> listGroups() async => groups;

  @override
  Future<GroupModel> getGroup(String id) async =>
      groups.firstWhere((g) => g.id == id);

  @override
  Future<GroupModel> createGroup(CreateGroupRequest request) async {
    lastCreateRequest = request;
    lastCreatePayload = request.toJson();
    final created = GroupModel(
      id: 'group-created-ui04',
      name: request.name.trim(),
      description: request.description?.trim(),
      tripId: (request.tripId != null && request.tripId!.trim().isNotEmpty)
          ? request.tripId!.trim()
          : null,
      myRole: GroupRole.admin,
      memberCount: 1,
      members: const [],
    );
    groups = [created, ...groups];
    return created;
  }
}

class _StubTripRepo extends TripRepository {
  TripModel trip;
  AiPlanPreviewModel? planPreview;
  int addItemCalls = 0;
  int deleteItemCalls = 0;
  int deleteTripCalls = 0;

  _StubTripRepo(this.trip, {this.planPreview}) : super(Dio());

  @override
  Future<List<TripModel>> getMyTrips() async => [trip];

  @override
  Future<TripModel> getTripDetail(String id) async => trip;

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async =>
      planPreview!;

  @override
  Future<ItineraryItemModel> addItineraryItem(
    String tripId,
    AddItineraryItemRequest request,
  ) async {
    addItemCalls++;
    return ItineraryItemModel(
      id: 'item_new_$addItemCalls',
      itineraryId: 'itin_1',
      orderIndex: 3,
      activity: request.activity,
      startTime: request.startTime,
      estimatedCost: request.estimatedCost,
    );
  }

  @override
  Future<void> deleteItineraryItem(String tripId, String itemId) async {
    deleteItemCalls++;
  }

  @override
  Future<void> deleteTrip(String id) async {
    deleteTripCalls++;
  }
}

class _StubChatRepo extends ChatRepository {
  final ChatResponse canned;
  _StubChatRepo(this.canned) : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async => canned;
}

class _StubRecoRepo extends RecommendationRepository {
  final RecommendationResult canned;
  _StubRecoRepo(this.canned) : super(Dio());

  @override
  Future<RecommendationResult> fetch({
    required String destination,
    int topK = RecommendationRepository.defaultTopK,
    String model = RecommendationRepository.defaultModel,
  }) async =>
      canned;
}

TripModel _buildSharedHalongTrip() {
  return const TripModel(
    id: 'trip-halong-ui04',
    userId: 'user-owner-a',
    title: 'Khám phá Hạ Long',
    destinationName: 'Hạ Long',
    totalBudget: 500000,
    status: 'PLANNED',
    costSummaryText: 'Đã xác minh 80.000đ · 1 khoản chưa biết giá',
    costProvenanceBreakdown: CostProvenanceBreakdownModel(
      verifiedPlaceCostTotal: 80000,
      verifiedPlaceCostItemCount: 1,
      unknownCostItemCount: 1,
    ),
    memberCount: 2,
    members: [
      TripMemberSummaryModel(
        userId: 'user-owner-a',
        role: 'owner',
        displayName: 'Chủ chuyến A',
      ),
      TripMemberSummaryModel(
        userId: 'user-member-b',
        role: 'member',
        displayName: 'Đồng hành B',
      ),
    ],
    itineraries: [
      ItineraryModel(
        id: 'itin-1',
        tripId: 'trip-halong-ui04',
        dayNumber: 1,
        title: 'Ngày 1: Khám phá Văn hóa Hạ Long',
        items: [
          ItineraryItemModel(
            id: 'item-1',
            itineraryId: 'itin-1',
            orderIndex: 1,
            startTime: '09:00',
            endTime: '10:15',
            activity: 'Tham quan Bảo tàng Quảng Ninh',
            placeId: '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
            placeName: 'Bảo tàng Quảng Ninh',
            estimatedCost: 80000,
            costStatus: 'VERIFIED',
          ),
          ItineraryItemModel(
            id: 'item-2',
            itineraryId: 'itin-1',
            orderIndex: 2,
            startTime: '10:30',
            endTime: '11:30',
            activity: 'Dạo bước tại Quảng trường 30/10',
            estimatedCost: null,
            costStatus: 'UNKNOWN',
          ),
        ],
      ),
    ],
  );
}

void main() {
  group('UI-04, UI-01, UI-02, UI-03 Regression Suite', () {
    testWidgets(
      'UI-04a: Member B sees ONLY backend-permitted member actions (Nhóm đồng hành, Thêm/+ Hoạt động, Xóa hoạt động) and NEVER owner-only actions (Chỉnh sửa, Xóa chuyến đi, AI Planner, Đổi thứ tự, Mời thành viên)',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = _StubTripRepo(_buildSharedHalongTrip());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(repo),
              currentTripViewerIdProvider.overrideWithValue('user-member-b'),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-halong-ui04'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Owner-only controls MUST be hidden on B's screen
        expect(find.byTooltip('Chỉnh sửa'), findsNothing);
        expect(find.byTooltip('Xóa chuyến đi'), findsNothing);
        expect(find.byKey(const Key('trip_ai_planner_card')), findsNothing);
        expect(find.text('Lập lịch trình bằng AI'), findsNothing);
        expect(find.byKey(const Key('trip_itinerary_reorder_toggle')), findsNothing);
        expect(find.byKey(const Key('trip_invite_open_dialog_button')), findsNothing);
        expect(find.text('Mời thành viên'), findsNothing);

        // Backend-permitted member controls MUST remain available on B's screen
        expect(find.byTooltip('Nhóm đồng hành'), findsOneWidget);
        expect(find.text('Thêm hoạt động'), findsOneWidget);
        expect(find.text('+ Hoạt động'), findsOneWidget);
        expect(find.byTooltip('Xóa hoạt động'), findsNWidgets(2));
        expect(find.text('Thành viên (2)'), findsOneWidget);
      },
    );

    testWidgets(
      'UI-04b: Owner A still sees and operates all owner actions (Chỉnh sửa, Xóa chuyến đi, AI Planner, Đổi thứ tự, Mời thành viên)',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final repo = _StubTripRepo(_buildSharedHalongTrip());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(repo),
              currentTripViewerIdProvider.overrideWithValue('user-owner-a'),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-halong-ui04'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Chỉnh sửa'), findsOneWidget);
        expect(find.byTooltip('Xóa chuyến đi'), findsOneWidget);
        expect(find.byKey(const Key('trip_ai_planner_card')), findsOneWidget);
        expect(find.text('Lập lịch trình bằng AI'), findsOneWidget);
        expect(find.byKey(const Key('trip_itinerary_reorder_toggle')), findsOneWidget);
        expect(find.byKey(const Key('trip_invite_open_dialog_button')), findsOneWidget);
        expect(find.text('Mời thành viên'), findsOneWidget);

        // Verify Owner A can actively enter reorder mode
        await tester.tap(find.byKey(const Key('trip_itinerary_reorder_toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('trip_itinerary_reorder_toolbar')), findsOneWidget);
      },
    );

    testWidgets(
      'UI-04c: Member B tapping Nhóm đồng hành opens /groups without tripId so Create Group dialog is NOT pre-locked to Owner A trip',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tripRepo = _StubTripRepo(_buildSharedHalongTrip());
        final groupRepo = _StubGroupRepo();
        String? pushedGroupsUri;
        final router = GoRouter(
          initialLocation: '/trips/trip-halong-ui04',
          routes: [
            GoRoute(
              path: '/trips/:id',
              builder: (_, s) =>
                  TripDetailScreen(tripId: s.pathParameters['id']!),
            ),
            GoRoute(
              path: '/groups',
              builder: (_, s) {
                pushedGroupsUri = s.uri.toString();
                return GroupListScreen(
                  initialTripId: s.uri.queryParameters['tripId'],
                );
              },
            ),
            GoRoute(
              path: '/groups/:id',
              builder: (_, s) => Scaffold(
                body: Text('Opened group ${s.pathParameters['id']}'),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(tripRepo),
              groupRepositoryProvider.overrideWithValue(groupRepo),
              currentTripViewerIdProvider.overrideWithValue('user-member-b'),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('trip_detail_open_groups_button')));
        await tester.pumpAndSettle();

        expect(pushedGroupsUri, '/groups');
        expect(find.text('Nhóm chuyến đi'), findsOneWidget);

        // Open Create Group dialog from empty state CTA and verify NO trip lock
        await tester.tap(find.text('Tạo nhóm mới'));
        await tester.pumpAndSettle();

        expect(find.text('Tạo nhóm đồng hành'), findsOneWidget);
        expect(find.text('Liên kết chuyến đi'), findsNothing);

        await tester.enterText(
          find.byKey(const Key('group_create_name_input')),
          'Nhóm riêng của B',
        );
        await tester.tap(find.text('Tạo nhóm'));
        await tester.pumpAndSettle();

        expect(groupRepo.lastCreatePayload, isNotNull);
        expect(groupRepo.lastCreatePayload!['name'], 'Nhóm riêng của B');
        expect(groupRepo.lastCreatePayload!.containsKey('tripId'), isFalse);
        expect(find.text('Opened group group-created-ui04'), findsOneWidget);
      },
    );

    testWidgets(
      'UI-04d: Owner A tapping Nhóm đồng hành opens /groups?tripId=<id> and preserves trip-linked group creation',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tripRepo = _StubTripRepo(_buildSharedHalongTrip());
        final groupRepo = _StubGroupRepo();
        String? pushedGroupsUri;
        final router = GoRouter(
          initialLocation: '/trips/trip-halong-ui04',
          routes: [
            GoRoute(
              path: '/trips/:id',
              builder: (_, s) =>
                  TripDetailScreen(tripId: s.pathParameters['id']!),
            ),
            GoRoute(
              path: '/groups',
              builder: (_, s) {
                pushedGroupsUri = s.uri.toString();
                return GroupListScreen(
                  initialTripId: s.uri.queryParameters['tripId'],
                );
              },
            ),
            GoRoute(
              path: '/groups/:id',
              builder: (_, s) => Scaffold(
                body: Text('Opened group ${s.pathParameters['id']}'),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(tripRepo),
              groupRepositoryProvider.overrideWithValue(groupRepo),
              currentTripViewerIdProvider.overrideWithValue('user-owner-a'),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('trip_detail_open_groups_button')));
        await tester.pumpAndSettle();

        expect(pushedGroupsUri, '/groups?tripId=trip-halong-ui04');
        expect(find.text('Nhóm chuyến đi'), findsOneWidget);

        await tester.tap(find.text('Tạo nhóm mới'));
        await tester.pumpAndSettle();

        expect(find.text('Tạo nhóm đồng hành'), findsOneWidget);
        expect(find.text('Liên kết chuyến đi'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('group_create_name_input')),
          'Nhóm Hạ Long của A',
        );
        await tester.tap(find.text('Tạo nhóm'));
        await tester.pumpAndSettle();

        expect(
          groupRepo.lastCreatePayload,
          {'name': 'Nhóm Hạ Long của A', 'tripId': 'trip-halong-ui04'},
        );
        expect(find.text('Opened group group-created-ui04'), findsOneWidget);
      },
    );

    testWidgets(
      'UI-01: AiChatScreen renders **bold** spans with FontWeight.w700 without raw ** asterisks and preserves source chips',
      (tester) async {
        final chatRepo = _StubChatRepo(
          const ChatResponse(
            reply:
                '* **Tổng kết:** **Đã biết 0đ; còn khoản chưa xác minh.**\n**💡 Tips từ Wandy:**\n* Đi đúng 09:00 để vắng khách.',
            sessionId: 'sess-ui01',
            sources: [
              'https://www.openstreetmap.org/way/695810710',
              'https://baotangthuvienquangninh.vn/vi',
            ],
            retrievalStatus: RetrievalStatus.ok,
            canPlanTrip: true,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [chatRepositoryProvider.overrideWithValue(chatRepo)],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const AiChatScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Gợi ý Hạ Long');
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Raw Markdown `**` markers must NOT appear anywhere in visible text
        expect(find.textContaining('**'), findsNothing);
        // Clean formatted text + bullet conversion are rendered
        expect(find.textContaining('• Tổng kết: Đã biết 0đ; còn khoản chưa xác minh.'), findsOneWidget);
        expect(find.textContaining('💡 Tips từ Wandy:'), findsOneWidget);

        // Inspect TextSpan tree to verify bold FontWeight.w700 is applied
        final richTextFinder = find.byWidgetPredicate(
          (w) => w is Text && w.key.toString().contains('ai_chat_message_text_'),
        );
        expect(richTextFinder, findsOneWidget);
        final textWidget = tester.widget<Text>(richTextFinder);
        final rootSpan = textWidget.textSpan as TextSpan;
        final boldTexts = <String>[];
        void collectBold(InlineSpan span) {
          if (span is TextSpan) {
            if (span.style?.fontWeight == FontWeight.w700 &&
                (span.text ?? '').isNotEmpty) {
              boldTexts.add(span.text!);
            }
            span.children?.forEach(collectBold);
          }
        }
        collectBold(rootSpan);
        expect(boldTexts, contains('Tổng kết:'));
        expect(boldTexts, contains('💡 Tips từ Wandy:'));

        // Source chips (expandable 'Xem 2 nguồn') and Plan CTA remain intact
        final expandSource = find.text('Xem 2 nguồn');
        if (expandSource.evaluate().isNotEmpty) {
          await tester.tap(expandSource.first);
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('OpenStreetMap'), findsWidgets);
        expect(find.textContaining('Bảo tàng – Thư viện Quảng Ninh'), findsWidgets);
        expect(find.text('Lập lịch cho chuyến đi'), findsOneWidget);
      },
    );

    testWidgets(
      'UI-02: RecommendationScreen renders nightlife category as "Giải trí về đêm"',
      (tester) async {
        final recoResult = RecommendationResult.fromJson({
          'recommendations': [
            {
              'place_id': 'ba-hang-bar-1',
              'name': 'Ba Hang Bar',
              'destination': 'Hạ Long',
              'destination_slug': 'ha-long',
              'category': 'nightlife',
              'score': 0.5,
              'rank': 1,
              'matched_interests': <String>[],
              'explanation': {
                'reason_code': 'COLD_START_DIVERSE_FALLBACK',
                'matched_interests': <String>[],
                'matched_taxonomy': <String>[],
                'text': 'Địa điểm tiêu biểu tại điểm đến dành cho bạn khám phá.',
              },
              'strategy': 'cold_start_diverse',
            },
          ],
          'metadata': {
            'algorithm': 'ColdStartDiverseBaseline',
            'model': 'rec-a1',
            'destination_filter': 'ha-long',
            'total_candidates': 188,
            'returned_count': 1,
            'cold_start': true,
          },
          'unsupported_user_features': <dynamic>[],
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              recommendationRepositoryProvider
                  .overrideWithValue(_StubRecoRepo(recoResult)),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const RecommendationScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Ba Hang Bar'), findsOneWidget);
        expect(find.text('Giải trí về đêm'), findsOneWidget);
        expect(find.text('nightlife'), findsNothing);
      },
    );

    testWidgets(
      'UI-03: Preview modal uses unified 80.000đ / 500.000đ format across summary & day header while keeping "Chưa biết giá" for missing values',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final preview = AiPlanPreviewModel.fromJson({
          'tripId': 'trip-halong-ui04',
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Lịch trình Hạ Long buổi sáng.',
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
              'unknownCostItemCount': 1,
            },
          },
          'days': [
            {
              'dayNumber': 1,
              'title': 'Ngày 1: Khám phá Văn hóa và Kiến trúc Hạ Long',
              'dayCost': 80000,
              'unknownCostItemCount': 1,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '09:00',
                  'endTime': '10:15',
                  'activity': 'Tham quan Bảo tàng Quảng Ninh',
                  'estimatedCost': 80000,
                  'costStatus': 'VERIFIED',
                },
                {
                  'orderIndex': 2,
                  'startTime': '10:30',
                  'endTime': '11:30',
                  'activity': 'Dạo bước tại Quảng trường 30/10 và ngắm vịnh',
                  'estimatedCost': null,
                  'costStatus': 'UNKNOWN',
                },
              ],
            },
          ],
        });

        final repo = _StubTripRepo(_buildSharedHalongTrip(), planPreview: preview);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(repo),
              currentTripViewerIdProvider.overrideWithValue('user-owner-a'),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-halong-ui04'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bắt đầu lập'));
        await tester.pumpAndSettle();

        expect(find.text('80.000đ'), findsWidgets);
        expect(find.text('Ngân sách chuyến: 500.000đ'), findsWidgets);
        expect(find.text('Đã biết: 80.000đ • 1 mục chưa biết'), findsOneWidget);
        expect(find.text('09:00 - 10:15 • 80.000đ · Đã xác minh'), findsOneWidget);
        expect(find.text('10:30 - 11:30 • Chưa biết giá'), findsOneWidget);
        expect(find.textContaining('80000 VND'), findsNothing);
        expect(find.textContaining('500000 VND'), findsNothing);
      },
    );
  });
}
