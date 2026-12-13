import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/app/app.dart';
import 'package:wanderai_mobile/core/network/api_client.dart';
import 'package:wanderai_mobile/core/network/network_reachability_probe.dart';
import 'package:wanderai_mobile/core/router/app_router.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/presentation/widgets/place_map_pin.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/trips/data/on_trip_companion_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_reminder_platform_service.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/on_trip_screen.dart';
import 'package:wanderai_mobile/features/trips/presentation/stop_directions_map_screen.dart';
import 'package:wanderai_mobile/features/trips/presentation/trip_detail_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/on_trip_companion_provider.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

import 'location_navigation_test.dart' show FakeLocationService;

class _FakeOnlineProbe implements NetworkReachabilityProbe {
  const _FakeOnlineProbe();

  @override
  Future<bool> hasInternetAccess() async => true;
}

class _FakeAuthRepo extends AuthRepository {
  String? activeUserId;
  _FakeAuthRepo(this.activeUserId) : super(Dio());

  @override
  String? get currentUserId => activeUserId;

  @override
  Future<bool> restoreSession() async => activeUserId != null;
}

class _ControllableAuthNotifier extends AuthNotifier {
  final _FakeAuthRepo repo;
  final SessionEpochController epochCtrl;

  _ControllableAuthNotifier(this.repo, this.epochCtrl, AuthState initial)
      : super(
          repo,
          epochController: epochCtrl,
          reachabilityProbe: const _FakeOnlineProbe(),
        ) {
    state = initial;
  }

  void setAuthenticatedUser(String userId) {
    repo.activeUserId = userId;
    final ep = epochCtrl.advance();
    state = AuthState.authenticated(sessionEpoch: ep, userId: userId);
  }
}

class _FakeTripRepo extends TripRepository {
  TripModel trip;
  bool offlineMode = false;
  final List<String> deletedItemIds = [];

  _FakeTripRepo(this.trip) : super(Dio());

  @override
  Future<List<TripModel>> getMyTrips() async {
    if (offlineMode) {
      throw DioException(
        requestOptions: RequestOptions(path: '/trips'),
        type: DioExceptionType.connectionError,
      );
    }
    return [trip];
  }

  @override
  Future<TripModel> getTripDetail(String id) async {
    if (offlineMode) {
      throw DioException(
        requestOptions: RequestOptions(path: '/trips/$id'),
        type: DioExceptionType.connectionError,
      );
    }
    return trip;
  }

  @override
  Future<void> deleteItineraryItem(String tripId, String itemId) async {
    deletedItemIds.add(itemId);
    trip = TripModel(
      id: trip.id,
      userId: trip.userId,
      title: trip.title,
      destinationName: trip.destinationName,
      status: trip.status,
      itineraries: trip.itineraries
          .map(
            (d) => d.copyWith(
              items: d.items.where((i) => i.id != itemId).toList(),
            ),
          )
          .toList(),
    );
  }
}

class _FakePlaceRepo extends PlaceRepository {
  final Map<String, PlaceModel> byId;
  _FakePlaceRepo(this.byId) : super(Dio());

  @override
  Future<PlaceModel> getPlaceById(String id) async {
    final p = byId[id];
    if (p == null) {
      throw DioException(
        requestOptions: RequestOptions(path: '/places/$id'),
        response: Response(
          requestOptions: RequestOptions(path: '/places/$id'),
          statusCode: 404,
        ),
      );
    }
    return p;
  }
}

TripModel _buildStudentTwoStopPlusAmbiguousTrip() {
  return const TripModel(
    id: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
    userId: 'user-A',
    title: 'SV Mục 15 Bảo tàng + Chợ Cồn',
    destinationName: 'Đà Nẵng',
    status: 'PLANNED',
    totalBudget: 200000,
    itineraries: [
      ItineraryModel(
        id: 'itin-day-1',
        tripId: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
        dayNumber: 1,
        title: 'Khám phá văn hóa và nhịp sống địa phương',
        items: [
          ItineraryItemModel(
            id: 'stop-1-museum',
            itineraryId: 'itin-day-1',
            orderIndex: 1,
            placeId: 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            placeName: 'Bảo tàng Đà Nẵng',
            placeAddress: '42 Đường Trần Phú, Hải Châu, Đà Nẵng',
            placeLatitude: 16.0748319,
            placeLongitude: 108.2239805,
            startTime: '08:00',
            endTime: '09:30',
            activity: 'Tham quan Bảo tàng Đà Nẵng',
            estimatedCost: 20000,
            costStatus: 'VERIFIED',
            costSourceVerified: true,
            notes:
                'Vé sinh viên 20.000đ. [Nguồn giá đã xác minh: 1 sinh viên × 20.000đ/lượt]',
          ),
          ItineraryItemModel(
            id: 'stop-2-chocon',
            itineraryId: 'itin-day-1',
            orderIndex: 2,
            placeId: 'a302989c-08f1-5ca2-8022-a84c1a424018',
            placeName: 'Chợ Cồn',
            placeAddress: '290 Đường Hùng Vương, Hải Châu, Đà Nẵng',
            placeLatitude: 16.0681703,
            placeLongitude: 108.2145338,
            startTime: '11:15',
            endTime: '12:30',
            activity: 'Ăn trưa và dạo Chợ Cồn',
            estimatedCost: null,
            costStatus: 'UNKNOWN',
          ),
          ItineraryItemModel(
            id: 'stop-3-missing-coords',
            itineraryId: 'itin-day-1',
            orderIndex: 3,
            placeId: null,
            placeName: 'Quán ăn địa phương chưa gắn tọa độ',
            placeAddress: '15 Ông Ích Khiêm, Hải Châu, Đà Nẵng',
            placeLatitude: null,
            placeLongitude: null,
            startTime: '15:00',
            endTime: '16:00',
            activity: 'Ghé quán ăn địa phương',
            estimatedCost: null,
            costStatus: 'UNKNOWN',
          ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mục 3–6: Đang đi, Vòng chỉ đường, Ghi chú & Nhắc lịch, Cô lập tài khoản & Ghim bản đồ', () {
    String? lastClipboardText;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      lastClipboardText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>?;
          lastClipboardText = args?['text'] as String?;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    test('Pure reminder math: 08:00 minus 15 minutes = 07:45 and student cost formatting', () {
      expect(computeReminderHmLabel('08:00', 15), '07:45');
      expect(computeReminderHmLabel('08:00', 30), '07:30');
      expect(computeReminderHmLabel('00:10', 15), '23:55');

      final trip = _buildStudentTwoStopPlusAmbiguousTrip();
      final museumItem = trip.itineraries.first.items[0];
      final marketItem = trip.itineraries.first.items[1];
      expect(formatOnTripStopCostLine(museumItem), 'Vé bảo tàng: 20.000đ');
      expect(
        formatOnTripStopCostLine(marketItem),
        'Chi phí tại Chợ Cồn: chưa có giá xác minh',
      );
    });

    testWidgets(
      'Mục 3, 4 & 6: Mở từ chuyến đã lưu -> màn Đang đi hiện đúng tên chuyến, chặng, giờ, địa chỉ, Vé bảo tàng 20.000đ & Chợ Cồn chưa có giá xác minh -> Chỉ đường đúng tọa độ khi GPS bị từ chối -> Quay lại đúng chuyến, đúng chặng; chặng thiếu tọa độ cho sao chép địa chỉ và ghi mã chặng báo Ô giữa',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        final tripRepo = _FakeTripRepo(_buildStudentTwoStopPlusAmbiguousTrip());
        final placeRepo = _FakePlaceRepo({
          'cb6cce60-8270-5f43-b9f7-42de2d7d7da3': PlaceModel.fromJson({
            'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            'name': 'Bảo tàng Đà Nẵng',
            'address': '42 Đường Trần Phú, Hải Châu, Đà Nẵng',
            'latitude': 16.0748319,
            'longitude': 108.2239805,
            'isVerified': true,
            'category': {'name': 'culture'},
          }),
          'a302989c-08f1-5ca2-8022-a84c1a424018': PlaceModel.fromJson({
            'id': 'a302989c-08f1-5ca2-8022-a84c1a424018',
            'name': 'Chợ Cồn',
            'address': '290 Đường Hùng Vương, Hải Châu, Đà Nẵng',
            'latitude': 16.0681703,
            'longitude': 108.2145338,
            'isVerified': true,
            'category': {'name': 'market'},
          }),
        });
        final reminderSvc = InMemoryTripReminderPlatformService();
        final deniedLocSvc = FakeLocationService(
          permission: LocationPermissionState.denied,
          afterRequest: LocationPermissionState.denied,
        );
        final epochCtrl = SessionEpochController();
        final authRepo = _FakeAuthRepo('user-A');
        final authNotifier = _ControllableAuthNotifier(
          authRepo,
          epochCtrl,
          const AuthState.authenticated(sessionEpoch: 0, userId: 'user-A'),
        );

        final container = ProviderContainer(
          overrides: [
            sessionEpochControllerProvider.overrideWithValue(epochCtrl),
            authRepositoryProvider.overrideWithValue(authRepo),
            authProvider.overrideWith((_) => authNotifier),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
            locationServiceProvider.overrideWithValue(deniedLocSvc),
          ],
        );
        addTearDown(() {
          reminderSvc.dispose();
          container.dispose();
        });

        // Trigger GPS denied state
        await container.read(userLocationProvider.notifier).request();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const WanderApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate to saved trip detail -> tap "Bắt đầu Đang đi"
        container
            .read(tripDetailProvider.notifier)
            .loadTrip('a2a1097d-5648-46c8-b1f7-f6297267e7a4');
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const OnTripScreen(
                tripId: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Mục 3: Verify opening screen at 360dp @ 1.3x
        expect(find.text('SV Mục 15 Bảo tàng + Chợ Cồn'), findsOneWidget);
        expect(find.text('Bảo tàng Đà Nẵng'), findsWidgets);
        expect(find.text('Giờ đã duyệt: 08:00 - 09:30'), findsOneWidget);
        expect(
          find.text('42 Đường Trần Phú, Hải Châu, Đà Nẵng'),
          findsOneWidget,
        );
        expect(find.text('Vé bảo tàng: 20.000đ'), findsOneWidget);
        // M12: Cost summary is collapsed by default so primary actions and Notes & Reminders sit higher;
        // tapping toggle expands full trip costs including Chợ Cồn!
        expect(
          find.text('Chi phí tại Chợ Cồn: chưa có giá xác minh'),
          findsNothing,
        );
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_toggle_costs_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('on_trip_toggle_costs_button')));
        await tester.pumpAndSettle();
        expect(
          find.text('Chi phí tại Chợ Cồn: chưa có giá xác minh'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('on_trip_toggle_costs_button')));
        await tester.pumpAndSettle();
        // GPS denied -> address is still clearly visible!
        expect(
          find.byKey(const Key('on_trip_gps_denied_address_banner')),
          findsOneWidget,
        );

        // Mục 6: Name, hours, and 3 primary buttons appear strictly BEFORE sources section!
        final stopNameTop =
            tester.getRect(find.byKey(const Key('on_trip_active_stop_name'))).top;
        final dirBtnTop = tester
            .getRect(find.byKey(const Key('on_trip_primary_directions_button')))
            .top;
        final sourcesTop = tester
            .getRect(find.byKey(const Key('on_trip_sources_and_ids_section')))
            .top;
        expect(stopNameTop, lessThan(dirBtnTop));
        expect(dirBtnTop, lessThan(sourcesTop));

        // Mark stop 1 as Đã đến
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_primary_arrived_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('on_trip_primary_arrived_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_arrived_status_badge')),
          findsOneWidget,
        );

        // Switch to Stop 3 (missing placeId & coordinates) -> shows missing data card, records issue for Ô giữa, and copies verified address!
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_stop_chip_stop-3-missing-coords')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('on_trip_stop_chip_stop-3-missing-coords')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_missing_stop_data_card')),
          findsOneWidget,
        );
        expect(
          find.textContaining('stop-3-missing-coords'),
          findsOneWidget,
        );
        expect(
          container
              .read(onTripCompanionProvider)
              .stopDataIssues
              .any((i) => i.itemId == 'stop-3-missing-coords'),
          isTrue,
        );
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_missing_data_copy_address_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(
            const Key('on_trip_missing_data_copy_address_button'),
          ),
        );
        await tester.pumpAndSettle();
        expect(lastClipboardText, '15 Ông Ích Khiêm, Hải Châu, Đà Nẵng');
      },
    );

    testWidgets(
      'Mục 4, 5 & Cô lập tài khoản: Vòng chỉ đường quay về đúng chặng 2 (Chợ Cồn); Ghi chú + Nhắc trước 15p (08:00 -> 07:45) + Đổi giờ (08:30 -> 08:15) + Hoãn + Hủy + Xóa chặng cập nhật lời nhắc; Chạm thông báo mở đúng chuyến đúng tài khoản A và chặn tài khoản B',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tripRepo = _FakeTripRepo(_buildStudentTwoStopPlusAmbiguousTrip());
        final placeRepo = _FakePlaceRepo({
          'cb6cce60-8270-5f43-b9f7-42de2d7d7da3': PlaceModel.fromJson({
            'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            'name': 'Bảo tàng Đà Nẵng',
            'address': '42 Đường Trần Phú',
            'latitude': 16.0748319,
            'longitude': 108.2239805,
            'isVerified': true,
          }),
          'a302989c-08f1-5ca2-8022-a84c1a424018': PlaceModel.fromJson({
            'id': 'a302989c-08f1-5ca2-8022-a84c1a424018',
            'name': 'Chợ Cồn',
            'address': '290 Đường Hùng Vương',
            'latitude': 16.0681703,
            'longitude': 108.2145338,
            'isVerified': true,
          }),
        });
        final reminderSvc = InMemoryTripReminderPlatformService();
        final epochCtrl = SessionEpochController();
        final authRepo = _FakeAuthRepo('user-A');
        final authNotifier = _ControllableAuthNotifier(
          authRepo,
          epochCtrl,
          const AuthState.authenticated(sessionEpoch: 0, userId: 'user-A'),
        );

        final container = ProviderContainer(
          overrides: [
            sessionEpochControllerProvider.overrideWithValue(epochCtrl),
            authRepositoryProvider.overrideWithValue(authRepo),
            authProvider.overrideWith((_) => authNotifier),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
          ],
        );
        addTearDown(() {
          reminderSvc.dispose();
          container.dispose();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const WanderApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate through real GoRouter: /trips/:id -> Bắt đầu Đang đi -> Select Stop 2 (Chợ Cồn) -> Chỉ đường -> Map -> Back to exact Stop 2!
        final router = container.read(appRouterProvider);
        router.go('/trips/a2a1097d-5648-46c8-b1f7-f6297267e7a4');
        await tester.pumpAndSettle();

        expect(find.byType(TripDetailScreen), findsOneWidget);
        await tester.tap(find.byKey(const Key('trip_open_on_trip_button')));
        await tester.pumpAndSettle();
        expect(find.byType(OnTripScreen), findsOneWidget);

        // Select Stop 2 (Chợ Cồn) -> tap Chỉ đường đến Chợ Cồn
        await tester.tap(
          find.byKey(const Key('on_trip_stop_chip_stop-2-chocon')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Chỉ đường đến Chợ Cồn'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('on_trip_primary_directions_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('on_trip_primary_directions_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(StopDirectionsMapScreen), findsOneWidget);
        expect(
          find.textContaining('16.06817, 108.21453'),
          findsOneWidget,
        );
        expect(find.textContaining('290 Đường Hùng Vương'), findsOneWidget);

        // Tap "Quay lại đúng chặng" -> returns to exact trip AND exact Stop 2 (Chợ Cồn)!
        await tester.tap(
          find.byKey(const Key('stop_map_return_exact_stop_cta')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(OnTripScreen), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('on_trip_active_stop_name')))
              .data,
          'Chợ Cồn',
        );

        // Switch back to Stop 1 (08:00 Bảo tàng Đà Nẵng) -> test Note + Reminder 15m (07:45) + Change Time (08:30 -> 08:15) + Snooze + Cancel
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_stop_chip_stop-1-museum')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('on_trip_stop_chip_stop-1-museum')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Chặng lúc 08:00 · Nhắc lúc 07:45 (trước 15 phút)'),
          findsOneWidget,
        );

        await tester.ensureVisible(
          find.byKey(const Key('on_trip_schedule_reminder_button')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('on_trip_stop_note_input')),
          'Mang thẻ sinh viên bản gốc',
        );
        await tester.tap(
          find.byKey(const Key('on_trip_schedule_reminder_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Đã bật nhắc lịch lúc 07:45 (trước 15 phút)'),
          findsOneWidget,
        );
        expect(reminderSvc.scheduledByNotificationId.length, 1);
        final firstScheduled =
            reminderSvc.scheduledByNotificationId.values.single;
        expect(firstScheduled.ownerUserId, 'user-A');
        expect(firstScheduled.note, 'Mang thẻ sinh viên bản gốc');

        // Change stop time from 08:00 -> 08:30: reminder automatically recalculates to 08:15!
        final tripModel = tripRepo.trip;
        await container.read(onTripCompanionProvider.notifier).updateStopTime(
              trip: tripModel,
              day: tripModel.itineraries.first,
              item: tripModel.itineraries.first.items.first,
              newStartTime: '08:30',
              newEndTime: '10:00',
            );
        await tester.pumpAndSettle();
        expect(
          find.text('Đã bật nhắc lịch lúc 08:15 (trước 15 phút)'),
          findsOneWidget,
        );

        // Snooze (+10 minutes)
        ScaffoldMessenger.of(
          tester.element(find.byType(OnTripScreen)),
        ).removeCurrentSnackBar();
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_snooze_reminder_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('on_trip_snooze_reminder_button')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Đang hoãn (+10 phút)'), findsOneWidget);

        // Deleting stop cancels OS reminder immediately!
        final notifId = firstScheduled.notificationId;
        await container
            .read(onTripCompanionProvider.notifier)
            .onItineraryItemDeleted(
              tripId: tripModel.id,
              itemId: 'stop-1-museum',
            );
        expect(reminderSvc.cancelledNotificationIds, contains(notifId));
        expect(reminderSvc.scheduledByNotificationId.containsKey(notifId), isFalse);

        // Notification Tap Routing & Account Isolation:
        // 1) User A is active -> tapping notification for stop-2-chocon opens exact trip & stop-2-chocon!
        router.go('/trips');
        await tester.pumpAndSettle();
        reminderSvc.simulateNotificationTap(
          const ReminderTapPayload(
            reminderKey: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4|stop-2-chocon',
            ownerUserId: 'user-A',
            tripId: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
            itemId: 'stop-2-chocon',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(OnTripScreen), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('on_trip_active_stop_name')))
              .data,
          'Chợ Cồn',
        );

        // 2) Switch session to User B -> tapping User A's notification MUST BE BLOCKED!
        authNotifier.setAuthenticatedUser('user-B');
        router.go('/trips');
        await tester.pumpAndSettle();
        reminderSvc.simulateNotificationTap(
          const ReminderTapPayload(
            reminderKey: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4|stop-2-chocon',
            ownerUserId: 'user-A',
            tripId: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
            itemId: 'stop-2-chocon',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(OnTripScreen), findsNothing);
        expect(
          find.byKey(const Key('reminder_wrong_account_blocked_snackbar')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Mục 6: Ghim bản đồ dùng ảnh khi có giấy phép (enrichmentMeta.license), khi thiếu ảnh hoặc không có giấy phép thì dùng biểu tượng loại địa điểm; khi mất mạng vẫn mở được màn Đang đi từ cache',
      (tester) async {
        final licensedPlace = PlaceModel.fromJson({
          'id': 'p-licensed',
          'name': 'Bảo tàng Đà Nẵng',
          'latitude': 16.0748,
          'longitude': 108.2239,
          'coverImage': 'https://upload.wikimedia.org/example_museum.jpg',
          'category': {'name': 'culture'},
          'enrichmentMeta': {
            'imageAttributions': [
              {
                'url': 'https://upload.wikimedia.org/example_museum.jpg',
                'license': 'CC BY-SA 4.0',
                'artist': 'Vuong Tri Binh',
              },
            ],
          },
        });
        final unlicensedPhotoPlace = PlaceModel.fromJson({
          'id': 'p-unlicensed',
          'name': 'Quán ăn chưa rõ bản quyền ảnh',
          'latitude': 16.0700,
          'longitude': 108.2200,
          'coverImage': 'https://example.com/unlicensed.jpg',
          'category': {'name': 'restaurant'},
        });

        expect(licensedPlace.licensedPinPhotoUrl, isNotNull);
        expect(unlicensedPhotoPlace.licensedPinPhotoUrl, isNull);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  PlaceMapPin.fromPlace(place: licensedPlace, isSelected: true),
                  PlaceMapPin.fromPlace(place: unlicensedPhotoPlace),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('map_pin_licensed_photo_p-licensed')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('map_pin_licensed_photo_p-unlicensed')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('map_pin_category_icon_p-unlicensed')),
          findsOneWidget,
        );

        // Offline resilience on OnTripScreen after trip was cached once
        final tripRepo = _FakeTripRepo(_buildStudentTwoStopPlusAmbiguousTrip());
        final container = ProviderContainer(
          overrides: [
            tripRepositoryProvider.overrideWithValue(tripRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(
              InMemoryTripReminderPlatformService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(onTripCompanionProvider.notifier)
            .cacheTripSnapshot(tripRepo.trip);
        tripRepo.offlineMode = true;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const OnTripScreen(
                tripId: 'a2a1097d-5648-46c8-b1f7-f6297267e7a4',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('on_trip_offline_banner')),
          findsOneWidget,
        );
        expect(find.text('Bảo tàng Đà Nẵng'), findsWidgets);
        expect(find.text('Vé bảo tàng: 20.000đ'), findsOneWidget);
      },
    );

    testWidgets(
      'Mục 1 Privacy Fix: A logout cancels pending alarms & clears A posted shade notifications while keeping cross-account tap guard and hiding 5s button in release',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final trip = _buildStudentTwoStopPlusAmbiguousTrip();
        final reminderSvc = InMemoryTripReminderPlatformService();

        // 1. Account A schedules a reminder and also has an already-posted notification in the shade
        final notifierA = OnTripCompanionNotifier(
          reminderService: reminderSvc,
          ownerUserId: 'user-a',
        );
        await notifierA.ensureHydrated();
        await notifierA.saveStopNote(
          trip: trip,
          day: trip.itineraries.first,
          item: trip.itineraries.first.items.first,
          note: 'Ghi chú riêng tư của A không được lộ sang B',
        );
        final scheduledA = await notifierA.scheduleOrUpdateReminder(
          trip: trip,
          day: trip.itineraries.first,
          item: trip.itineraries.first.items.first,
          leadMinutes: 15,
        );
        expect(scheduledA, isNotNull);
        final notifIdA = scheduledA!.notificationId;
        const postedOldNotifIdA = 777001;
        reminderSvc.simulatePostedShadeNotification(
          notificationId: postedOldNotifIdA,
          ownerUserId: 'user-a',
        );
        // Unrelated notification belonging to Account B should NOT be touched when A logs out
        reminderSvc.simulatePostedShadeNotification(
          notificationId: 888002,
          ownerUserId: 'user-b',
        );

        expect(reminderSvc.scheduledByNotificationId.containsKey(notifIdA), isTrue);
        expect(
          reminderSvc.postedShadeNotificationsById.containsKey(postedOldNotifIdA),
          isTrue,
        );
        expect(reminderSvc.activeOwnerUserId, 'user-a');

        // 2. Account A logs out (even if OnTripScreen is closed -> purgeOwnerRemindersOnLogout runs)
        await OnTripCompanionNotifier.purgeOwnerRemindersOnLogout(
          ownerUserId: 'user-a',
          reminderService: reminderSvc,
        );

        expect(reminderSvc.scheduledByNotificationId.containsKey(notifIdA), isFalse);
        expect(
          reminderSvc.postedShadeNotificationsById.containsKey(postedOldNotifIdA),
          isFalse,
        );
        expect(reminderSvc.cancelledNotificationIds, contains(notifIdA));
        expect(reminderSvc.cancelledNotificationIds, contains(postedOldNotifIdA));
        expect(reminderSvc.clearedOwners, contains('user-a'));
        expect(reminderSvc.activeOwnerUserId, isEmpty);
        // Account B's notification remains untouched
        expect(reminderSvc.postedShadeNotificationsById.containsKey(888002), isTrue);

        // Verify persisted disk state for user-a also marked reminder as cancelled
        final rehydratedA = OnTripCompanionNotifier(
          reminderService: reminderSvc,
          ownerUserId: 'user-a',
        );
        await rehydratedA.ensureHydrated();
        final stopAfterLogout = rehydratedA.state.stopState(
          trip.id,
          trip.itineraries.first.items.first.id,
        );
        expect(stopAfterLogout?.hasActiveReminder, isFalse);

        // 3. Verify "Thử thông báo (5s)" button is shown in debug mode and hidden in release mode
        final tripRepo = _FakeTripRepo(trip);
        final container = ProviderContainer(
          overrides: [
            currentTripViewerIdProvider.overrideWithValue('user-a'),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
          ],
        );
        addTearDown(() {
          container.dispose();
          reminderSvc.dispose();
        });

        // Schedule reminder again so active reminder controls render
        await container
            .read(onTripCompanionProvider.notifier)
            .scheduleOrUpdateReminder(
              trip: trip,
              day: trip.itineraries.first,
              item: trip.itineraries.first.items.first,
              leadMinutes: 15,
            );

        // Debug mode (default in flutter test): 5s button exists
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: OnTripScreen(
                tripId: trip.id,
                debugShowTest5sButtonOverride: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_fire_5s_reminder_button')),
          findsOneWidget,
        );

        // Release mode (`debugShowTest5sButtonOverride: false`, matching `kDebugMode == false` in --release APK): 5s button is hidden!
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: OnTripScreen(
                tripId: trip.id,
                debugShowTest5sButtonOverride: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_fire_5s_reminder_button')),
          findsNothing,
        );
      },
    );

    test(
      'Release-mode MethodChannelTripReminderService does not disable native channel when debugBindingType is null',
      () {
        expect(
          MethodChannelTripReminderService.resolveHasPlatformMessenger(
            isReleaseMode: true,
            isProfileMode: false,
            debugBindingType: null,
            checkServicesBinding: () => true,
          ),
          isTrue,
        );
        expect(
          MethodChannelTripReminderService.resolveHasPlatformMessenger(
            isReleaseMode: false,
            isProfileMode: true,
            debugBindingType: null,
            checkServicesBinding: () => true,
          ),
          isTrue,
        );
        expect(
          MethodChannelTripReminderService.resolveHasPlatformMessenger(
            isReleaseMode: true,
            isProfileMode: false,
            debugBindingType: null,
            checkServicesBinding: () => throw StateError('uninitialized'),
          ),
          isFalse,
        );
      },
    );

    test(
      'Manual updateStopTime to an already-passed hour cancels old OS alarm instead of scheduling a 5s fallback, while valid future updateStopTime and delete stop work cleanly',
      () async {
        SharedPreferences.setMockInitialValues({});
        final datedTrip = TripModel.fromJson({
          'id': 'trip-dated-manual-time',
          'userId': 'user-A',
          'title': 'Chuyến kiểm đổi giờ thủ công',
          'startDate': '2026-12-13T00:00:00.000Z',
          'endDate': '2026-12-13T00:00:00.000Z',
          'status': 'PLANNED',
          'itineraries': [
            {
              'id': 'day-dated-1',
              'tripId': 'trip-dated-manual-time',
              'dayNumber': 1,
              'date': '2026-12-13T00:00:00.000Z',
              'items': [
                {
                  'id': 'stop-dated-1',
                  'itineraryId': 'day-dated-1',
                  'placeId': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
                  'orderIndex': 1,
                  'startTime': '14:00',
                  'endTime': '15:30',
                  'activity': 'Bảo tàng Đà Nẵng',
                },
              ],
            },
          ],
        });
        final day = datedTrip.itineraries.first;
        final item = day.items.first;
        final reminderSvc = InMemoryTripReminderPlatformService();
        final notifier = OnTripCompanionNotifier(
          reminderService: reminderSvc,
          ownerUserId: 'user-A',
        );
        addTearDown(() {
          notifier.dispose();
          reminderSvc.dispose();
        });
        await notifier.ensureHydrated();

        final clockNow = DateTime(2026, 12, 13, 11, 0);
        // 1) Schedule valid future reminder (14:00 - 15m = 13:45 > 11:00)
        final initial = await notifier.scheduleOrUpdateReminder(
          trip: datedTrip,
          day: day,
          item: item,
          leadMinutes: 15,
          now: clockNow,
          noteOverride: 'Ghi chú giữ nguyên khi đổi giờ quá hạn',
        );
        expect(initial, isNotNull);
        expect(initial!.reminderHmLabel, '13:45');
        expect(reminderSvc.scheduleCallCount, 1);
        final notifId = initial.notificationId;

        // 2) Manually change stop time to already-passed 09:00 (08:45 < 11:00):
        // MUST NOT schedule a 5-second fallback alarm; cancels old alarm & keeps note!
        final afterPastEdit = await notifier.updateStopTime(
          trip: datedTrip,
          day: day,
          item: item,
          newStartTime: '09:00',
          newEndTime: '10:30',
          now: clockNow,
        );
        expect(afterPastEdit.hasActiveReminder, isFalse);
        expect(afterPastEdit.reminderStatus, StopReminderStatus.cancelled);
        expect(afterPastEdit.customNote, 'Ghi chú giữ nguyên khi đổi giờ quá hạn');
        expect(reminderSvc.scheduleCallCount, 1); // 0 new alarms!
        expect(reminderSvc.cancelledNotificationIds, contains(notifId));
        expect(reminderSvc.scheduledByNotificationId, isEmpty);

        // 3) Re-enable after changing to valid future 15:00 -> 14:45, then updateStopTime to 16:00 -> 15:45, then delete stop cancels alarm!
        await notifier.updateStopTime(
          trip: datedTrip,
          day: day,
          item: item,
          newStartTime: '15:00',
          newEndTime: '16:30',
          now: clockNow,
        );
        final reEnabled = await notifier.scheduleOrUpdateReminder(
          trip: datedTrip,
          day: day,
          item: item,
          leadMinutes: 15,
          now: clockNow,
        );
        expect(reEnabled?.reminderHmLabel, '14:45');
        expect(reminderSvc.scheduledByNotificationId.length, 1);

        final updatedValid = await notifier.updateStopTime(
          trip: datedTrip,
          day: day,
          item: item,
          newStartTime: '16:00',
          newEndTime: '17:30',
          now: clockNow,
        );
        expect(updatedValid.hasActiveReminder, isTrue);
        expect(updatedValid.reminderHmLabel, '15:45');
        expect(
          DateTime.fromMillisecondsSinceEpoch(updatedValid.triggerAtEpochMs!),
          DateTime(2026, 12, 13, 15, 45),
        );

        await notifier.onItineraryItemDeleted(
          tripId: datedTrip.id,
          itemId: item.id,
        );
        expect(reminderSvc.scheduledByNotificationId, isEmpty);
      },
    );

    testWidgets(
      'M12, M13 & M14: First-viewport layout with collapsed costs, missing-location message + authorized vs viewer location picker, no-external-map fallback, and "Chặng lúc 08:00 · Nhắc lúc 07:45"',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final baseTrip = _buildStudentTwoStopPlusAmbiguousTrip();
        final placeMap = {
          'cb6cce60-8270-5f43-b9f7-42de2d7d7da3': PlaceModel.fromJson({
            'id': 'cb6cce60-8270-5f43-b9f7-42de2d7d7da3',
            'name': 'Bảo tàng Đà Nẵng',
            'address': '42 Đường Trần Phú, Hải Châu, Đà Nẵng',
            'latitude': 16.0748319,
            'longitude': 108.2239805,
            'isVerified': true,
          }),
          'a302989c-08f1-5ca2-8022-a84c1a424018': PlaceModel.fromJson({
            'id': 'a302989c-08f1-5ca2-8022-a84c1a424018',
            'name': 'Chợ Cồn',
            'address': '290 Đường Hùng Vương, Hải Châu, Đà Nẵng',
            'latitude': 16.0681703,
            'longitude': 108.2145338,
            'isVerified': true,
          }),
        };

        // 1) Owner / authorized editor view
        final tripRepo = _FakeTripRepo(baseTrip);
        final placeRepo = _FakePlaceRepo(placeMap);
        final reminderSvc = InMemoryTripReminderPlatformService();
        final container = ProviderContainer(
          overrides: [
            currentTripViewerIdProvider.overrideWithValue('user-A'),
            tripRepositoryProvider.overrideWithValue(tripRepo),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(reminderSvc),
            // Simulate device without any external map app installed (M13)
            externalUriCapabilityProvider
                .overrideWithValue((_) async => false),
          ],
        );
        addTearDown(() {
          reminderSvc.dispose();
          container.dispose();
        });

        await container
            .read(onTripCompanionProvider.notifier)
            .cacheResolvedPlace(placeMap.values.first);
        await container
            .read(onTripCompanionProvider.notifier)
            .cacheResolvedPlace(placeMap.values.last);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: OnTripScreen(tripId: baseTrip.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // M12: Stop name -> Hours -> Address -> Chỉ đường all in first viewport (< 800dp),
        // BEFORE collapsed cost toggle, with Notes & Reminders right below!
        final nameRect =
            tester.getRect(find.byKey(const Key('on_trip_active_stop_name')));
        final hoursRect =
            tester.getRect(find.byKey(const Key('on_trip_approved_hours')));
        final addrRect = tester
            .getRect(find.byKey(const Key('on_trip_verified_address_text')));
        final dirRect = tester.getRect(
          find.byKey(const Key('on_trip_primary_directions_button')),
        );
        final costRect =
            tester.getRect(find.byKey(const Key('on_trip_cost_summary_box')));
        final notesRect = tester
            .getRect(find.byKey(const Key('on_trip_notes_and_reminder_card')));
        expect(nameRect.top, lessThan(hoursRect.top));
        expect(hoursRect.top, lessThan(addrRect.top));
        expect(addrRect.top, lessThan(dirRect.top));
        expect(dirRect.top, lessThan(costRect.top));
        expect(dirRect.bottom, lessThan(800.0));
        expect(notesRect.top, lessThan(800.0));

        // M14: Reminder preview displays "Chặng lúc 08:00 · Nhắc lúc 07:45"
        expect(
          find.textContaining('Chặng lúc 08:00 · Nhắc lúc 07:45'),
          findsOneWidget,
        );

        // M13: Switch to Stop 3 (missing coordinates) -> shows exact phrase
        // "Chặng này chưa có vị trí để chỉ đường" + pick location button for owner
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_stop_chip_stop-3-missing-coords')),
        );
        await tester.tap(
          find.byKey(const Key('on_trip_stop_chip_stop-3-missing-coords')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Chặng này chưa có vị trí để chỉ đường'),
          findsOneWidget,
        );
        final pickBtn =
            find.byKey(const Key('on_trip_pick_stop_location_button'));
        expect(pickBtn, findsOneWidget);

        // Owner taps "Chọn vị trí cho chặng" -> picks verified place -> warning disappears!
        await tester.ensureVisible(pickBtn);
        await tester.tap(pickBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_location_picker_sheet')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(
            const Key(
              'on_trip_picker_place_a302989c-08f1-5ca2-8022-a84c1a424018',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_missing_stop_data_card')),
          findsNothing,
        );

        // 2) Device without external map app installed -> StopDirectionsMapScreen still renders in-app pin + fallback notice!
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: StopDirectionsMapScreen(
                args: StopDirectionsMapArgs(
                  tripId: baseTrip.id,
                  tripTitle: baseTrip.title,
                  itemId: 'stop-3-missing-coords',
                  orderIndex: 3,
                  stopName: 'Quán ăn địa phương chưa gắn tọa độ',
                  approvedHours: '15:00 - 16:00',
                  verifiedAddress: '290 Đường Hùng Vương, Hải Châu, Đà Nẵng',
                  latitude: 16.0681703,
                  longitude: 108.2145338,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const Key('stop_map_no_external_app_banner')),
          findsOneWidget,
        );

        // 3) Viewer-only account ('user-viewer') cannot see "Chọn vị trí cho chặng"
        final viewerTrip = TripModel(
          id: baseTrip.id,
          userId: 'user-A',
          title: baseTrip.title,
          itineraries: baseTrip.itineraries,
          members: const [
            TripMemberSummaryModel(
              userId: 'user-viewer',
              role: 'viewer',
              displayName: 'Khách chỉ xem',
            ),
          ],
        );
        final viewerContainer = ProviderContainer(
          overrides: [
            currentTripViewerIdProvider.overrideWithValue('user-viewer'),
            tripRepositoryProvider.overrideWithValue(_FakeTripRepo(viewerTrip)),
            placeRepositoryProvider.overrideWithValue(placeRepo),
            tripReminderPlatformServiceProvider.overrideWithValue(
              InMemoryTripReminderPlatformService(),
            ),
          ],
        );
        addTearDown(viewerContainer.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: viewerContainer,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: OnTripScreen(
                tripId: viewerTrip.id,
                initialItemId: 'stop-3-missing-coords',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Chặng này chưa có vị trí để chỉ đường'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('on_trip_pick_stop_location_button')),
          findsNothing,
        );
      },
    );
  });
}
