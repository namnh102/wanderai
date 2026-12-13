import 'dart:async';
import 'package:flutter/foundation.dart';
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
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../location/providers/user_location_provider.dart';
import '../../ai_chat/providers/chat_provider.dart';
import '../../map/data/cached_offline_tile_provider.dart';
import '../../map/data/offline_tile_downloader.dart';
import '../../map/data/place_model.dart';
import '../../map/providers/map_provider.dart';
import '../../places/data/navigation_service.dart';
import '../data/on_trip_companion_models.dart';
import '../data/trip_models.dart';
import '../data/wandy_ontrip_action_models.dart';
import '../providers/on_trip_companion_provider.dart';
import '../providers/trip_provider.dart';
import 'stop_directions_map_screen.dart';

/// Shared map-pin & directions launcher reused by BOTH `OnTripScreen` and
/// Wandy's On-Trip Directions Card so opening directions for a stop always
/// targets the exact verified `placeId` and coordinates.
Future<void> openOnTripStopDirectionsMap(
  BuildContext context,
  WidgetRef ref, {
  required TripModel trip,
  required ItineraryItemModel item,
  OnTripStopState? stopState,
  PlaceModel? resolvedPlace,
}) async {
  final companionNotifier = ref.read(onTripCompanionProvider.notifier);
  await companionNotifier.selectActiveStop(trip.id, item.id);

  final effectiveStopState = stopState ??
      ref.read(onTripCompanionProvider).stopState(trip.id, item.id);
  final stopName = (effectiveStopState?.overridePlaceName?.trim().isNotEmpty ==
          true)
      ? effectiveStopState!.overridePlaceName!.trim()
      : resolveStopDisplayName(item);
  final effectivePid =
      (effectiveStopState?.overridePlaceId?.trim().isNotEmpty == true)
          ? effectiveStopState!.overridePlaceId!.trim()
          : (item.placeId?.trim() ?? '');
  var place = resolvedPlace ??
      companionNotifier.getCachedPlace(
        effectivePid.isNotEmpty ? effectivePid : item.placeId,
      );
  var lat = effectiveStopState?.overrideLatitude ??
      item.placeLatitude ??
      place?.latitude;
  var lng = effectiveStopState?.overrideLongitude ??
      item.placeLongitude ??
      place?.longitude;
  final pid = effectivePid;

  if (!hasValidGeoCoordinates(lat, lng) && pid.isNotEmpty) {
    try {
      final fetched =
          await ref.read(placeRepositoryProvider).getPlaceById(pid);
      await companionNotifier.cacheResolvedPlace(fetched);
      place = fetched;
      lat = fetched.latitude;
      lng = fetched.longitude;
    } catch (_) {}
  }

  if (!context.mounted) return;
  final verifiedAddr =
      (effectiveStopState?.overrideAddress?.trim().isNotEmpty == true)
          ? effectiveStopState!.overrideAddress!.trim()
          : ((item.placeAddress?.trim().isNotEmpty == true)
              ? item.placeAddress!.trim()
              : ((place != null && place.hasAddress)
                  ? place.address!.trim()
                  : null));

  if (!hasValidGeoCoordinates(lat, lng)) {
    await companionNotifier.recordStopDataIssue(
      tripId: trip.id,
      itemId: item.id,
      placeId: pid.isEmpty ? null : pid,
      stopName: stopName,
      issueCode: pid.isEmpty
          ? 'MISSING_PLACE_ID'
          : 'AMBIGUOUS_OR_MISSING_COORDINATES',
      verifiedAddress: verifiedAddr,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('on_trip_missing_coords_snackbar'),
          behavior: SnackBarBehavior.floating,
          content: Text(
            verifiedAddr != null
                ? 'Chặng này chưa có vị trí để chỉ đường. Bạn có thể chọn vị trí hoặc sao chép địa chỉ trên thẻ (mã ${item.id}).'
                : 'Chặng này chưa có vị trí để chỉ đường (mã ${item.id}).',
          ),
        ),
      );
    return;
  }

  final effectiveStart = effectiveStopState?.overrideStartTime ?? item.startTime;
  final effectiveEnd = effectiveStopState?.overrideEndTime ?? item.endTime;
  final approvedHours = formatItineraryTimeRange(effectiveStart, effectiveEnd);

  await context.push(
    '/trips/${trip.id}/on-trip/map?itemId=${Uri.encodeComponent(item.id)}',
    extra: StopDirectionsMapArgs(
      tripId: trip.id,
      tripTitle: trip.title,
      itemId: item.id,
      orderIndex: item.orderIndex,
      stopName: stopName,
      approvedHours: approvedHours,
      verifiedAddress: verifiedAddr,
      placeId: pid.isEmpty ? null : pid,
      latitude: lat!,
      longitude: lng!,
      transportMode: item.transportMode,
      resolvedPlace: place,
    ),
  );
}

class OnTripScreen extends ConsumerStatefulWidget {
  final String tripId;
  final String? initialItemId;
  /// Optional override used by widget tests to verify release-mode hiding of
  /// the debug-only 5-second test reminder button (`null` defaults to [kDebugMode]).
  final bool? debugShowTest5sButtonOverride;

  const OnTripScreen({
    super.key,
    required this.tripId,
    this.initialItemId,
    this.debugShowTest5sButtonOverride,
  });

  @override
  ConsumerState<OnTripScreen> createState() => _OnTripScreenState();
}

class _OnTripScreenState extends ConsumerState<OnTripScreen> {
  final TextEditingController _noteController = TextEditingController();
  String? _selectedItemId;
  String? _noteBoundItemId;
  int _selectedLeadMinutes = 15;
  bool _showExpandedCosts = false;
  bool _showSourcesAndIds = false;
  bool _isResolvingPlace = false;
  final Set<String> _attemptedPlaceFetches = <String>{};

  static const List<int> _leadMinutePresets = [5, 15, 30, 60];

  @override
  void initState() {
    super.initState();
    _selectedItemId = widget.initialItemId?.trim().isNotEmpty == true
        ? widget.initialItemId!.trim()
        : null;
    Future.microtask(_loadTripAndHydrate);
  }

  @override
  void didUpdateWidget(covariant OnTripScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialItemId != null &&
        widget.initialItemId!.trim().isNotEmpty &&
        widget.initialItemId != oldWidget.initialItemId) {
      setState(() {
        _selectedItemId = widget.initialItemId!.trim();
        _noteBoundItemId = null;
      });
      ref
          .read(onTripCompanionProvider.notifier)
          .selectActiveStop(widget.tripId, _selectedItemId!);
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadTripAndHydrate() async {
    final companionNotifier = ref.read(onTripCompanionProvider.notifier);
    await companionNotifier.ensureHydrated();
    final currentDetail = ref.read(tripDetailProvider).trip;
    if (currentDetail == null || currentDetail.id != widget.tripId) {
      await ref.read(tripDetailProvider.notifier).loadTrip(widget.tripId);
    }
    if (!mounted) return;
    final loaded = ref.read(tripDetailProvider).trip;
    if (loaded != null && loaded.id == widget.tripId) {
      await companionNotifier.cacheTripSnapshot(loaded);
      await _hydrateActiveStopAndPlace(loaded);
    } else {
      final cached = companionNotifier.getCachedTrip(widget.tripId);
      if (cached != null) {
        await _hydrateActiveStopAndPlace(cached);
      }
    }
  }

  List<({ItineraryModel day, ItineraryItemModel item})> _flattenStops(
    TripModel trip,
  ) {
    final stops = <({ItineraryModel day, ItineraryItemModel item})>[];
    for (final day in trip.itineraries) {
      for (final item in day.items) {
        stops.add((day: day, item: item));
      }
    }
    return stops;
  }

  Future<void> _hydrateActiveStopAndPlace(TripModel trip) async {
    final stops = _flattenStops(trip);
    if (stops.isEmpty) return;

    final companion = ref.read(onTripCompanionProvider);
    final persistedActive = companion.activeStopId(trip.id);
    String targetId = _selectedItemId ?? '';
    if (targetId.isEmpty || !stops.any((s) => s.item.id == targetId)) {
      if (persistedActive != null &&
          stops.any((s) => s.item.id == persistedActive)) {
        targetId = persistedActive;
      } else {
        targetId = stops.first.item.id;
      }
    }

    if (mounted && _selectedItemId != targetId) {
      setState(() {
        _selectedItemId = targetId;
        _noteBoundItemId = null;
      });
    }
    await ref
        .read(onTripCompanionProvider.notifier)
        .selectActiveStop(trip.id, targetId);

    final activePair = stops.firstWhere(
      (s) => s.item.id == targetId,
      orElse: () => stops.first,
    );
    await _ensurePlaceMetadataAndAuditDataGap(trip, activePair.item);
  }

  Future<void> _ensurePlaceMetadataAndAuditDataGap(
    TripModel trip,
    ItineraryItemModel item,
  ) async {
    final companionNotifier = ref.read(onTripCompanionProvider.notifier);
    final pid = item.placeId?.trim() ?? '';
    final stopName = resolveStopDisplayName(item);

    if (pid.isEmpty) {
      if (!item.hasPlaceCoordinates) {
        await companionNotifier.recordStopDataIssue(
          tripId: trip.id,
          itemId: item.id,
          placeId: null,
          stopName: stopName,
          issueCode: 'MISSING_PLACE_ID_AND_COORDINATES',
          verifiedAddress: item.placeAddress,
        );
      }
      return;
    }

    final cachedPlace = companionNotifier.getCachedPlace(pid);
    if (cachedPlace == null && !_attemptedPlaceFetches.contains(pid)) {
      _attemptedPlaceFetches.add(pid);
      if (mounted) setState(() => _isResolvingPlace = true);
      try {
        final fetched =
            await ref.read(placeRepositoryProvider).getPlaceById(pid);
        await companionNotifier.cacheResolvedPlace(fetched);
      } catch (_) {
        // Offline or unreachable — relies on item inline data or cachedPlace.
      } finally {
        if (mounted) setState(() => _isResolvingPlace = false);
      }
    }

    if (!mounted) return;
    final afterPlace = companionNotifier.getCachedPlace(pid);
    final lat = item.placeLatitude ?? afterPlace?.latitude;
    final lng = item.placeLongitude ?? afterPlace?.longitude;
    if (!hasValidGeoCoordinates(lat, lng)) {
      await companionNotifier.recordStopDataIssue(
        tripId: trip.id,
        itemId: item.id,
        placeId: pid,
        stopName: stopName,
        issueCode: 'AMBIGUOUS_OR_MISSING_COORDINATES',
        verifiedAddress: item.placeAddress ?? afterPlace?.address,
      );
    }
  }

  void _syncNoteControllerForStop(
    ItineraryItemModel item,
    OnTripStopState? stopState,
  ) {
    if (_noteBoundItemId == item.id) return;
    _noteBoundItemId = item.id;
    _noteController.text = stopState?.customNote ?? '';
    _selectedLeadMinutes = stopState?.leadMinutes ?? 15;
  }

  Future<void> _selectStop(
    TripModel trip,
    ({ItineraryModel day, ItineraryItemModel item}) pair,
  ) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _selectedItemId = pair.item.id;
      _noteBoundItemId = null;
    });
    await ref
        .read(onTripCompanionProvider.notifier)
        .selectActiveStop(trip.id, pair.item.id);
    await _ensurePlaceMetadataAndAuditDataGap(trip, pair.item);
  }

  Future<void> _copyVerifiedAddress(String address) async {
    await Clipboard.setData(ClipboardData(text: address));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('on_trip_copied_address_snackbar'),
          behavior: SnackBarBehavior.floating,
          content: Text('Đã sao chép địa chỉ đã xác minh: $address'),
        ),
      );
  }

  Future<void> _handleOpenStopDirections({
    required TripModel trip,
    required ItineraryItemModel item,
    required OnTripStopState? stopState,
    required PlaceModel? resolvedPlace,
  }) async {
    await openOnTripStopDirectionsMap(
      context,
      ref,
      trip: trip,
      item: item,
      stopState: stopState,
      resolvedPlace: resolvedPlace,
    );
  }

  void _openWandyForStop({
    required TripModel trip,
    required ItineraryItemModel item,
  }) {
    final stopName = resolveStopDisplayName(item);
    final handoff = WandyOnTripHandoffContext(
      tripId: trip.id,
      itemId: item.id,
      tripTitle: trip.title,
      stopName: stopName,
      placeId: item.placeId,
    );
    ref.read(pendingOnTripWandyHandoffProvider.notifier).state = handoff;
    ref.read(chatProvider.notifier).bindOnTripContext(handoff);
    ref.read(wandyReturnLocationProvider.notifier).state =
        '/trips/${trip.id}/on-trip?itemId=${Uri.encodeComponent(item.id)}';
    context.push(
      '/wandy-chat?tripId=${Uri.encodeComponent(trip.id)}&itemId=${Uri.encodeComponent(item.id)}',
    );
  }

  Future<void> _showChangeStopTimeDialog({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    required OnTripStopState? stopState,
  }) async {
    final startCtrl = TextEditingController(
      text: stopState?.overrideStartTime ?? item.startTime ?? '08:00',
    );
    final endCtrl = TextEditingController(
      text: stopState?.overrideEndTime ?? item.endTime ?? '',
    );
    String? dialogErr;

    final result = await showDialog<({String start, String? end})>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Đổi giờ chặng ${resolveStopDisplayName(item)}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppTextField(
                  key: const Key('on_trip_edit_start_time_input'),
                  controller: startCtrl,
                  labelText: 'Giờ bắt đầu (HH:mm) *',
                  hintText: '08:00',
                ),
                const SizedBox(height: 10),
                AppTextField(
                  key: const Key('on_trip_edit_end_time_input'),
                  controller: endCtrl,
                  labelText: 'Giờ kết thúc (HH:mm)',
                  hintText: '09:30',
                ),
                if (dialogErr != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogErr!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Hủy'),
            ),
            AppButton(
              key: const Key('on_trip_save_time_confirm_button'),
              text: 'Lưu giờ mới',
              isFullWidth: false,
              onPressed: () {
                final parsedS = parseHmTime(startCtrl.text);
                if (parsedS == null) {
                  setDialogState(
                    () => dialogErr = 'Nhập giờ bắt đầu đúng định dạng HH:mm',
                  );
                  return;
                }
                final rawE = endCtrl.text.trim();
                if (rawE.isNotEmpty && parseHmTime(rawE) == null) {
                  setDialogState(
                    () => dialogErr = 'Nhập giờ kết thúc đúng định dạng HH:mm',
                  );
                  return;
                }
                Navigator.pop(
                  dialogCtx,
                  (
                    start: formatHmDigits(parsedS.hour, parsedS.minute),
                    end: rawE.isEmpty ? null : rawE,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );

    if (result == null || !mounted) return;
    final hadActiveReminder = stopState?.hasActiveReminder ?? false;
    final updated =
        await ref.read(onTripCompanionProvider.notifier).updateStopTime(
              trip: trip,
              day: day,
              item: item,
              newStartTime: result.start,
              newEndTime: result.end,
            );
    // Best-effort server PATCH sync so server schedule matches manual edit.
    try {
      await ref.read(tripRepositoryProvider).updateItineraryItem(
            trip.id,
            item.id,
            startTime: result.start,
            endTime: result.end,
          );
      if (ref.read(tripDetailProvider).trip?.id == trip.id) {
        unawaited(ref.read(tripDetailProvider.notifier).loadTrip(trip.id));
      }
    } catch (_) {
      // Offline-safe: local companion state already persisted.
    }
    if (!mounted) return;
    final String reminderNote;
    if (updated.hasActiveReminder && updated.reminderHmLabel != null) {
      reminderNote = ' · Đã cập nhật giờ nhắc sang ${updated.reminderHmLabel}';
    } else if (hadActiveReminder && !updated.hasActiveReminder) {
      reminderNote =
          ' · Giờ nhắc đã qua nên đã hủy lời nhắc cũ; hãy chọn giờ mới nếu cần nhắc';
    } else {
      reminderNote = '';
    }
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('on_trip_time_updated_snackbar'),
          behavior: SnackBarBehavior.floating,
          content: Text('Đã đổi giờ chặng sang ${result.start}$reminderNote'),
        ),
      );
  }

  String? _extractCleanSavedOrigin(ItineraryItemModel item) {
    final notes = item.notes;
    if (notes == null || notes.trim().isEmpty) return null;
    final m = RegExp(
      r'\[Nguồn giá đã xác minh:\s*([^\]]+)\]',
      caseSensitive: false,
    ).firstMatch(notes);
    return m?.group(1)?.trim();
  }

  bool _canUserEditStopLocation(TripModel trip, String? viewerUserId) {
    final viewer = viewerUserId?.trim() ?? '';
    if (viewer.isNotEmpty) {
      if (trip.userId.trim().isNotEmpty && viewer == trip.userId.trim()) {
        return true;
      }
      final memberMatches = trip.members.where((m) => m.userId.trim() == viewer);
      if (memberMatches.isNotEmpty) {
        return memberMatches.any(
          (m) => m.role.trim().toLowerCase() != 'viewer',
        );
      }
      if (trip.userId.trim().isNotEmpty && viewer != trip.userId.trim()) {
        return false;
      }
      return true;
    }
    if (trip.members.isNotEmpty &&
        trip.members.every((m) => m.role.trim().toLowerCase() == 'viewer')) {
      return false;
    }
    return true;
  }

  Future<void> _showPickStopLocationSheet({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
  }) async {
    final companionState = ref.read(onTripCompanionProvider);
    final seedPlaces = <PlaceModel>[
      ...companionState.cachedPlacesById.values.where((p) => p.hasCoordinates),
    ];

    LatLng defaultCenter = const LatLng(16.0678, 108.2208); // Đà Nẵng center
    final destLower = (trip.destinationName ?? trip.title).toLowerCase();
    if (destLower.contains('hạ long') || destLower.contains('quảng ninh')) {
      defaultCenter = const LatLng(20.9517, 107.0748);
    } else if (destLower.contains('hà nội')) {
      defaultCenter = const LatLng(21.0285, 105.8542);
    } else if (seedPlaces.isNotEmpty) {
      defaultCenter = LatLng(
        seedPlaces.first.latitude!,
        seedPlaces.first.longitude!,
      );
    }

    final chosen = await showModalBottomSheet<
        ({
          String? placeId,
          String? placeName,
          String? address,
          double latitude,
          double longitude,
          PlaceModel? place,
        })>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => _StopLocationPickerSheet(
        stopName: resolveStopDisplayName(item),
        initialSeedPlaces: seedPlaces,
        initialMapCenter: defaultCenter,
      ),
    );

    if (chosen == null || !mounted) return;

    await ref.read(onTripCompanionProvider.notifier).assignStopLocation(
          trip: trip,
          day: day,
          item: item,
          placeId: chosen.placeId,
          placeName: chosen.placeName,
          address: chosen.address,
          latitude: chosen.latitude,
          longitude: chosen.longitude,
          resolvedPlace: chosen.place,
        );

    if (!mounted) return;
    final displayStop = resolveStopDisplayName(item);
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('on_trip_location_assigned_snackbar'),
          behavior: SnackBarBehavior.floating,
          content: Text('Đã gắn vị trí cho chặng "$displayStop"'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final detailState = ref.watch(tripDetailProvider);
    final companionState = ref.watch(onTripCompanionProvider);
    final userLoc = ref.watch(userLocationProvider);

    final liveTrip = (detailState.trip != null &&
            detailState.trip!.id == widget.tripId)
        ? detailState.trip
        : null;
    final cachedTrip = companionState.cachedTripsJsonById[widget.tripId] != null
        ? ref.read(onTripCompanionProvider.notifier).getCachedTrip(widget.tripId)
        : null;
    final trip = liveTrip ?? cachedTrip;
    final isShowingOfflineCache =
        liveTrip == null && cachedTrip != null && detailState.errorMessage != null;

    if (trip == null) {
      if (detailState.errorMessage != null && !detailState.isLoading) {
        return Scaffold(
          appBar: AppBar(title: const Text('Đang đi')),
          body: AppErrorState(
            message: detailState.errorMessage!,
            onRetry: _loadTripAndHydrate,
          ),
        );
      }
      return const Scaffold(
        body: AppLoading(message: 'Đang mở hành trình Đang đi...'),
      );
    }

    final stops = _flattenStops(trip);
    if (stops.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          title: Text(trip.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        body: AppEmptyState(
          icon: Icons.route_outlined,
          title: 'Chuyến đi chưa có chặng nào',
          description:
              'Hãy thêm hoạt động hoặc áp dụng lịch trình từ Wandy trước khi bắt đầu chế độ Đang đi.',
          actionLabel: 'Quay lại chi tiết chuyến',
          onAction: () => context.go('/trips/${trip.id}'),
        ),
      );
    }

    final effectiveSelectedId = (_selectedItemId != null &&
            stops.any((s) => s.item.id == _selectedItemId))
        ? _selectedItemId!
        : ((companionState.activeStopId(trip.id) != null &&
                stops.any(
                    (s) => s.item.id == companionState.activeStopId(trip.id)))
            ? companionState.activeStopId(trip.id)!
            : stops.first.item.id);
    final activeIndex =
        stops.indexWhere((s) => s.item.id == effectiveSelectedId);
    final activePair = stops[activeIndex >= 0 ? activeIndex : 0];
    final activeDay = activePair.day;
    final activeItem = activePair.item;
    final stopState = companionState.stopState(trip.id, activeItem.id);

    _syncNoteControllerForStop(activeItem, stopState);

    final viewerUserId = ref.watch(currentTripViewerIdProvider);
    final canEditStopLocation = _canUserEditStopLocation(trip, viewerUserId);

    final stopName = resolveStopDisplayName(activeItem);
    final pid = (stopState?.overridePlaceId?.trim().isNotEmpty == true)
        ? stopState!.overridePlaceId!.trim()
        : (activeItem.placeId?.trim() ?? '');
    final resolvedPlace =
        pid.isNotEmpty ? companionState.cachedPlacesById[pid] : null;
    final effectiveStart = stopState?.overrideStartTime ?? activeItem.startTime;
    final effectiveEnd = stopState?.overrideEndTime ?? activeItem.endTime;
    final approvedHours =
        formatItineraryTimeRange(effectiveStart, effectiveEnd) ??
            'Chưa chốt khung giờ';
    final verifiedAddr = (stopState?.overrideAddress?.trim().isNotEmpty == true)
        ? stopState!.overrideAddress!.trim()
        : ((activeItem.placeAddress?.trim().isNotEmpty == true)
            ? activeItem.placeAddress!.trim()
            : ((resolvedPlace != null && resolvedPlace.hasAddress)
                ? resolvedPlace.address!.trim()
                : null));
    final resolvedLat = stopState?.overrideLatitude ??
        activeItem.placeLatitude ??
        resolvedPlace?.latitude;
    final resolvedLng = stopState?.overrideLongitude ??
        activeItem.placeLongitude ??
        resolvedPlace?.longitude;
    final hasValidCoords = hasValidGeoCoordinates(resolvedLat, resolvedLng);
    final isDataMissingOrAmbiguous = !_isResolvingPlace && !hasValidCoords;
    final isGpsDenied = userLoc.status == UserLocationStatus.denied ||
        userLoc.isDeniedForever ||
        userLoc.isDeniedRecoverable;
    final previewReminderHm =
        computeReminderHmLabel(effectiveStart, _selectedLeadMinutes);
    final directionsBtnLabel = 'Chỉ đường đến $stopName';
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        leading: Semantics(
          button: true,
          excludeSemantics: true,
          label: 'Quay lại chi tiết chuyến đi',
          child: IconButton(
            key: const Key('on_trip_back_button'),
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Quay lại chuyến đi',
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/trips/${trip.id}');
              }
            },
          ),
        ),
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Đang đi · ${trip.title}',
              key: const Key('on_trip_header_trip_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.h3.copyWith(fontSize: 15),
            ),
            Text(
              'Chặng ${(activeIndex >= 0 ? activeIndex : 0) + 1}/${stops.length}',
              style: AppTypography.caption.copyWith(
                fontSize: 11.5,
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        actions: [
          Semantics(
            button: true,
            excludeSemantics: true,
            label: 'Hỏi Wandy về chặng ${resolveStopDisplayName(activeItem)}',
            child: IconButton(
              key: const Key('on_trip_appbar_wandy_button'),
              icon: const Icon(
                Icons.auto_awesome_outlined,
                color: AppColors.primary,
              ),
              tooltip: 'Hỏi Wandy',
              onPressed: () => _openWandyForStop(
                trip: trip,
                item: activeItem,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveWrapper(
          maxWidth: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Pinned Stop Switcher Chips (always 1-tap reachable on 360dp regardless of scroll depth)
              Container(
                width: double.infinity,
                color: AppColors.surface,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.xs,
                  AppSpacing.md,
                  AppSpacing.sm,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < stops.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Builder(
                          builder: (_) {
                            final pair = stops[i];
                            final st = companionState.stopState(
                              trip.id,
                              pair.item.id,
                            );
                            final isSelected = pair.item.id == activeItem.id;
                            final label =
                                '${i + 1}. ${resolveStopDisplayName(pair.item)}';
                            return ChoiceChip(
                              key: Key('on_trip_stop_chip_${pair.item.id}'),
                              selected: isSelected,
                              avatar: (st?.arrived == true)
                                  ? const Icon(
                                      Icons.check_circle,
                                      size: 16,
                                      color: AppColors.primary,
                                    )
                                  : null,
                              label: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 195),
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              onSelected: (_) => _selectStop(trip, pair),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const Key('on_trip_scroll_view'),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.xl +
                        (isKeyboardOpen
                            ? 16
                            : MediaQuery.paddingOf(context).bottom),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isShowingOfflineCache ||
                          detailState.errorMessage != null)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: AppSpacing.sm),
                          child: AppStateBanner(
                            key: const Key('on_trip_offline_banner'),
                            tone: AppStateBannerTone.warning,
                            compact: true,
                            message:
                                'Đang mất kết nối mạng — vẫn hiển thị lịch trình, địa chỉ xác minh, ghi chú và lời nhắc đã lưu trên thiết bị.',
                            actionLabel: 'Thử lại',
                            onAction: _loadTripAndHydrate,
                          ),
                        ),

                // ─── PRIMARY STOP HERO CARD (Name -> Approved Hours -> Cost -> Address -> 3 Primary Actions BEFORE Sources) ───
                Container(
                  key: Key('on_trip_active_stop_card_${activeItem.id}'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.cardRadius,
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.32),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Trip title + Stop title
                      Text(
                        trip.title,
                        key: const Key('on_trip_card_trip_title'),
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        stopName,
                        key: const Key('on_trip_active_stop_name'),
                        style: AppTypography.h2.copyWith(
                          fontSize: 19,
                          height: 1.25,
                        ),
                      ),
                      if (activeItem.activity.trim().isNotEmpty &&
                          activeItem.activity.trim() != stopName) ...[
                        const SizedBox(height: 2),
                        Text(
                          activeItem.activity.trim(),
                          style: AppTypography.bodyS.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),

                      // 2. Approved Hours + Arrival Status + Quick Change Time
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.schedule_rounded,
                                  size: 15,
                                  color: AppColors.primaryDeep,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    'Giờ đã duyệt: $approvedHours',
                                    key: const Key('on_trip_approved_hours'),
                                    style: AppTypography.label.copyWith(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.primaryDeep,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (stopState?.arrived == true)
                            Container(
                              key: const Key('on_trip_arrived_status_badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: Colors.green.shade600),
                              ),
                              child: Text(
                                'Đã đến lúc ${stopState!.arrivedAtHm ?? ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.green.shade800,
                                ),
                              ),
                            ),
                          TextButton.icon(
                            key: const Key('on_trip_change_hours_button'),
                            onPressed: () => _showChangeStopTimeDialog(
                              trip: trip,
                              day: activeDay,
                              item: activeItem,
                              stopState: stopState,
                            ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.edit_calendar_outlined,
                                size: 15),
                            label: const Text(
                              'Đổi giờ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // 3. Verified Address + GPS Denial Resilience + Missing Coordinates Card (M12 & M13: Address & Chỉ đường in first viewport BEFORE collapsed costs!)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.place_outlined,
                              size: 17,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              verifiedAddr ??
                                  (hasValidCoords
                                      ? 'Tọa độ đã chọn: ${resolvedLat!.toStringAsFixed(5)}, ${resolvedLng!.toStringAsFixed(5)}'
                                      : 'Chưa có địa chỉ xác minh cho chặng này.'),
                              key: const Key('on_trip_verified_address_text'),
                              style: AppTypography.bodyS.copyWith(
                                fontSize: 13,
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (verifiedAddr != null)
                            IconButton(
                              key: const Key('on_trip_copy_address_icon_btn'),
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Sao chép địa chỉ đã xác minh',
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              onPressed: () =>
                                  _copyVerifiedAddress(verifiedAddr),
                            ),
                        ],
                      ),
                      if (isGpsDenied) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const Key('on_trip_gps_denied_address_banner'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.accentCoralContainer
                                .withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Quyền vị trí (GPS) đang bị từ chối — bạn vẫn xem và sao chép đầy đủ địa chỉ đã xác minh.',
                            style: AppTypography.bodyS.copyWith(
                              fontSize: 11.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                      if (isDataMissingOrAmbiguous) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const Key('on_trip_missing_stop_data_card'),
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.amber.shade700),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Chặng này chưa có vị trí để chỉ đường',
                                key: const Key(
                                  'on_trip_missing_stop_data_message',
                                ),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.amber.shade900,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                canEditStopLocation
                                    ? 'Bạn có thể chọn vị trí xác minh cho chặng này${verifiedAddr != null ? " hoặc sao chép địa chỉ bên dưới" : ""} (mã chặng: ${activeItem.id}).'
                                    : 'Tài khoản hiện tại chỉ có quyền xem nên không thể chỉnh vị trí chặng (mã chặng: ${activeItem.id}).',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.amber.shade900,
                                ),
                              ),
                              if (canEditStopLocation ||
                                  verifiedAddr != null) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (canEditStopLocation)
                                      FilledButton.tonalIcon(
                                        key: const Key(
                                          'on_trip_pick_stop_location_button',
                                        ),
                                        onPressed: () =>
                                            _showPickStopLocationSheet(
                                          trip: trip,
                                          day: activeDay,
                                          item: activeItem,
                                        ),
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          backgroundColor:
                                              Colors.amber.shade200,
                                          foregroundColor:
                                              Colors.amber.shade900,
                                        ),
                                        icon: const Icon(
                                          Icons.add_location_alt_outlined,
                                          size: 16,
                                        ),
                                        label: const Text(
                                          'Chọn vị trí cho chặng',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    if (verifiedAddr != null)
                                      OutlinedButton.icon(
                                        key: const Key(
                                          'on_trip_missing_data_copy_address_button',
                                        ),
                                        onPressed: () =>
                                            _copyVerifiedAddress(verifiedAddr),
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        icon: const Icon(
                                          Icons.copy_rounded,
                                          size: 15,
                                        ),
                                        label: const Text(
                                          'Sao chép địa chỉ đã xác minh',
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),

                      // 4. Primary Action: Chỉ đường in first viewport, followed by compact row (Đã đến, An toàn) & Hỏi Wandy
                      Semantics(
                        button: true,
                        excludeSemantics: true,
                        label: directionsBtnLabel,
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            key: const Key('on_trip_primary_directions_button'),
                            onPressed: () => _handleOpenStopDirections(
                              trip: trip,
                              item: activeItem,
                              stopState: stopState,
                              resolvedPlace: resolvedPlace,
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              minimumSize: const Size(0, 46),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.directions, size: 18),
                            label: Text(
                              directionsBtnLabel,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              button: true,
                              excludeSemantics: true,
                              label: (stopState?.arrived == true)
                                  ? 'Đã đến $stopName'
                                  : 'Đánh dấu đã đến $stopName',
                              child: OutlinedButton.icon(
                                key: const Key('on_trip_primary_arrived_button'),
                                onPressed: () async {
                                  final next = await ref
                                      .read(onTripCompanionProvider.notifier)
                                      .toggleArrived(
                                        trip: trip,
                                        day: activeDay,
                                        item: activeItem,
                                      );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context)
                                    ..removeCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        key: const Key(
                                          'on_trip_arrived_snackbar',
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                        content: Text(
                                          next.arrived
                                              ? 'Đã ghi nhận đến "$stopName" lúc ${next.arrivedAtHm}'
                                              : 'Đã bỏ đánh dấu Đã đến cho "$stopName"',
                                        ),
                                      ),
                                    );
                                },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  side: BorderSide(
                                    color: (stopState?.arrived == true)
                                        ? Colors.green.shade700
                                        : AppColors.primary,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                icon: Icon(
                                  (stopState?.arrived == true)
                                      ? Icons.check_circle
                                      : Icons.check_circle_outline,
                                  size: 18,
                                  color: (stopState?.arrived == true)
                                      ? Colors.green.shade700
                                      : AppColors.primary,
                                ),
                                label: Text(
                                  (stopState?.arrived == true)
                                      ? 'Đã đến ✓'
                                      : 'Đã đến',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: (stopState?.arrived == true)
                                        ? Colors.green.shade800
                                        : AppColors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Semantics(
                              button: true,
                              excludeSemantics: true,
                              label: 'Mở hỗ trợ An toàn và SOS',
                              child: OutlinedButton.icon(
                                key: const Key('on_trip_primary_safety_button'),
                                onPressed: () {
                                  final returnRoute =
                                      '/trips/${trip.id}/on-trip?itemId=${Uri.encodeComponent(activeItem.id)}';
                                  context.push(
                                    '/safety-sos?returnTo=${Uri.encodeComponent(returnRoute)}',
                                  );
                                },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  side: BorderSide(
                                    color:
                                        AppColors.error.withValues(alpha: 0.7),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.shield_outlined,
                                  size: 18,
                                  color: AppColors.error,
                                ),
                                label: const Text(
                                  'An toàn',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.error,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: Semantics(
                          button: true,
                          excludeSemantics: true,
                          label: 'Hỏi Wandy về chặng $stopName',
                          child: FilledButton.tonalIcon(
                            key: const Key('on_trip_ask_wandy_button'),
                            onPressed: () => _openWandyForStop(
                              trip: trip,
                              item: activeItem,
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              backgroundColor: AppColors.primaryContainer
                                  .withValues(alpha: 0.7),
                              foregroundColor: AppColors.primary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.35),
                                ),
                              ),
                            ),
                            icon: const Icon(
                              Icons.auto_awesome_rounded,
                              size: 17,
                            ),
                            label: const Text(
                              'Hỏi Wandy (nhắc lịch · ghi chú · chỉ đường)',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),

                      // 5. Collapsible Cost Summary (M12: collapsed by default so it never covers primary actions and keeps Notes & Reminders immediately visible below!)
                      Container(
                        key: const Key('on_trip_cost_summary_box'),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppColors.warmBackground,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.softBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            InkWell(
                              key: const Key('on_trip_toggle_costs_button'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: stops.length > 1
                                  ? () => setState(
                                        () => _showExpandedCosts =
                                            !_showExpandedCosts,
                                      )
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      activeItem.estimatedCost != null &&
                                              activeItem.effectiveCostStatus ==
                                                  'VERIFIED'
                                          ? Icons.verified_outlined
                                          : Icons.info_outline,
                                      size: 15,
                                      color: activeItem.estimatedCost != null &&
                                              activeItem.effectiveCostStatus ==
                                                  'VERIFIED'
                                          ? AppColors.primary
                                          : AppColors.warning,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        formatOnTripStopCostLine(
                                          activeItem,
                                          currency: trip.currency,
                                        ),
                                        key: _showExpandedCosts
                                            ? null
                                            : Key(
                                                'on_trip_stop_cost_${activeItem.id}',
                                              ),
                                        style: AppTypography.bodyS.copyWith(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color:
                                              activeItem.estimatedCost == null
                                                  ? Colors.orange.shade900
                                                  : AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (stops.length > 1) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        _showExpandedCosts
                                            ? 'Thu gọn'
                                            : 'Cả chuyến (${stops.length})',
                                        style: AppTypography.caption.copyWith(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                      Icon(
                                        _showExpandedCosts
                                            ? Icons.expand_less
                                            : Icons.expand_more,
                                        size: 17,
                                        color: AppColors.primary,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            if (_showExpandedCosts) ...[
                              const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final pair in stops)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Icon(
                                              pair.item.estimatedCost != null &&
                                                      pair.item
                                                              .effectiveCostStatus ==
                                                          'VERIFIED'
                                                  ? Icons.verified_outlined
                                                  : Icons.info_outline,
                                              size: 15,
                                              color: pair.item.estimatedCost !=
                                                          null &&
                                                      pair.item
                                                              .effectiveCostStatus ==
                                                          'VERIFIED'
                                                  ? AppColors.primary
                                                  : AppColors.warning,
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                formatOnTripStopCostLine(
                                                  pair.item,
                                                  currency: trip.currency,
                                                ),
                                                key: Key(
                                                  'on_trip_stop_cost_${pair.item.id}',
                                                ),
                                                style: AppTypography.bodyS
                                                    .copyWith(
                                                  fontSize: 12,
                                                  fontWeight: pair.item.id ==
                                                          activeItem.id
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: pair.item
                                                              .estimatedCost ==
                                                          null
                                                      ? Colors.orange.shade900
                                                      : AppColors.textPrimary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.sm),

                // ─── NOTES & REMINDERS CARD (Mục 5) ───
                Container(
                  key: const Key('on_trip_notes_and_reminder_card'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.cardRadius,
                    border: Border.all(color: AppColors.softBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ghi chú & Nhắc lịch chặng này',
                        style: AppTypography.h3.copyWith(fontSize: 15.5),
                      ),
                      const SizedBox(height: 8),
                      AppTextField(
                        key: const Key('on_trip_stop_note_input'),
                        controller: _noteController,
                        maxLines: 2,
                        labelText: 'Ghi chú cá nhân cho $stopName',
                        hintText: 'VD: Mang thẻ sinh viên, gửi xe cổng Trần Phú...',
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          key: const Key('on_trip_save_note_button'),
                          onPressed: () async {
                            FocusScope.of(context).unfocus();
                            await ref
                                .read(onTripCompanionProvider.notifier)
                                .saveStopNote(
                                  trip: trip,
                                  day: activeDay,
                                  item: activeItem,
                                  note: _noteController.text,
                                );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                              ..removeCurrentSnackBar()
                              ..showSnackBar(
                                const SnackBar(
                                  key: Key('on_trip_note_saved_snackbar'),
                                  behavior: SnackBarBehavior.floating,
                                  content: Text('Đã lưu ghi chú cho chặng này'),
                                ),
                              );
                          },
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.save_outlined, size: 16),
                          label: const Text('Lưu ghi chú'),
                        ),
                      ),
                      const Divider(height: 20),
                      Text(
                        'Nhắc trước giờ xuất phát',
                        style: AppTypography.label.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final mins in _leadMinutePresets)
                            ChoiceChip(
                              key: Key('on_trip_lead_chip_$mins'),
                              label: Text('Trước $mins phút'),
                              selected: _selectedLeadMinutes == mins,
                              onSelected: (_) {
                                setState(() => _selectedLeadMinutes = mins);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (effectiveStart != null && previewReminderHm != null)
                        Text(
                          'Chặng lúc $effectiveStart · Nhắc lúc $previewReminderHm (trước $_selectedLeadMinutes phút)',
                          key: const Key('on_trip_computed_reminder_preview'),
                          style: AppTypography.bodyS.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryDeep,
                          ),
                        )
                      else
                        Text(
                          'Chặng chưa có giờ bắt đầu. Hãy bấm "Đổi giờ" để đặt giờ chặng trước khi hẹn nhắc.',
                          style: AppTypography.bodyS.copyWith(
                            color: AppColors.warning,
                          ),
                        ),
                      if (stopState != null && stopState.hasActiveReminder) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const Key('on_trip_active_reminder_banner'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            stopState.reminderStatus ==
                                    StopReminderStatus.snoozed
                                ? 'Đang hoãn (+${stopState.snoozedMinutes ?? 10} phút) · Sẽ nhắc lại lúc ${stopState.reminderHmLabel}'
                                : 'Đã bật nhắc lịch lúc ${stopState.reminderHmLabel} (trước ${stopState.leadMinutes} phút)',
                            key: const Key('on_trip_active_reminder_status_text'),
                            style: AppTypography.bodyS.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDeep,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const Key('on_trip_schedule_reminder_button'),
                            onPressed: effectiveStart == null
                                ? null
                                : () async {
                                    final noteDraft =
                                        _noteController.text.trim() !=
                                                (stopState?.customNote ?? '')
                                            ? _noteController.text
                                            : null;
                                    final scheduled = await ref
                                        .read(onTripCompanionProvider.notifier)
                                        .scheduleOrUpdateReminder(
                                          trip: trip,
                                          day: activeDay,
                                          item: activeItem,
                                          leadMinutes: _selectedLeadMinutes,
                                          noteOverride: noteDraft,
                                        );
                                    if (!context.mounted) return;
                                    if (scheduled == null) {
                                      ScaffoldMessenger.of(context)
                                        ..removeCurrentSnackBar()
                                        ..showSnackBar(
                                          const SnackBar(
                                            key: Key(
                                              'on_trip_reminder_expired_snackbar',
                                            ),
                                            behavior: SnackBarBehavior.floating,
                                            content: Text(
                                              'Giờ nhắc đã qua hoặc chưa hợp lệ. Hãy bấm Đổi giờ sang khung giờ sắp tới.',
                                            ),
                                          ),
                                        );
                                      return;
                                    }
                                    ScaffoldMessenger.of(context)
                                      ..removeCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          key: const Key(
                                            'on_trip_reminder_scheduled_snackbar',
                                          ),
                                          behavior: SnackBarBehavior.floating,
                                          content: Text(
                                            'Đã đặt nhắc lúc ${scheduled.reminderHmLabel} cho "$stopName"',
                                          ),
                                        ),
                                      );
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              minimumSize: const Size(0, 42),
                            ),
                            icon: const Icon(
                              Icons.notifications_active_outlined,
                              size: 17,
                            ),
                            label: Text(
                              (stopState?.hasActiveReminder == true)
                                  ? 'Cập nhật lời nhắc'
                                  : 'Bật nhắc lịch',
                            ),
                          ),
                          if (stopState?.hasActiveReminder == true) ...[
                            OutlinedButton.icon(
                              key: const Key('on_trip_snooze_reminder_button'),
                              onPressed: () async {
                                final snoozed = await ref
                                    .read(onTripCompanionProvider.notifier)
                                    .snoozeReminder(
                                      trip: trip,
                                      day: activeDay,
                                      item: activeItem,
                                      snoozeMinutes: 10,
                                    );
                                if (!context.mounted || snoozed == null) return;
                                ScaffoldMessenger.of(context)
                                  ..removeCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      key: const Key(
                                        'on_trip_reminder_snoozed_snackbar',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                      content: Text(
                                        'Đã hoãn lời nhắc thêm 10 phút (hẹn lại ${snoozed.reminderHmLabel})',
                                      ),
                                    ),
                                  );
                              },
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              icon: const Icon(Icons.snooze_rounded, size: 17),
                              label: const Text('Hoãn 10 phút'),
                            ),
                            if (widget.debugShowTest5sButtonOverride ??
                                kDebugMode)
                              OutlinedButton.icon(
                                key: const Key('on_trip_fire_5s_reminder_button'),
                                onPressed: () async {
                                  await ref
                                      .read(onTripCompanionProvider.notifier)
                                      .scheduleOrUpdateReminder(
                                        trip: trip,
                                        day: activeDay,
                                        item: activeItem,
                                        leadMinutes: _selectedLeadMinutes,
                                        fireAfterDurationOverride:
                                            const Duration(seconds: 5),
                                      );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context)
                                    ..removeCurrentSnackBar()
                                    ..showSnackBar(
                                      const SnackBar(
                                        key: Key(
                                          'on_trip_reminder_test5s_snackbar',
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                        content: Text(
                                          'Đã hẹn thông báo kiểm thử sau 5 giây',
                                        ),
                                      ),
                                    );
                                },
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                ),
                                icon: const Icon(
                                  Icons.timer_outlined,
                                  size: 17,
                                ),
                                label: const Text('Thử thông báo (5s)'),
                              ),
                            TextButton.icon(
                              key: const Key('on_trip_cancel_reminder_button'),
                              onPressed: () async {
                                await ref
                                    .read(onTripCompanionProvider.notifier)
                                    .cancelReminder(
                                      tripId: trip.id,
                                      itemId: activeItem.id,
                                    );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context)
                                  ..removeCurrentSnackBar()
                                  ..showSnackBar(
                                    const SnackBar(
                                      key: Key(
                                        'on_trip_reminder_cancelled_snackbar',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                      content: Text('Đã hủy nhắc lịch chặng này'),
                                    ),
                                  );
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.error,
                                minimumSize: const Size(0, 42),
                              ),
                              icon: const Icon(
                                Icons.notifications_off_outlined,
                                size: 17,
                              ),
                              label: const Text('Hủy nhắc'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.md),

                // ─── SECONDARY SOURCES & IDENTIFIERS FOOTER (strictly AFTER Stop Name, Hours & Primary Actions per Mục 6) ───
                Container(
                  key: const Key('on_trip_sources_and_ids_section'),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.mdRadius,
                    border: Border.all(color: AppColors.softBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        key: const Key('on_trip_toggle_sources_button'),
                        borderRadius: AppRadius.mdRadius,
                        onTap: () => setState(
                          () => _showSourcesAndIds = !_showSourcesAndIds,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.verified_user_outlined,
                                size: 16,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Nguồn dữ liệu & Mã định danh chặng',
                                  style: AppTypography.label.copyWith(
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Icon(
                                _showSourcesAndIds
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 18,
                                color: AppColors.textSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showSourcesAndIds)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(height: 12),
                              if (_extractCleanSavedOrigin(activeItem) != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    'Nguồn giá xác minh: ${_extractCleanSavedOrigin(activeItem)!}',
                                    style: AppTypography.caption.copyWith(
                                      color: AppColors.primaryDeep,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              if (resolvedPlace?.source != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    'Nguồn tọa độ/địa chỉ: ${resolvedPlace!.source!.name}',
                                    style: AppTypography.caption,
                                  ),
                                ),
                              if (resolvedPlace?.imageAttributionLine != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    resolvedPlace!.imageAttributionLine!,
                                    style: AppTypography.caption,
                                  ),
                                ),
                              SelectableText(
                                'Mã chuyến (tripId): ${trip.id}\n'
                                'Mã chặng (itemId): ${activeItem.id}\n'
                                'Mã địa điểm (placeId): ${pid.isEmpty ? "chưa gắn" : pid}',
                                key: const Key('on_trip_exact_ids_text'),
                                style: AppTypography.caption.copyWith(
                                  fontSize: 11,
                                  color: AppColors.textTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StopLocationPickerSheet extends ConsumerStatefulWidget {
  final String stopName;
  final List<PlaceModel> initialSeedPlaces;
  final LatLng initialMapCenter;

  const _StopLocationPickerSheet({
    required this.stopName,
    required this.initialSeedPlaces,
    required this.initialMapCenter,
  });

  @override
  ConsumerState<_StopLocationPickerSheet> createState() =>
      _StopLocationPickerSheetState();
}

class _StopLocationPickerSheetState
    extends ConsumerState<_StopLocationPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late LatLng _pickedPoint;
  bool _mapMode = false;
  bool _isLoading = false;
  List<PlaceModel> _places = const [];
  late final CachedOfflineTileProvider _tileProvider;

  @override
  void initState() {
    super.initState();
    _pickedPoint = widget.initialMapCenter;
    _places = widget.initialSeedPlaces;
    _tileProvider = CachedOfflineTileProvider(
      store: ref.read(offlineTileStoreProvider),
      dio: ref.read(offlineTileDioProvider),
      isOfflineOnly: () => false,
    );
    Future.microtask(() => _searchPlaces(''));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchPlaces(String query) async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final fetched = await ref.read(placeRepositoryProvider).getPlaces(
            search: query.trim().isEmpty ? null : query.trim(),
            limit: 20,
          );
      final withCoords = fetched.where((p) => p.hasCoordinates).toList();
      if (mounted && withCoords.isNotEmpty) {
        setState(() => _places = withCoords);
      }
    } catch (_) {
      // Offline or stubbed repository: keep initialSeedPlaces and allow map pin picking.
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom +
        MediaQuery.paddingOf(context).bottom;
    return Padding(
      key: const Key('on_trip_location_picker_sheet'),
      padding: EdgeInsets.fromLTRB(16, 14, 16, 16 + bottomInset),
      child: SizedBox(
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Chọn vị trí cho "${widget.stopName}"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.h3.copyWith(fontSize: 16),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('on_trip_picker_tab_places'),
                  label: const Text('Địa điểm xác minh'),
                  selected: !_mapMode,
                  onSelected: (_) => setState(() => _mapMode = false),
                ),
                ChoiceChip(
                  key: const Key('on_trip_picker_tab_map'),
                  label: const Text('Chạm chọn trên bản đồ'),
                  selected: _mapMode,
                  onSelected: (_) => setState(() => _mapMode = true),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (!_mapMode) ...[
              TextField(
                key: const Key('on_trip_picker_search_input'),
                controller: _searchCtrl,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Tìm tên địa điểm xác minh...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onSubmitted: _searchPlaces,
              ),
              const SizedBox(height: 8),
              if (_isLoading)
                const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: _places.isEmpty
                    ? Center(
                        child: Text(
                          'Chưa tải được danh sách địa điểm — hãy chuyển sang tab "Chạm chọn trên bản đồ".',
                          textAlign: TextAlign.center,
                          style: AppTypography.bodyS.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _places.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, index) {
                          final place = _places[index];
                          return ListTile(
                            key: Key('on_trip_picker_place_${place.id}'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(
                              Icons.place_outlined,
                              color: AppColors.primary,
                            ),
                            title: Text(
                              place.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              place.address ??
                                  '${place.latitude!.toStringAsFixed(5)}, ${place.longitude!.toStringAsFixed(5)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onTap: () {
                              Navigator.of(context).pop((
                                placeId: place.id,
                                placeName: null,
                                address: place.address,
                                latitude: place.latitude!,
                                longitude: place.longitude!,
                                place: place,
                              ));
                            },
                          );
                        },
                      ),
              ),
            ] else ...[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: FlutterMap(
                    key: const Key('on_trip_picker_flutter_map'),
                    options: MapOptions(
                      initialCenter: _pickedPoint,
                      initialZoom: 15.0,
                      onTap: (_, latLng) {
                        setState(() => _pickedPoint = latLng);
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: OfflineTileDownloader.primaryUrlTemplate,
                        fallbackUrl: OfflineTileDownloader.fallbackUrlTemplate,
                        subdomains: OfflineTileDownloader.subdomains,
                        userAgentPackageName: 'com.wanderai.mobile',
                        tileProvider: _tileProvider,
                        errorImage: MemoryImage(TileProvider.transparentImage),
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: _pickedPoint,
                            width: 44,
                            height: 44,
                            child: const Icon(
                              Icons.location_on,
                              size: 40,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tọa độ ghim: ${_pickedPoint.latitude.toStringAsFixed(5)}, ${_pickedPoint.longitude.toStringAsFixed(5)}',
                style: AppTypography.caption.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('on_trip_confirm_picked_map_location_button'),
                  onPressed: () {
                    Navigator.of(context).pop((
                      placeId: null,
                      placeName: null,
                      address: null,
                      latitude: _pickedPoint.latitude,
                      longitude: _pickedPoint.longitude,
                      place: null,
                    ));
                  },
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Lưu vị trí đã chọn'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
