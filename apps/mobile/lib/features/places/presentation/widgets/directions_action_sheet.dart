import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../location/providers/user_location_provider.dart';
import '../../../map/providers/map_provider.dart';
import '../../data/navigation_service.dart';

void _showDirectionsFeedbackSnackBar(
  BuildContext context,
  String message, {
  Key? snackBarKey,
  bool clearBottomCta = false,
}) {
  if (!context.mounted) return;
  final bottomInset = MediaQuery.of(context).padding.bottom;
  final bottomMargin = (clearBottomCta ? 112.0 : 16.0) + bottomInset;
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: snackBarKey,
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(16, 0, 16, bottomMargin),
        content: Text(
          message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
}

/// Shared "Chỉ đường" workflow reused across:
/// 1. POI Detail screen (`PlaceDetailScreen`)
/// 2. Wandy AI cards (`AiChatScreen`)
/// 3. Trip itinerary items (`TripDetailScreen`)
/// 4. Map place preview card (`PlacePreviewSheet` on `MapScreen`)
///
/// Resolves missing coordinates lazily from `GET /places/:id` when `placeId` is
/// available, shows `"Chưa có tọa độ để chỉ đường"` if still absent, pre-selects
/// `Đi bộ` when `initialTransportMode == 'walking'` (allowing switching to `Ô tô`),
/// explains GPS denial with `"Mở cài đặt"` for `deniedForever`, omits `origin`
/// when current location is unknown so the user can choose the starting point in
/// the map app, and explicitly surfaces `"Xem vị trí"` when only pin fallback
/// is supported.
Future<void> openUnifiedDirectionsFlow(
  BuildContext context,
  WidgetRef ref, {
  required String destinationName,
  double? latitude,
  double? longitude,
  String? placeId,
  String? initialTransportMode,
  bool clearBottomCtaOnSnackBar = false,
}) async {
  var resolvedLat = latitude;
  var resolvedLng = longitude;
  var resolvedName = destinationName.trim();

  if (!hasValidGeoCoordinates(resolvedLat, resolvedLng)) {
    final normalizedPlaceId = placeId?.trim() ?? '';
    if (normalizedPlaceId.isNotEmpty) {
      try {
        final fetched = await ref
            .read(placeRepositoryProvider)
            .getPlaceById(normalizedPlaceId);
        if (fetched.id.trim() == normalizedPlaceId && fetched.hasCoordinates) {
          resolvedLat = fetched.latitude;
          resolvedLng = fetched.longitude;
          if (resolvedName.isEmpty ||
              resolvedName == 'Xem chi tiết địa điểm đã lưu') {
            resolvedName = fetched.name;
          }
        }
      } catch (_) {
        // Handled below by the missing-coordinates SnackBar.
      }
    }
  }

  if (!context.mounted) return;

  if (!hasValidGeoCoordinates(resolvedLat, resolvedLng)) {
    _showDirectionsFeedbackSnackBar(
      context,
      missingCoordinatesForDirectionsText,
      snackBarKey: const Key('directions_missing_coords_snackbar'),
      clearBottomCta: clearBottomCtaOnSnackBar,
    );
    return;
  }

  final targetLat = resolvedLat!;
  final targetLng = resolvedLng!;
  final effectiveTitle =
      resolvedName.isNotEmpty ? resolvedName : 'Điểm đến đã chọn';

  // ignore: avoid_print
  print(
    '[GoMate][Directions] placeId=${placeId?.trim() ?? "-"} '
    'destination="$effectiveTitle" lat=$targetLat lng=$targetLng',
  );

  final selection = await showModalBottomSheet<_DirectionsSheetRequest>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _DirectionsActionSheet(
      destinationName: effectiveTitle,
      destLat: targetLat,
      destLng: targetLng,
      initialMode: resolveInitialDirectionsTravelMode(initialTransportMode),
    ),
  );

  if (selection == null || !context.mounted) return;

  final currentOrigin = ref.read(userLocationProvider).position;
  final result = await openRouteOrPinFallback(
    destLat: targetLat,
    destLng: targetLng,
    destinationLabel: effectiveTitle,
    origin: currentOrigin,
    travelMode: selection.travelMode,
    pinOnly: selection.pinOnly,
    opener: ref.read(externalUriOpenerProvider),
  );

  if (!context.mounted) return;

  if (result.outcome == DirectionsLaunchOutcome.failed) {
    _showDirectionsFeedbackSnackBar(
      context,
      directionsOpenFailedText,
      snackBarKey: const Key('directions_open_failed_snackbar'),
      clearBottomCta: clearBottomCtaOnSnackBar,
    );
  } else if (result.outcome == DirectionsLaunchOutcome.openedPinFallback &&
      !selection.pinOnly) {
    _showDirectionsFeedbackSnackBar(
      context,
      pinFallbackOpenedNoticeText,
      snackBarKey: const Key('directions_pin_fallback_snackbar'),
      clearBottomCta: clearBottomCtaOnSnackBar,
    );
  }
}

class _DirectionsSheetRequest {
  final DirectionsTravelMode travelMode;
  final bool pinOnly;

  const _DirectionsSheetRequest({
    required this.travelMode,
    required this.pinOnly,
  });
}

class _DirectionsActionSheet extends ConsumerStatefulWidget {
  final String destinationName;
  final double destLat;
  final double destLng;
  final DirectionsTravelMode initialMode;

  const _DirectionsActionSheet({
    required this.destinationName,
    required this.destLat,
    required this.destLng,
    required this.initialMode,
  });

  @override
  ConsumerState<_DirectionsActionSheet> createState() =>
      _DirectionsActionSheetState();
}

class _DirectionsActionSheetState extends ConsumerState<_DirectionsActionSheet>
    with WidgetsBindingObserver {
  late DirectionsTravelMode _selectedMode;
  DirectionsCapability _capability = DirectionsCapability.routeSupported;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedMode = widget.initialMode;
    unawaited(_resolveCapability());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final locState = ref.read(userLocationProvider);
      if (!locState.hasPosition &&
          locState.status == UserLocationStatus.unknown) {
        unawaited(ref.read(userLocationProvider.notifier).request());
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(
        ref.read(userLocationProvider.notifier).reconcileOnAppResume(
              userInitiated: true,
            ),
      );
    }
  }

  Future<void> _resolveCapability() async {
    final resolved = await resolveDirectionsCapability(
      destLat: widget.destLat,
      destLng: widget.destLng,
      label: widget.destinationName,
      capabilityChecker: ref.read(externalUriCapabilityProvider),
    );
    if (mounted && resolved != _capability) {
      setState(() => _capability = resolved);
    }
  }

  @override
  Widget build(BuildContext context) {
    final userLoc = ref.watch(userLocationProvider);
    final isPinOnly = _capability == DirectionsCapability.pinFallbackOnly;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return SingleChildScrollView(
      key: const Key('directions_action_sheet'),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.mdSmall,
        AppSpacing.md,
        AppSpacing.md + bottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.softBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.mdSmall),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: AppColors.primaryContainer,
                  borderRadius: AppRadius.smRadius,
                ),
                child: Icon(
                  isPinOnly ? Icons.place_outlined : Icons.directions,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPinOnly ? 'Xem vị trí đích đến' : 'Chỉ đường tới đích đến',
                      style: AppTypography.h3.copyWith(fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.destinationName,
                      key: const Key('directions_destination_name'),
                      style: AppTypography.bodyS.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('directions_sheet_close'),
                icon: const Icon(Icons.close, size: 20),
                tooltip: 'Đóng',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Tọa độ đích: ${widget.destLat.toStringAsFixed(5)}, ${widget.destLng.toStringAsFixed(5)}',
            key: const Key('directions_destination_coords'),
            style: AppTypography.bodyS.copyWith(
              fontSize: 11.5,
              color: AppColors.textTertiary,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: AppSpacing.mdSmall),
          _buildGpsStatusBanner(userLoc),
          const SizedBox(height: AppSpacing.mdSmall),
          if (isPinOnly) ...[
            Container(
              key: const Key('directions_pin_fallback_notice'),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.accentCoralContainer.withValues(alpha: 0.45),
                borderRadius: AppRadius.smRadius,
                border: Border.all(
                  color: AppColors.accentCoral.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.place_outlined,
                    size: 16,
                    color: AppColors.onAccentCoral,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Thiết bị hiện chỉ mở được ghim dự phòng trên bản đồ (chưa hỗ trợ mở trực tiếp tuyến đường). Bấm "Xem vị trí" để mở đúng tọa độ đích.',
                      style: AppTypography.bodyS.copyWith(
                        fontSize: 12,
                        color: AppColors.onAccentCoral,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Text(
              'Phương tiện di chuyển',
              style: AppTypography.label.copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _buildModeOption(
                    key: const Key('directions_mode_walking'),
                    mode: DirectionsTravelMode.walking,
                    icon: Icons.directions_walk,
                    label: 'Đi bộ',
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _buildModeOption(
                    key: const Key('directions_mode_driving'),
                    mode: DirectionsTravelMode.driving,
                    icon: Icons.directions_car_outlined,
                    label: 'Ô tô',
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            width: double.infinity,
            child: AppButton(
              key: const Key('directions_sheet_launch_button'),
              text: isPinOnly
                  ? 'Xem vị trí'
                  : 'Mở tuyến đường (${_selectedMode.labelVi})',
              icon: isPinOnly ? Icons.place_outlined : Icons.directions,
              onPressed: () {
                Navigator.of(context).pop(
                  _DirectionsSheetRequest(
                    travelMode: _selectedMode,
                    pinOnly: isPinOnly,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeOption({
    required Key key,
    required DirectionsTravelMode mode,
    required IconData icon,
    required String label,
  }) {
    final selected = _selectedMode == mode;
    return Material(
      color: selected
          ? AppColors.primaryContainer.withValues(alpha: 0.75)
          : AppColors.background,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _selectedMode = mode),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? AppColors.primary : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color:
                        selected ? AppColors.primary : AppColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.check_circle,
                  size: 15,
                  color: AppColors.primary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGpsStatusBanner(UserLocationState userLoc) {
    if (userLoc.status == UserLocationStatus.requesting) {
      return Container(
        key: const Key('directions_gps_requesting_banner'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: AppRadius.smRadius,
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.my_location_outlined,
              size: 15,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Đang xác định vị trí hiện tại (bạn vẫn có thể mở đích đến ngay)...',
                style: AppTypography.bodyS.copyWith(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (userLoc.hasPosition) {
      if (userLoc.isLastKnownPosition) {
        final staleOriginLabel = userLoc.label ?? 'Vị trí lần cuối';
        return Container(
          key: const Key('directions_gps_last_known_banner'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.accentCoralContainer.withValues(alpha: 0.4),
            borderRadius: AppRadius.smRadius,
            border: Border.all(
              color: AppColors.accentCoral.withValues(alpha: 0.35),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.history,
                    size: 16,
                    color: AppColors.onAccentCoral,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Điểm xuất phát: $staleOriginLabel',
                      style: AppTypography.bodyS.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  key: const Key('directions_retry_gps_button'),
                  onPressed: () {
                    unawaited(ref.read(userLocationProvider.notifier).request());
                  },
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: const Size(0, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.refresh, size: 14),
                  label: const Text(
                    'Thử lại',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return Container(
        key: const Key('directions_gps_granted_row'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.primaryContainer.withValues(alpha: 0.35),
          borderRadius: AppRadius.smRadius,
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.my_location, size: 15, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Điểm xuất phát: Vị trí hiện tại của bạn',
                style: AppTypography.bodyS.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final isDeniedForever = userLoc.isDeniedForever;
    final isDenied = userLoc.isDeniedRecoverable;
    final isServiceDisabled = userLoc.isServiceDisabled;

    if (isDeniedForever) {
      return Container(
        key: const Key('directions_gps_denied_forever_banner'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.errorContainer.withValues(alpha: 0.45),
          borderRadius: AppRadius.smRadius,
          border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.location_disabled,
                  size: 16,
                  color: AppColors.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Quyền vị trí đã bị từ chối vĩnh viễn. Vui lòng bật trong Cài đặt nếu muốn lấy GPS, hoặc tiếp tục mở đích đến và tự chọn điểm xuất phát trong ứng dụng bản đồ.',
                    style: AppTypography.bodyS.copyWith(
                      fontSize: 12,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const Key('directions_open_app_settings_button'),
                onPressed: () {
                  ref.read(userLocationProvider.notifier).openAppSettings();
                },
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.settings_outlined, size: 14),
                label: const Text(
                  'Mở cài đặt',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (isDenied) {
      return Container(
        key: const Key('directions_gps_denied_banner'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.accentCoralContainer.withValues(alpha: 0.4),
          borderRadius: AppRadius.smRadius,
          border: Border.all(
            color: AppColors.accentCoral.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.location_off_outlined,
                  size: 16,
                  color: AppColors.onAccentCoral,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Quyền vị trí đang bị từ chối nên chưa xác định được vị trí hiện tại. Bạn vẫn có thể mở bản đồ tới đích đến và chọn điểm xuất phát trong ứng dụng bản đồ.',
                    style: AppTypography.bodyS.copyWith(
                      fontSize: 12,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('directions_retry_gps_button'),
                onPressed: () {
                  unawaited(ref.read(userLocationProvider.notifier).request());
                },
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.my_location, size: 14),
                label: const Text(
                  'Cấp quyền vị trí',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const Key('directions_gps_unknown_banner'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: AppRadius.smRadius,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.edit_location_alt_outlined,
                size: 16,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isServiceDisabled
                      ? 'Dịch vụ vị trí (GPS) đang tắt. Bạn có thể bật GPS hoặc chọn điểm xuất phát trực tiếp trong ứng dụng bản đồ.'
                      : 'Chưa biết vị trí hiện tại — bạn có thể chọn điểm xuất phát trực tiếp trong ứng dụng bản đồ.',
                  style: AppTypography.bodyS.copyWith(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (isServiceDisabled) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const Key('directions_open_location_settings_button'),
                onPressed: () {
                  ref.read(userLocationProvider.notifier).openLocationSettings();
                },
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.settings_outlined, size: 14),
                label: const Text(
                  'Mở cài đặt',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
