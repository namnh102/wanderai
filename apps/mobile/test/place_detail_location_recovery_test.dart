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
import 'package:wanderai_mobile/features/places/presentation/place_detail_screen.dart';
import 'package:wanderai_mobile/features/places/providers/place_detail_provider.dart';

class _ProgrammableLocationService implements LocationService {
  LocationPermissionState permission;
  final List<LocationPermissionState> requestPermissionSequence;
  bool serviceEnabled;
  Object? fixError;
  LatLng fixPosition;
  Completer<LocationPermissionState>? pendingCheckCompleter;

  int checkPermissionCalls = 0;
  int requestPermissionCalls = 0;
  int openAppSettingsCalls = 0;
  int openLocationSettingsCalls = 0;
  int currentFixCalls = 0;

  _ProgrammableLocationService({
    this.permission = LocationPermissionState.denied,
    List<LocationPermissionState>? requestPermissionSequence,
    this.serviceEnabled = true,
    this.fixError,
    this.fixPosition = const LatLng(20.9598, 107.0736),
  }) : requestPermissionSequence = requestPermissionSequence ?? [];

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
      accuracyMeters: 12.0,
      timestamp: DateTime(2026, 12, 1, 20, 30),
    );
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

Future<void> _pumpPlaceDetail(
  WidgetTester tester, {
  required _ProgrammableLocationService locationService,
  PlaceModel? place,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);

  final targetPlace = place ?? _quangNinhMuseumPlace();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        locationServiceProvider.overrideWithValue(locationService),
        placeRepositoryProvider.overrideWithValue(
          _StubPlaceDetailRepo(targetPlace),
        ),
        placeDetailPollIntervalProvider.overrideWithValue(null),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: PlaceDetailScreen(placeId: targetPlace.id),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('PlaceDetailScreen Bật vị trí feedback & Settings resume recovery', () {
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
