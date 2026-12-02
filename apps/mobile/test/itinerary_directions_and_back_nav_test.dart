import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_models.dart';
import 'package:wanderai_mobile/features/ai_chat/data/chat_repository.dart';
import 'package:wanderai_mobile/features/ai_chat/presentation/ai_chat_screen.dart';
import 'package:wanderai_mobile/features/ai_chat/providers/chat_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/presentation/widgets/place_preview_sheet.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/presentation/widgets/directions_action_sheet.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _TestLocationService implements LocationService {
  LocationPermissionState permission;
  bool serviceEnabled = true;
  LatLng position;
  int requestCalls = 0;
  int openAppSettingsCalls = 0;
  int openLocationSettingsCalls = 0;

  _TestLocationService({
    this.permission = LocationPermissionState.granted,
    this.position = const LatLng(20.955000, 107.080000),
  });

  @override
  Future<LocationPermissionState> checkPermission() async => permission;

  @override
  Future<LocationPermissionState> requestPermission() async {
    requestCalls++;
    return permission;
  }

  @override
  Future<bool> isServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationFix> currentFix() async {
    return LocationFix(
      position: position,
      accuracyMeters: 12.0,
      timestamp: DateTime(2026, 12, 1),
    );
  }

  @override
  Future<LatLng> currentPosition() async => position;

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalls++;
    return true;
  }
}

class _StubPlaceRepository extends PlaceRepository {
  final Map<String, PlaceModel> byId;
  final List<String> fetchedPlaceIds = [];

  _StubPlaceRepository(this.byId) : super(Dio());

  @override
  Future<PlaceModel> getPlaceById(String id) async {
    fetchedPlaceIds.add(id);
    final found = byId[id];
    if (found == null) {
      throw DioException(
        requestOptions: RequestOptions(path: '/places/$id'),
        response: Response(
          requestOptions: RequestOptions(path: '/places/$id'),
          statusCode: 404,
        ),
      );
    }
    return found;
  }
}

class _StubTripRepository extends TripRepository {
  final Map<String, TripModel> tripsById;

  _StubTripRepository(this.tripsById) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async {
    return tripsById[id]!;
  }

  @override
  Future<List<TripModel>> getMyTrips() async => tripsById.values.toList();
}

class _StubChatRepository extends ChatRepository {
  final List<ChatRequest> captured = [];

  _StubChatRepository() : super(Dio());

  @override
  Future<ChatResponse> sendMessage(ChatRequest request) async {
    captured.add(request);
    return ChatResponse(
      reply:
          'Bảo tàng Quảng Ninh mở cửa hàng ngày và có giá vé 40.000đ/người lớn.',
      sessionId: request.sessionId ?? 'sess-directions-01',
      sources: const ['https://baotangthuvienquangninh.vn/vi'],
      retrievalStatus: RetrievalStatus.ok,
      photos: [
        WandyPhotoItem(
          imageUrl: 'https://upload.wikimedia.org/btqn.jpg',
          caption: 'Mặt tiền Bảo tàng Quảng Ninh',
          sourceName: 'Wikimedia Commons',
          sourceUrl: 'https://commons.wikimedia.org/wiki/File:BTQN.jpg',
          placeId: request.placeId ?? '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
          placeName: request.placeName ?? 'Bảo tàng Quảng Ninh',
        ),
      ],
      photoStatus: 'ok',
      photoPlaceId: request.placeId ?? '8f2b5a69-1293-4efe-8fc5-3a74193edd0f',
      photoPlaceName: request.placeName ?? 'Bảo tàng Quảng Ninh',
    );
  }
}

/// 1x1 transparent PNG bytes for deterministic offline widget image rendering.
final _transparentPngImage = MemoryImage(
  Uint8List.fromList(const <int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]),
);

void main() {
  const baoTangId = '8f2b5a69-1293-4efe-8fc5-3a74193edd0f';
  const legacyPoiId = '65562a67-84ff-44a0-990d-31917a2a9bd0';
  const noCoordsPoiId = 'eeeeeeee-1111-4111-8111-111111111111';

  const baoTangPlace = PlaceModel(
    id: baoTangId,
    name: 'Bảo tàng Quảng Ninh',
    address: 'Trần Quốc Nghiễn, Hạ Long',
    latitude: 20.950412,
    longitude: 107.099231,
    destinationName: 'Hạ Long',
    isVerified: true,
  );

  const legacyFetchedPlace = PlaceModel(
    id: legacyPoiId,
    name: 'Tháp Đồng Hồ Hạ Long',
    address: 'Bạch Đằng, Hạ Long',
    latitude: 20.951800,
    longitude: 107.081200,
    destinationName: 'Hạ Long',
    isVerified: true,
  );

  const missingCoordsPlace = PlaceModel(
    id: noCoordsPoiId,
    name: 'Điểm thiếu tọa độ',
    address: 'Hạ Long',
    latitude: null,
    longitude: null,
    destinationName: 'Hạ Long',
    isVerified: true,
  );

  test(
    'ItineraryItemModel.fromJson reads place.latitude and place.longitude from GET /trips/:id',
    () {
      final parsed = ItineraryItemModel.fromJson({
        'id': 'item-1',
        'itineraryId': 'itin-1',
        'placeId': baoTangId,
        'orderIndex': 1,
        'startTime': '09:00',
        'endTime': '10:30',
        'activity': 'Tham quan Bảo tàng Quảng Ninh',
        'transportMode': 'walking',
        'place': {
          'id': baoTangId,
          'name': 'Bảo tàng Quảng Ninh',
          'address': 'Trần Quốc Nghiễn, Hạ Long',
          'latitude': 20.950412,
          'longitude': 107.099231,
        },
      });
      expect(parsed.hasPlaceCoordinates, isTrue);
      expect(parsed.placeLatitude, closeTo(20.950412, 1e-6));
      expect(parsed.placeLongitude, closeTo(107.099231, 1e-6));
      expect(
        resolveInitialDirectionsTravelMode(parsed.transportMode),
        DirectionsTravelMode.walking,
      );
    },
  );

  testWidgets(
    'Việc 1 & 2: Itinerary item pre-selects Đi bộ when transportMode=walking (allows switching to Ô tô), fetches lazy POI coords for legacy items, and shows "Chưa có tọa độ để chỉ đường" when missing',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final launchedUris = <Uri>[];
      final locSvc = _TestLocationService(
        permission: LocationPermissionState.granted,
        position: const LatLng(20.955000, 107.080000),
      );
      final placeRepo = _StubPlaceRepository({
        baoTangId: baoTangPlace,
        legacyPoiId: legacyFetchedPlace,
        noCoordsPoiId: missingCoordsPlace,
      });

      final trip = TripModel.fromJson({
        'id': 'trip-directions-01',
        'userId': 'user-1',
        'title': 'Hạ Long Chỉ Đường',
        'itineraries': [
          {
            'id': 'itin-day-1',
            'tripId': 'trip-directions-01',
            'dayNumber': 1,
            'title': 'Ngày 1',
            'items': [
              {
                'id': 'item-walk-coords',
                'itineraryId': 'itin-day-1',
                'placeId': baoTangId,
                'orderIndex': 1,
                'startTime': '09:00',
                'endTime': '10:30',
                'activity': 'Đi bộ tham quan Bảo tàng Quảng Ninh',
                'transportMode': 'walking',
                'place': {
                  'id': baoTangId,
                  'name': 'Bảo tàng Quảng Ninh',
                  'latitude': 20.950412,
                  'longitude': 107.099231,
                },
              },
              {
                'id': 'item-legacy-no-inline-coords',
                'itineraryId': 'itin-day-1',
                'placeId': legacyPoiId,
                'orderIndex': 2,
                'startTime': '10:45',
                'endTime': '11:30',
                'activity': 'Check-in Tháp Đồng Hồ (lịch cũ thiếu tọa độ)',
                'place': {
                  'id': legacyPoiId,
                  'name': 'Tháp Đồng Hồ Hạ Long',
                  'latitude': null,
                  'longitude': null,
                },
              },
              {
                'id': 'item-poi-still-missing-coords',
                'itineraryId': 'itin-day-1',
                'placeId': noCoordsPoiId,
                'orderIndex': 3,
                'startTime': '12:00',
                'endTime': '13:00',
                'activity': 'Ghé điểm chưa có tọa độ',
                'place': {
                  'id': noCoordsPoiId,
                  'name': 'Điểm thiếu tọa độ',
                },
              },
            ],
          },
        ],
      });

      final tripRepo = _StubTripRepository({'trip-directions-01': trip});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripRepositoryProvider.overrideWithValue(tripRepo),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            locationServiceProvider.overrideWithValue(locSvc),
            externalUriCapabilityProvider
                .overrideWithValue((uri) async => uri.scheme == 'https'),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              launchedUris.add(uri);
              return true;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const TripDetailScreen(tripId: 'trip-directions-01'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Item 1 has inline coords & transportMode=walking -> no getPlaceById call, Đi bộ pre-selected!
      await tester.tap(
        find.byKey(const Key('trip_item_directions_item-walk-coords')),
      );
      await tester.pumpAndSettle();

      expect(placeRepo.fetchedPlaceIds, isEmpty);
      expect(find.byKey(const Key('directions_action_sheet')), findsOneWidget);
      expect(find.text('Mở tuyến đường (Đi bộ)'), findsOneWidget);

      // Launch directly with pre-selected Đi bộ -> travelmode=walking + user origin
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();

      expect(launchedUris, hasLength(1));
      expect(launchedUris.last.queryParameters['destination'], '20.950412,107.099231');
      expect(launchedUris.last.queryParameters['origin'], '20.955000,107.080000');
      expect(launchedUris.last.queryParameters['travelmode'], 'walking');
      // Still right on TripDetailScreen!
      expect(find.byType(TripDetailScreen), findsOneWidget);
      expect(find.text('Hạ Long Chỉ Đường'), findsWidgets);

      // Open Item 1 again and switch from Đi bộ -> Ô tô
      await tester.tap(
        find.byKey(const Key('trip_item_directions_item-walk-coords')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mở tuyến đường (Đi bộ)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('directions_mode_driving')));
      await tester.pumpAndSettle();
      expect(find.text('Mở tuyến đường (Ô tô)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();
      expect(launchedUris.last.queryParameters['travelmode'], 'driving');

      // 2) Item 2 lacks inline coordinates -> lazily fetches GET /places/legacyPoiId and opens sheet!
      await tester.tap(
        find.byKey(
          const Key('trip_item_directions_item-legacy-no-inline-coords'),
        ),
      );
      await tester.pumpAndSettle();
      expect(placeRepo.fetchedPlaceIds, [legacyPoiId]);
      expect(find.text('Tháp Đồng Hồ Hạ Long'), findsWidgets);
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();
      expect(launchedUris.last.queryParameters['destination'], '20.951800,107.081200');

      // 3) Item 3 lacks coordinates even after fetching POI detail -> shows "Chưa có tọa độ để chỉ đường"
      await tester.tap(
        find.byKey(
          const Key('trip_item_directions_item-poi-still-missing-coords'),
        ),
      );
      await tester.pumpAndSettle();
      expect(placeRepo.fetchedPlaceIds, [legacyPoiId, noCoordsPoiId]);
      expect(find.text('Chưa có tọa độ để chỉ đường'), findsOneWidget);
    },
  );

  testWidgets(
    'Việc 1 (Pin-only fallback) & Việc 4 (GPS denied / deniedForever Mở cài đặt / unknown origin): surfaces "Xem vị trí" and handles all GPS states honestly',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final launchedUris = <Uri>[];
      final locSvc = _TestLocationService(
        permission: LocationPermissionState.denied,
      );

      // A) GPS denied (temporary): shows reason, allows choosing destination & mode, omits origin in URL
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            locationServiceProvider.overrideWithValue(locSvc),
            externalUriCapabilityProvider
                .overrideWithValue((uri) async => uri.scheme == 'https'),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              launchedUris.add(uri);
              return true;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => PlacePreviewSheet(
                  place: baoTangPlace,
                  onClose: () {},
                  onDirections: () => openUnifiedDirectionsFlow(
                    ctx,
                    ref,
                    destinationName: baoTangPlace.name,
                    latitude: baoTangPlace.latitude,
                    longitude: baoTangPlace.longitude,
                    placeId: baoTangPlace.id,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('place_preview_directions')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('directions_gps_denied_banner')), findsOneWidget);
      expect(
        find.textContaining('chọn điểm xuất phát trong ứng dụng bản đồ'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('directions_mode_walking')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();

      expect(launchedUris, hasLength(1));
      expect(launchedUris.single.queryParameters['destination'], '20.950412,107.099231');
      expect(launchedUris.single.queryParameters['travelmode'], 'walking');
      expect(launchedUris.single.queryParameters.containsKey('origin'), isFalse);

      // B) GPS deniedForever + Pin-only fallback ("Xem vị trí"): provides "Mở cài đặt" AND shows "Xem vị trí"
      locSvc.permission = LocationPermissionState.deniedForever;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            locationServiceProvider.overrideWithValue(locSvc),
            externalUriCapabilityProvider
                .overrideWithValue((uri) async => uri.scheme == 'geo'),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              launchedUris.add(uri);
              return true;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) => Center(
                  child: ElevatedButton(
                    key: const Key('open_pin_only_test_btn'),
                    onPressed: () => openUnifiedDirectionsFlow(
                      ctx,
                      ref,
                      destinationName: baoTangPlace.name,
                      latitude: baoTangPlace.latitude,
                      longitude: baoTangPlace.longitude,
                    ),
                    child: const Text('Chỉ đường'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_pin_only_test_btn')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('directions_gps_denied_forever_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('directions_open_app_settings_button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('directions_open_app_settings_button')),
      );
      await tester.pumpAndSettle();
      expect(locSvc.openAppSettingsCalls, 1);

      // Pin-only capability clearly shows "Xem vị trí" and opens geo: fallback
      expect(
        find.byKey(const Key('directions_pin_fallback_notice')),
        findsOneWidget,
      );
      expect(find.text('Xem vị trí'), findsOneWidget);
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();
      expect(launchedUris.last.scheme, 'geo');
      expect(launchedUris.last.toString(), contains('20.950412,107.099231'));
    },
  );

  testWidgets(
    'Việc 3 & Việc 1 (Wandy card): preserves both Chuyến → POI → Quay lại AND Chuyến → POI → Hỏi Wandy → Chỉ đường → Quay lại → Quay lại back to exact tripId',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final launchedUris = <Uri>[];
      final locSvc = _TestLocationService(
        permission: LocationPermissionState.granted,
        position: const LatLng(20.955000, 107.080000),
      );
      final placeRepo = _StubPlaceRepository({baoTangId: baoTangPlace});
      final chatRepo = _StubChatRepository();

      final targetTrip = TripModel.fromJson({
        'id': 'trip-target-7807',
        'userId': 'user-1',
        'title': 'Chuyến Hạ Long Đúng TripId 7807',
        'itineraries': [
          {
            'id': 'itin-1',
            'tripId': 'trip-target-7807',
            'dayNumber': 1,
            'title': 'Ngày 1',
            'items': [
              {
                'id': 'item-btqn',
                'itineraryId': 'itin-1',
                'placeId': baoTangId,
                'orderIndex': 1,
                'startTime': '09:00',
                'endTime': '10:30',
                'activity': 'Tham quan Bảo tàng Quảng Ninh',
                'place': {
                  'id': baoTangId,
                  'name': 'Bảo tàng Quảng Ninh',
                  'latitude': 20.950412,
                  'longitude': 107.099231,
                },
              },
            ],
          },
        ],
      });
      final otherTrip = TripModel.fromJson({
        'id': 'trip-other-9999',
        'userId': 'user-1',
        'title': 'Chuyến Khác Không Được Nhầm',
        'itineraries': const [],
      });
      final tripRepo = _StubTripRepository({
        'trip-target-7807': targetTrip,
        'trip-other-9999': otherTrip,
      });

      final rootNavKey = GlobalKey<NavigatorState>();
      final shellNavKey = GlobalKey<NavigatorState>();
      final router = GoRouter(
        navigatorKey: rootNavKey,
        initialLocation: '/trips/trip-target-7807',
        routes: [
          GoRoute(
            path: '/trips/:id',
            builder: (_, state) =>
                TripDetailScreen(tripId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/places/:id',
            builder: (_, state) =>
                PlaceDetailScreen(placeId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: '/wandy-chat',
            builder: (_, __) => const AiChatScreen(),
          ),
          ShellRoute(
            navigatorKey: shellNavKey,
            builder: (_, __, child) => Scaffold(body: child),
            routes: [
              GoRoute(
                path: '/ai',
                builder: (_, __) => const AiChatScreen(),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            placeDetailPollIntervalProvider.overrideWithValue(null),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            chatRepositoryProvider.overrideWithValue(chatRepo),
            wandyPhotoImageProviderBuilder
                .overrideWithValue((_) => _transparentPngImage),
            locationServiceProvider.overrideWithValue(locSvc),
            externalUriCapabilityProvider
                .overrideWithValue((uri) async => uri.scheme == 'https'),
            externalUriOpenerProvider.overrideWithValue((uri) async {
              launchedUris.add(uri);
              return true;
            }),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chuyến Hạ Long Đúng TripId 7807'), findsWidgets);
      expect(
        tester.widget<TripDetailScreen>(find.byType(TripDetailScreen)).tripId,
        'trip-target-7807',
      );

      // 1) Short path: Chuyến → POI → Quay lại -> returns directly to exact TripDetailScreen(trip-target-7807)
      await tester.tap(find.byKey(const Key('trip_itinerary_item_item-btqn')));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceDetailScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('place_detail_back')));
      await tester.pumpAndSettle();
      expect(find.byType(TripDetailScreen), findsOneWidget);
      expect(
        tester.widget<TripDetailScreen>(find.byType(TripDetailScreen)).tripId,
        'trip-target-7807',
      );
      expect(find.text('Chuyến Hạ Long Đúng TripId 7807'), findsWidgets);

      // 2) Long path: Chuyến → POI → Hỏi Wandy → Chỉ đường trên thẻ Wandy → Quay lại (về POI) → Quay lại (về đúng tripId)
      await tester.tap(find.byKey(const Key('trip_itinerary_item_item-btqn')));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceDetailScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('place_detail_ask_wandy')));
      await tester.pumpAndSettle();
      expect(find.byType(AiChatScreen), findsOneWidget);
      expect(find.byKey(const Key('ai_chat_back')), findsOneWidget);
      expect(find.text('Đang hỏi về: Bảo tàng Quảng Ninh'), findsOneWidget);

      // Send prompt so Wandy renders POI photo card, then tap Chỉ đường right from Wandy photo card!
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      final wandyCardDirections = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>)
                .value
                .startsWith('wandy_photo_directions_'),
      );
      expect(wandyCardDirections, findsOneWidget);
      await tester.ensureVisible(wandyCardDirections);
      await tester.tap(wandyCardDirections);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('directions_action_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('directions_mode_walking')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
      await tester.pumpAndSettle();

      expect(launchedUris, hasLength(1));
      expect(launchedUris.single.queryParameters['destination'], '20.950412,107.099231');
      expect(launchedUris.single.queryParameters['travelmode'], 'walking');

      // Back #1 from Wandy -> lands on PlaceDetailScreen(Bảo tàng Quảng Ninh)
      await tester.tap(find.byKey(const Key('ai_chat_back')));
      await tester.pumpAndSettle();
      expect(find.byType(PlaceDetailScreen), findsOneWidget);
      expect(find.text('Chi tiết địa điểm'), findsOneWidget);

      // Back #2 from PlaceDetailScreen -> lands back on exact TripDetailScreen(trip-target-7807)
      await tester.tap(find.byKey(const Key('place_detail_back')));
      await tester.pumpAndSettle();
      expect(find.byType(TripDetailScreen), findsOneWidget);
      expect(
        tester.widget<TripDetailScreen>(find.byType(TripDetailScreen)).tripId,
        'trip-target-7807',
      );
      expect(find.text('Chuyến Hạ Long Đúng TripId 7807'), findsWidgets);
      expect(find.text('Chuyến Khác Không Được Nhầm'), findsNothing);
    },
  );
}
