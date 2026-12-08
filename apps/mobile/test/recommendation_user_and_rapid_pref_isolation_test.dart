import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/network/network_reachability_probe.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/profile/data/profile_models.dart';
import 'package:wanderai_mobile/features/profile/data/profile_repository.dart';
import 'package:wanderai_mobile/features/profile/providers/profile_provider.dart';
import 'package:wanderai_mobile/features/recommendations/data/recommendation_models.dart';
import 'package:wanderai_mobile/features/recommendations/data/recommendation_repository.dart';
import 'package:wanderai_mobile/features/recommendations/providers/recommendation_provider.dart';

class _TestAuthNotifier extends AuthNotifier {
  final SessionEpochController epochController;

  _TestAuthNotifier(
    AuthState initial, {
    required this.epochController,
  }) : super(
          _NoopAuthRepo(initiallyAuthenticated: initial.status == AuthStatus.authenticated),
          epochController: epochController,
          reachabilityProbe: const _OnlineProbe(),
        ) {
    state = initial;
  }

  void switchSession({
    required AuthStatus status,
    String? userId,
  }) {
    final nextEpoch = epochController.advance();
    if (status == AuthStatus.authenticated) {
      state = AuthState.authenticated(
        sessionEpoch: nextEpoch,
        userId: userId,
      );
    } else {
      state = AuthState.unauthenticated(sessionEpoch: nextEpoch);
    }
  }
}

class _NoopAuthRepo extends AuthRepository {
  final bool initiallyAuthenticated;
  _NoopAuthRepo({required this.initiallyAuthenticated}) : super(Dio());

  @override
  Future<bool> restoreSession() async => initiallyAuthenticated;
}

class _OnlineProbe implements NetworkReachabilityProbe {
  const _OnlineProbe();

  @override
  Future<bool> hasInternetAccess() async => true;
}

class _QueueRecommendationRepo extends RecommendationRepository {
  final List<Completer<RecommendationResult>> pendingCompleters = [];
  final List<String> callLog = [];

  _QueueRecommendationRepo() : super(Dio());

  @override
  Future<RecommendationResult> fetch({
    required String destination,
    int topK = RecommendationRepository.defaultTopK,
    String model = RecommendationRepository.defaultModel,
  }) {
    final c = Completer<RecommendationResult>();
    pendingCompleters.add(c);
    callLog.add('$destination#${pendingCompleters.length}');
    return c.future;
  }
}

class _QueueProfileRepo extends ProfileRepository {
  UserProfile currentUser;
  final List<Completer<TravelPreferences>> saveCompleters = [];
  final List<List<String>> requestedSaveInterests = [];

  _QueueProfileRepo(this.currentUser) : super(Dio());

  @override
  Future<UserProfile> getProfile() async => currentUser;

  @override
  Future<TravelPreferences> updatePreferences(TravelPreferences preferences) {
    requestedSaveInterests.add(List<String>.from(preferences.interests));
    final c = Completer<TravelPreferences>();
    saveCompleters.add(c);
    return c.future;
  }
}

RecommendationResult _makeRecoResult({
  required String placeId,
  required String name,
  required String category,
  required String interestKey,
  required String reasonVi,
}) {
  return RecommendationResult.fromJson({
    'recommendations': [
      {
        'place_id': placeId,
        'name': name,
        'destination': 'Đà Nẵng',
        'destination_slug': 'da-nang',
        'category': category,
        'score': 0.91,
        'rank': 1,
        'matched_interests': [interestKey],
        'explanation': {
          'reason_code': 'PREFERENCE_TAXONOMY_MATCH',
          'matched_interests': [interestKey],
          'matched_taxonomy': ['MATCH'],
          'text': reasonVi,
        },
        'strategy': 'rec-a1_content_match',
      },
    ],
    'metadata': {
      'algorithm': 'Cosine Content-Based Baseline',
      'model': 'rec-a1',
      'destination_filter': 'da-nang',
      'total_candidates': 289,
      'returned_count': 1,
      'cold_start': false,
    },
  });
}

void main() {
  group('Việc 7 — Cô lập recommendationProvider theo người dùng (A -> B) & 2 lần đổi sở thích nhanh', () {
    test(
      '1. A chọn Văn hóa, gửi yêu cầu, đăng xuất khi còn đang tải -> B đăng nhập chọn Ẩm thực: phản hồi đến muộn của A tuyệt đối KHÔNG xuất hiện cho B',
      () async {
        final epochCtrl = SessionEpochController();
        final authNotifier = _TestAuthNotifier(
          const AuthState.authenticated(sessionEpoch: 0, userId: 'user-A'),
          epochController: epochCtrl,
        );
        final recoRepo = _QueueRecommendationRepo();

        final container = ProviderContainer(
          overrides: [
            sessionEpochControllerProvider.overrideWithValue(epochCtrl),
            authProvider.overrideWith((_) => authNotifier),
            recommendationRepositoryProvider.overrideWithValue(recoRepo),
          ],
        );
        addTearDown(container.dispose);

        // Mount authProvider so userId is tracked alongside SessionEpochController
        expect(container.read(authProvider).userId, 'user-A');

        // User A (Văn hóa) starts fetching recommendations
        final futureA = container.read(recommendationProvider.notifier).load();
        expect(
          container.read(recommendationProvider).status,
          RecommendationStatus.loading,
        );
        expect(recoRepo.pendingCompleters.length, 1);

        // User A logs out WHILE request #1 is still in-flight!
        authNotifier.switchSession(status: AuthStatus.unauthenticated);
        expect(
          container.read(recommendationProvider).status,
          RecommendationStatus.initial,
        );
        expect(container.read(recommendationProvider).result, isNull);

        // User B logs in (Ẩm thực)
        authNotifier.switchSession(
          status: AuthStatus.authenticated,
          userId: 'user-B',
        );
        expect(
          container.read(recommendationProvider).status,
          RecommendationStatus.initial,
        );
        expect(container.read(recommendationProvider).result, isNull);

        // User A's delayed network response (Văn hóa: Bảo tàng Đà Nẵng) arrives LATE while B is active
        recoRepo.pendingCompleters[0].complete(
          _makeRecoResult(
            placeId: 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            name: 'Bảo tàng Đà Nẵng',
            category: 'culture',
            interestKey: 'culture_history',
            reasonVi: 'Phù hợp sở thích Văn hóa của A.',
          ),
        );
        await futureA;

        // CRITICAL: B MUST NOT see A's late response even before B starts B's own fetch!
        expect(
          container.read(recommendationProvider).status,
          RecommendationStatus.initial,
        );
        expect(container.read(recommendationProvider).result, isNull);

        // Now B loads B's own Ẩm thực recommendations
        final futureB = container.read(recommendationProvider.notifier).load();
        expect(recoRepo.pendingCompleters.length, 2);
        recoRepo.pendingCompleters[1].complete(
          _makeRecoResult(
            placeId: 'a302989c-08f1-5ca2-8022-a84c1a424018',
            name: 'Chợ Cồn',
            category: 'market',
            interestKey: 'food_cuisine',
            reasonVi: 'Phù hợp sở thích Ẩm thực của B.',
          ),
        );
        await futureB;

        final stateB = container.read(recommendationProvider);
        expect(stateB.status, RecommendationStatus.success);
        expect(stateB.ownerSessionKey, 'epoch:2:user-B');
        expect(stateB.result!.recommendations.single.name, 'Chợ Cồn');
      },
    );

    test(
      '2. A đăng xuất khi đang tải, B đăng nhập và gửi yêu cầu ngay trước khi phản hồi muộn của A kịp về -> B chỉ nhận kết quả Ẩm thực của B',
      () async {
        final epochCtrl = SessionEpochController();
        final authNotifier = _TestAuthNotifier(
          const AuthState.authenticated(sessionEpoch: 0, userId: 'user-A'),
          epochController: epochCtrl,
        );
        final recoRepo = _QueueRecommendationRepo();

        final container = ProviderContainer(
          overrides: [
            sessionEpochControllerProvider.overrideWithValue(epochCtrl),
            authProvider.overrideWith((_) => authNotifier),
            recommendationRepositoryProvider.overrideWithValue(recoRepo),
          ],
        );
        addTearDown(container.dispose);
        expect(container.read(authProvider).userId, 'user-A');

        final futureA = container.read(recommendationProvider.notifier).load();
        authNotifier.switchSession(status: AuthStatus.unauthenticated);
        authNotifier.switchSession(
          status: AuthStatus.authenticated,
          userId: 'user-B',
        );
        final futureB = container.read(recommendationProvider.notifier).load();

        // B resolves first, then A resolves late -> A's late completion MUST NOT overwrite B!
        recoRepo.pendingCompleters[1].complete(
          _makeRecoResult(
            placeId: 'food-b-1',
            name: 'Bánh tráng cuốn thịt heo Trần',
            category: 'restaurant',
            interestKey: 'food_cuisine',
            reasonVi: 'Phù hợp sở thích Ẩm thực của B.',
          ),
        );
        await futureB;

        recoRepo.pendingCompleters[0].complete(
          _makeRecoResult(
            placeId: 'culture-a-1',
            name: 'Bảo tàng Điêu khắc Chăm',
            category: 'museum',
            interestKey: 'culture_history',
            reasonVi: 'Phù hợp sở thích Văn hóa của A.',
          ),
        );
        await futureA;

        final finalState = container.read(recommendationProvider);
        expect(finalState.status, RecommendationStatus.success);
        expect(
          finalState.result!.recommendations.single.placeId,
          'food-b-1',
        );
      },
    );

    test(
      '3. Hai lần đổi sở thích rất nhanh trong cùng một tài khoản (Văn hóa -> Ẩm thực, phản hồi Văn hóa về muộn hơn Ẩm thực): lựa chọn mới nhất quyết định kết quả cuối',
      () async {
        final epochCtrl = SessionEpochController();
        final profileRepo = _QueueProfileRepo(
          const UserProfile(
            id: 'user-same',
            email: 'same@wanderai.test',
            displayName: 'Same User',
            preferences: TravelPreferences(interests: []),
          ),
        );
        final recoRepo = _QueueRecommendationRepo();

        final container = ProviderContainer(
          overrides: [
            sessionEpochControllerProvider.overrideWithValue(epochCtrl),
            profileRepositoryProvider.overrideWithValue(profileRepo),
            recommendationRepositoryProvider.overrideWithValue(recoRepo),
          ],
        );
        addTearDown(container.dispose);

        // Trigger profileProvider creation and wait for initial loadProfile()
        final profileNotifier = container.read(profileProvider.notifier);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          container.read(profileProvider).status,
          ProfileEditStatus.loaded,
        );

        // User already opened recommendations screen once (initial cold-start loaded)
        final initLoad = container.read(recommendationProvider.notifier).load();
        recoRepo.pendingCompleters[0].complete(
          _makeRecoResult(
            placeId: 'cold-0',
            name: 'Cầu Rồng',
            category: 'attraction',
            interestKey: 'sightseeing',
            reasonVi: 'Khởi đầu tại Đà Nẵng.',
          ),
        );
        await initLoad;
        expect(
          container.read(recommendationProvider).result!.recommendations.single.placeId,
          'cold-0',
        );

        // Rapid change #1: Select Văn hóa (culture_history) -> tap Save #1 (slow network!)
        profileNotifier.toggleInterest('culture_history');
        final save1Future = profileNotifier.savePreferences();

        // Rapid change #2 IMMEDIATELY before Save #1 finishes: switch to Ẩm thực (food_cuisine) -> tap Save #2 (fast!)
        profileNotifier.toggleInterest('culture_history');
        profileNotifier.toggleInterest('food_cuisine');
        final save2Future = profileNotifier.savePreferences();

        expect(profileRepo.requestedSaveInterests, [
          ['culture_history'],
          ['food_cuisine'],
        ]);

        // Fast Save #2 (food_cuisine) completes FIRST -> triggers recommendation reload #2 (completers[1])
        profileRepo.saveCompleters[1].complete(
          const TravelPreferences(interests: ['food_cuisine']),
        );
        final save2Ok = await save2Future;
        expect(save2Ok, isTrue);
        expect(recoRepo.pendingCompleters.length, 2);

        // Slow Save #1 (culture_history) arrives LATE -> MUST be ignored and NOT trigger another stale reload!
        profileRepo.saveCompleters[0].complete(
          const TravelPreferences(interests: ['culture_history']),
        );
        final save1Ok = await save1Future;
        expect(save1Ok, isFalse);
        expect(
          container.read(profileProvider).persistedPreferences!.interests,
          ['food_cuisine'],
        );
        expect(recoRepo.pendingCompleters.length, 2);

        // Recommendation reload for newest choice (food_cuisine) completes
        recoRepo.pendingCompleters[1].complete(
          _makeRecoResult(
            placeId: 'food-latest-2',
            name: 'Chợ Cồn',
            category: 'market',
            interestKey: 'food_cuisine',
            reasonVi: 'Phù hợp sở thích Ẩm thực mới nhất.',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final finalReco = container.read(recommendationProvider);
        expect(finalReco.status, RecommendationStatus.success);
        expect(
          finalReco.result!.recommendations.single.placeId,
          'food-latest-2',
        );
      },
    );
  });
}
