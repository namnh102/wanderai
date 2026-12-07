import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../map/data/cached_offline_tile_provider.dart';
import '../../../map/data/offline_tile_downloader.dart';
import '../../../map/data/place_model.dart';
import '../../../map/providers/map_provider.dart';
import '../../data/navigation_service.dart';

/// Non-interactive mini map showing a single place from its stored coordinates.
/// Uses ADR-006 OSM HOT/France raster tiles with disk offline cache, memoized
/// [TileProvider] across parent rebuilds, and a clear coordinate fallback +
/// external map button when tile loading fails.
class PlaceMiniMap extends ConsumerStatefulWidget {
  final PlaceModel place;
  final double height;
  final TileProvider? tileProvider;

  const PlaceMiniMap({
    super.key,
    required this.place,
    this.height = 180,
    this.tileProvider,
  });

  @override
  ConsumerState<PlaceMiniMap> createState() => _PlaceMiniMapState();
}

class _PlaceMiniMapState extends ConsumerState<PlaceMiniMap> {
  CachedOfflineTileProvider? _defaultTileProvider;
  int _loadedTileCount = 0;
  bool _hasTileLoadError = false;

  @override
  void initState() {
    super.initState();
    _initDefaultProvider();
  }

  @override
  void didUpdateWidget(covariant PlaceMiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.place.id != widget.place.id ||
        oldWidget.place.latitude != widget.place.latitude ||
        oldWidget.place.longitude != widget.place.longitude) {
      _loadedTileCount = 0;
      _hasTileLoadError = false;
    }
    if (oldWidget.tileProvider != widget.tileProvider &&
        widget.tileProvider == null &&
        _defaultTileProvider == null) {
      _initDefaultProvider();
    }
  }

  void _initDefaultProvider() {
    if (widget.tileProvider != null) return;
    _defaultTileProvider = CachedOfflineTileProvider(
      store: ref.read(offlineTileStoreProvider),
      dio: ref.read(offlineTileDioProvider),
      isOfflineOnly: () => mounted && ref.read(mapProvider).isOfflineMode,
      onTileLoaded: _handleTileLoaded,
    );
  }

  void _handleTileLoaded() {
    if (!mounted) return;
    _loadedTileCount++;
    if (_hasTileLoadError) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasTileLoadError) {
          setState(() => _hasTileLoadError = false);
        }
      });
    }
  }

  void _handleTileError() {
    if (!mounted || _loadedTileCount > 0 || _hasTileLoadError) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _loadedTileCount == 0 && !_hasTileLoadError) {
        setState(() => _hasTileLoadError = true);
      }
    });
  }

  Future<void> _openExternalMapAtCoordinates() async {
    final lat = widget.place.latitude;
    final lng = widget.place.longitude;
    if (!hasValidGeoCoordinates(lat, lng)) return;

    final opener = ref.read(externalUriOpenerProvider);
    final candidates = <Uri>[
      if (currentNavPlatform() == NavPlatform.android)
        androidGeoUri(
          destLat: lat!,
          destLng: lng!,
          label: widget.place.name,
        ),
      Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': '${lat!.toStringAsFixed(6)},${lng!.toStringAsFixed(6)}',
      }),
    ];

    var opened = false;
    for (final uri in candidates) {
      if (await opener(uri)) {
        opened = true;
        break;
      }
    }

    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text(directionsOpenFailedText)),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lat = widget.place.latitude!;
    final lng = widget.place.longitude!;
    final point = LatLng(lat, lng);
    final color = AppColors.forCategory(widget.place.categoryName);
    final resolvedTileProvider = widget.tileProvider ?? _defaultTileProvider!;
    final showTileFallback = _hasTileLoadError && _loadedTileCount == 0;

    return ClipRRect(
      borderRadius: AppRadius.mdRadius,
      child: SizedBox(
        height: widget.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FlutterMap(
              options: MapOptions(
                initialCenter: point,
                initialZoom: 16,
                backgroundColor: AppColors.surfaceContainer,
                interactionOptions:
                    const InteractionOptions(flags: InteractiveFlag.none),
              ),
              children: [
                TileLayer(
                  urlTemplate: OfflineTileDownloader.primaryUrlTemplate,
                  fallbackUrl: OfflineTileDownloader.fallbackUrlTemplate,
                  subdomains: OfflineTileDownloader.subdomains,
                  userAgentPackageName: 'com.wanderai.mobile',
                  maxZoom: 19,
                  tileProvider: resolvedTileProvider,
                  evictErrorTileStrategy:
                      EvictErrorTileStrategy.notVisibleRespectMargin,
                  errorImage: MemoryImage(TileProvider.transparentImage),
                  errorTileCallback: (_, __, ___) => _handleTileError(),
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 44,
                      height: 44,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.location_on, color: color, size: 40),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!showTileFallback)
                  const RichAttributionWidget(
                    alignment: AttributionAlignment.bottomLeft,
                    attributions: [
                      TextSourceAttribution('OpenStreetMap contributors'),
                      TextSourceAttribution(
                        'Tiles: Humanitarian OpenStreetMap Team / OSM France',
                      ),
                    ],
                  ),
              ],
            ),
            if (showTileFallback)
              Container(
                key: const Key('place_mini_map_error_fallback'),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainer.withValues(alpha: 0.96),
                  border: Border.all(color: AppColors.softBorder),
                  borderRadius: AppRadius.mdRadius,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.location_on, color: color, size: 20),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Không tải được nền bản đồ lúc này',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.label.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Tọa độ đã lưu: ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
                            textAlign: TextAlign.center,
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const Key('place_mini_map_open_external'),
                            onPressed: _openExternalMapAtCoordinates,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: AppColors.surface,
                            ),
                            icon: const Icon(Icons.open_in_new, size: 15),
                            label: const Text('Mở bản đồ ngoài'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
