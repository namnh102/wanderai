import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderai_mobile/core/network/network_reachability_probe.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/home/presentation/widgets/home_verified_place_tile.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/review_repository.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/presentation/place_reviews_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _FakePlaceRepo extends PlaceRepository {
  final Future<PlaceModel> Function(String id) _getById;
  _FakePlaceRepo(this._getById) : super(Dio());

  @override
  Future<PlaceModel> getPlaceById(String id) => _getById(id);
}

class _FakeReviewRepo extends ReviewRepository {
  final Future<PlaceReviewsPage> Function(String placeId, int page, int limit)
      _onGetPage;
  final Future<PlaceReviewModel> Function(
      String placeId, double rating, String content) _onCreate;
  final Future<PlaceReviewModel?> Function(
          String placeId, double rating, String content, DateTime sinceUtc)?
      _onFindMyRecent;

  _FakeReviewRepo({
    required Future<PlaceReviewsPage> Function(
            String placeId, int page, int limit)
        onGetPage,
    required Future<PlaceReviewModel> Function(
            String placeId, double rating, String content)
        onCreate,
    Future<PlaceReviewModel?> Function(
            String placeId, double rating, String content, DateTime sinceUtc)?
        onFindMyRecent,
  })  : _onGetPage = onGetPage,
        _onCreate = onCreate,
        _onFindMyRecent = onFindMyRecent,
        super(Dio());

  @override
  Future<PlaceReviewsPage> getPlaceReviewsPage(
    String placeId, {
    int page = 1,
    int limit = 20,
  }) =>
      _onGetPage(placeId, page, limit);

  @override
  Future<PlaceReviewModel> createReview({
    required String placeId,
    required double rating,
    required String content,
  }) =>
      _onCreate(placeId, rating, content);

  @override
  Future<PlaceReviewModel?> findRecentMatchingMyReview({
    required String placeId,
    required double rating,
    required String content,
    required DateTime sinceUtc,
  }) async {
    if (_onFindMyRecent != null) {
      return _onFindMyRecent!(placeId, rating, content, sinceUtc);
    }
    return null;
  }
}

class _NeverCompletingAuthRepo implements AuthRepository {
  @override
  Future<bool> restoreSession() => Completer<bool>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ControllableAuthNotifier extends AuthNotifier {
  _ControllableAuthNotifier(AuthState initial)
      : super(
          _NeverCompletingAuthRepo(),
          reachabilityProbe: const FixedNetworkReachabilityProbe(true),
        ) {
    state = initial;
  }

  void setAuthState(AuthState next) {
    state = next;
  }
}

Map<String, dynamic> _buildPlaceJson({
  String id = 'qa-place-1',
  String name = 'Bảo tàng QA Đà Nẵng',
  double? rating,
  int reviewCount = 0,
  List<Map<String, dynamic>> reviews = const [],
}) {
  return {
    'id': id,
    'name': name,
    'address': '10 Trần Phú, Hải Châu, Đà Nẵng',
    'latitude': 16.0748,
    'longitude': 108.2240,
    'isVerified': true,
    'provenanceCount': 1,
    'rating': rating,
    'reviewCount': reviewCount,
    'category': {'name': 'culture'},
    'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
    'source': {
      'name': 'OpenStreetMap',
      'sourceId': 'way/999999',
      'canonicalUrl': 'https://www.openstreetmap.org/way/999999',
    },
    'reviews': reviews,
  };
}

List<Map<String, dynamic>> _sixPublishedPlusOneUntrustedReviewsJson() {
  // 6 published reviews with ratings: 5, 4, 5, 3, 4, 3 -> sum = 24 -> average = 4.0
  final ratings = [5.0, 4.0, 5.0, 3.0, 4.0, 3.0];
  final items = <Map<String, dynamic>>[
    for (var i = 0; i < ratings.length; i++)
      {
        'id': 'qa-rev-${i + 1}',
        'rating': ratings[i],
        'trusted': true,
        'content': 'Bài đánh giá QA công bố số ${i + 1}: không gian trưng bày rõ ràng.',
        'createdAt': DateTime.utc(2026, 12, 5, 2, 30 - i).toIso8601String(),
        'user': {
          'id': 'qa-user-${i + 1}',
          'profile': {'displayName': 'Khách QA ${i + 1}'},
        },
      },
    // 7th review is NOT eligible for publication (trusted == false, 1.0 star)
    {
      'id': 'qa-rev-untrusted-7',
      'rating': 1.0,
      'trusted': false,
      'content': 'Bài chưa đủ điều kiện công bố — không được tính vào điểm hay hiện công khai.',
      'createdAt': DateTime.utc(2026, 12, 5, 2, 50).toIso8601String(),
      'user': {
        'id': 'qa-user-7',
        'profile': {'displayName': 'Khách Chờ Duyệt'},
      },
    },
  ];
  return items;
}

void main() {
  group('Place Reviews Complete Flow & 3-Surface Reconciliation', () {
    testWidgets(
      '1. Guest tapping Viết đánh giá redirects to /login with redirect back to place; 0 reviews shows Chưa có đánh giá + Viết đánh giá',
      (tester) async {
        final authNotifier =
            _ControllableAuthNotifier(const AuthState.unauthenticated());
        final place = PlaceModel.fromJson(_buildPlaceJson());

        final router = GoRouter(
          initialLocation: '/places/qa-place-1',
          routes: [
            GoRoute(
              path: '/places/:id',
              builder: (_, st) =>
                  PlaceDetailScreen(placeId: st.pathParameters['id']!),
            ),
            GoRoute(
              path: '/login',
              builder: (_, st) => Scaffold(
                body: Text(
                  'LOGIN_REDIRECT:${st.uri.queryParameters['redirect']}',
                ),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((_) => authNotifier),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 0 reviews: unified "Chưa có đánh giá" (hero + review section), no duplicate empty sentence, + write button
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_hero_rating_summary')),
            matching: find.text('Chưa có đánh giá'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_section_rating')),
            matching: find.text('Chưa có đánh giá'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('place_detail_no_reviews_notice')),
          findsNothing,
        );
        expect(
          find.text('Hiện chưa có đánh giá của khách trong dữ liệu.'),
          findsNothing,
        );
        expect(find.byKey(const Key('place_detail_write_review')), findsOneWidget);
        expect(
          find.byKey(const Key('place_detail_view_all_reviews_button')),
          findsNothing,
        );

        await tester.ensureVisible(
          find.byKey(const Key('place_detail_write_review')),
        );
        await tester.tap(find.byKey(const Key('place_detail_write_review')));
        await tester.pumpAndSettle();

        expect(find.text('LOGIN_REDIRECT:/places/qa-place-1'), findsOneWidget);
      },
    );

    testWidgets(
      '2. 1–5 published reviews display all 5 directly without Xem tất cả button',
      (tester) async {
        final fiveReviews = _sixPublishedPlusOneUntrustedReviewsJson()
            .where((r) => r['trusted'] == true)
            .take(5)
            .toList();
        // 5, 4, 5, 3, 4 -> avg 4.2, count 5 -> unified Vietnamese format "4,2 (5)" across list card, detail, and all-reviews
        final place = PlaceModel.fromJson(
          _buildPlaceJson(
            rating: 4.2,
            reviewCount: 5,
            reviews: fiveReviews,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(
                (_) => _ControllableAuthNotifier(
                  const AuthState.authenticated(userId: 'qa-u1', sessionEpoch: 1),
                ),
              ),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Column(
                children: [
                  HomeVerifiedPlaceTile(
                    place: place,
                    userPosition: null,
                    onTap: () {},
                  ),
                  const Expanded(
                    child: PlaceDetailScreen(placeId: 'qa-place-1'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(HomeVerifiedPlaceTile),
            matching: find.text('4,2 (5)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_hero_rating_summary')),
            matching: find.text('4,2 (5)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_section_rating')),
            matching: find.text('4,2 (5)'),
          ),
          findsOneWidget,
        );
        for (var i = 1; i <= 5; i++) {
          expect(
            find.textContaining('Bài đánh giá QA công bố số $i'),
            findsOneWidget,
          );
        }
        expect(
          find.byKey(const Key('place_detail_view_all_reviews_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '3. 6 published reviews (5,4,5,3,4,3 -> 4.0 from 6) + 1 untrusted: reconciles List Card, Detail Header, and All-Reviews Screen; reads 6th review and preserves PlaceDetail on Back',
      (tester) async {
        final rawAll = _sixPublishedPlusOneUntrustedReviewsJson();
        // Backend returns rating 4.0 & reviewCount 6 (excluding untrusted #7).
        // Even if raw list ever contained untrusted #7, Mobile also filters it out.
        final place = PlaceModel.fromJson(
          _buildPlaceJson(
            rating: 4.0,
            reviewCount: 6,
            reviews: rawAll,
          ),
        );

        final reviewRepo = _FakeReviewRepo(
          onGetPage: (placeId, page, limit) async {
            final parsed = rawAll
                .map(PlaceReviewModel.fromJson)
                .where((r) => r.isPublished)
                .toList();
            return PlaceReviewsPage(
              items: parsed,
              total: 6,
              page: 1,
              limit: limit,
              totalPages: 1,
            );
          },
          onCreate: (_, __, ___) => throw UnimplementedError(),
        );

        final router = GoRouter(
          initialLocation: '/list',
          routes: [
            GoRoute(
              path: '/list',
              builder: (ctx, _) => Scaffold(
                body: HomeVerifiedPlaceTile(
                  place: place,
                  userPosition: null,
                  onTap: () => ctx.push('/places/${place.id}'),
                ),
              ),
            ),
            GoRoute(
              path: '/places/:id/reviews',
              builder: (_, st) => PlaceReviewsScreen(
                placeId: st.pathParameters['id']!,
                initialPlace:
                    st.extra is PlaceModel ? st.extra as PlaceModel : null,
              ),
            ),
            GoRoute(
              path: '/places/:id',
              builder: (_, st) =>
                  PlaceDetailScreen(placeId: st.pathParameters['id']!),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(
                (_) => _ControllableAuthNotifier(
                  const AuthState.authenticated(userId: 'qa-u1', sessionEpoch: 1),
                ),
              ),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
              reviewRepositoryProvider.overrideWithValue(reviewRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Surface 1: Outer List Card shows unified Vietnamese format "4,0 (6)"
        expect(find.text('4,0 (6)'), findsOneWidget);

        // Open Place Detail
        await tester.tap(find.text('Bảo tàng QA Đà Nẵng'));
        await tester.pumpAndSettle();

        // Surface 2: Top of Place Detail hero + Review section both show identical "4,0 (6)"
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_hero_rating_summary')),
            matching: find.text('4,0 (6)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_section_rating')),
            matching: find.text('4,0 (6)'),
          ),
          findsOneWidget,
        );

        // Detail screen caps preview at 5 reviews and shows "Xem tất cả 6 đánh giá"
        expect(
          find.textContaining('Bài đánh giá QA công bố số 5'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Bài đánh giá QA công bố số 6'),
          findsNothing,
        );
        expect(
          find.textContaining('Bài chưa đủ điều kiện công bố'),
          findsNothing,
        );

        final viewAllBtn =
            find.byKey(const Key('place_detail_view_all_reviews_button'));
        expect(viewAllBtn, findsOneWidget);
        expect(find.text('Xem tất cả 6 đánh giá'), findsOneWidget);

        await tester.ensureVisible(viewAllBtn);
        await tester.tap(viewAllBtn);
        await tester.pumpAndSettle();

        // Surface 3: PlaceReviewsScreen shows identical "4,0 (6)", 6 đánh giá đã công bố, AND review #6!
        expect(find.text('Tất cả đánh giá'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('place_reviews_rating_view')),
            matching: find.text('4,0 (6)'),
          ),
          findsOneWidget,
        );
        expect(find.text('6 đánh giá đã công bố'), findsOneWidget);

        // Scroll if needed to read review #6
        await tester.scrollUntilVisible(
          find.textContaining('Bài đánh giá QA công bố số 6'),
          180,
          scrollable: find.descendant(
            of: find.byKey(const Key('place_reviews_scroll_view')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(
          find.textContaining('Bài đánh giá QA công bố số 6'),
          findsOneWidget,
        );
        // Untrusted #7 never appears
        expect(
          find.textContaining('Bài chưa đủ điều kiện công bố'),
          findsNothing,
        );

        // Tap Back -> returns to exact PlaceDetailScreen ('Bảo tàng QA Đà Nẵng')
        await tester.tap(find.byKey(const Key('place_reviews_back_button')));
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết địa điểm'), findsOneWidget);
        expect(find.text('Bảo tàng QA Đà Nẵng'), findsOneWidget);
        expect(find.text('Xem tất cả 6 đánh giá'), findsOneWidget);
      },
    );

    testWidgets(
      '4. Submission hardening: double-tap single-flight, offline error keeps draft across sheet reopen, lost-response retry deduplicates via /reviews/my, and pending-moderation status is communicated',
      (tester) async {
        var postCalls = 0;
        var myReviewCheckCalls = 0;
        var failNetwork = true;
        PlaceReviewModel? serverSavedOnLostResponse;
        Completer<PlaceReviewModel>? slowSubmitCompleter;

        final place = PlaceModel.fromJson(_buildPlaceJson());
        final reviewRepo = _FakeReviewRepo(
          onGetPage: (_, __, limit) async => PlaceReviewsPage(
            items: const [],
            total: 0,
            page: 1,
            limit: limit,
            totalPages: 1,
          ),
          onFindMyRecent: (placeId, rating, content, sinceUtc) async {
            myReviewCheckCalls++;
            return serverSavedOnLostResponse;
          },
          onCreate: (placeId, rating, content) async {
            postCalls++;
            if (slowSubmitCompleter != null) {
              return slowSubmitCompleter.future;
            }
            if (failNetwork) {
              // Simulate lost response: server saved the review, but connection dropped before 201 reached client
              serverSavedOnLostResponse = PlaceReviewModel(
                id: 'rev-dedup-1',
                rating: rating,
                content: content,
                authorName: 'Khách QA',
                createdAt: DateTime.now().toUtc(),
                trusted: false, // Pending moderation!
              );
              throw DioException(
                requestOptions: RequestOptions(path: '/reviews'),
                type: DioExceptionType.connectionError,
              );
            }
            return PlaceReviewModel(
              id: 'rev-fresh-2',
              rating: rating,
              content: content,
              authorName: 'Khách QA',
              createdAt: DateTime.now().toUtc(),
              trusted: true,
            );
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(
                (_) => _ControllableAuthNotifier(
                  const AuthState.authenticated(userId: 'user-a', sessionEpoch: 1),
                ),
              ),
              networkReachabilityProbeProvider.overrideWithValue(
                const FixedNetworkReachabilityProbe(false),
              ),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
              reviewRepositoryProvider.overrideWithValue(reviewRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const PlaceDetailScreen(placeId: 'qa-place-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open review sheet (center button at 40% viewport height)
        final writeBtn = find.byKey(const Key('place_detail_write_review'));
        await Scrollable.ensureVisible(
          tester.element(writeBtn),
          alignment: 0.4,
        );
        await tester.pumpAndSettle();
        await tester.tap(writeBtn);
        await tester.pumpAndSettle();

        // Select 4 stars & enter content
        await tester.tap(find.byKey(const Key('review_star_4')));
        await tester.pump();
        expect(find.text('Đã chọn: 4/5 sao'), findsOneWidget);

        const draftText =
            'Trải nghiệm thực tế rất đáng giá, nhân viên hướng dẫn tận tình.';
        await tester.enterText(
          find.byKey(const Key('review_content_input')),
          draftText,
        );
        await tester.pump();

        // Test rapid double-tap while request is in-flight -> strictly 1 POST call!
        slowSubmitCompleter = Completer<PlaceReviewModel>();
        await tester.tap(find.byKey(const Key('review_submit_button')));
        await tester.tap(
          find.byKey(const Key('review_submit_button')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(postCalls, 1);

        // Fail the in-flight request with connection drop (lost response!)
        slowSubmitCompleter.completeError(
          DioException(
            requestOptions: RequestOptions(path: '/reviews'),
            type: DioExceptionType.connectionError,
          ),
        );
        slowSubmitCompleter = null;
        serverSavedOnLostResponse = PlaceReviewModel(
          id: 'rev-dedup-1',
          rating: 4.0,
          content: draftText,
          authorName: 'Khách QA',
          createdAt: DateTime.now().toUtc(),
          trusted: false, // Pending moderation!
        );
        await tester.pumpAndSettle();

        // Offline warning shown, draft + 4 stars preserved!
        expect(find.textContaining('Không có kết nối mạng'), findsOneWidget);
        expect(find.text(draftText), findsOneWidget);
        expect(find.text('Đã chọn: 4/5 sao'), findsOneWidget);
        expect(find.text('Gửi lại đánh giá'), findsOneWidget);

        // Close sheet and reopen -> draft & 4 stars STILL preserved for User A!
        await tester.tap(find.byKey(const Key('review_sheet_close_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('place_detail_write_review')));
        await tester.pumpAndSettle();
        expect(find.text(draftText), findsOneWidget);
        expect(find.text('Đã chọn: 4/5 sao'), findsOneWidget);
        expect(
          find.byKey(const Key('review_restored_draft_notice')),
          findsOneWidget,
        );

        // Now network recovers & user taps Gửi đánh giá (retry) -> reconciles via /reviews/my WITHOUT calling POST a 2nd time!
        failNetwork = false;
        await tester.tap(find.byKey(const Key('review_submit_button')));
        await tester.pumpAndSettle();

        expect(myReviewCheckCalls, 1);
        expect(postCalls, 1); // STILL 1 POST call: zero duplicate review created!
        // Pending moderation snackbar shown clearly because trusted == false
        expect(
          find.textContaining('đang chờ duyệt trước khi hiển thị công khai'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '5. Real UX at 360dp + 1.3x large font + open keyboard + long multi-paragraph review + Account A -> Account B draft isolation',
      (tester) async {
        // Configure 360dp narrow viewport and 1.3x text scale; open keyboard when writing
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        var keyboardBottomInset = 0.0;
        late StateSetter setHostMediaState;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        final authNotifier = _ControllableAuthNotifier(
          const AuthState.authenticated(userId: 'account-A', sessionEpoch: 1),
        );
        final place = PlaceModel.fromJson(_buildPlaceJson());
        late WidgetRef capturedRef;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((_) => authNotifier),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
              reviewRepositoryProvider.overrideWithValue(
                _FakeReviewRepo(
                  onGetPage: (_, __, limit) async => PlaceReviewsPage(
                    items: const [],
                    total: 0,
                    page: 1,
                    limit: limit,
                    totalPages: 1,
                  ),
                  onCreate: (_, __, ___) => throw DioException(
                    requestOptions: RequestOptions(path: '/reviews'),
                    type: DioExceptionType.connectionError,
                  ),
                ),
              ),
            ],
            child: StatefulBuilder(
              builder: (context, setState) {
                setHostMediaState = setState;
                return Consumer(
                  builder: (context, ref, _) {
                    capturedRef = ref;
                    return MaterialApp(
                      theme: AppTheme.lightTheme,
                      builder: (ctx, child) => MediaQuery(
                        data: MediaQuery.of(ctx).copyWith(
                          size: const Size(360, 780),
                          viewInsets:
                              EdgeInsets.only(bottom: keyboardBottomInset),
                          textScaler: const TextScaler.linear(1.3),
                        ),
                        child: child!,
                      ),
                      home: const PlaceDetailScreen(placeId: 'qa-place-1'),
                    );
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final writeBtn = find.byKey(const Key('place_detail_write_review'));
        await Scrollable.ensureVisible(
          tester.element(writeBtn),
          alignment: 0.4,
        );
        await tester.pumpAndSettle();
        await tester.tap(writeBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Now open soft keyboard (260dp bottom inset) on 360dp + 1.3x large-font screen!
        setHostMediaState(() {
          keyboardBottomInset = 260.0;
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Account A selects 3 stars and enters a long 6-paragraph review
        await tester.tap(find.byKey(const Key('review_star_3')));
        await tester.pump();
        final longDraftA = List.generate(
          6,
          (i) =>
              'Đoạn ${i + 1} của Tài khoản A: Bảo tàng có lối đi thoáng, bảng thuyết minh song ngữ dễ đọc cho gia đình.',
        ).join('\n\n');
        await tester.enterText(
          find.byKey(const Key('review_content_input')),
          longDraftA,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Sticky submit button remains readable & visible right above keyboard without overflow!
        expect(find.byKey(const Key('review_submit_button')), findsOneWidget);
        expect(find.text('Gửi đánh giá'), findsOneWidget);

        // Sheet body scrolls cleanly back to close button (note: EditableText inside sheet also has its own Scrollable!)
        await tester.scrollUntilVisible(
          find.byKey(const Key('review_sheet_close_button')),
          -120,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('review_sheet_scroll_view')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        setHostMediaState(() {
          keyboardBottomInset = 0.0;
        });
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('review_sheet_close_button')));
        await tester.pumpAndSettle();

        // Switch from Account A -> Account B on the same device!
        authNotifier.setAuthState(const AuthState.unauthenticated());
        expect(capturedRef.exists(authProvider), isTrue);
        authNotifier.setAuthState(
          const AuthState.authenticated(userId: 'account-B', sessionEpoch: 2),
        );
        await tester.pumpAndSettle();

        // Account B opens Viết đánh giá on the exact same place -> Account A's draft MUST NOT appear!
        await Scrollable.ensureVisible(
          tester.element(writeBtn),
          alignment: 0.4,
        );
        await tester.pumpAndSettle();
        await tester.tap(writeBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.textContaining('Tài khoản A'), findsNothing);
        expect(find.text('Đã chọn: 5/5 sao'), findsOneWidget);
        expect(
          find.byKey(const Key('review_restored_draft_notice')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '6. Paginated >20 published reviews load next page so 22nd review is readable',
      (tester) async {
        final all22 = List.generate(
          22,
          (i) => PlaceReviewModel(
            id: 'rev-p-${i + 1}',
            rating: 4.0,
            content: 'Đánh giá phân trang số ${i + 1}',
            authorName: 'Khách ${i + 1}',
            trusted: true,
          ),
        );
        final place = PlaceModel.fromJson(
          _buildPlaceJson(rating: 4.0, reviewCount: 22),
        );
        final reviewRepo = _FakeReviewRepo(
          onGetPage: (placeId, page, limit) async {
            final start = (page - 1) * 20;
            final slice = all22.skip(start).take(20).toList();
            return PlaceReviewsPage(
              items: slice,
              total: 22,
              page: page,
              limit: 20,
              totalPages: 2,
            );
          },
          onCreate: (_, __, ___) => throw UnimplementedError(),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(
                (_) => _ControllableAuthNotifier(
                  const AuthState.authenticated(userId: 'u1', sessionEpoch: 1),
                ),
              ),
              placeDetailPollIntervalProvider.overrideWithValue(null),
              placeRepositoryProvider.overrideWithValue(
                _FakePlaceRepo((_) async => place),
              ),
              reviewRepositoryProvider.overrideWithValue(reviewRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: PlaceReviewsScreen(placeId: 'qa-place-1', initialPlace: place),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('22 đánh giá đã công bố'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Đánh giá phân trang số 22'),
          250,
          scrollable: find.descendant(
            of: find.byKey(const Key('place_reviews_scroll_view')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Đánh giá phân trang số 22'), findsOneWidget);
      },
    );
  });
}
