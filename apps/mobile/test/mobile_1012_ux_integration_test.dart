import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/core/utils/osm_opening_hours_vi.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/home/presentation/home_screen.dart';
import 'package:wanderai_mobile/features/home/providers/home_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/map/data/destination_model.dart';
import 'package:wanderai_mobile/features/map/data/offline_map_models.dart';
import 'package:wanderai_mobile/features/map/data/offline_tile_store.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/presentation/map_screen.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/review_repository.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/profile/data/profile_models.dart';
import 'package:wanderai_mobile/features/profile/data/profile_repository.dart';
import 'package:wanderai_mobile/features/profile/presentation/profile_screen.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _ConfigurableLocationService implements CachedLocationService {
  LocationPermissionState permission;
  LocationFix? freshFix;

  _ConfigurableLocationService({
    this.permission = LocationPermissionState.denied,
    this.freshFix,
  });

  @override
  Future<LocationPermissionState> checkPermission() async => permission;

  @override
  Future<LocationPermissionState> requestPermission() async => permission;

  @override
  Future<bool> isServiceEnabled() async => true;

  @override
  Future<LocationFix> currentFix() async {
    if (freshFix != null) return freshFix!;
    throw Exception('No fresh GPS fix');
  }

  @override
  Future<LocationFix?> lastKnownFix() async => null;

  @override
  Future<LatLng> currentPosition() async => (await currentFix()).position;

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<bool> openLocationSettings() async => true;
}

class _NoopOfflineTileStore extends OfflineTileStore {
  @override
  Future<OfflineRegionManifest?> loadManifest(String regionId) async => null;

  @override
  Future<Uint8List?> readTileBytes(int z, int x, int y) async => null;
}

class _FailingTileDioAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
      message: 'Tile server unreachable on weak 4G',
    );
  }

  @override
  void close({bool force = false}) {}
}

class _MockExploreBackendAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/destinations') {
      return _json({
        'success': true,
        'data': {
          'items': [
            {
              'id': 'dest-dn',
              'name': 'Đà Nẵng',
              'slug': 'da-nang',
              'province': 'Đà Nẵng',
              'region': 'central',
              'isPopular': true,
              '_count': {'places': 293},
            },
            {
              'id': 'dest-hl',
              'name': 'Hạ Long',
              'slug': 'ha-long',
              'province': 'Quảng Ninh',
              'region': 'north',
              'isPopular': true,
              '_count': {'places': 189},
            },
          ],
        },
      });
    }
    if (options.path == '/places/nearby') {
      // Deliberately injects a 557.1 km Đà Nẵng outlier between two ~1 km Hạ Long places!
      return _json({
        'success': true,
        'data': [
          {
            'id': 'hl-near-1',
            'name': 'Nhà hàng Hồng Hạnh 3',
            'address': '50 Hạ Long, Bãi Cháy, Hạ Long',
            'latitude': 20.9550,
            'longitude': 107.0800,
            'categoryName': 'restaurant',
            'destinationName': 'Hạ Long',
            'openingHours': 'Mo-Su 09:00-22:00',
            'isVerified': true,
            'distanceKm': 0.65,
          },
          {
            'id': 'dn-outlier-557',
            'name': 'Bánh Xèo Bà Dưỡng Đà Nẵng',
            'address': '280/23 Hoàng Diệu, Hải Châu, Đà Nẵng',
            'latitude': 16.0569,
            'longitude': 108.2128,
            'categoryName': 'restaurant',
            'destinationName': 'Đà Nẵng',
            'isVerified': true,
            'distanceKm': 557.1,
          },
          {
            'id': 'hl-near-2',
            'name': 'Bảo tàng Quảng Ninh',
            'address': 'Trần Quốc Nghiễn, Hồng Gai, Hạ Long',
            'latitude': 20.9487,
            'longitude': 107.0975,
            'categoryName': 'culture',
            'destinationName': 'Hạ Long',
            'openingHours': 'Tu-Su 08:00-17:00',
            'isVerified': true,
            'distanceKm': 1.32,
          },
        ],
      });
    }
    if (options.path == '/places') {
      final cat = options.queryParameters['category']?.toString();
      final all = [
        {
          'id': 'dn-rest-1',
          'name': 'Mì Quảng Bà Mua',
          'address': '19 Trần Bình Trọng, Hải Châu, Đà Nẵng',
          'latitude': 16.0680,
          'longitude': 108.2205,
          'category': {'name': 'restaurant'},
          'destination': {'id': 'dest-dn', 'name': 'Đà Nẵng'},
          'openingHours': 'Mo-Su 06:30-21:30',
          'isVerified': true,
          'provenanceCount': 1,
        },
        {
          'id': 'hl-rest-1',
          'name': 'Nhà hàng Hồng Hạnh 3',
          'address': '50 Hạ Long, Bãi Cháy, Hạ Long',
          'latitude': 20.9550,
          'longitude': 107.0800,
          'category': {'name': 'restaurant'},
          'destination': {'id': 'dest-hl', 'name': 'Hạ Long'},
          'openingHours': 'Mo-Su 09:00-22:00',
          'isVerified': true,
          'provenanceCount': 1,
        },
      ];
      final filtered = cat == null
          ? all
          : all.where((p) => (p['category'] as Map)['name'] == cat).toList();
      return _json({'success': true, 'data': {'items': filtered}});
    }
    if (options.path == '/users/me') {
      return _json({
        'success': true,
        'data': {
          'id': 'u-1',
          'email': 'khach@gomate.vn',
          'profile': {'displayName': 'Lan Phương'},
          'preferences': {
            'interests': ['food_cuisine'],
          },
        },
      });
    }
    return _json({'success': true, 'data': {'items': []}});
  }

  ResponseBody _json(Map<String, dynamic> payload) {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubMapPlaceRepo extends PlaceRepository {
  _StubMapPlaceRepo() : super(Dio());

  @override
  Future<List<DestinationModel>> getDestinations({int limit = 50}) async => const [
        DestinationModel(
          id: 'dest-hn',
          slug: 'ha-noi',
          name: 'Hà Nội',
          latitude: 21.0285,
          longitude: 105.8542,
        ),
        DestinationModel(
          id: 'dest-dn',
          slug: 'da-nang',
          name: 'Đà Nẵng',
          latitude: 16.0544,
          longitude: 108.2022,
        ),
        DestinationModel(
          id: 'dest-hl',
          slug: 'ha-long',
          name: 'Hạ Long',
          latitude: 20.9516,
          longitude: 107.0852,
        ),
      ];

  @override
  Future<List<PlaceModel>> getPlaces({
    int page = 1,
    int limit = 50,
    String? search,
    String? category,
    String? destinationId,
    bool verifiedOnly = true,
  }) async =>
      page == 1
          ? [
              PlaceModel.fromJson({
                'id': 'dn-dragon',
                'name': 'Cầu Rồng Đà Nẵng',
                'address': 'Đường Nguyễn Văn Linh, Hải Châu, Đà Nẵng',
                'latitude': 16.0612,
                'longitude': 108.2272,
                'categoryName': 'attraction',
                'destinationName': 'Đà Nẵng',
                'isVerified': true,
              }),
            ]
          : const [];
}

class _StubAuthRepo extends AuthRepository {
  _StubAuthRepo() : super(Dio());

  @override
  Future<bool> restoreSession() async => true;
}

class _StubProfileRepo extends ProfileRepository {
  _StubProfileRepo() : super(Dio());

  @override
  Future<UserProfile> getProfile() async => const UserProfile(
        id: 'u-1',
        email: 'lanphuong@gomate.vn',
        displayName: 'Lan Phương',
        preferences: TravelPreferences(
          interests: ['food_cuisine', 'culture_history'],
          budgetMin: 1500000,
          budgetMax: 5000000,
        ),
      );
}

class _StubTripRepo extends TripRepository {
  _StubTripRepo() : super(Dio());

  @override
  Future<List<TripModel>> getMyTrips() async => [
        TripModel(
          id: 'trip-dn-1',
          userId: 'u-1',
          title: 'Vi vu Đà Nẵng cuối tuần',
          destinationName: 'Đà Nẵng',
          startDate: DateTime(2026, 12, 10),
          itineraries: const [
            ItineraryModel(
              id: 'itin-1',
              tripId: 'trip-dn-1',
              dayNumber: 1,
              items: [
                ItineraryItemModel(
                  id: 'item-1',
                  itineraryId: 'itin-1',
                  placeId: 'p-ba-mua',
                  placeName: 'Mì Quảng Bà Mua',
                  placeAddress: '19 Trần Bình Trọng, Đà Nẵng',
                  orderIndex: 0,
                  activity: 'Ăn trưa Mì Quảng Bà Mua',
                ),
              ],
            ),
          ],
        ),
      ];
}

class _StubReviewRepo extends ReviewRepository {
  _StubReviewRepo() : super(Dio());

  @override
  Future<List<MyPlaceReviewItem>> getMyReviews({
    int page = 1,
    int limit = 20,
  }) async =>
      [
        MyPlaceReviewItem(
          id: 'rev-1',
          placeId: 'p-ba-mua',
          placeName: 'Mì Quảng Bà Mua',
          rating: 5.0,
          content: 'Nước dùng đậm đà, rau sống tươi sạch.',
          trusted: true,
          createdAt: DateTime(2026, 12, 5),
        ),
      ];
}

void main() {
  group('Item 6 — OSM Opening Hours Vietnamese, Author Cleanup & Single Date', () {
    test('translates OSM opening_hours rules to natural Vietnamese and falls back safely', () {
      expect(
        humanizeOsmOpeningHoursVi('Tu-Su 08:00-17:00'),
        'Thứ Ba – Chủ Nhật: 08:00–17:00',
      );
      expect(
        humanizeOsmOpeningHoursVi('Mo-Su 07:30-11:30, 13:30-17:00; Mo off'),
        'Hằng ngày: 07:30–11:30, 13:30–17:00 · Thứ Hai: Nghỉ',
      );
      expect(
        humanizeOsmOpeningHoursVi('24/7'),
        'Mở cửa cả ngày (24/7)',
      );
      expect(
        humanizeOsmOpeningHoursVi('By appointment only'),
        'By appointment only',
      );
    });

    test('strips Wikimedia HTML & User: prefix from author attribution', () {
      expect(
        cleanAttributionAuthorName(
          '<a href="//commons.wikimedia.org/wiki/User:NguyenVanA">User:NguyenVanA</a> (talk | contribs)',
        ),
        'NguyenVanA',
      );
    });

    testWidgets(
      'PlaceDetailView renders humanized OSM hours, single checkedDate, clean author + attribution link at 360dp 1.3x',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? openedUrl;
        final place = PlaceModel.fromJson({
          'id': 'p-bt-dn',
          'name': 'Bảo tàng Đà Nẵng',
          'address': '42 Bạch Đằng, Hải Châu, Đà Nẵng',
          'latitude': 16.0777,
          'longitude': 108.2219,
          'coverImage': 'https://upload.wikimedia.org/wikipedia/commons/test.jpg',
          'images': ['https://upload.wikimedia.org/wikipedia/commons/test.jpg'],
          'openingHours': 'Tu-Su 08:00-17:00',
          'isVerified': true,
          'source': {
            'name': 'OpenStreetMap',
            'sourceId': 'way/123',
            'canonicalUrl': 'https://www.openstreetmap.org/way/123',
            'license': 'ODbL 1.0',
            'attribution': '© OpenStreetMap contributors',
          },
          'enrichmentMeta': {
            'imageAttributions': [
              {
                'url': 'https://upload.wikimedia.org/wikipedia/commons/test.jpg',
                'commonsPageUrl':
                    'https://commons.wikimedia.org/wiki/File:Test.jpg',
                'artist': '<a href="https://commons.wikimedia.org">User:Minh Hoàng</a>',
                'license': 'CC BY-SA 4.0',
              },
            ],
          },
          'operationalProvenance': {
            'checkedDate': '2026-11-27',
            'checkedDateDisplay': '27/11/2026',
            'primarySourceName': 'Cổng du lịch Đà Nẵng',
            'primarySourceUrl': 'https://danangfantasticity.com',
            'ticketPriceStatus': 'verified',
            'ticketPriceSummary': '20.000đ/người lớn',
          },
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  textScaler: TextScaler.linear(1.3),
                ),
                child: Scaffold(
                  body: PlaceDetailView(
                    place: place,
                    onOpenUrl: (u) => openedUrl = u,
                    onDirections: () {},
                    onSaveToTrip: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Thứ Ba – Chủ Nhật: 08:00–17:00'), findsOneWidget);
        expect(find.text('Ngày kiểm tra: 27/11/2026'), findsOneWidget);
        expect(find.textContaining('27/11/2026 (2026-11-27)'), findsNothing);
        expect(find.textContaining('Tác giả: Minh Hoàng'), findsOneWidget);
        expect(find.textContaining('<a href'), findsNothing);

        final attrLink = find.byKey(const Key('place_detail_photo_attribution_link'));
        await tester.ensureVisible(attrLink);
        await tester.tap(attrLink);
        expect(openedUrl, 'https://commons.wikimedia.org/wiki/File:Test.jpg');
      },
    );
  });

  group('Item 2 — Map basemap failure resilience & pan selection stability', () {
    testWidgets(
      'keeps selected pin during pan and shows name, address & Chỉ đường when basemap tiles fail',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        final origOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exception
              .toString()
              .contains('OfflineTileUnavailableException')) {
            return;
          }
          origOnError?.call(details);
        };
        addTearDown(() {
          FlutterError.onError = origOnError;
          tester.view.reset();
        });

        final failingTileDio = Dio()..httpClientAdapter = _FailingTileDioAdapter();
        final mapCtrl = MapController();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              offlineTileStoreProvider.overrideWithValue(_NoopOfflineTileStore()),
              offlineTileDioProvider.overrideWithValue(failingTileDio),
              placeRepositoryProvider.overrideWithValue(_StubMapPlaceRepo()),
              locationServiceProvider
                  .overrideWithValue(_ConfigurableLocationService()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: MapScreen(mapController: mapCtrl),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final container =
            ProviderScope.containerOf(tester.element(find.byType(MapScreen)));
        await container.read(mapProvider.notifier).selectDestination('da-nang');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // Pins tappable milestone recorded
        expect(container.read(mapTimingProvider).pinsTappableMs, isNotNull);

        // Basemap failed -> fallback card still shows place name, address & Chỉ đường
        expect(find.byKey(const Key('map_basemap_fallback_card')), findsOneWidget);
        expect(find.text('Cầu Rồng Đà Nẵng'), findsOneWidget);
        expect(
          find.text('Đường Nguyễn Văn Linh, Hải Châu, Đà Nẵng'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('map_basemap_fallback_directions')),
          findsOneWidget,
        );

        // Select pin -> pan map slightly -> selectedPlace MUST stay selected!
        final place = container.read(mapProvider).places.single;
        container.read(mapProvider.notifier).selectPlace(place);
        await tester.pump();
        expect(container.read(mapProvider).selectedPlace?.id, 'dn-dragon');

        mapCtrl.move(const LatLng(16.0650, 108.2300), 14.0);
        await tester.pump(const Duration(milliseconds: 100));
        expect(container.read(mapProvider).selectedPlace?.id, 'dn-dragon');
        expect(find.byKey(const Key('place_preview_directions')), findsOneWidget);
      },
    );
  });

  group('Item 3 & 4 — Gần bạn 557,1 km rejection, 3 GPS states, List->Map sync & Eat Nearby', () {
    testWidgets(
      'Permission denied shows Khám phá Đà Nẵng; fresh GPS rejects 557,1 km outlier; List->Map keeps category filter',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        final origOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exception
              .toString()
              .contains('OfflineTileUnavailableException')) {
            return;
          }
          origOnError?.call(details);
        };
        addTearDown(() {
          FlutterError.onError = origOnError;
          tester.view.reset();
        });

        final locSvc = _ConfigurableLocationService(
          permission: LocationPermissionState.denied,
        );
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
          ..httpClientAdapter = _MockExploreBackendAdapter();

        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
            GoRoute(path: '/map', builder: (_, __) => const Scaffold(body: Text('MAP_VIEW'))),
            GoRoute(
              path: '/places/:id',
              builder: (_, st) => Scaffold(
                body: Text('DETAIL_${st.pathParameters['id']}'),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              apiClientProvider.overrideWithValue(dio),
              locationServiceProvider.overrideWithValue(locSvc),
              authRepositoryProvider.overrideWithValue(_StubAuthRepo()),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        // 1. Without GPS -> Honest label "Khám phá Đà Nẵng" (never "Địa điểm gần bạn")
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -680));
        await tester.pump();
        expect(find.text('Khám phá Đà Nẵng'), findsOneWidget);
        expect(find.text('Địa điểm gần bạn'), findsNothing);

        // 2. Grant fresh GPS in Hạ Long -> rejects 557.1 km Đà Nẵng outlier & sorts ascending!
        locSvc.permission = LocationPermissionState.granted;
        locSvc.freshFix = LocationFix(
          position: const LatLng(20.9516, 107.0852),
          accuracyMeters: 18.0,
          timestamp: DateTime.now(),
        );
        await tester.scrollUntilVisible(
          find.text('Bật vị trí'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(find.text('Bật vị trí'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        final container =
            ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
        final verifiedIds = container
            .read(homeProvider)
            .verifiedNearbyFor(const LatLng(20.9516, 107.0852))
            .map((p) => p.id)
            .toList();
        expect(verifiedIds, ['hl-near-1', 'hl-near-2']);
        expect(verifiedIds, isNot(contains('dn-outlier-557')));
        expect(find.text('Địa điểm gần bạn'), findsOneWidget);
        expect(find.text('Nhà hàng Hồng Hạnh 3'), findsOneWidget);
        expect(find.text('Bánh Xèo Bà Dưỡng Đà Nẵng'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Bảo tàng Quảng Ninh'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);

        // 3. Filter "Nhà hàng" on Home & tap "Mở Bản đồ →" -> Map keeps nearby mode + restaurant filter!
        await tester.scrollUntilVisible(
          find.byKey(const Key('home_explore_cat_restaurant')),
          -120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('home_explore_cat_restaurant')));
        await tester.pump();
        await tester.tap(find.text('Mở Bản đồ →'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.text('MAP_VIEW'), findsOneWidget);
        final mapState = container.read(mapProvider);
        expect(mapState.mode, MapMode.nearby);
        expect(mapState.selectedCategory, 'restaurant');
      },
    );

    testWidgets(
      'New user taps “Ăn uống gần đây” -> sees concrete restaurant with humanized hours -> opens detail',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        final origOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exception
              .toString()
              .contains('OfflineTileUnavailableException')) {
            return;
          }
          origOnError?.call(details);
        };
        addTearDown(() {
          FlutterError.onError = origOnError;
          tester.view.reset();
        });

        final locSvc = _ConfigurableLocationService(
          permission: LocationPermissionState.granted,
          freshFix: LocationFix(
            position: const LatLng(20.9516, 107.0852),
            accuracyMeters: 15.0,
            timestamp: DateTime.now(),
          ),
        );
        final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
          ..httpClientAdapter = _MockExploreBackendAdapter();

        String? openedPlaceId;
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
            GoRoute(
              path: '/places/:id',
              builder: (_, st) {
                openedPlaceId = st.pathParameters['id'];
                return const Scaffold(body: Text('RESTAURANT_DETAIL'));
              },
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              apiClientProvider.overrideWithValue(dio),
              locationServiceProvider.overrideWithValue(locSvc),
              authRepositoryProvider.overrideWithValue(_StubAuthRepo()),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        await tester.tap(find.byKey(const Key('home_quick_eat_nearby_chip')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Nhà hàng Hồng Hạnh 3'), findsWidgets);
        expect(find.text('50 Hạ Long, Bãi Cháy, Hạ Long'), findsWidgets);
        await tester.tap(find.byKey(const Key('home_search_result_hl-near-1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(openedPlaceId, 'hl-near-1');
      },
    );
  });

  group('Item 5 — Hồ sơ (/profile) consolidates 5 real data sections', () {
    testWidgets(
      'HomeScreen exposes Hồ sơ button and ProfileScreen renders Account, Preferences, Saved Places, Trips & My Reviews',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        final origOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (details.exception
              .toString()
              .contains('OfflineTileUnavailableException')) {
            return;
          }
          origOnError?.call(details);
        };
        addTearDown(() {
          FlutterError.onError = origOnError;
          tester.view.reset();
        });

        final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
          ..httpClientAdapter = _MockExploreBackendAdapter();
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
            GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              apiClientProvider.overrideWithValue(dio),
              locationServiceProvider
                  .overrideWithValue(_ConfigurableLocationService()),
              authRepositoryProvider.overrideWithValue(_StubAuthRepo()),
              profileRepositoryProvider.overrideWithValue(_StubProfileRepo()),
              tripRepositoryProvider.overrideWithValue(_StubTripRepo()),
              reviewRepositoryProvider.overrideWithValue(_StubReviewRepo()),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        expect(find.byKey(const Key('home_profile_button')), findsOneWidget);
        expect(find.text('Hồ sơ'), findsOneWidget);

        await tester.tap(find.byKey(const Key('home_profile_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // 1. Account
        expect(find.byKey(const Key('profile_account_section')), findsOneWidget);
        expect(find.text('Lan Phương'), findsOneWidget);
        expect(find.text('lanphuong@gomate.vn'), findsOneWidget);

        // 2. Preferences (separated honestly)
        expect(
          find.byKey(const Key('profile_preferences_section')),
          findsOneWidget,
        );
        expect(
          find.text('Đang dùng trực tiếp để xếp hạng Gợi ý khám phá'),
          findsOneWidget,
        );

        final profileScrollable = find.descendant(
          of: find.byType(ProfileScreen),
          matching: find.byType(Scrollable),
        );

        // 3. Saved Places
        await tester.scrollUntilVisible(
          find.byKey(const Key('profile_saved_places_section')),
          200,
          scrollable: profileScrollable,
        );
        expect(find.text('Địa điểm đã lưu'), findsOneWidget);
        expect(find.text('Mì Quảng Bà Mua'), findsWidgets);

        // 4. Trips
        await tester.scrollUntilVisible(
          find.byKey(const Key('profile_trips_section')),
          200,
          scrollable: profileScrollable,
        );
        expect(find.text('Vi vu Đà Nẵng cuối tuần'), findsOneWidget);

        // 5. My Reviews
        await tester.scrollUntilVisible(
          find.byKey(const Key('profile_my_reviews_section')),
          200,
          scrollable: profileScrollable,
        );
        expect(find.text('Đánh giá của tôi'), findsOneWidget);
        expect(find.text('Nước dùng đậm đà, rau sống tươi sạch.'), findsOneWidget);
      },
    );

    testWidgets(
      'Student 1 người – 20.000đ displays place name, price source, and total cost after save',
      (tester) async {
        // 1. Unit check: solo student prompt without digit prefix extracts 1 sinh viên
        final parsed = WandyPlanningContext.extractFromPrompt(
          'Mình là sinh viên đi một mình, chiều mai ghé tham quan ở đây khoảng một buổi thì đi thế nào?',
        );
        expect(parsed, isNotNull);
        expect(parsed!.partySize, 1);
        expect(parsed.partyDescription, '1 sinh viên');

        // 2. AiPlanItemModel parses verifiedSourceUrl
        final previewItem = AiPlanItemModel.fromJson({
          'orderIndex': 1,
          'startTime': '14:00',
          'endTime': '16:30',
          'activity': 'Tham quan Bảo tàng Đà Nẵng',
          'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
          'placeName': 'Bảo tàng Đà Nẵng',
          'notes':
              '1 sinh viên · Khung giờ 14:00 - 16:30 do hệ thống đề xuất để bạn xác nhận [Nguồn giá đã xác minh: 1 sinh viên × 20.000đ/lượt]',
          'estimatedCost': 20000,
          'costStatus': 'VERIFIED',
          'costSourceVerified': true,
          'verifiedSourceUrl': 'https://baotangdanang.vn/thong-bao-muc-thu-phi/',
        });
        expect(previewItem.verifiedSourceUrl, contains('baotangdanang.vn'));

        // 3. Saved TripDetailScreen renders 1 người – 20.000đ, Bảo tàng Đà Nẵng, and Nguồn giá
        const savedStudentTrip = TripModel(
          id: 'trip-sv-1',
          userId: 'u-sv',
          title: 'Chiều thăm Bảo tàng Đà Nẵng (Sinh viên)',
          destinationName: 'Đà Nẵng',
          totalBudget: 200000,
          itineraries: [
            ItineraryModel(
              id: 'itin-sv-1',
              tripId: 'trip-sv-1',
              dayNumber: 1,
              title: 'Ngày 1: Một buổi chiều tại Bảo tàng Đà Nẵng',
              items: [
                ItineraryItemModel(
                  id: 'item-sv-1',
                  itineraryId: 'itin-sv-1',
                  placeId: 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                  placeName: 'Bảo tàng Đà Nẵng',
                  orderIndex: 1,
                  startTime: '14:00',
                  endTime: '16:30',
                  activity: 'Tham quan Bảo tàng Đà Nẵng',
                  estimatedCost: 20000,
                  costStatus: 'VERIFIED',
                  notes:
                      '1 sinh viên · Khung giờ 14:00 - 16:30 do hệ thống đề xuất để bạn xác nhận [Nguồn giá đã xác minh: 1 sinh viên × 20.000đ/lượt]',
                ),
              ],
            ),
          ],
        );

        final stubRepo = _SingleTripStubRepo(savedStudentTrip);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(stubRepo),
              currentTripViewerIdProvider.overrideWithValue('u-sv'),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: 'trip-sv-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Tổng tiền: 1 người – 20.000đ (1 sinh viên)'),
          findsOneWidget,
        );
        expect(find.text('Đã xác minh 20.000đ'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byKey(const Key('saved_item_price_basis_item-sv-1')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text('Nguồn giá: 1 sinh viên × 20.000đ/lượt · Bảo tàng Đà Nẵng'),
          findsOneWidget,
        );
        expect(find.text('Bảo tàng Đà Nẵng'), findsWidgets);
      },
    );
  });
}

class _SingleTripStubRepo extends TripRepository {
  final TripModel trip;
  _SingleTripStubRepo(this.trip) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => trip;
}
