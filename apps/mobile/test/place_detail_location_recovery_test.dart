import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/location/domain/geo_distance.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/map/data/place_model.dart';
import 'package:wanderai_mobile/features/map/data/place_repository.dart';
import 'package:wanderai_mobile/features/map/providers/map_provider.dart';
import 'package:wanderai_mobile/features/places/data/navigation_service.dart';
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _ProgrammableLocationService implements CachedLocationService {
  LocationPermissionState permission;
  final List<LocationPermissionState> requestPermissionSequence;
  bool serviceEnabled;
  Object? fixError;
  LatLng fixPosition;
  double freshAccuracyMeters;
  DateTime freshTimestamp;
  LocationFix? cachedLastKnownFix;
  Completer<LocationPermissionState>? pendingCheckCompleter;

  int checkPermissionCalls = 0;
  int requestPermissionCalls = 0;
  int openAppSettingsCalls = 0;
  int openLocationSettingsCalls = 0;
  int currentFixCalls = 0;
  int lastKnownFixCalls = 0;

  _ProgrammableLocationService({
    this.permission = LocationPermissionState.denied,
    List<LocationPermissionState>? requestPermissionSequence,
    this.serviceEnabled = true,
    this.fixError,
    this.fixPosition = const LatLng(20.9598, 107.0736),
    this.freshAccuracyMeters = 12.0,
    DateTime? freshTimestamp,
    this.cachedLastKnownFix,
  })  : requestPermissionSequence = requestPermissionSequence ?? [],
        freshTimestamp = freshTimestamp ?? DateTime(2026, 12, 2, 10, 0);

  @override
  Future<LocationPermissionState> checkPermission() async {
    checkPermissionCalls++;
    if (pendingCheckCompleter != null) {
      return pendingCheckCompleter!.future;
    }
    return permission;
  }

  @override
  Future<LocationPermissionState> requestPermission() async {
    requestPermissionCalls++;
    if (requestPermissionSequence.isNotEmpty) {
      permission = requestPermissionSequence.removeAt(0);
    }
    return permission;
  }

  @override
  Future<bool> isServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationFix> currentFix() async {
    currentFixCalls++;
    if (fixError != null) {
      throw fixError!;
    }
    return LocationFix(
      position: fixPosition,
      accuracyMeters: freshAccuracyMeters,
      timestamp: freshTimestamp,
      source: LocationFixSource.fresh,
    );
  }

  @override
  Future<LocationFix?> lastKnownFix() async {
    lastKnownFixCalls++;
    return cachedLastKnownFix;
  }

  @override
  Future<LatLng> currentPosition() async => (await currentFix()).position;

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

class _StubPlaceDetailRepo implements PlaceRepository {
  final PlaceModel place;
  _StubPlaceDetailRepo(this.place);

  @override
  Future<PlaceModel> getPlaceById(String id) async => place;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlaceModel _quangNinhMuseumPlace() => PlaceModel.fromJson({
      'id': 'poi-qnm-01',
      'name': 'Bảo tàng Quảng Ninh',
      'latitude': 20.95040,
      'longitude': 107.09920,
      'rating': 4.7,
      'reviewCount': 12,
      'category': {'name': 'museum'},
      'destination': {'name': 'Hạ Long'},
      'isVerified': true,
      'provenanceCount': 1,
    });

Future<ProviderContainer> _pumpPlaceDetail(
  WidgetTester tester, {
  required _ProgrammableLocationService locationService,
  PlaceModel? place,
  DateTime Function()? clock,
  List<Uri>? launchedUris,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);

  final targetPlace = place ?? _quangNinhMuseumPlace();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        locationServiceProvider.overrideWithValue(locationService),
        if (clock != null) locationClockProvider.overrideWithValue(clock),
        placeRepositoryProvider.overrideWithValue(
          _StubPlaceDetailRepo(targetPlace),
        ),
        placeDetailPollIntervalProvider.overrideWithValue(null),
        externalUriCapabilityProvider
            .overrideWithValue((uri) async => uri.scheme == 'https'),
        externalUriOpenerProvider.overrideWithValue((uri) async {
          launchedUris?.add(uri);
          return true;
        }),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: PlaceDetailScreen(placeId: targetPlace.id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(PlaceDetailScreen)),
  );
}

void main() {
  group('LocationFix provenance & last-known age formatting', () {
    test(
      'distinguishes fresh vs lastKnown source and formats 10-minute-old 5m cached fix honestly',
      () async {
        final fixedNow = DateTime(2026, 12, 2, 10, 0, 0);
        final staleFix = LocationFix(
          position: const LatLng(20.95980, 107.07360),
          accuracyMeters: 5.0,
          timestamp: fixedNow.subtract(const Duration(minutes: 10)),
          source: LocationFixSource.lastKnown,
        );

        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.granted,
          fixError: TimeoutException('Fresh GPS failed'),
          cachedLastKnownFix: staleFix,
          fixPosition: const LatLng(20.95320, 107.09380),
          freshAccuracyMeters: 8.0,
          freshTimestamp: fixedNow,
        );

        final notifier = UserLocationNotifier(
          svc,
          retryDelay: Duration.zero,
          clock: () => fixedNow,
        );
        addTearDown(notifier.dispose);

        // 1. Fresh GPS fails -> falls back to 10-min cached fix (5m accuracy)
        final pos1 = await notifier.request();
        expect(pos1, const LatLng(20.95980, 107.07360));
        expect(notifier.state.status, UserLocationStatus.granted);
        expect(notifier.state.fixSource, LocationFixSource.lastKnown);
        expect(notifier.state.isLastKnownPosition, isTrue);
        expect(notifier.state.isFreshPosition, isFalse);
        expect(notifier.state.label, 'Vị trí lần cuối · 10 phút trước');
        expect(notifier.state.label, isNot('Đã xác định vị trí · ±5 m'));

        // 2. Retry succeeds with fresh GPS fix -> provenance flips to fresh
        svc.fixError = null;
        final pos2 = await notifier.request();
        expect(pos2, const LatLng(20.95320, 107.09380));
        expect(notifier.state.fixSource, LocationFixSource.fresh);
        expect(notifier.state.isFreshPosition, isTrue);
        expect(notifier.state.isLastKnownPosition, isFalse);
        expect(notifier.state.label, 'Đã xác định vị trí · ±8 m');
      },
    );

    test('rejects expired device cached fix older than maxLastKnownAge',
        () async {
      final fixedNow = DateTime(2026, 12, 2, 10, 0, 0);
      final expiredFix = LocationFix(
        position: const LatLng(20.95980, 107.07360),
        accuracyMeters: 5.0,
        timestamp: fixedNow.subtract(const Duration(minutes: 25)),
        source: LocationFixSource.lastKnown,
      );

      final svc = _ProgrammableLocationService(
        permission: LocationPermissionState.granted,
        fixError: TimeoutException('Fresh GPS failed'),
        cachedLastKnownFix: expiredFix,
      );

      final notifier = UserLocationNotifier(
        svc,
        retryDelay: Duration.zero,
        clock: () => fixedNow,
      );
      addTearDown(notifier.dispose);

      expect(await notifier.request(), isNull);
      expect(notifier.state.status, UserLocationStatus.unavailable);
      expect(notifier.state.isLookupFailed, isTrue);
      expect(notifier.state.position, isNull);
    });
  });

  group('PlaceDetailScreen Bật vị trí feedback & Settings resume recovery', () {
    testWidgets(
      'fixed case: fresh GPS fails -> device returns 10-min cached fix (5m accuracy) -> shows "Vị trí lần cuối · 10 phút trước" & Thử lại -> Thử lại gets fresh fix -> verifies label, distance, and Maps origin',
      (tester) async {
        final fixedNow = DateTime(2026, 12, 2, 10, 0, 0);
        const stalePos = LatLng(20.95980, 107.07360); // ~2.86 km -> 2.9 km
        const freshPos = LatLng(20.95320, 107.09380); // ~0.64 km -> 641m
        final launchedUris = <Uri>[];

        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.granted,
          fixError: TimeoutException('GPS satellite timeout'),
          cachedLastKnownFix: LocationFix(
            position: stalePos,
            accuracyMeters: 5.0, // 5m error radius — must still show stale age!
            timestamp: fixedNow.subtract(const Duration(minutes: 10)),
            source: LocationFixSource.lastKnown,
          ),
          fixPosition: freshPos,
          freshAccuracyMeters: 7.0,
          freshTimestamp: fixedNow,
        );

        final container = await _pumpPlaceDetail(
          tester,
          locationService: svc,
          clock: () => fixedNow,
          launchedUris: launchedUris,
        );

        // Phase 1: Tap Bật vị trí -> fresh GPS fails -> falls back to 10-min cached point (5m)
        final enableBtn = find.byKey(const Key('place_detail_enable_location'));
        await tester.ensureVisible(enableBtn);
        await tester.tap(enableBtn);
        await tester.pumpAndSettle();

        expect(svc.currentFixCalls, 1);
        expect(svc.lastKnownFixCalls, 1);

        final statePhase1 = container.read(userLocationProvider);
        expect(statePhase1.fix?.source, LocationFixSource.lastKnown);
        expect(statePhase1.isLastKnownPosition, isTrue);

        // 1a. Label must clearly say "Vị trí lần cuối · 10 phút trước", never "Đã xác định vị trí · ±5 m"
        expect(
          find.byKey(const Key('place_detail_location_last_known_box')),
          findsOneWidget,
        );
        expect(
          find.text('Vị trí lần cuối · 10 phút trước'),
          findsOneWidget,
        );
        expect(find.text('Đã xác định vị trí · ±5 m'), findsNothing);

        // 1b. Distance matches the 10-min cached position
        final staleDistanceKm = distanceFromUserKm(
          stalePos,
          20.95040,
          107.09920,
        )!;
        final freshDistanceKm = distanceFromUserKm(
          freshPos,
          20.95040,
          107.09920,
        )!;
        expect(distanceLabel(staleDistanceKm), isNot(distanceLabel(freshDistanceKm)));
        expect(find.text(distanceLabel(staleDistanceKm)), findsOneWidget);

        // 1c. Retry button is exposed for cached position
        final retryBtn = find.descendant(
          of: find.byKey(const Key('place_detail_location_last_known_box')),
          matching: find.byKey(const Key('place_detail_retry_location')),
        );
        expect(retryBtn, findsOneWidget);

        // 1d. Opening Maps during cached phase shows stale origin banner and uses stalePos as origin
        await tester.tap(find.text('Chỉ đường'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('directions_gps_last_known_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Điểm xuất phát: Vị trí lần cuối · 10 phút trước'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
        await tester.pumpAndSettle();

        expect(launchedUris, hasLength(1));
        expect(
          launchedUris.single.queryParameters['origin'],
          '20.959800,107.073600',
        );
        expect(
          launchedUris.single.queryParameters['destination'],
          '20.950400,107.099200',
        );

        // Phase 2: Fresh GPS becomes available -> user taps Thử lại on PlaceDetailScreen
        svc.fixError = null;
        await tester.ensureVisible(retryBtn);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        expect(svc.currentFixCalls, 2);
        final statePhase2 = container.read(userLocationProvider);
        expect(statePhase2.fix?.source, LocationFixSource.fresh);
        expect(statePhase2.isFreshPosition, isTrue);
        expect(statePhase2.isLastKnownPosition, isFalse);

        // 2a. Label updates to fresh measurement & stale box + Thử lại disappear
        expect(
          find.byKey(const Key('place_detail_location_last_known_box')),
          findsNothing,
        );
        expect(find.text('Vị trí lần cuối · 10 phút trước'), findsNothing);
        expect(find.text('Đã xác định vị trí · ±7 m'), findsOneWidget);

        // 2b. Distance updates on the same PlaceDetailScreen to freshPos distance
        expect(find.text(distanceLabel(freshDistanceKm)), findsOneWidget);
        expect(find.text(distanceLabel(staleDistanceKm)), findsNothing);

        // 2c. Opening Maps now shows fresh origin banner and passes freshPos as origin
        launchedUris.clear();
        await tester.tap(find.text('Chỉ đường'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('directions_gps_granted_row')),
          findsOneWidget,
        );
        expect(
          find.text('Điểm xuất phát: Vị trí hiện tại của bạn'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('directions_sheet_launch_button')));
        await tester.pumpAndSettle();

        expect(launchedUris, hasLength(1));
        expect(
          launchedUris.single.queryParameters['origin'],
          '20.953200,107.093800',
        );
        expect(
          launchedUris.single.queryParameters['destination'],
          '20.950400,107.099200',
        );
      },
    );

    testWidgets(
      'shows immediate requesting state right after tapping Bật vị trí',
      (tester) async {
        final completer = Completer<LocationPermissionState>();
        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.granted,
          fixPosition: const LatLng(20.95980, 107.07360),
        )..pendingCheckCompleter = completer;

        await _pumpPlaceDetail(tester, locationService: svc);

        final enableBtn = find.byKey(const Key('place_detail_enable_location'));
        await tester.ensureVisible(enableBtn);
        await tester.tap(enableBtn);
        await tester.pump();

        expect(
          find.byKey(const Key('place_detail_location_requesting_box')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Đang kiểm tra quyền và lấy vị trí'),
          findsOneWidget,
        );

        svc.pendingCheckCompleter = null;
        completer.complete(LocationPermissionState.granted);
        await tester.pumpAndSettle();

        final expectedKm = distanceFromUserKm(
          svc.fixPosition,
          20.95040,
          107.09920,
        )!;
        expect(find.text(distanceLabel(expectedKm)), findsOneWidget);
      },
    );

    testWidgets(
      'device location service disabled guides user to turn on GPS and recovers on resume',
      (tester) async {
        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.granted,
          serviceEnabled: false,
          fixPosition: const LatLng(20.95980, 107.07360),
        );

        await _pumpPlaceDetail(tester, locationService: svc);

        final enableBtn = find.byKey(const Key('place_detail_enable_location'));
        await tester.ensureVisible(enableBtn);
        await tester.tap(enableBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('place_detail_location_service_disabled_box')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Dịch vụ vị trí (GPS) của máy đang tắt'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('place_detail_open_location_settings')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('place_detail_open_location_settings')),
        );
        await tester.pump();
        expect(svc.openLocationSettingsCalls, 1);

        // User enables device GPS in Settings and returns to GoMate
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        svc.serviceEnabled = true;
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        final expectedKm = distanceFromUserKm(
          svc.fixPosition,
          20.95040,
          107.09920,
        )!;
        expect(find.text(distanceLabel(expectedKm)), findsOneWidget);
        expect(
          find.byKey(const Key('place_detail_location_service_disabled_box')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'full regression journey: deny -> re-request/denyForever -> Mở cài đặt -> grant in Settings -> return updates distance on same PlaceDetailScreen',
      (tester) async {
        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.denied,
          requestPermissionSequence: [
            LocationPermissionState.denied,
            LocationPermissionState.deniedForever,
          ],
          fixPosition: const LatLng(20.95980, 107.07360),
        );

        await _pumpPlaceDetail(tester, locationService: svc);
        expect(find.text('Khoảng cách chưa xác định'), findsOneWidget);

        // 1. Tap Bật vị trí -> first denial -> shows Cấp lại quyền
        final enableBtn = find.byKey(const Key('place_detail_enable_location'));
        await tester.ensureVisible(enableBtn);
        await tester.tap(enableBtn);
        await tester.pumpAndSettle();

        expect(svc.requestPermissionCalls, 1);
        expect(
          find.byKey(const Key('place_detail_location_denied_box')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('place_detail_regrant_location')),
          findsOneWidget,
        );
        expect(find.text('Cấp lại quyền'), findsOneWidget);

        // 2. Tap Cấp lại quyền -> OS locks permission (deniedForever) -> shows Mở cài đặt
        final regrantBtn =
            find.byKey(const Key('place_detail_regrant_location'));
        await tester.ensureVisible(regrantBtn);
        await tester.tap(regrantBtn);
        await tester.pumpAndSettle();

        expect(svc.requestPermissionCalls, 2);
        expect(
          find.byKey(const Key('place_detail_location_denied_forever_box')),
          findsOneWidget,
        );
        final openSettingsBtn =
            find.byKey(const Key('place_detail_open_app_settings'));
        expect(openSettingsBtn, findsOneWidget);
        expect(find.text('Mở cài đặt'), findsOneWidget);

        // 3. Tap Mở cài đặt -> leaves GoMate -> grants permission in OS Settings -> returns to GoMate
        await tester.ensureVisible(openSettingsBtn);
        await tester.tap(openSettingsBtn);
        await tester.pump();
        expect(svc.openAppSettingsCalls, 1);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        svc.permission = LocationPermissionState.granted;
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        // 4. Verify permission was re-checked without re-prompting, GPS fix fetched, and distance updated on the exact same page!
        expect(svc.requestPermissionCalls, 2); // No extra OS popup on resume
        expect(svc.currentFixCalls, 1);
        final expectedKm = distanceFromUserKm(
          svc.fixPosition,
          20.95040,
          107.09920,
        )!;
        expect(find.text('Bảo tàng Quảng Ninh'), findsOneWidget);
        expect(find.text(distanceLabel(expectedKm)), findsOneWidget);
        expect(find.text('Khoảng cách chưa xác định'), findsNothing);
        expect(
          find.byKey(const Key('place_detail_location_denied_forever_box')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'location fetch failure displays Thử lại and succeeds on retry',
      (tester) async {
        final svc = _ProgrammableLocationService(
          permission: LocationPermissionState.granted,
          fixError: TimeoutException('GPS timeout'),
          fixPosition: const LatLng(20.95980, 107.07360),
        );

        await _pumpPlaceDetail(tester, locationService: svc);

        final enableBtn = find.byKey(const Key('place_detail_enable_location'));
        await tester.ensureVisible(enableBtn);
        await tester.tap(enableBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('place_detail_location_failed_box')),
          findsOneWidget,
        );
        final retryBtn = find.byKey(const Key('place_detail_retry_location'));
        expect(retryBtn, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('place_detail_location_failed_box')),
            matching: find.text('Thử lại'),
          ),
          findsOneWidget,
        );

        // Clear transient GPS failure and tap Thử lại
        svc.fixError = null;
        await tester.ensureVisible(retryBtn);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        final expectedKm = distanceFromUserKm(
          svc.fixPosition,
          20.95040,
          107.09920,
        )!;
        expect(find.text(distanceLabel(expectedKm)), findsOneWidget);
        expect(
          find.byKey(const Key('place_detail_location_failed_box')),
          findsNothing,
        );
      },
    );
  });
}
