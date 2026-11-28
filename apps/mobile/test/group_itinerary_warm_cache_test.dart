import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/router/app_router.dart';
import 'package:wanderai_mobile/core/widgets/app_loading.dart';
import 'package:wanderai_mobile/features/auth/data/auth_models.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/data/auth_social_port.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/groups/data/group_expense_models.dart';
import 'package:wanderai_mobile/features/groups/data/group_itinerary_models.dart';
import 'package:wanderai_mobile/features/groups/data/group_models.dart';
import 'package:wanderai_mobile/features/groups/data/group_repository.dart';
import 'package:wanderai_mobile/features/groups/presentation/group_detail_screen.dart';
import 'package:wanderai_mobile/features/groups/providers/group_itinerary_provider.dart';
import 'package:wanderai_mobile/features/groups/providers/group_provider.dart';
import 'package:wanderai_mobile/features/profile/data/profile_models.dart';
import 'package:wanderai_mobile/features/profile/data/profile_repository.dart';

DioException _httpError(
  String path,
  int statusCode, {
  String? errorCode,
  String? message,
}) {
  final req = RequestOptions(path: path);
  return DioException(
    requestOptions: req,
    response: Response(
      requestOptions: req,
      statusCode: statusCode,
      data: {
        if (errorCode != null) 'errorCode': errorCode,
        if (message != null) 'message': message,
      },
    ),
    type: DioExceptionType.badResponse,
  );
}

class _MutableProfileRepo extends ProfileRepository {
  UserProfile currentUser;
  _MutableProfileRepo(this.currentUser) : super(Dio());

  @override
  Future<UserProfile> getProfile() async => currentUser;
}

class _SwitchableAuthRepo extends AuthRepository {
  bool loggedIn = true;
  _SwitchableAuthRepo() : super(Dio());

  @override
  Future<bool> restoreSession() async => loggedIn;

  @override
  Future<AuthTokens> login(LoginRequest request) async {
    loggedIn = true;
    return const AuthTokens(accessToken: 'tok-next', refreshToken: 'ref-next');
  }

  @override
  Future<void> logout() async {
    loggedIn = false;
  }
}

class _NoopSocialPort implements AuthSocialPort {
  const _NoopSocialPort();

  @override
  Future<SocialAuthResult> signInWithGoogle() async =>
      const SocialAuthCancelled();

  @override
  Future<SocialAuthResult> signInWithFacebook() async =>
      const SocialAuthCancelled();

  @override
  Future<void> signOutAll() async {}
}

class _WarmCacheGroupRepo extends GroupRepository {
  final Map<String, GroupModel> groupsById;
  final Map<String, GroupItineraryStateModel> itinerariesByGroupId;
  final Map<String, DioException> groupErrorByGroupId = {};
  final Map<String, DioException> itineraryErrorByGroupId = {};
  final Map<String, Completer<GroupModel>> deferredGroupByGroupId = {};
  final Map<String, Completer<GroupItineraryStateModel>>
      deferredItineraryByGroupId = {};
  final Map<String, Completer<GroupVoteResultModel>> deferredVoteByGroupId = {};
  DioException? groupError;
  DioException? itineraryError;
  final List<String> groupCallOrder = [];
  final List<String> itineraryCallOrder = [];

  _WarmCacheGroupRepo({
    required this.groupsById,
    required this.itinerariesByGroupId,
  }) : super(Dio());

  @override
  Future<GroupModel> getGroup(String id) async {
    groupCallOrder.add(id);
    final deferred = deferredGroupByGroupId[id];
    if (deferred != null) {
      return deferred.future;
    }
    final perGroupErr = groupErrorByGroupId[id];
    if (perGroupErr != null) throw perGroupErr;
    if (groupError != null) throw groupError!;
    return groupsById[id]!;
  }

  @override
  Future<GroupItineraryStateModel> getGroupItinerary(String groupId) async {
    itineraryCallOrder.add(groupId);
    final deferred = deferredItineraryByGroupId[groupId];
    if (deferred != null) {
      return deferred.future;
    }
    final perGroupErr = itineraryErrorByGroupId[groupId];
    if (perGroupErr != null) throw perGroupErr;
    if (itineraryError != null) throw itineraryError!;
    return itinerariesByGroupId[groupId]!;
  }

  @override
  Future<GroupItineraryItemModel> proposeItineraryItem(
    String groupId,
    ProposeGroupItineraryItemRequest request,
  ) async {
    final created = GroupItineraryItemModel(
      id: 'item-$groupId-proposed',
      itineraryId: 'day-$groupId-1',
      dayNumber: request.dayNumber,
      orderIndex: 99,
      activity: request.activity,
      canDelete: true,
    );
    final existing = itinerariesByGroupId[groupId];
    if (existing != null) {
      final firstDay = existing.days.isNotEmpty
          ? existing.days.first
          : GroupItineraryDayModel(
              itineraryId: 'day-$groupId-1',
              dayNumber: request.dayNumber,
            );
      itinerariesByGroupId[groupId] = existing.copyWith(
        days: [
          firstDay.copyWith(items: [...firstDay.items, created]),
          ...existing.days.skip(1),
        ],
      );
    }
    return created;
  }

  @override
  Future<GroupVoteResultModel> voteItineraryItem(
    String groupId,
    String itemId, {
    required bool vote,
  }) async {
    final deferred = deferredVoteByGroupId[groupId];
    if (deferred != null) {
      return deferred.future;
    }
    return GroupVoteResultModel(
      itemId: itemId,
      myVote: vote,
      upvotes: vote ? 1 : 0,
      downvotes: vote ? 0 : 1,
      score: vote ? 1 : -1,
    );
  }

  @override
  Future<ExpenseListModel> listExpenses(String groupId) async =>
      ExpenseListModel(groupId: groupId);

  @override
  Future<SettlementPlanModel> getSettlementPlan(String groupId) async =>
      SettlementPlanModel(groupId: groupId);
}

GroupModel _makeGroup(String id, String name, {String? tripId = 't-1'}) {
  return GroupModel(
    id: id,
    name: name,
    tripId: tripId,
    tripTitle: tripId != null ? 'Chuyến $name' : null,
    tripOwnerId: 'u1',
    myRole: GroupRole.admin,
    memberCount: 2,
    members: [
      GroupMemberModel(
        id: 'm-$id-1',
        groupId: id,
        userId: 'u1',
        role: GroupRole.admin,
        rawRole: 'admin',
        isTripOwner: true,
        user: const GroupMemberUserModel(
          id: 'u1',
          displayName: 'Chủ Chuyến U1',
        ),
      ),
    ],
  );
}

GroupItineraryStateModel _makeItinerary(
  String groupId, {
  required List<String> activities,
  bool tripLinked = true,
}) {
  return GroupItineraryStateModel(
    groupId: groupId,
    tripLinked: tripLinked,
    tripId: tripLinked ? 't-$groupId' : null,
    tripTitle: tripLinked ? 'Chuyến $groupId' : null,
    tripStatus: tripLinked ? 'PLANNED' : null,
    canReorder: true,
    days: tripLinked
        ? [
            GroupItineraryDayModel(
              itineraryId: 'day-$groupId-1',
              dayNumber: 1,
              items: [
                for (var i = 0; i < activities.length; i++)
                  GroupItineraryItemModel(
                    id: 'item-$groupId-${i + 1}',
                    itineraryId: 'day-$groupId-1',
                    dayNumber: 1,
                    orderIndex: i + 1,
                    activity: activities[i],
                    canDelete: true,
                  ),
              ],
            ),
          ]
        : const [],
  );
}

void main() {
  testWidgets(
    'First-time open (cold 200 & cold 503): shows loading on Frame 1, full error state on 503 (no warm banner), and loads on Thử lại 200',
    (tester) async {
      final initialLoad = Completer<GroupItineraryStateModel>();
      final repo = _WarmCacheGroupRepo(
        groupsById: {'g-1': _makeGroup('g-1', 'Nhóm Hạ Long 1')},
        itinerariesByGroupId: {
          'g-1': _makeItinerary('g-1', activities: ['Bảo tàng Quảng Ninh']),
        },
      )..deferredItineraryByGroupId['g-1'] = initialLoad;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            groupRepositoryProvider.overrideWithValue(repo),
            profileRepositoryProvider.overrideWithValue(
              _MutableProfileRepo(const UserProfile(id: 'u1', email: 'u1@t')),
            ),
          ],
          child: const MaterialApp(home: GroupDetailScreen(groupId: 'g-1')),
        ),
      );

      // Frame 1 before loadGroup resolves: shows group loading
      expect(find.byType(AppLoading), findsOneWidget);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lịch trình'));
      await tester.pump();

      // Frame 1 of opening Lịch trình for the first time: shows loading, no error
      expect(find.text('Đang tải lịch trình nhóm...'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );

      // Complete first-time load with 503
      initialLoad.completeError(
        _httpError(
          '/groups/g-1/itinerary',
          503,
          errorCode: 'SERVICE_UNAVAILABLE',
          message: 'Dịch vụ tạm gián đoạn',
        ),
      );
      repo.deferredItineraryByGroupId.remove('g-1');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('group_itinerary_error_state')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );
      expect(find.text('Không thể cập nhật lịch trình'), findsNothing);
      expect(find.text('Thử lại'), findsOneWidget);

      // Retry succeeds with 200
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('group_itinerary_error_state')),
        findsNothing,
      );
      expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
    },
  );

  testWidgets(
    'Warm-cache 503 (pull-to-refresh & refresh button) keeps visible schedule, shows single error banner + Thử lại, and clears on 200',
    (tester) async {
      final repo = _WarmCacheGroupRepo(
        groupsById: {'g-1': _makeGroup('g-1', 'Nhóm Hạ Long 1')},
        itinerariesByGroupId: {
          'g-1': _makeItinerary(
            'g-1',
            activities: ['Bảo tàng Quảng Ninh', 'Vịnh Hạ Long'],
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            groupRepositoryProvider.overrideWithValue(repo),
            profileRepositoryProvider.overrideWithValue(
              _MutableProfileRepo(const UserProfile(id: 'u1', email: 'u1@t')),
            ),
          ],
          child: const MaterialApp(home: GroupDetailScreen(groupId: 'g-1')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();
      expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
      expect(find.text('Vịnh Hạ Long'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );

      // 1) Pull-to-refresh returns 503 on BOTH /groups/g-1 and /groups/g-1/itinerary
      repo.groupError = _httpError('/groups/g-1', 503);
      repo.itineraryError = _httpError('/groups/g-1/itinerary', 503);

      await tester.drag(find.byType(ListView), const Offset(0, 320));
      await tester.pumpAndSettle();

      // Current schedule stays visible + single refresh error banner + single Thử lại button
      expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
      expect(find.text('Vịnh Hạ Long'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('group_detail_refresh_error_banner')),
        findsNothing,
      );
      expect(find.text('Không thể cập nhật lịch trình'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_error_state')),
        findsNothing,
      );

      // 2) Recover backend -> 200 with updated itinerary and tap Thử lại
      repo.groupError = null;
      repo.itineraryError = null;
      repo.itinerariesByGroupId['g-1'] = _makeItinerary(
        'g-1',
        activities: [
          'Bảo tàng Quảng Ninh',
          'Vịnh Hạ Long',
          'Tháp Đồng Hồ Hạ Long',
        ],
      );

      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );
      expect(find.text('Không thể cập nhật lịch trình'), findsNothing);
      expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
      expect(find.text('Vịnh Hạ Long'), findsOneWidget);
      expect(find.text('Tháp Đồng Hồ Hạ Long'), findsOneWidget);

      // 3) Also verify explicit refresh button returning 503 on itinerary only
      repo.itineraryError = _httpError('/groups/g-1/itinerary', 503);
      await tester.tap(find.byKey(const Key('group_itinerary_refresh_button')));
      await tester.pumpAndSettle();

      expect(find.text('Tháp Đồng Hồ Hạ Long'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsOneWidget,
      );
      expect(find.text('Thử lại'), findsOneWidget);
    },
  );

  testWidgets(
    'Switching from Group A to Group B when Group A responses (200 or 503) arrive late never leaks Group A into Group B',
    (tester) async {
      final lateGroupA = Completer<GroupModel>();
      final lateItineraryA = Completer<GroupItineraryStateModel>();

      final repo = _WarmCacheGroupRepo(
        groupsById: {
          'g-a': _makeGroup('g-a', 'Nhóm Đà Nẵng A'),
          'g-b': _makeGroup('g-b', 'Nhóm Hạ Long B'),
        },
        itinerariesByGroupId: {
          'g-a': _makeItinerary('g-a', activities: ['Cầu Rồng Đà Nẵng']),
          'g-b': _makeItinerary('g-b', activities: ['Vịnh Hạ Long']),
        },
      )
        ..deferredGroupByGroupId['g-a'] = lateGroupA
        ..deferredItineraryByGroupId['g-a'] = lateItineraryA;

      final activeGroupId = ValueNotifier<String>('g-a');
      addTearDown(activeGroupId.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            groupRepositoryProvider.overrideWithValue(repo),
            profileRepositoryProvider.overrideWithValue(
              _MutableProfileRepo(const UserProfile(id: 'u1', email: 'u1@t')),
            ),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder<String>(
              valueListenable: activeGroupId,
              builder: (_, gid, __) => GroupDetailScreen(groupId: gid),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(AppLoading), findsOneWidget);

      // Also start an in-flight itinerary load for Group A before switching to Group B
      final element = tester.element(find.byType(GroupDetailScreen));
      final container = ProviderScope.containerOf(element);
      final pendingItinA =
          container.read(groupItineraryProvider.notifier).loadItinerary('g-a');

      // Switch to Group B BEFORE Group A's group detail or itinerary responses arrive!
      activeGroupId.value = 'g-b';
      await tester.pumpAndSettle();

      expect(find.text('Nhóm Hạ Long B'), findsWidgets);
      expect(find.text('Nhóm Đà Nẵng A'), findsNothing);

      // Open Lịch trình on Group B -> loads Vịnh Hạ Long (200)
      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();
      expect(find.text('Vịnh Hạ Long'), findsOneWidget);
      expect(find.text('Cầu Rồng Đà Nẵng'), findsNothing);

      // NOW Group A's slow responses arrive LATE (200)!
      lateGroupA.complete(_makeGroup('g-a', 'Nhóm Đà Nẵng A'));
      lateItineraryA.complete(
        _makeItinerary('g-a', activities: ['Cầu Rồng Đà Nẵng']),
      );
      repo.deferredGroupByGroupId.remove('g-a');
      repo.deferredItineraryByGroupId.remove('g-a');
      await pendingItinA;
      await tester.pumpAndSettle();

      // Group B MUST remain completely intact — zero overwrite from late Group A!
      expect(find.text('Nhóm Hạ Long B'), findsWidgets);
      expect(find.text('Nhóm Đà Nẵng A'), findsNothing);
      expect(find.text('Vịnh Hạ Long'), findsOneWidget);
      expect(find.text('Cầu Rồng Đà Nẵng'), findsNothing);
      expect(container.read(groupDetailProvider).activeGroupId, 'g-b');
      expect(container.read(groupItineraryProvider).activeGroupId, 'g-b');
    },
  );

  testWidgets(
    'Late 503 or late pull-to-refresh completion from Group A after navigating to Group B neither throws nor pollutes Group B, and warm cache survives A -> B -> A',
    (tester) async {
      final repo = _WarmCacheGroupRepo(
        groupsById: {
          'g-a': _makeGroup('g-a', 'Nhóm A'),
          'g-b': _makeGroup('g-b', 'Nhóm B'),
        },
        itinerariesByGroupId: {
          'g-a': _makeItinerary('g-a', activities: ['Cầu Rồng Đà Nẵng']),
          'g-b': _makeItinerary('g-b', activities: ['Bà Nà Hills']),
        },
      );

      final activeGroupId = ValueNotifier<String>('g-a');
      addTearDown(activeGroupId.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            groupRepositoryProvider.overrideWithValue(repo),
            profileRepositoryProvider.overrideWithValue(
              _MutableProfileRepo(const UserProfile(id: 'u1', email: 'u1@t')),
            ),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder<String>(
              valueListenable: activeGroupId,
              builder: (_, gid, __) => GroupDetailScreen(
                key: ValueKey('screen_$gid'),
                groupId: gid,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Load Group A's itinerary (warm cache established for Group A)
      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();
      expect(find.text('Cầu Rồng Đà Nẵng'), findsOneWidget);

      // Start a slow pull-to-refresh on Group A that will fail 503 LATE
      final slowRefreshGroupA = Completer<GroupModel>();
      final slowRefreshItinA = Completer<GroupItineraryStateModel>();
      repo.deferredGroupByGroupId['g-a'] = slowRefreshGroupA;
      repo.deferredItineraryByGroupId['g-a'] = slowRefreshItinA;

      await tester.fling(find.byType(ListView), const Offset(0, 420), 1400);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.groupCallOrder.last, 'g-a');
      expect(repo.itineraryCallOrder.last, 'g-a');

      // Immediately unmount Group A and mount Group B (simulating route navigation)
      final slowInitialItinB = Completer<GroupItineraryStateModel>();
      repo.deferredItineraryByGroupId['g-b'] = slowInitialItinB;
      activeGroupId.value = 'g-b';
      await tester.pump();

      // Frame 1 on Group B: MUST show loading, NEVER Group A's header or items!
      expect(find.text('Nhóm A'), findsNothing);
      expect(find.text('Cầu Rồng Đà Nẵng'), findsNothing);
      await tester.pumpAndSettle();

      expect(find.text('Nhóm B'), findsWidgets);
      await tester.tap(find.text('Lịch trình'));
      await tester.pump();
      expect(find.text('Đang tải lịch trình nhóm...'), findsOneWidget);

      // While Group B's itinerary is still loading, Group A's slow refresh fails with 503 LATE!
      slowRefreshGroupA.completeError(_httpError('/groups/g-a', 503));
      slowRefreshItinA.completeError(_httpError('/groups/g-a/itinerary', 503));
      repo.deferredGroupByGroupId.remove('g-a');
      repo.deferredItineraryByGroupId.remove('g-a');
      await tester.pump();

      // Group B MUST still be cleanly loading — zero error banner or exception from Group A!
      expect(tester.takeException(), isNull);
      expect(find.text('Đang tải lịch trình nhóm...'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_error_state')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );

      // Finish loading Group B (200)
      slowInitialItinB.complete(
        _makeItinerary('g-b', activities: ['Bà Nà Hills']),
      );
      repo.deferredItineraryByGroupId.remove('g-b');
      await tester.pumpAndSettle();
      expect(find.text('Bà Nà Hills'), findsOneWidget);

      // Now return to Group A when Group A refresh fails 503 -> Group A warm cache is STILL retained!
      repo.groupErrorByGroupId['g-a'] = _httpError('/groups/g-a', 503);
      repo.itineraryErrorByGroupId['g-a'] =
          _httpError('/groups/g-a/itinerary', 503);
      activeGroupId.value = 'g-a';
      await tester.pumpAndSettle();

      expect(find.text('Nhóm A'), findsWidgets);
      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();

      expect(find.text('Cầu Rồng Đà Nẵng'), findsOneWidget);
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsOneWidget,
      );
      expect(find.text('Thử lại'), findsOneWidget);
    },
  );

  test(
    'Fresh-container proposeItem works without prior loadItinerary, late vote from Group A is dropped on Group B, and account switch/logout clears all caches',
    () async {
      final repo = _WarmCacheGroupRepo(
        groupsById: {
          'g-a': _makeGroup('g-a', 'Nhóm A'),
          'g-b': _makeGroup('g-b', 'Nhóm B'),
        },
        itinerariesByGroupId: {
          'g-a': _makeItinerary('g-a', activities: ['Mục gốc A']),
          'g-b': _makeItinerary('g-b', activities: ['Mục gốc B']),
        },
      );
      final authRepo = _SwitchableAuthRepo();
      final profileRepo = _MutableProfileRepo(
        const UserProfile(id: 'u1', email: 'u1@t'),
      );

      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(authRepo),
          profileRepositoryProvider.overrideWithValue(profileRepo),
          groupRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      container.read(routerNotifierProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 1) Fresh-container proposeItem (activeGroupId == null) succeeds & caches
      final proposedOk = await container
          .read(groupItineraryProvider.notifier)
          .proposeItem(
            'g-a',
            const ProposeGroupItineraryItemRequest(
              dayNumber: 1,
              activity: 'Mục đề xuất mới A',
              clientRequestId: 'req-1',
            ),
          );
      expect(proposedOk, isTrue);
      expect(
        container
            .read(groupItineraryProvider)
            .itinerary!
            .days
            .first
            .items
            .map((e) => e.activity),
        contains('Mục đề xuất mới A'),
      );

      // 2) Start slow vote on Group A, switch to Group B, then fail Group A vote late
      final slowVoteA = Completer<GroupVoteResultModel>();
      repo.deferredVoteByGroupId['g-a'] = slowVoteA;
      final itemA = container
          .read(groupItineraryProvider)
          .itinerary!
          .days
          .first
          .items
          .first;
      final pendingVoteA = container
          .read(groupItineraryProvider.notifier)
          .toggleOrSetVote('g-a', itemA, true);

      await container.read(groupItineraryProvider.notifier).loadItinerary('g-b');
      expect(container.read(groupItineraryProvider).activeGroupId, 'g-b');

      slowVoteA.completeError(_httpError('/groups/g-a/itinerary/vote', 503));
      repo.deferredVoteByGroupId.remove('g-a');
      expect(await pendingVoteA, isFalse);
      expect(container.read(groupItineraryProvider).actionErrorMessage, isNull);
      expect(
        container
            .read(groupItineraryProvider)
            .itinerary!
            .days
            .first
            .items
            .first
            .activity,
        'Mục gốc B',
      );

      // 3) Direct login into User 2 clears all caches and drops late responses
      final inFlightB = Completer<GroupItineraryStateModel>();
      repo.deferredItineraryByGroupId['g-b'] = inFlightB;
      final pendingB =
          container.read(groupItineraryProvider.notifier).loadItinerary('g-b');

      profileRepo.currentUser = const UserProfile(id: 'u2', email: 'u2@t');
      await container
          .read(authProvider.notifier)
          .login('u2@t', 'WanderAI2026!');

      expect(container.read(groupItineraryProvider).activeGroupId, isNull);
      expect(container.read(groupItineraryProvider).itinerary, isNull);
      expect(
        container.read(groupItineraryProvider).cachedItinerariesByGroupId,
        isEmpty,
      );
      expect(container.read(groupDetailProvider).cachedGroupsById, isEmpty);

      inFlightB.complete(
        _makeItinerary('g-b', activities: ['Rò rỉ muộn từ U1']),
      );
      repo.deferredItineraryByGroupId.remove('g-b');
      await pendingB;

      expect(container.read(groupItineraryProvider).itinerary, isNull);
      expect(
        container.read(groupItineraryProvider).cachedItinerariesByGroupId,
        isEmpty,
      );

      // 4) Logout clears state too
      await container.read(groupItineraryProvider.notifier).loadItinerary('g-a');
      expect(container.read(groupItineraryProvider).itinerary, isNotNull);
      await container.read(authProvider.notifier).logout();
      expect(container.read(groupItineraryProvider).activeGroupId, isNull);
      expect(container.read(groupItineraryProvider).itinerary, isNull);
      expect(
        container.read(groupItineraryProvider).cachedItinerariesByGroupId,
        isEmpty,
      );
    },
  );

  testWidgets(
    'Same-device cross-account security: Account A opens schedule -> logs out -> unauthorized Account B logs in -> B never sees A cached schedule even during network outage (connectionError/503) or 403',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repo = _WarmCacheGroupRepo(
        groupsById: {
          'g-secret': _makeGroup('g-secret', 'Nhóm Nội Bộ Của A'),
        },
        itinerariesByGroupId: {
          'g-secret': _makeItinerary(
            'g-secret',
            activities: ['Lịch mật riêng tư của Tài khoản A'],
          ),
        },
      );
      final authRepo = _SwitchableAuthRepo();
      final profileRepo = _MutableProfileRepo(
        const UserProfile(id: 'u1', email: 'ua@gomate.vn'),
      );
      final showGroupScreen = ValueNotifier<bool>(true);
      addTearDown(showGroupScreen.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            authSocialPortProvider.overrideWithValue(const _NoopSocialPort()),
            profileRepositoryProvider.overrideWithValue(profileRepo),
            groupRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                // Keep RouterNotifier active as in the real app so session_reset runs on auth transitions
                ref.watch(routerNotifierProvider);
                return ValueListenableBuilder<bool>(
                  valueListenable: showGroupScreen,
                  builder: (_, visible, __) => visible
                      ? const GroupDetailScreen(
                          key: ValueKey('group_detail_g-secret'),
                          groupId: 'g-secret',
                        )
                      : const Scaffold(body: Text('Màn đăng nhập')),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Account A opens Lịch trình -> warm cache populated for 'g-secret'
      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();
      expect(find.text('Lịch mật riêng tư của Tài khoản A'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      expect(
        container
            .read(groupItineraryProvider)
            .cachedItinerariesByGroupId
            .containsKey('g-secret'),
        isTrue,
      );
      expect(
        container
            .read(groupDetailProvider)
            .cachedGroupsById
            .containsKey('g-secret'),
        isTrue,
      );

      // 2) Account A logs out (screen navigates away to login)
      showGroupScreen.value = false;
      await tester.pump();
      final logoutFuture = container.read(authProvider.notifier).logout();
      await tester.pumpAndSettle();
      await logoutFuture;

      expect(
        container.read(groupItineraryProvider).cachedItinerariesByGroupId,
        isEmpty,
      );
      expect(container.read(groupDetailProvider).cachedGroupsById, isEmpty);

      // 3) Unauthorized Account B logs in on the same device
      profileRepo.currentUser =
          const UserProfile(id: 'u2-outsider', email: 'ub@gomate.vn');
      final loginFuture = container
          .read(authProvider.notifier)
          .login('ub@gomate.vn', 'WanderAI2026!');
      await tester.pumpAndSettle();
      expect(await loginFuture, isTrue);

      // 4A) Device goes OFFLINE (connectionError) right when B tries to open 'g-secret'
      final offlineReq = RequestOptions(path: '/groups/g-secret');
      final offlineErr = DioException(
        requestOptions: offlineReq,
        type: DioExceptionType.connectionError,
        message: 'SocketException: Network is unreachable',
      );
      repo.groupErrorByGroupId['g-secret'] = offlineErr;
      repo.itineraryErrorByGroupId['g-secret'] = offlineErr;

      showGroupScreen.value = true;
      await tester.pumpAndSettle();

      expect(find.text('Không có kết nối mạng'), findsOneWidget);
      expect(find.text('Nhóm Nội Bộ Của A'), findsNothing);
      expect(find.text('Lịch mật riêng tư của Tài khoản A'), findsNothing);

      // 4B) Even if /groups/g-secret returns 200 (e.g. GroupMember-only without Trip access)
      // while /groups/g-secret/itinerary fails due to offline/503 network error:
      repo.groupErrorByGroupId.remove('g-secret');
      repo.itineraryErrorByGroupId['g-secret'] = _httpError(
        '/groups/g-secret/itinerary',
        503,
        errorCode: 'SERVICE_UNAVAILABLE',
      );
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lịch trình'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('group_itinerary_error_state')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('group_itinerary_refresh_error_banner')),
        findsNothing,
      );
      expect(find.text('Lịch mật riêng tư của Tài khoản A'), findsNothing);

      // 4C) Network recovers -> backend enforces 403 TRIP_ACCESS_FORBIDDEN & 403 outsider
      repo.itineraryErrorByGroupId['g-secret'] = _httpError(
        '/groups/g-secret/itinerary',
        403,
        errorCode: 'TRIP_ACCESS_FORBIDDEN',
        message: 'Bạn chưa được cấp quyền xem lịch trình chuyến đi này.',
      );
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('group_itinerary_trip_forbidden_state')),
        findsOneWidget,
      );
      expect(find.text('Lịch mật riêng tư của Tài khoản A'), findsNothing);

      repo.groupErrorByGroupId['g-secret'] = _httpError(
        '/groups/g-secret',
        403,
        message: 'Bạn không phải thành viên của nhóm này.',
      );
      final reloadForbidden =
          container.read(groupDetailProvider.notifier).loadGroup('g-secret');
      await tester.pumpAndSettle();
      await reloadForbidden;

      expect(
        find.byKey(const Key('group_detail_forbidden_state')),
        findsOneWidget,
      );
      expect(find.text('Lịch mật riêng tư của Tài khoản A'), findsNothing);
    },
  );
}
