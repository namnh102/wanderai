import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/safety/data/safety_models.dart';
import 'package:wanderai_mobile/features/safety/data/safety_repository.dart';
import 'package:wanderai_mobile/features/safety/data/safety_trusted_alert_client.dart';
import 'package:wanderai_mobile/features/safety/presentation/widgets/safety_tab_view.dart';
import 'package:wanderai_mobile/features/safety/providers/safety_provider.dart';
import 'package:wanderai_mobile/features/trips/data/trip_models.dart';
import 'package:wanderai_mobile/features/trips/data/trip_reminder_platform_service.dart';
import 'package:wanderai_mobile/features/trips/data/trip_repository.dart';
import 'package:wanderai_mobile/features/trips/presentation/on_trip_screen.dart';
import 'package:wanderai_mobile/features/trips/providers/trip_provider.dart';

import 'location_navigation_test.dart' show FakeLocationService;

class _AuthedRepo extends AuthRepository {
  final String uid;
  _AuthedRepo(this.uid) : super(Dio());

  @override
  String? get currentUserId => uid;

  @override
  Future<bool> restoreSession() async => true;
}

class _ControllableNetClient implements SafetyNetworkClient {
  bool online;
  final List<String?> capturedClientRequestIds = [];
  int createCalls = 0;
  final List<SafetyEventLogEntry> serverStore;

  _ControllableNetClient({
    required this.online,
    required this.serverStore,
  });

  @override
  Future<bool> checkReachability() async => online;

  @override
  Future<SafetyNetworkResult> createContact({
    required String name,
    required String phone,
    required String relation,
    required bool isAuthenticated,
  }) async =>
      const SafetyNetworkResult(
        status: SafetyNetworkSendStatus.sentOnline,
        message: 'OK',
        serverId: 'c-1',
      );

  @override
  Future<SafetyNetworkResult> deleteContact({
    required String serverId,
    required bool isAuthenticated,
  }) async =>
      const SafetyNetworkResult(
        status: SafetyNetworkSendStatus.sentOnline,
        message: 'OK',
      );

  @override
  Future<SafetyNetworkResult> createCheckin({
    required double latitude,
    required double longitude,
    String? note,
    required bool isAuthenticated,
  }) async =>
      const SafetyNetworkResult(
        status: SafetyNetworkSendStatus.sentOnline,
        message: 'OK',
        serverId: 'chk-1',
      );

  @override
  Future<SafetyNetworkResult> createEmergencyEvent({
    required double latitude,
    required double longitude,
    String? message,
    required bool isSandbox,
    required bool isAuthenticated,
    String? clientRequestId,
  }) async {
    createCalls++;
    capturedClientRequestIds.add(clientRequestId);
    if (!online) {
      return const SafetyNetworkResult(
        status: SafetyNetworkSendStatus.notSentOffline,
        message:
            'Chưa gửi được lên máy chủ do mất mạng — đã lưu cục bộ trên thiết bị',
        isOfflineError: true,
      );
    }
    const srvId = 'srv-sos-0812-01';
    final milestones = EmergencyEventMilestones(
      serverRecordedReached: true,
      serverRecordedAt: DateTime(2026, 12, 8, 20, 55, 0),
      deviceDisplayedReached: false,
      totalRecipients: 1,
      acknowledgedReached: false,
    );
    final srvEntry = SafetyEventLogEntry(
      id: 'srv_ev_$srvId',
      serverId: srvId,
      actionType: 'sos',
      targetNumber: 'SOS',
      targetLabel: 'Tín hiệu SOS khẩn cấp',
      isSandbox: isSandbox,
      latitude: latitude,
      longitude: longitude,
      sendStatus: SafetyNetworkSendStatus.sentOnline,
      statusMessage: 'Đã gửi thành công lên máy chủ',
      createdAt: DateTime(2026, 12, 8, 20, 55, 0),
      milestones: milestones,
      clientRequestId: clientRequestId,
      eventStatus: 'ACTIVE',
      locationSharingActive: true,
    );
    serverStore
      ..removeWhere((e) => e.serverId == srvId)
      ..insert(0, srvEntry);
    return SafetyNetworkResult(
      status: SafetyNetworkSendStatus.sentOnline,
      message: 'Đã gửi thành công lên máy chủ',
      serverId: srvId,
      rawData: {
        'id': srvId,
        'status': 'ACTIVE',
        'locationSharingActive': true,
        'clientRequestId': clientRequestId,
        'milestones': milestones.toJson(),
        'recipients': const [],
      },
    );
  }
}

class _ControllableTrustedClient implements SafetyTrustedAlertClient {
  bool online;
  final List<SafetyEventLogEntry> serverStore;
  final List<String> resendEventIds = [];
  final List<String> cancelEventIds = [];

  _ControllableTrustedClient({
    required this.online,
    required this.serverStore,
  });

  @override
  bool get isEnabled => true;

  @override
  Future<List<PersonalSafetyContact>> fetchServerContacts() async => const [];

  @override
  Future<PersonalSafetyContact> createContactWithLink({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  }) =>
      throw UnimplementedError();

  @override
  Future<PersonalSafetyContact> linkContactAccount({
    required String serverContactId,
    required String email,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<IncomingTrustedLinkRequest>> fetchIncomingLinks() async =>
      const [];

  @override
  Future<PersonalSafetyContact> acceptContactLink(String contactId) =>
      throw UnimplementedError();

  @override
  Future<PersonalSafetyContact> declineContactLink(String contactId) =>
      throw UnimplementedError();

  @override
  Future<PersonalSafetyContact> revokeContactLink(String contactId) =>
      throw UnimplementedError();

  @override
  Future<List<SafetyEventLogEntry>> fetchServerEmergencyEvents() async {
    if (!online) {
      throw DioException(
        requestOptions: RequestOptions(path: '/safety/emergency-events'),
        type: DioExceptionType.connectionError,
      );
    }
    return List.of(serverStore);
  }

  @override
  Future<SafetyEventLogEntry> resendEmergencyEvent(String eventId) async {
    if (!online) {
      throw DioException(
        requestOptions:
            RequestOptions(path: '/safety/emergency-events/$eventId/resend'),
        type: DioExceptionType.connectionError,
      );
    }
    resendEventIds.add(eventId);
    final idx = serverStore.indexWhere((e) => e.serverId == eventId);
    final updated = serverStore[idx].copyWith(
      resendCount: serverStore[idx].resendCount + 1,
      lastResentAt: DateTime(2026, 12, 8, 20, 56, 0),
    );
    serverStore[idx] = updated;
    return updated;
  }

  @override
  Future<SafetyEventLogEntry> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  }) async {
    if (!online) {
      throw DioException(
        requestOptions:
            RequestOptions(path: '/safety/emergency-events/$eventId/cancel'),
        type: DioExceptionType.connectionError,
      );
    }
    cancelEventIds.add(eventId);
    final idx = serverStore.indexWhere((e) => e.serverId == eventId);
    final prev = serverStore[idx];
    final prevM = prev.milestones!;
    final updated = prev.copyWith(
      eventStatus: resolution,
      locationSharingActive: false,
      resolvedAt: DateTime(2026, 12, 8, 20, 58, 0),
      milestones: EmergencyEventMilestones(
        serverRecordedReached: prevM.serverRecordedReached,
        serverRecordedAt: prevM.serverRecordedAt,
        deviceDisplayedReached: prevM.deviceDisplayedReached,
        deviceDisplayedAt: prevM.deviceDisplayedAt,
        deviceDisplayedCount: prevM.deviceDisplayedCount,
        totalRecipients: prevM.totalRecipients,
        acknowledgedReached: prevM.acknowledgedReached,
        acknowledgedAt: prevM.acknowledgedAt,
        acknowledgedCount: prevM.acknowledgedCount,
        cancelledOrResolvedReached: true,
        cancelledOrResolvedAt: DateTime(2026, 12, 8, 20, 58, 0),
        finalStatus: resolution,
      ),
    );
    serverStore[idx] = updated;
    return updated;
  }

  @override
  Future<List<IncomingSafetyAlert>> fetchIncomingAlerts() async => const [];

  @override
  Future<void> markAlertDisplayed(String eventId) async {}

  @override
  Future<void> acknowledgeAlert(String eventId) async {}
}

class _SampleTripRepo extends TripRepository {
  final TripModel trip;
  _SampleTripRepo(this.trip) : super(Dio());

  @override
  Future<TripModel> getTripDetail(String id) async => trip;
}

class _EmptyPlaceRepo extends PlaceRepository {
  _EmptyPlaceRepo() : super(Dio());

  @override
  Future<PlaceModel> getPlaceById(String id) async {
    throw DioException(requestOptions: RequestOptions(path: '/places/$id'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mục 2, 3 & 5 (08/12): SOS Thử gửi lại (clientRequestId / serverId), Hủy cảnh báo (online & mất mạng), Đang đi 2b7aa2f7 & TalkBack 360dp 1.3x', () {
    testWidgets(
      'Mục 2 & 5: notSentOffline hiện "Chưa gửi · Thử gửi lại" giữ đúng clientRequestId; có serverId dùng resend; Hủy cảnh báo mất mạng báo chưa được xác nhận, khi có mạng hiện kết quả máy chủ; đạt 360dp @ 1.3x + TalkBack',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        final semantics = tester.ensureSemantics();
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final serverStore = <SafetyEventLogEntry>[];
        final net = _ControllableNetClient(
          online: false,
          serverStore: serverStore,
        );
        final trusted = _ControllableTrustedClient(
          online: false,
          serverStore: serverStore,
        );
        final authRepo = _AuthedRepo('user-sos-a');

        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            authProvider.overrideWith((_) {
              final n = AuthNotifier(authRepo);
              n.state = const AuthState.authenticated(
                sessionEpoch: 0,
                userId: 'user-sos-a',
              );
              return n;
            }),
            safetyInitialSandboxModeProvider.overrideWithValue(false),
            safetyNetworkClientProvider.overrideWithValue(net),
            safetyTrustedAlertClientProvider.overrideWithValue(trusted),
            locationServiceProvider.overrideWithValue(
              FakeLocationService(permission: LocationPermissionState.denied),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(safetyProvider.notifier).load();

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
              home: const Scaffold(body: SafetyTabView()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 1. Trigger SOS while offline -> creates notSentOffline without serverId
        final sosBtn = find.byKey(const Key('safety_sos_button'));
        await tester.ensureVisible(sosBtn);
        await tester.tap(sosBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('safety_confirm_proceed')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(net.createCalls, 1);
        final firstClientReqId = net.capturedClientRequestIds.single;
        expect(firstClientReqId, isNotNull);
        expect(firstClientReqId, isNotEmpty);

        // UI shows "Chưa gửi · Thử gửi lại" + TalkBack label
        expect(find.text('Chưa gửi · Thử gửi lại'), findsWidgets);
        expect(
          find.bySemanticsLabel('Thử gửi lại tín hiệu SOS chưa gửi'),
          findsWidgets,
        );

        final localEventId = container.read(safetyProvider).events.first.id;
        final retryUnsentBtn =
            find.byKey(Key('safety_top_retry_unsent_$localEventId'));
        await tester.ensureVisible(retryUnsentBtn);
        await tester.pumpAndSettle();

        // 2. Tap retry while STILL offline -> reuses exact same clientRequestId, stays unsent
        await tester.tap(retryUnsentBtn);
        await tester.pumpAndSettle();
        expect(net.createCalls, 2);
        expect(net.capturedClientRequestIds[1], firstClientReqId);
        expect(
          container.read(safetyProvider).events.first.serverId,
          isNull,
        );

        // 3. Network comes back -> tap "Chưa gửi · Thử gửi lại" -> sends exact same clientRequestId & upgrades to "Máy chủ đã ghi nhận"!
        net.online = true;
        trusted.online = true;
        await tester.tap(retryUnsentBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(net.createCalls, 3);
        expect(net.capturedClientRequestIds[2], firstClientReqId);
        expect(
          container.read(safetyProvider).events.first.serverId,
          'srv-sos-0812-01',
        );
        expect(find.text('Máy chủ đã ghi nhận'), findsWidgets);

        // 4. With serverId present: TalkBack exposes "Thử gửi lại cảnh báo SOS" and "Hủy cảnh báo SOS"
        expect(
          find.bySemanticsLabel('Thử gửi lại cảnh báo SOS'),
          findsWidgets,
        );
        expect(
          find.bySemanticsLabel('Hủy cảnh báo SOS'),
          findsWidgets,
        );

        final resendBtn =
            find.byKey(const Key('safety_top_resend_srv-sos-0812-01'));
        await tester.ensureVisible(resendBtn);
        await tester.pumpAndSettle();
        await tester.tap(resendBtn);
        await tester.pumpAndSettle();
        // Uses event's own resend endpoint, NOT createEmergencyEvent!
        expect(net.createCalls, 3);
        expect(trusted.resendEventIds, ['srv-sos-0812-01']);

        // 5. Network drops right when user taps "Hủy cảnh báo" -> UI warns cancellation is NOT confirmed!
        trusted.online = false;
        final cancelBtn =
            find.byKey(const Key('safety_top_cancel_srv-sos-0812-01'));
        await tester.ensureVisible(cancelBtn);
        await tester.pumpAndSettle();
        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('safety_cancel_sos_confirm_proceed')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          find.byKey(
            const Key('top_safety_cancel_unconfirmed_box_srv-sos-0812-01'),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('CHƯA ĐƯỢC XÁC NHẬN'),
          findsWidgets,
        );
        expect(
          container.read(safetyProvider).events.first.isCancelledOrResolved,
          isFalse,
        );

        // 6. Network recovers -> tap "Hủy cảnh báo" -> displays server confirmation & hides active SOS buttons!
        trusted.online = true;
        await tester.ensureVisible(cancelBtn);
        await tester.pumpAndSettle();
        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('safety_cancel_sos_confirm_proceed')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(trusted.cancelEventIds, ['srv-sos-0812-01']);
        expect(
          find.byKey(
            const Key('top_safety_cancel_confirmed_box_srv-sos-0812-01'),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('FALSE_ALARM'),
          findsWidgets,
        );
        expect(
          find.byKey(const Key('safety_top_cancel_srv-sos-0812-01')),
          findsNothing,
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'Mục 3 & 5: Chuyến mẫu 2b7aa2f7 (Chùa Linh Ứng Bãi Bụt Sơn Trà + Mỹ Khê + chặng thiếu tọa độ): TalkBack đọc tên điểm đến trên 2 nút Chỉ đường, giải thích rõ lý do chưa thể chỉ đường, và giữ nguyên ghi chú sau khi thoát & mở lại',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        final semantics = tester.ensureSemantics();
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewInsets();
        });

        const sampleTrip = TripModel(
          id: '2b7aa2f7-7117-409f-bf0f-2b7be9b11a6d',
          userId: 'ab2c8d9b-e513-4283-8d2f-28cdb959d292',
          title: 'Lịch Sơn Trà - Linh Ứng Bãi Bụt & Mỹ Khê',
          status: 'PLANNED',
          itineraries: [
            ItineraryModel(
              id: 'e06a5392-fb1c-482b-a6ea-d4fd02848af3',
              tripId: '2b7aa2f7-7117-409f-bf0f-2b7be9b11a6d',
              dayNumber: 1,
              items: [
                ItineraryItemModel(
                  id: '157dbbc1-7ee9-4e95-825f-a932df2dd8de',
                  itineraryId: 'e06a5392-fb1c-482b-a6ea-d4fd02848af3',
                  orderIndex: 1,
                  placeId: 'c3439008-c127-572f-a05f-6b9474caa796',
                  placeName: 'Chùa Linh Ứng Bãi Bụt (Sơn Trà)',
                  placeAddress:
                      'Bãi Bụt, Đường Hoàng Sa, Bán đảo Sơn Trà, Phường Thọ Quang, Quận Sơn Trà, TP. Đà Nẵng',
                  placeLatitude: 16.0996857,
                  placeLongitude: 108.2770161,
                  startTime: '08:00',
                  endTime: '10:30',
                  activity: 'Tham quan Chùa Linh Ứng Bãi Bụt (Sơn Trà)',
                  estimatedCost: 0,
                  costStatus: 'VERIFIED',
                  isVerifiedFree: true,
                ),
                ItineraryItemModel(
                  id: '39f11555-0009-43a1-80e6-9c13401864a4',
                  itineraryId: 'e06a5392-fb1c-482b-a6ea-d4fd02848af3',
                  orderIndex: 2,
                  placeId: '2f202acf-c2bb-526a-9803-aaca142ffdad',
                  placeName: 'Bãi biển Mỹ Khê',
                  placeAddress:
                      'Đường Võ Nguyên Giáp, Phường Phước Mỹ, Quận Sơn Trà, TP. Đà Nẵng',
                  placeLatitude: 16.07561,
                  placeLongitude: 108.254735,
                  startTime: '14:00',
                  endTime: '17:00',
                  activity: 'Thư giãn tại Bãi biển Mỹ Khê',
                  estimatedCost: 0,
                  costStatus: 'VERIFIED',
                  isVerifiedFree: true,
                ),
                ItineraryItemModel(
                  id: 'stop-3-no-coords',
                  itineraryId: 'e06a5392-fb1c-482b-a6ea-d4fd02848af3',
                  orderIndex: 3,
                  placeId: null,
                  placeName: 'Điểm dừng chân tự ghi trên đèo Sơn Trà',
                  placeAddress: null,
                  placeLatitude: null,
                  placeLongitude: null,
                  startTime: '10:45',
                  endTime: '11:15',
                  activity: 'Ngắm cảnh bán đảo Sơn Trà',
                ),
              ],
            ),
          ],
        );

        final authRepo = _AuthedRepo('ab2c8d9b-e513-4283-8d2f-28cdb959d292');
        final container = ProviderContainer(
          overrides: [
            authRepositoryProvider.overrideWithValue(authRepo),
            tripRepositoryProvider.overrideWithValue(_SampleTripRepo(sampleTrip)),
            placeRepositoryProvider.overrideWithValue(_EmptyPlaceRepo()),
            tripReminderPlatformServiceProvider.overrideWithValue(
              InMemoryTripReminderPlatformService(),
            ),
          ],
        );
        addTearDown(container.dispose);

        Widget buildOnTripApp() => UncontrolledProviderScope(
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
                  tripId: '2b7aa2f7-7117-409f-bf0f-2b7be9b11a6d',
                ),
              ),
            );

        await tester.pumpWidget(buildOnTripApp());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Stop 1 TalkBack reads exact destination name
        expect(
          find.bySemanticsLabel(
            'Chỉ đường đến Chùa Linh Ứng Bãi Bụt (Sơn Trà)',
          ),
          findsOneWidget,
        );

        // Save note with keyboard open at 360dp @ 1.3x
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final noteField = find.byKey(const Key('on_trip_stop_note_input'));
        await tester.ensureVisible(noteField);
        await tester.enterText(
          noteField,
          'Mặc trang phục lịch sự khi vào điện chính',
        );
        final saveNoteBtn = find.byKey(const Key('on_trip_save_note_button'));
        await tester.ensureVisible(saveNoteBtn);
        await tester.tap(saveNoteBtn);
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();

        // Switch to Stop 2 -> TalkBack reads exact Stop 2 destination name
        final stop2Chip = find.byKey(
          const Key('on_trip_stop_chip_39f11555-0009-43a1-80e6-9c13401864a4'),
        );
        await tester.ensureVisible(stop2Chip);
        await tester.pumpAndSettle();
        await tester.tap(stop2Chip);
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel('Chỉ đường đến Bãi biển Mỹ Khê'),
          findsOneWidget,
        );

        // Switch to Stop 3 (missing coordinates) -> explains clearly why directions cannot open!
        await tester.ensureVisible(
          find.byKey(const Key('on_trip_stop_chip_stop-3-no-coords')),
        );
        await tester.tap(
          find.byKey(const Key('on_trip_stop_chip_stop-3-no-coords')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Chặng này chưa có vị trí để chỉ đường'),
          findsOneWidget,
        );
        final dirBtn3 =
            find.byKey(const Key('on_trip_primary_directions_button'));
        await tester.ensureVisible(dirBtn3);
        await tester.tap(dirBtn3);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('on_trip_missing_coords_snackbar')),
          findsOneWidget,
        );

        // Exit OnTripScreen completely and reopen -> Stop 1 note is preserved!
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        await tester.pumpAndSettle();

        await tester.pumpWidget(buildOnTripApp());
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(
            const Key('on_trip_stop_chip_157dbbc1-7ee9-4e95-825f-a932df2dd8de'),
          ),
        );
        await tester.tap(
          find.byKey(
            const Key('on_trip_stop_chip_157dbbc1-7ee9-4e95-825f-a932df2dd8de'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Mặc trang phục lịch sự khi vào điện chính'),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );
  });
}
