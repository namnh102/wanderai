import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

/// Hint shown before external navigation opens.
const String navigationHintText = 'Điều hướng sẽ mở ứng dụng bản đồ';

/// Vietnamese error & fallback feedback shown when external link or map handoff runs.
const String directionsOpenFailedText =
    'Không thể mở ứng dụng bản đồ để chỉ đường.';
const String missingCoordinatesForDirectionsText =
    'Chưa có tọa độ để chỉ đường';
const String pinFallbackOpenedNoticeText =
    'Xem vị trí: Chỉ mở được ghim vị trí dự phòng trên bản đồ.';
const String externalLinkOpenFailedText =
    'Không thể mở liên kết ngoài ứng dụng.';
const String citationLinkOpenFailedText =
    'Không thể mở liên kết nguồn tham khảo.';

/// Scoped external URI schemes permitted by GoMate and declared in Android `<queries>`.
const Set<String> allowedExternalSchemes = {'https', 'http', 'geo', 'tel'};

bool isAllowedExternalUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (!allowedExternalSchemes.contains(scheme)) return false;
  if ((scheme == 'https' || scheme == 'http') && uri.host.trim().isEmpty) {
    return false;
  }
  if ((scheme == 'geo' || scheme == 'tel') &&
      uri.path.trim().isEmpty &&
      uri.query.trim().isEmpty) {
    return false;
  }
  return true;
}

bool hasValidGeoCoordinates(double? lat, double? lng) {
  return lat != null &&
      lng != null &&
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90.0 &&
      lat <= 90.0 &&
      lng >= -180.0 &&
      lng <= 180.0;
}

enum NavPlatform { web, android, ios, desktop }

NavPlatform currentNavPlatform() {
  if (kIsWeb) return NavPlatform.web;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return NavPlatform.android;
    case TargetPlatform.iOS:
      return NavPlatform.ios;
    default:
      return NavPlatform.desktop;
  }
}

/// Supported route travel modes for GoMate's shared "Chỉ đường" flow.
enum DirectionsTravelMode {
  walking,
  driving;

  String get googleQueryValue =>
      this == DirectionsTravelMode.walking ? 'walking' : 'driving';

  String get appleDirFlag => this == DirectionsTravelMode.walking ? 'w' : 'd';

  String get labelVi =>
      this == DirectionsTravelMode.walking ? 'Đi bộ' : 'Ô tô';
}

/// Maps itinerary `transportMode` strings (e.g. `'walking'`) to the initial
/// travel mode pre-selected in the shared directions sheet.
DirectionsTravelMode resolveInitialDirectionsTravelMode(
  String? rawTransportMode,
) {
  final norm = (rawTransportMode ?? '').trim().toLowerCase();
  if (norm == 'walking' ||
      norm == 'walk' ||
      norm == 'foot' ||
      norm == 'pedestrian' ||
      norm.contains('đi bộ') ||
      norm.contains('di bo')) {
    return DirectionsTravelMode.walking;
  }
  return DirectionsTravelMode.driving;
}

String _fmt(double v) => v.toStringAsFixed(6);

/// Standard Google Maps Directions URL (no API key). Destination is the
/// selected place; the origin is included ONLY when the user's real position
/// is known, otherwise omitted so the user can choose the starting point
/// directly inside the map application.
Uri googleDirectionsUri({
  required double destLat,
  required double destLng,
  LatLng? origin,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
}) =>
    Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${_fmt(destLat)},${_fmt(destLng)}',
      if (origin != null)
        'origin': '${_fmt(origin.latitude)},${_fmt(origin.longitude)}',
      'travelmode': travelMode.googleQueryValue,
    });

/// Apple Maps directions URL (iOS native handling).
Uri appleDirectionsUri({
  required double destLat,
  required double destLng,
  LatLng? origin,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
}) =>
    Uri.https('maps.apple.com', '/', {
      'daddr': '${_fmt(destLat)},${_fmt(destLng)}',
      if (origin != null)
        'saddr': '${_fmt(origin.latitude)},${_fmt(origin.longitude)}',
      'dirflg': travelMode.appleDirFlag,
    });

/// Android `geo:` pin fallback URI, handled natively by an installed map app
/// when route URLs cannot be opened ("Xem vị trí").
Uri androidGeoUri({
  required double destLat,
  required double destLng,
  String? label,
}) {
  final coords = '${_fmt(destLat)},${_fmt(destLng)}';
  final cleanLabel = label?.trim() ?? '';
  if (cleanLabel.isEmpty) {
    return Uri.parse('geo:0,0?q=$coords');
  }
  return Uri.parse('geo:0,0?q=$coords(${Uri.encodeComponent(cleanLabel)})');
}

/// Ordered candidate URIs for legacy/low-level platform opening.
/// Never falls back to openstreetmap.org.
List<Uri> directionsCandidates({
  required double destLat,
  required double destLng,
  LatLng? origin,
  required NavPlatform platform,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
}) {
  final google = googleDirectionsUri(
    destLat: destLat,
    destLng: destLng,
    origin: origin,
    travelMode: travelMode,
  );
  switch (platform) {
    case NavPlatform.android:
      return [androidGeoUri(destLat: destLat, destLng: destLng), google];
    case NavPlatform.ios:
      return [
        appleDirectionsUri(
          destLat: destLat,
          destLng: destLng,
          origin: origin,
          travelMode: travelMode,
        ),
        google,
      ];
    case NavPlatform.web:
    case NavPlatform.desktop:
      return [google];
  }
}

/// Ordered route-capable URIs (preserving travel mode Đi bộ / Ô tô and origin).
List<Uri> routeDirectionsCandidates({
  required double destLat,
  required double destLng,
  LatLng? origin,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
  required NavPlatform platform,
}) {
  final google = googleDirectionsUri(
    destLat: destLat,
    destLng: destLng,
    origin: origin,
    travelMode: travelMode,
  );
  switch (platform) {
    case NavPlatform.ios:
      return [
        appleDirectionsUri(
          destLat: destLat,
          destLng: destLng,
          origin: origin,
          travelMode: travelMode,
        ),
        google,
      ];
    case NavPlatform.android:
    case NavPlatform.web:
    case NavPlatform.desktop:
      return [google];
  }
}

/// Pin-only fallback URIs ("Xem vị trí") when route URLs cannot be opened.
List<Uri> pinFallbackCandidates({
  required double destLat,
  required double destLng,
  String? label,
  required NavPlatform platform,
}) {
  switch (platform) {
    case NavPlatform.android:
      return [
        androidGeoUri(destLat: destLat, destLng: destLng, label: label),
      ];
    case NavPlatform.ios:
    case NavPlatform.web:
    case NavPlatform.desktop:
      return const [];
  }
}

typedef UriOpener = Future<bool> Function(Uri uri);
typedef UriCapabilityChecker = Future<bool> Function(Uri uri);

enum DirectionsCapability {
  routeSupported,
  pinFallbackOnly,
}

enum DirectionsLaunchOutcome {
  openedRoute,
  openedPinFallback,
  failed,
}

class DirectionsLaunchResult {
  final DirectionsLaunchOutcome outcome;
  final Uri? openedUri;

  const DirectionsLaunchResult({
    required this.outcome,
    this.openedUri,
  });
}

Future<bool> defaultCanLaunchExternalUri(Uri uri) async {
  if (!isAllowedExternalUri(uri)) return false;
  try {
    return await canLaunchUrl(uri);
  } catch (_) {
    return false;
  }
}

/// Opens an external [uri] only if its scheme is in [allowedExternalSchemes].
/// For `geo:` URIs, checks `canLaunchUrl` first so callers can fall back cleanly
/// when no native map app is installed.
/// For `https`/`http`/`tel`, prefers `LaunchMode.externalApplication` and falls
/// back to `LaunchMode.platformDefault` (e.g. Custom Tabs / system dialer).
Future<bool> defaultOpenExternalUri(Uri uri) async {
  if (!isAllowedExternalUri(uri)) return false;
  try {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'geo') {
      if (!await canLaunchUrl(uri)) return false;
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    if (await canLaunchUrl(uri)) {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (opened) return true;
    }
    if (scheme == 'https' || scheme == 'http' || scheme == 'tel') {
      return await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
    return false;
  } catch (_) {
    return false;
  }
}

/// Parses and opens a raw external URL string using [opener] (or
/// [defaultOpenExternalUri]). Returns `false` on malformed, disallowed, or
/// unlaunchable URLs without throwing.
Future<bool> openExternalUrlString(
  String rawUrl, {
  UriOpener? opener,
}) async {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !isAllowedExternalUri(uri)) return false;
  return (opener ?? defaultOpenExternalUri)(uri);
}

/// Riverpod seam for external URI launching so screens can be deterministically
/// tested for both success and failure states.
final externalUriOpenerProvider =
    Provider<UriOpener>((ref) => defaultOpenExternalUri);

/// Riverpod seam for checking whether route URLs vs pin-only `geo:` URIs are
/// supported on the current device.
final externalUriCapabilityProvider = Provider<UriCapabilityChecker>(
  (ref) => defaultCanLaunchExternalUri,
);

/// Determines whether full route directions can be opened or ONLY a `geo:` pin
/// fallback ("Xem vị trí") is available on the device.
Future<DirectionsCapability> resolveDirectionsCapability({
  required double destLat,
  required double destLng,
  String? label,
  NavPlatform? platform,
  UriCapabilityChecker? capabilityChecker,
}) async {
  final plat = platform ?? currentNavPlatform();
  final check = capabilityChecker ?? defaultCanLaunchExternalUri;
  final routeUris = routeDirectionsCandidates(
    destLat: destLat,
    destLng: destLng,
    platform: plat,
  );
  for (final u in routeUris) {
    if (await check(u)) {
      return DirectionsCapability.routeSupported;
    }
  }
  final pinUris = pinFallbackCandidates(
    destLat: destLat,
    destLng: destLng,
    label: label,
    platform: plat,
  );
  for (final u in pinUris) {
    if (await check(u)) {
      return DirectionsCapability.pinFallbackOnly;
    }
  }
  // When neither reports true via `canLaunchUrl` (e.g. unmocked test harness),
  // default to route mode and let `openRouteOrPinFallback` try opening cleanly.
  return DirectionsCapability.routeSupported;
}

/// Launches route directions (`Đi bộ` / `Ô tô`) first, or `geo:` pin fallback
/// ("Xem vị trí") if route URLs cannot be opened.
Future<DirectionsLaunchResult> openRouteOrPinFallback({
  required double destLat,
  required double destLng,
  String? destinationLabel,
  LatLng? origin,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
  bool pinOnly = false,
  NavPlatform? platform,
  UriOpener? opener,
}) async {
  final plat = platform ?? currentNavPlatform();
  final open = opener ?? defaultOpenExternalUri;

  if (!pinOnly) {
    for (final uri in routeDirectionsCandidates(
      destLat: destLat,
      destLng: destLng,
      origin: origin,
      travelMode: travelMode,
      platform: plat,
    )) {
      if (await open(uri)) {
        return DirectionsLaunchResult(
          outcome: DirectionsLaunchOutcome.openedRoute,
          openedUri: uri,
        );
      }
    }
  }

  for (final pinUri in pinFallbackCandidates(
    destLat: destLat,
    destLng: destLng,
    label: destinationLabel,
    platform: plat,
  )) {
    if (await open(pinUri)) {
      return DirectionsLaunchResult(
        outcome: DirectionsLaunchOutcome.openedPinFallback,
        openedUri: pinUri,
      );
    }
  }

  return const DirectionsLaunchResult(
    outcome: DirectionsLaunchOutcome.failed,
  );
}

/// Legacy low-level "Chỉ đường" handler: hands the first openable candidate to
/// the platform. Returns the URI opened, or `null` if none could be opened.
Future<Uri?> openDirections({
  required double destLat,
  required double destLng,
  LatLng? origin,
  NavPlatform? platform,
  UriOpener? opener,
  DirectionsTravelMode travelMode = DirectionsTravelMode.driving,
}) async {
  final open = opener ?? defaultOpenExternalUri;
  for (final uri in directionsCandidates(
    destLat: destLat,
    destLng: destLng,
    origin: origin,
    platform: platform ?? currentNavPlatform(),
    travelMode: travelMode,
  )) {
    if (await open(uri)) return uri;
  }
  return null;
}
