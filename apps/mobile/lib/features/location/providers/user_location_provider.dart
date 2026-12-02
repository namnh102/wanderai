import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

enum UserLocationStatus { unknown, requesting, granted, denied, unavailable }

enum LocationPermissionState { granted, denied, deniedForever }

enum LocationUnavailableReason { none, serviceDisabled, lookupFailed }

/// Distinguishes a freshly measured GPS fix from a cached fix retrieved from
/// the device's last-known location memory.
enum LocationFixSource { fresh, lastKnown }

/// Quality gate for location accuracy in meters:
/// - good: <= 50m
/// - approximate: 50–200m
/// - poor: > 200m
enum LocationAccuracyQuality {
  good,
  approximate,
  poor,
}

/// Rich value object representing a platform geolocation fix.
class LocationFix {
  final LatLng position;
  final double accuracyMeters;
  final DateTime timestamp;

  /// True when the OS runtime grant is coarse/reduced-accuracy only
  /// (e.g. Android 12+ "Approximate" permission without `ACCESS_FINE_LOCATION`).
  /// Ensures coarse grants are never displayed as precise even if a mock or
  /// fused provider reports a small numeric `accuracyMeters`.
  final bool isApproximateGrant;

  /// Whether this fix came from a fresh GPS measurement or device cache.
  final LocationFixSource source;

  const LocationFix({
    required this.position,
    required this.accuracyMeters,
    required this.timestamp,
    this.isApproximateGrant = false,
    this.source = LocationFixSource.fresh,
  });

  double get latitude => position.latitude;
  double get longitude => position.longitude;

  bool get isFresh => source == LocationFixSource.fresh;
  bool get isLastKnown => source == LocationFixSource.lastKnown;

  LocationFix copyWith({
    LatLng? position,
    double? accuracyMeters,
    DateTime? timestamp,
    bool? isApproximateGrant,
    LocationFixSource? source,
  }) {
    return LocationFix(
      position: position ?? this.position,
      accuracyMeters: accuracyMeters ?? this.accuracyMeters,
      timestamp: timestamp ?? this.timestamp,
      isApproximateGrant: isApproximateGrant ?? this.isApproximateGrant,
      source: source ?? this.source,
    );
  }

  LocationAccuracyQuality get quality {
    if (isApproximateGrant) {
      return accuracyMeters <= 200.0
          ? LocationAccuracyQuality.approximate
          : LocationAccuracyQuality.poor;
    }
    if (accuracyMeters <= 50.0) return LocationAccuracyQuality.good;
    if (accuracyMeters <= 200.0) return LocationAccuracyQuality.approximate;
    return LocationAccuracyQuality.poor;
  }
}

/// Thin seam over the platform geolocation API (browser geolocation on web,
/// OS location services on mobile/desktop) so behaviour can be tested.
abstract class LocationService {
  Future<LocationPermissionState> checkPermission();
  Future<LocationPermissionState> requestPermission();
  Future<bool> isServiceEnabled();
  Future<LocationFix> currentFix();
  Future<LatLng> currentPosition() async => (await currentFix()).position;
  Future<bool> openAppSettings() async => true;
  Future<bool> openLocationSettings() async => true;
}

/// Optional capability implemented by platform services (and programmable test
/// doubles) that can return a cached last-known position from device memory
/// when a fresh GPS fix fails.
abstract class CachedLocationService implements LocationService {
  Future<LocationFix?> lastKnownFix();
}

class GeolocatorLocationService implements CachedLocationService {
  const GeolocatorLocationService();

  static const Duration _staleMeasurementThreshold = Duration(minutes: 2);

  static LocationPermissionState _map(LocationPermission p) {
    switch (p) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return LocationPermissionState.granted;
      case LocationPermission.deniedForever:
        return LocationPermissionState.deniedForever;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return LocationPermissionState.denied;
    }
  }

  Future<bool> _isReducedAccuracyGrant() async {
    if (kIsWeb) return false;
    try {
      final accStatus = await Geolocator.getLocationAccuracy()
          .timeout(const Duration(seconds: 2));
      return accStatus == LocationAccuracyStatus.reduced;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<LocationPermissionState> checkPermission() async =>
      _map(await Geolocator.checkPermission());

  @override
  Future<LocationPermissionState> requestPermission() async =>
      _map(await Geolocator.requestPermission());

  @override
  Future<bool> isServiceEnabled() => Geolocator.isLocationServiceEnabled();

  @override
  Future<LocationFix> currentFix() async {
    final isReducedAccuracy = await _isReducedAccuracyGrant();

    Position? p;
    final bool isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    try {
      p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: kIsWeb ? LocationAccuracy.medium : LocationAccuracy.high,
          timeLimit: Duration(seconds: 4),
        ),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {
      if (isAndroid) {
        try {
          p = await Geolocator.getCurrentPosition(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.high,
              forceLocationManager: true,
              timeLimit: const Duration(seconds: 4),
            ),
          ).timeout(const Duration(seconds: 4));
        } catch (_) {
          // Fresh measurement failed; UserLocationNotifier will query lastKnownFix().
        }
      }
    }

    if (p == null) {
      throw TimeoutException('Timed out acquiring fresh device location fix');
    }

    final age = DateTime.now().difference(p.timestamp);
    final fixSource = age >= _staleMeasurementThreshold
        ? LocationFixSource.lastKnown
        : LocationFixSource.fresh;

    return LocationFix(
      position: LatLng(p.latitude, p.longitude),
      accuracyMeters: p.accuracy,
      timestamp: p.timestamp,
      isApproximateGrant: isReducedAccuracy,
      source: fixSource,
    );
  }

  @override
  Future<LocationFix?> lastKnownFix() async {
    if (kIsWeb) return null;
    final isReducedAccuracy = await _isReducedAccuracyGrant();
    final bool isAndroid = defaultTargetPlatform == TargetPlatform.android;

    for (final forceLm in <bool>[false, if (isAndroid) true]) {
      try {
        final last = await Geolocator.getLastKnownPosition(
          forceAndroidLocationManager: forceLm,
        ).timeout(const Duration(seconds: 2));
        if (last != null) {
          return LocationFix(
            position: LatLng(last.latitude, last.longitude),
            accuracyMeters: last.accuracy,
            timestamp: last.timestamp,
            isApproximateGrant: isReducedAccuracy,
            source: LocationFixSource.lastKnown,
          );
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<LatLng> currentPosition() async => (await currentFix()).position;

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}

class UserLocationState {
  final UserLocationStatus status;
  final LocationFix? fix;
  final LocationPermissionState permissionState;
  final LocationUnavailableReason unavailableReason;
  final DateTime? referenceTime;

  UserLocationState({
    this.status = UserLocationStatus.unknown,
    LocationFix? fix,
    LatLng? position,
    double? accuracyMeters,
    DateTime? timestamp,
    this.permissionState = LocationPermissionState.denied,
    this.unavailableReason = LocationUnavailableReason.none,
    this.referenceTime,
  }) : fix = fix ??
            (position != null
                ? LocationFix(
                    position: position,
                    accuracyMeters: accuracyMeters ?? 15.0,
                    timestamp: timestamp ?? DateTime.now(),
                  )
                : null);

  /// The device's real position. `null` unless a fix was actually obtained;
  /// never defaulted or guessed.
  LatLng? get position => fix?.position;
  double? get accuracyMeters => fix?.accuracyMeters;
  DateTime? get timestamp => fix?.timestamp;
  LocationAccuracyQuality? get quality => fix?.quality;
  LocationFixSource? get fixSource => fix?.source;

  bool get hasPosition => position != null;

  bool get isFreshPosition =>
      status == UserLocationStatus.granted && (fix?.isFresh ?? false);

  bool get isLastKnownPosition =>
      status == UserLocationStatus.granted && (fix?.isLastKnown ?? false);

  bool get isServiceDisabled =>
      status == UserLocationStatus.unavailable &&
      unavailableReason == LocationUnavailableReason.serviceDisabled;

  bool get isLookupFailed =>
      status == UserLocationStatus.unavailable &&
      unavailableReason != LocationUnavailableReason.serviceDisabled;

  bool get isDeniedForever =>
      status == UserLocationStatus.denied &&
      permissionState == LocationPermissionState.deniedForever;

  bool get isDeniedRecoverable =>
      status == UserLocationStatus.denied &&
      permissionState != LocationPermissionState.deniedForever;

  /// Formats only the age portion (e.g. `10 phút trước`) for a cached device fix.
  static String formatLastKnownAgeOnly(
    DateTime fixTimestamp, {
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final diff = ref.difference(fixTimestamp);
    if (diff.isNegative || diff.inSeconds < 60) {
      return 'vừa xong';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes} phút trước';
    }
    return '${diff.inHours} giờ trước';
  }

  /// Age text of the cached fix when [isLastKnownPosition] is true.
  String? get lastKnownAgeText {
    if (!isLastKnownPosition || fix == null) return null;
    return formatLastKnownAgeOnly(fix!.timestamp, now: referenceTime);
  }

  /// Formats an honest Vietnamese age label for a cached device fix.
  static String formatLastKnownLabel(
    DateTime fixTimestamp, {
    DateTime? now,
  }) {
    final age = formatLastKnownAgeOnly(fixTimestamp, now: now);
    return 'Vị trí lần cuối · $age';
  }

  /// Honest, user-facing description of the current state including accuracy
  /// or cached age when the fix comes from device memory.
  String? get label {
    switch (status) {
      case UserLocationStatus.unknown:
        return null;
      case UserLocationStatus.requesting:
        return 'Đang xác định vị trí của bạn...';
      case UserLocationStatus.denied:
        return 'Quyền vị trí bị từ chối';
      case UserLocationStatus.unavailable:
        return 'Không xác định được vị trí';
      case UserLocationStatus.granted:
        if (fix == null) return 'Đã xác định vị trí';
        if (fix!.isLastKnown) {
          return formatLastKnownLabel(fix!.timestamp, now: referenceTime);
        }
        final acc = fix!.accuracyMeters.round();
        if (quality == LocationAccuracyQuality.good) {
          return 'Đã xác định vị trí · ±$acc m';
        } else if (quality == LocationAccuracyQuality.approximate) {
          if (fix!.isApproximateGrant && acc <= 50) {
            return 'Vị trí ước lượng';
          }
          return 'Vị trí ước lượng · ±$acc m';
        } else {
          return 'Vị trí chưa chính xác';
        }
    }
  }
}

class UserLocationNotifier extends StateNotifier<UserLocationState> {
  final LocationService _service;
  final Duration retryDelay;
  final int maxQualityRetries;
  final Duration maxLastKnownAge;
  final DateTime Function()? _customClock;
  Future<LatLng?>? _activeRequest;

  UserLocationNotifier(
    this._service, {
    this.retryDelay = const Duration(milliseconds: 250),
    int? maxQualityRetries,
    this.maxLastKnownAge = const Duration(minutes: 15),
    DateTime Function()? clock,
  })  : maxQualityRetries = maxQualityRetries ?? (kIsWeb ? 1 : 3),
        _customClock = clock,
        super(UserLocationState());

  DateTime _now() => (_customClock ?? DateTime.now)();

  bool get isRequestInFlight => _activeRequest != null;

  /// Open system app settings (for permission recovery).
  Future<bool> openAppSettings() => _service.openAppSettings();

  /// Open system location service settings.
  Future<bool> openLocationSettings() => _service.openLocationSettings();

  /// Silent refresh: never prompts. Only fetches a fix if permission was
  /// already granted earlier.
  Future<void> refreshIfPermitted() async {
    if (_activeRequest != null) return;
    try {
      if (await _service.checkPermission() != LocationPermissionState.granted) {
        return;
      }
      if (!mounted) return;
      if (!await _service.isServiceEnabled()) {
        return;
      }
      if (!mounted) return;
      await _fetchWithQualityGate();
    } catch (_) {
      // Stay "unknown"; the user can tap "Vị trí của tôi".
    }
  }

  /// Re-evaluates permission and device location services when returning to
  /// GoMate (e.g. from System Settings) without triggering a runtime prompt.
  /// Automatically fetches a fresh location fix when permission and services
  /// are enabled.
  Future<LatLng?> reconcileOnAppResume({bool userInitiated = false}) async {
    if (!mounted) return null;
    if (_activeRequest != null) {
      return _activeRequest!;
    }
    final hadPriorAttempt =
        userInitiated || state.status != UserLocationStatus.unknown;

    try {
      final rawPerm = await _service.checkPermission();
      if (!mounted) return null;
      if (_activeRequest != null) return await _activeRequest!;

      final serviceEnabled = await _service.isServiceEnabled();
      if (!mounted) return null;
      if (_activeRequest != null) return await _activeRequest!;

      if (!serviceEnabled) {
        if (hadPriorAttempt || state.hasPosition) {
          final effectivePerm = rawPerm == LocationPermissionState.granted
              ? LocationPermissionState.granted
              : (state.permissionState == LocationPermissionState.deniedForever
                  ? LocationPermissionState.deniedForever
                  : rawPerm);
          state = UserLocationState(
            status: UserLocationStatus.unavailable,
            permissionState: effectivePerm,
            unavailableReason: LocationUnavailableReason.serviceDisabled,
          );
        }
        return null;
      }

      if (rawPerm == LocationPermissionState.granted) {
        if (!state.hasPosition || state.status != UserLocationStatus.granted) {
          state = UserLocationState(
            status: UserLocationStatus.requesting,
            fix: state.fix,
            permissionState: LocationPermissionState.granted,
          );
        }
        final fetchFuture = _fetchWithQualityGate();
        _activeRequest = fetchFuture;
        try {
          return await fetchFuture;
        } finally {
          if (identical(_activeRequest, fetchFuture)) {
            _activeRequest = null;
          }
        }
      }

      if (hadPriorAttempt || state.hasPosition) {
        final effectivePerm =
            state.permissionState == LocationPermissionState.deniedForever &&
                    rawPerm == LocationPermissionState.denied
                ? LocationPermissionState.deniedForever
                : rawPerm;
        state = UserLocationState(
          status: UserLocationStatus.denied,
          permissionState: effectivePerm,
        );
      }
      return null;
    } catch (_) {
      if (!mounted) return null;
      if (hadPriorAttempt) {
        state = UserLocationState(
          status: UserLocationStatus.unavailable,
          permissionState: state.permissionState,
          unavailableReason: LocationUnavailableReason.lookupFailed,
        );
      }
      return null;
    }
  }

  /// Explicit request (from "Vị trí của tôi" / "Bật vị trí"). Prompts for
  /// permission if needed. Returns the real position or `null`.
  Future<LatLng?> request() {
    if (!mounted) return Future.value(null);
    if (_activeRequest != null) {
      return _activeRequest!;
    }
    final future = _runExplicitRequest();
    _activeRequest = future;
    return future.whenComplete(() {
      if (identical(_activeRequest, future)) {
        _activeRequest = null;
      }
    });
  }

  Future<LatLng?> _runExplicitRequest() async {
    if (!mounted) return null;
    state = UserLocationState(
      status: UserLocationStatus.requesting,
      fix: state.fix,
      permissionState: state.permissionState,
    );
    try {
      var perm = await _service.checkPermission();
      if (!mounted) return null;

      final serviceEnabled = await _service.isServiceEnabled();
      if (!mounted) return null;
      if (!serviceEnabled) {
        final effectivePerm = perm == LocationPermissionState.granted
            ? LocationPermissionState.granted
            : (state.permissionState == LocationPermissionState.deniedForever
                ? LocationPermissionState.deniedForever
                : perm);
        state = UserLocationState(
          status: UserLocationStatus.unavailable,
          permissionState: effectivePerm,
          unavailableReason: LocationUnavailableReason.serviceDisabled,
        );
        return null;
      }

      if (perm == LocationPermissionState.denied) {
        perm = await _service.requestPermission();
        if (!mounted) return null;
      }
      if (perm != LocationPermissionState.granted) {
        state = UserLocationState(
          status: UserLocationStatus.denied,
          permissionState: perm,
        );
        return null;
      }

      // Re-verify service in case OS settings changed while prompt was open.
      if (!await _service.isServiceEnabled()) {
        if (!mounted) return null;
        state = UserLocationState(
          status: UserLocationStatus.unavailable,
          permissionState: LocationPermissionState.granted,
          unavailableReason: LocationUnavailableReason.serviceDisabled,
        );
        return null;
      }
      if (!mounted) return null;

      return await _fetchWithQualityGate();
    } catch (_) {
      if (!mounted) return null;
      state = UserLocationState(
        status: UserLocationStatus.unavailable,
        permissionState: state.permissionState,
        unavailableReason: LocationUnavailableReason.lookupFailed,
      );
      return null;
    }
  }

  Future<LocationFix?> _resolveRecentLastKnownFix() async {
    final service = _service;
    if (service is! CachedLocationService) return null;
    try {
      final cached = await service.lastKnownFix();
      if (cached == null) return null;
      final age = _now().difference(cached.timestamp);
      if (age.abs() > maxLastKnownAge) {
        return null;
      }
      return cached.copyWith(source: LocationFixSource.lastKnown);
    } catch (_) {
      return null;
    }
  }

  /// Fetches a location fix through the accuracy quality gate:
  /// 1. Tries up to `maxQualityRetries` (2–3 times) if the fix is poor (> 200m).
  /// 2. If a good fix (<= 50m) is obtained, stops retrying immediately.
  /// 3. Keeps the fix with the smallest accuracy radius among attempts.
  /// 4. If fresh GPS fails, checks recent device last-known cache (`<= 15m`)
  ///    and tags it explicitly with `LocationFixSource.lastKnown` so callers
  ///    never mistake a cached fix for a fresh measurement.
  Future<LatLng?> _fetchWithQualityGate() async {
    LocationFix? bestFix;

    for (int attempt = 1; attempt <= maxQualityRetries; attempt++) {
      if (!mounted) return null;
      final LocationFix fix;
      try {
        fix = await _service.currentFix();
      } catch (e) {
        if (!mounted) return null;
        if (bestFix != null) {
          break;
        }
        final cachedFix = await _resolveRecentLastKnownFix();
        if (!mounted) return null;
        if (cachedFix != null) {
          state = UserLocationState(
            status: UserLocationStatus.granted,
            fix: cachedFix,
            permissionState: LocationPermissionState.granted,
            unavailableReason: LocationUnavailableReason.none,
            referenceTime: _customClock?.call(),
          );
          return cachedFix.position;
        }
        state = UserLocationState(
          status: UserLocationStatus.unavailable,
          permissionState: LocationPermissionState.granted,
          unavailableReason: LocationUnavailableReason.lookupFailed,
          referenceTime: _customClock?.call(),
        );
        return null;
      }
      if (!mounted) return null;

      if (bestFix == null || fix.accuracyMeters < bestFix.accuracyMeters) {
        bestFix = fix;
      }
      if (fix.isLastKnown || fix.quality == LocationAccuracyQuality.good) {
        break;
      }

      if (attempt < maxQualityRetries &&
          bestFix.quality == LocationAccuracyQuality.poor) {
        if (retryDelay > Duration.zero) {
          await Future.delayed(retryDelay);
          if (!mounted) return null;
        }
      } else {
        break;
      }
    }

    if (!mounted) return null;
    if (bestFix == null) {
      state = UserLocationState(
        status: UserLocationStatus.unavailable,
        permissionState: LocationPermissionState.granted,
        unavailableReason: LocationUnavailableReason.lookupFailed,
        referenceTime: _customClock?.call(),
      );
      return null;
    }

    state = UserLocationState(
      status: UserLocationStatus.granted,
      fix: bestFix,
      permissionState: LocationPermissionState.granted,
      unavailableReason: LocationUnavailableReason.none,
      referenceTime: _customClock?.call(),
    );
    return bestFix.position;
  }
}

final locationServiceProvider =
    Provider<LocationService>((ref) => const GeolocatorLocationService());

/// Optional deterministic clock override for age-sensitive tests.
final locationClockProvider = Provider<DateTime Function()?>((ref) => null);

final userLocationProvider =
    StateNotifierProvider<UserLocationNotifier, UserLocationState>((ref) {
  return UserLocationNotifier(
    ref.watch(locationServiceProvider),
    clock: ref.watch(locationClockProvider),
  );
});
