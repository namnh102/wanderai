import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../location/providers/user_location_provider.dart';
import '../../map/data/cached_offline_tile_provider.dart';
import '../../map/data/offline_tile_downloader.dart';
import '../../map/data/place_model.dart';
import '../../map/presentation/widgets/place_map_pin.dart';
import '../../map/providers/map_provider.dart';
import '../../places/data/navigation_service.dart';
import '../../places/presentation/widgets/directions_action_sheet.dart';

class StopDirectionsMapArgs {
  final String tripId;
  final String tripTitle;
  final String itemId;
  final int orderIndex;
  final String stopName;
  final String? approvedHours;
  final String? verifiedAddress;
  final String? placeId;
  final double latitude;
  final double longitude;
  final String? transportMode;
  final PlaceModel? resolvedPlace;

  const StopDirectionsMapArgs({
    required this.tripId,
    required this.tripTitle,
    required this.itemId,
    required this.orderIndex,
    required this.stopName,
    this.approvedHours,
    this.verifiedAddress,
    this.placeId,
    required this.latitude,
    required this.longitude,
    this.transportMode,
    this.resolvedPlace,
  });
}

/// Focused in-app stop map screen for the closed-loop directions flow:
/// `Mở chuyến -> Đang đi -> Chỉ đường chặng X -> Bản đồ đúng tọa độ chặng X -> Quay lại đúng chuyến, đúng chặng`.
///
/// Always displays the stop's name, approved schedule hours, and verified
/// address even when GPS permission is denied or basemap tiles fail offline.
class StopDirectionsMapScreen extends ConsumerStatefulWidget {
  final StopDirectionsMapArgs args;

  const StopDirectionsMapScreen({
    super.key,
    required this.args,
  });

  @override
  ConsumerState<StopDirectionsMapScreen> createState() =>
      _StopDirectionsMapScreenState();
}

class _StopDirectionsMapScreenState
    extends ConsumerState<StopDirectionsMapScreen> {
  final MapController _mapController = MapController();
  late final CachedOfflineTileProvider _tileProvider;
  bool _hasTileError = false;
  bool _hasNoExternalMapApp = false;

  @override
  void initState() {
    super.initState();
    _tileProvider = CachedOfflineTileProvider(
      store: ref.read(offlineTileStoreProvider),
      dio: ref.read(offlineTileDioProvider),
      isOfflineOnly: () => false,
      onTileLoaded: () {
        if (mounted && _hasTileError) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _hasTileError) {
              setState(() => _hasTileError = false);
            }
          });
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(userLocationProvider.notifier).refreshIfPermitted();
      _checkExternalMapAvailability();
    });
  }

  Future<void> _checkExternalMapAvailability() async {
    try {
      final checker = ref.read(externalUriCapabilityProvider);
      final routeUri = googleDirectionsUri(
        destLat: widget.args.latitude,
        destLng: widget.args.longitude,
      );
      final geoUri = androidGeoUri(
        destLat: widget.args.latitude,
        destLng: widget.args.longitude,
        label: widget.args.stopName,
      );
      final canRoute = await checker(routeUri);
      final canGeo = await checker(geoUri);
      if (mounted && !canRoute && !canGeo) {
        setState(() => _hasNoExternalMapApp = true);
      }
    } catch (_) {}
  }

  void _returnToExactStop() {
    if (context.canPop()) {
      context.pop();
      return;
    }
    context.go(
      '/trips/${widget.args.tripId}/on-trip?itemId=${Uri.encodeComponent(widget.args.itemId)}',
    );
  }

  Future<void> _copyVerifiedAddress(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('stop_map_copied_address_snackbar'),
          behavior: SnackBarBehavior.floating,
          content: Text('Đã sao chép địa chỉ: $address'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final args = widget.args;
    final destPoint = LatLng(args.latitude, args.longitude);
    final userLoc = ref.watch(userLocationProvider);
    final userPos = userLoc.position;
    final place = args.resolvedPlace;
    final cleanAddress = (args.verifiedAddress?.trim().isNotEmpty == true)
        ? args.verifiedAddress!.trim()
        : ((place != null && place.hasAddress) ? place.address!.trim() : null);
    final isGpsDenied = userLoc.status == UserLocationStatus.denied ||
        userLoc.isDeniedForever ||
        userLoc.isDeniedRecoverable;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        leading: Semantics(
          button: true,
          excludeSemantics: true,
          label: 'Quay lại chặng ${args.stopName}',
          child: IconButton(
            key: const Key('stop_map_back_to_stop_button'),
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Quay lại đúng chặng',
            onPressed: _returnToExactStop,
          ),
        ),
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chặng ${args.orderIndex}: ${args.stopName}',
              key: const Key('stop_map_appbar_stop_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.h3.copyWith(fontSize: 15),
            ),
            Text(
              args.tripTitle,
              key: const Key('stop_map_appbar_trip_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption.copyWith(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('stop_map_recenter_target_button'),
            tooltip: 'Về đúng tọa độ chặng',
            icon: const Icon(Icons.center_focus_strong_outlined),
            onPressed: () => _mapController.move(destPoint, 16.0),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  key: const Key('stop_directions_flutter_map'),
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: destPoint,
                    initialZoom: 16.0,
                    minZoom: 5.0,
                    maxZoom: 19.0,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: OfflineTileDownloader.primaryUrlTemplate,
                      fallbackUrl: OfflineTileDownloader.fallbackUrlTemplate,
                      subdomains: OfflineTileDownloader.subdomains,
                      userAgentPackageName: 'com.wanderai.mobile',
                      maxZoom: 19,
                      tileProvider: _tileProvider,
                      errorImage: MemoryImage(TileProvider.transparentImage),
                      errorTileCallback: (_, __, ___) {
                        if (mounted && !_hasTileError) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && !_hasTileError) {
                              setState(() => _hasTileError = true);
                            }
                          });
                        }
                      },
                    ),
                    if (userPos != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            key: const Key('stop_map_user_marker'),
                            point: userPos,
                            width: 36,
                            height: 36,
                            child: IgnorePointer(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.info.withValues(alpha: 0.2),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Container(
                                  width: 15,
                                  height: 15,
                                  decoration: BoxDecoration(
                                    color: AppColors.info,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          key: Key(
                            'stop_map_target_marker_${args.placeId ?? args.itemId}',
                          ),
                          point: destPoint,
                          width: 50,
                          height: 50,
                          child: PlaceMapPin(
                            placeId: args.placeId ?? args.itemId,
                            placeName: args.stopName,
                            categoryName: place?.categoryName,
                            licensedPhotoUrl: place?.licensedPinPhotoUrl,
                            isSelected: true,
                          ),
                        ),
                      ],
                    ),
                    const RichAttributionWidget(
                      alignment: AttributionAlignment.bottomLeft,
                      attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ],
                    ),
                  ],
                ),
                if (_hasTileError)
                  Positioned(
                    top: 10,
                    left: 12,
                    right: 12,
                    child: Material(
                      color: AppColors.surface,
                      borderRadius: AppRadius.smRadius,
                      elevation: 2,
                      child: Padding(
                        key: const Key('stop_map_tile_offline_banner'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.wifi_off_rounded,
                              size: 16,
                              color: AppColors.warning,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Nền bản đồ chưa tải được do mạng yếu/mất mạng — vẫn giữ đúng tọa độ, địa chỉ và chỉ đường bên dưới.',
                                style: AppTypography.bodyS.copyWith(
                                  fontSize: 11.5,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            key: const Key('stop_map_bottom_info_panel'),
            width: double.infinity,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.softBorder)),
            ),
            child: SafeArea(
              top: false,
              child: ResponsiveWrapper(
                maxWidth: 720,
                fillHeight: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.mdSmall,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Name & Approved Hours BEFORE secondary metadata (Mục 6)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            args.stopName,
                            key: const Key('stop_map_place_name'),
                            style: AppTypography.h3.copyWith(fontSize: 16),
                          ),
                          if (args.approvedHours != null &&
                              args.approvedHours!.trim().isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                args.approvedHours!,
                                key: const Key('stop_map_approved_hours'),
                                style: AppTypography.caption.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryDeep,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.place_outlined,
                              size: 16,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              cleanAddress ??
                                  'Chưa có địa chỉ xác minh trong hồ sơ địa điểm.',
                              key: const Key('stop_map_verified_address'),
                              style: AppTypography.bodyS.copyWith(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (cleanAddress != null)
                            IconButton(
                              key: const Key('stop_map_copy_address_button'),
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Sao chép địa chỉ đã xác minh',
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              onPressed: () =>
                                  _copyVerifiedAddress(cleanAddress),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tọa độ chặng: ${args.latitude.toStringAsFixed(5)}, ${args.longitude.toStringAsFixed(5)}',
                        key: const Key('stop_map_exact_coordinates_text'),
                        style: AppTypography.caption.copyWith(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      if (isGpsDenied) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const Key('stop_map_gps_denied_address_notice'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.accentCoralContainer
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Quyền GPS đang bị từ chối — bạn vẫn xem và sao chép được địa chỉ đã xác minh của chặng này.',
                            style: AppTypography.bodyS.copyWith(
                              fontSize: 11.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                      if (_hasNoExternalMapApp) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const Key('stop_map_no_external_app_banner'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amber.shade700),
                          ),
                          child: Text(
                            'Thiết bị chưa cài ứng dụng bản đồ ngoài — bạn vẫn xem được vị trí ghim ngay trên bản đồ GoMate và sao chép địa chỉ.',
                            style: AppTypography.bodyS.copyWith(
                              fontSize: 11.5,
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('stop_map_return_exact_stop_cta'),
                            onPressed: _returnToExactStop,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                            ),
                            icon: const Icon(Icons.keyboard_return, size: 17),
                            label: const Text('Quay lại đúng chặng'),
                          ),
                          FilledButton.icon(
                            key: const Key('stop_map_launch_external_nav_cta'),
                            onPressed: () {
                              openUnifiedDirectionsFlow(
                                context,
                                ref,
                                destinationName: args.stopName,
                                latitude: args.latitude,
                                longitude: args.longitude,
                                placeId: args.placeId,
                                initialTransportMode: args.transportMode,
                              );
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              minimumSize: const Size(0, 44),
                            ),
                            icon: const Icon(Icons.directions, size: 17),
                            label: Text('Mở dẫn đường đến ${args.stopName}'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
