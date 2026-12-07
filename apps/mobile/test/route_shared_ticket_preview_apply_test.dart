import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/map/data/cached_offline_tile_provider.dart';
import 'package:wanderai_mobile/features/map/data/offline_tile_downloader.dart';
import 'package:wanderai_mobile/features/map/data/offline_tile_store.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/places/presentation/widgets/place_mini_map.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

class _CapturingTripRepo extends TripRepository {
  final AiPlanPreviewModel previewToReturn;
  final TripModel initialTrip;
  BulkSaveItineraryRequest? capturedBulkRequest;
  String? capturedTripId;

  _CapturingTripRepo({
    required this.previewToReturn,
    required this.initialTrip,
  }) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => initialTrip;

  @override
  Future<AiPlanPreviewModel> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    return previewToReturn;
  }

  @override
  Future<TripModel> bulkSaveItinerary(
    String tripId,
    BulkSaveItineraryRequest request, {
    String? idempotencyKey,
  }) async {
    capturedTripId = tripId;
    capturedBulkRequest = request;
    return TripModel.fromJson({
      'id': tripId,
      'userId': 'u-qa',
      'title': initialTrip.title,
      'status': 'PLANNED',
      'currency': 'VND',
      'totalBudget': 1000000,
      'itineraries': [
        {
          'id': 'itin-1',
          'tripId': tripId,
          'dayNumber': 1,
          'date': '2026-12-07',
          'title': 'Tuyến 1 Vịnh Hạ Long',
          'items': [
            {
              'id': 'it-1',
              'orderIndex': 1,
              'startTime': '08:00',
              'endTime': '09:15',
              'activity': 'Xuất bến tham quan Vịnh Hạ Long Tuyến 1',
              'placeId': '48e480a7-98b5-472d-b568-b4628fc5ce8a',
              'estimatedCost': 500000,
              'costStatus': 'VERIFIED',
              'costBadgeVi': 'Đã xác minh',
              'place': {
                'id': '48e480a7-98b5-472d-b568-b4628fc5ce8a',
                'name': 'Vịnh Hạ Long',
              },
            },
            {
              'id': 'it-2',
              'orderIndex': 2,
              'startTime': '09:30',
              'endTime': '10:30',
              'activity': 'Tham quan Động Thiên Cung',
              'placeId': '9a979427-a0bb-421d-b75f-2a6ee79b120b',
              'estimatedCost': 0,
              'costStatus': 'VERIFIED',
              'costBadgeVi': 'Đã gồm trong vé tuyến · Đã xác minh',
              'place': {
                'id': '9a979427-a0bb-421d-b75f-2a6ee79b120b',
                'name': 'Động Thiên Cung',
              },
            },
            {
              'id': 'it-3',
              'orderIndex': 3,
              'startTime': '10:45',
              'endTime': '11:45',
              'activity': 'Tham quan Hang Đầu Gỗ',
              'placeId': '9fbcb0b4-27bc-4482-a8e3-8be6e3c72677',
              'estimatedCost': 0,
              'costStatus': 'VERIFIED',
              'costBadgeVi': 'Đã gồm trong vé tuyến · Đã xác minh',
              'place': {
                'id': '9fbcb0b4-27bc-4482-a8e3-8be6e3c72677',
                'name': 'Hang Đầu Gỗ',
              },
            },
          ],
        },
      ],
    });
  }
}

void main() {
  group('PlaceMiniMap tile header & coordinate fallback + Shared-Route Ticket', () {
    test(
      'CachedOfflineTileProvider preserves WanderAI/1.0 User-Agent over flutter_map default so tile.openstreetmap.fr does not return 500',
      () async {
        String? capturedUa;
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedUa = options.headers['User-Agent']?.toString();
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );

        final provider = CachedOfflineTileProvider(
          store: OfflineTileStore(baseDirProvider: () async => null),
          dio: dio,
          headers: {'User-Agent': 'flutter_map (com.wanderai.mobile)'},
        );
        final layer = TileLayer(
          urlTemplate: OfflineTileDownloader.primaryUrlTemplate,
          subdomains: OfflineTileDownloader.subdomains,
        );
        final img = provider.getImage(const TileCoordinates(52471, 29561, 16), layer);
        final stream = img.resolve(ImageConfiguration.empty);
        final completer = <Object>[];
        stream.addListener(
          ImageStreamListener(
            (_, __) {},
            onError: (err, _) => completer.add(err),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(capturedUa, OfflineTileDownloader.defaultUserAgent);
      },
    );

    testWidgets(
      'PlaceMiniMap renders fallback status + Mở bản đồ ngoài button opening exact coordinates when tiles fail at 360dp / 1.3x',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final openedUris = <Uri>[];
        final place = PlaceModel.fromJson({
          'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
          'name': 'Bảo tàng Đà Nẵng',
          'latitude': 16.07483,
          'longitude': 108.22398,
          'isVerified': true,
          'category': {'name': 'culture'},
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              offlineTileStoreProvider.overrideWithValue(
                OfflineTileStore(baseDirProvider: () async => null),
              ),
              offlineTileDioProvider.overrideWithValue(
                Dio()
                  ..interceptors.add(
                    InterceptorsWrapper(
                      onRequest: (opts, h) => h.reject(
                        DioException(
                          requestOptions: opts,
                          type: DioExceptionType.connectionError,
                        ),
                      ),
                    ),
                  ),
              ),
              externalUriOpenerProvider.overrideWithValue((uri) async {
                openedUris.add(uri);
                return true;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  size: const Size(360, 780),
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: PlaceMiniMap(place: place),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          find.byKey(const Key('place_mini_map_error_fallback')),
          findsOneWidget,
        );
        expect(
          find.text('Không tải được nền bản đồ lúc này'),
          findsOneWidget,
        );
        expect(find.textContaining('16.07483, 108.22398'), findsOneWidget);

        await tester.tap(find.byKey(const Key('place_mini_map_open_external')));
        await tester.pumpAndSettle();

        expect(openedUris, isNotEmpty);
        expect(openedUris.first.toString(), contains('16.074830,108.223980'));
      },
    );

    testWidgets(
      'Shared-route ticket (VHL1): Preview displays "Đã gồm trong vé tuyến · Đã xác minh" + 500.000đ total, and Áp dụng sends exact placeIds & costs in bulk payload',
      (tester) async {
        const tripId = 'trip-vhl1-qa';
        const vhlId = '48e480a7-98b5-472d-b568-b4628fc5ce8a';
        const dongThienCungId = '9a979427-a0bb-421d-b75f-2a6ee79b120b';
        const hangDauGoId = '9fbcb0b4-27bc-4482-a8e3-8be6e3c72677';

        final preview = AiPlanPreviewModel.fromJson({
          'requestId': 'req-vhl1-shared',
          'tripId': tripId,
          'destination': 'Hạ Long',
          'totalDays': 1,
          'overview': 'Hành trình Tuyến 1 Vịnh Hạ Long cho 2 người lớn.',
          'bestTimeToVisit': 'Buổi sáng',
          'budgetAnalysis': {
            'totalBudget': 1000000,
            'estimatedCost': 500000,
            'knownCostTotal': 500000,
            'unknownCostItemCount': 0,
            'costStatus': 'COMPLETE',
            'hasSufficientBudgetBasis': true,
            'currency': 'VND',
            'isOverBudget': false,
            'variance': 500000,
          },
          'days': [
            {
              'dayNumber': 1,
              'date': '2026-12-07',
              'title': 'Tuyến 1 Vịnh Hạ Long',
              'dayCost': 500000,
              'unknownCostItemCount': 0,
              'items': [
                {
                  'orderIndex': 1,
                  'startTime': '08:00',
                  'endTime': '09:15',
                  'activity': 'Xuất bến tham quan Vịnh Hạ Long Tuyến 1',
                  'placeId': vhlId,
                  'placeName': 'Vịnh Hạ Long',
                  'notes': '[Nguồn giá đã xác minh: Vé Tuyến VHL1 250.000đ × 2 người lớn]',
                  'estimatedCost': 500000,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Đã xác minh',
                },
                {
                  'orderIndex': 2,
                  'startTime': '09:30',
                  'endTime': '10:30',
                  'activity': 'Tham quan Động Thiên Cung',
                  'placeId': dongThienCungId,
                  'placeName': 'Động Thiên Cung',
                  'notes': '[Nguồn giá đã xác minh: Đã gồm trong vé tuyến VHL1 (0đ)]',
                  'estimatedCost': 0,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Đã gồm trong vé tuyến · Đã xác minh',
                },
                {
                  'orderIndex': 3,
                  'startTime': '10:45',
                  'endTime': '11:45',
                  'activity': 'Tham quan Hang Đầu Gỗ',
                  'placeId': hangDauGoId,
                  'placeName': 'Hang Đầu Gỗ',
                  'notes': '[Nguồn giá đã xác minh: Đã gồm trong vé tuyến VHL1 (0đ)]',
                  'estimatedCost': 0,
                  'costStatus': 'VERIFIED',
                  'costBadgeVi': 'Đã gồm trong vé tuyến · Đã xác minh',
                },
              ],
            },
          ],
        });

        final initialTrip = TripModel.fromJson({
          'id': tripId,
          'userId': 'u-qa',
          'title': 'Kiểm vé tuyến VHL1',
          'status': 'PLANNED',
          'currency': 'VND',
          'totalBudget': 1000000,
          'itineraries': const [],
        });

        final repo = _CapturingTripRepo(
          previewToReturn: preview,
          initialTrip: initialTrip,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              tripRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const TripDetailScreen(tripId: tripId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger AI plan generation -> opens Preview sheet
        await tester.tap(find.text('Lập lịch trình bằng AI'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('trip_ai_plan_confirm_button')));
        await tester.pumpAndSettle();

        // 1. Verify Preview displays total 500.000đ & both "Đã gồm trong vé tuyến · Đã xác minh" badges
        final totalWidget = tester.widget<Text>(
          find.byKey(const Key('ai_plan_known_or_estimated_cost_text')),
        );
        expect(totalWidget.data, contains('500.000'));
        expect(
          find.textContaining('0đ · Đã gồm trong vé tuyến · Đã xác minh'),
          findsNWidgets(2),
        );

        // 2. Tap Áp dụng vào chuyến đi -> verify exact bulk payload sent to Backend
        await tester.tap(find.byKey(const Key('ai_plan_apply_button')));
        await tester.pumpAndSettle();

        expect(repo.capturedTripId, tripId);
        expect(repo.capturedBulkRequest, isNotNull);
        final payloadJson = repo.capturedBulkRequest!.toJson();
        expect(payloadJson['replaceExisting'], isTrue);
        final sentItems =
            (payloadJson['days'] as List).first['items'] as List<dynamic>;
        expect(sentItems.length, 3);
        expect(sentItems[0]['placeId'], vhlId);
        expect(sentItems[0]['estimatedCost'], 500000);
        expect(sentItems[1]['placeId'], dongThienCungId);
        expect(sentItems[1]['estimatedCost'], 0);
        expect(sentItems[2]['placeId'], hangDauGoId);
        expect(sentItems[2]['estimatedCost'], 0);

        // 3. Scroll saved TripDetailScreen & verify placeIds + "Chi phí: 0đ · Đã gồm trong vé tuyến · Đã xác minh"
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('trip_item_place_9a979427-a0bb-421d-b75f-2a6ee79b120b')), findsOneWidget);
        expect(find.byKey(const Key('trip_item_place_9fbcb0b4-27bc-4482-a8e3-8be6e3c72677')), findsOneWidget);
        expect(
          find.text('Chi phí: 0đ · Đã gồm trong vé tuyến · Đã xác minh'),
          findsNWidgets(2),
        );
      },
    );
  });
}
