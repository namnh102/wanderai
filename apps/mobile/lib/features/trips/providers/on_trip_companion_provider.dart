import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../auth/providers/auth_provider.dart';
import '../../map/data/place_model.dart';
import '../data/on_trip_companion_models.dart';
import '../data/trip_models.dart';
import '../data/trip_reminder_platform_service.dart';
import 'trip_provider.dart';

class OnTripCompanionState {
  final String ownerUserId;
  /// Keyed by `"$tripId|$itemId"`.
  final Map<String, OnTripStopState> stopsByKey;
  /// Persists the active stop (`itemId`) per `tripId` so returning from Map,
  /// external navigation, Safety, or app restart restores the exact stop.
  final Map<String, String> activeStopIdByTrip;
  /// Offline-ready cached PlaceModel metadata keyed by `placeId`.
  final Map<String, PlaceModel> cachedPlacesById;
  /// Offline-ready cached Trip JSON keyed by `tripId`.
  final Map<String, Map<String, dynamic>> cachedTripsJsonById;
  /// Diagnostic registry of stops with missing `placeId` or ambiguous/missing
  /// coordinates to report to `Ô giữa`.
  final List<StopDataIssue> stopDataIssues;
  final bool loadedFromDisk;

  const OnTripCompanionState({
    this.ownerUserId = '',
    this.stopsByKey = const {},
    this.activeStopIdByTrip = const {},
    this.cachedPlacesById = const {},
    this.cachedTripsJsonById = const {},
    this.stopDataIssues = const [],
    this.loadedFromDisk = false,
  });

  static String stopKey(String tripId, String itemId) => '$tripId|$itemId';

  OnTripStopState? stopState(String tripId, String itemId) =>
      stopsByKey[stopKey(tripId, itemId)];

  String? activeStopId(String tripId) => activeStopIdByTrip[tripId];

  OnTripCompanionState copyWith({
    String? ownerUserId,
    Map<String, OnTripStopState>? stopsByKey,
    Map<String, String>? activeStopIdByTrip,
    Map<String, PlaceModel>? cachedPlacesById,
    Map<String, Map<String, dynamic>>? cachedTripsJsonById,
    List<StopDataIssue>? stopDataIssues,
    bool? loadedFromDisk,
  }) {
    return OnTripCompanionState(
      ownerUserId: ownerUserId ?? this.ownerUserId,
      stopsByKey: stopsByKey ?? this.stopsByKey,
      activeStopIdByTrip: activeStopIdByTrip ?? this.activeStopIdByTrip,
      cachedPlacesById: cachedPlacesById ?? this.cachedPlacesById,
      cachedTripsJsonById: cachedTripsJsonById ?? this.cachedTripsJsonById,
      stopDataIssues: stopDataIssues ?? this.stopDataIssues,
      loadedFromDisk: loadedFromDisk ?? this.loadedFromDisk,
    );
  }
}

class OnTripCompanionNotifier extends StateNotifier<OnTripCompanionState> {
  final TripReminderPlatformService _reminderService;
  final String _ownerUserId;
  Future<void>? _loadFuture;

  OnTripCompanionNotifier({
    required TripReminderPlatformService reminderService,
    required String ownerUserId,
  })  : _reminderService = reminderService,
        _ownerUserId = ownerUserId,
        super(OnTripCompanionState(ownerUserId: ownerUserId)) {
    if (_ownerUserId.isNotEmpty) {
      unawaited(_reminderService.syncActiveOwner(_ownerUserId));
      _loadFuture = _hydrateFromPrefs();
    } else {
      state = state.copyWith(loadedFromDisk: true);
    }
  }

  static String prefsKeyForOwner(String ownerUserId) =>
      'gomate_on_trip_companion_v1_$ownerUserId';

  String get _prefsStorageKey => prefsKeyForOwner(_ownerUserId);

  /// Cancels every pending OS alarm AND removes every already-posted reminder
  /// notification in the Android notification shade for [ownerUserId] on logout,
  /// even if `OnTripScreen` was not opened in the current app launch.
  static Future<void> purgeOwnerRemindersOnLogout({
    required String ownerUserId,
    required TripReminderPlatformService reminderService,
    Iterable<int> additionalNotificationIds = const [],
  }) async {
    final cleanOwner = ownerUserId.trim();
    final collectedIds = <int>{
      for (final id in additionalNotificationIds)
        if (id != 0) id,
    };

    if (cleanOwner.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final storageKey = prefsKeyForOwner(cleanOwner);
        final raw = prefs.getString(storageKey);
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          final rawStops = decoded['stops'];
          if (rawStops is Map<String, dynamic>) {
            var mutated = false;
            final updatedStops = <String, dynamic>{};
            rawStops.forEach((k, v) {
              if (v is Map<String, dynamic>) {
                final st = OnTripStopState.fromJson(v);
                if (st.notificationId != 0) {
                  collectedIds.add(st.notificationId);
                }
                if (st.hasActiveReminder) {
                  mutated = true;
                  updatedStops[k] = st
                      .copyWith(
                        reminderStatus: StopReminderStatus.cancelled,
                        clearReminderHm: true,
                        clearTriggerAt: true,
                        clearSnoozed: true,
                      )
                      .toJson();
                } else {
                  updatedStops[k] = v;
                }
              }
            });
            if (mutated) {
              decoded['stops'] = updatedStops;
              await prefs.setString(storageKey, jsonEncode(decoded));
            }
          }
        }
      } catch (_) {
        // Safe fallback in isolated tests without SharedPreferences mock.
      }
    }

    await reminderService.clearRemindersForOwner(
      cleanOwner,
      knownNotificationIds: collectedIds.toList(),
    );
  }

  Future<void> ensureHydrated() async {
    if (_loadFuture != null) {
      await _loadFuture;
    }
  }

  Future<void> _hydrateFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsStorageKey);
      if (!mounted) return;
      if (raw == null || raw.trim().isEmpty) {
        state = state.copyWith(loadedFromDisk: true);
        return;
      }
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rawStops = decoded['stops'] as Map<String, dynamic>? ?? const {};
      final parsedStops = <String, OnTripStopState>{};
      rawStops.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          final st = OnTripStopState.fromJson(v);
          if (st.ownerUserId == _ownerUserId) {
            parsedStops[k] = st;
          }
        }
      });

      final rawActive =
          decoded['activeStopIdByTrip'] as Map<String, dynamic>? ?? const {};
      final parsedActive = <String, String>{
        for (final e in rawActive.entries)
          if (e.value is String && (e.value as String).isNotEmpty)
            e.key: e.value as String,
      };

      final rawPlaces =
          decoded['cachedPlaces'] as Map<String, dynamic>? ?? const {};
      final parsedPlaces = <String, PlaceModel>{};
      rawPlaces.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          try {
            parsedPlaces[k] = PlaceModel.fromJson(v);
          } catch (_) {}
        }
      });

      final rawTrips =
          decoded['cachedTrips'] as Map<String, dynamic>? ?? const {};
      final parsedTrips = <String, Map<String, dynamic>>{};
      rawTrips.forEach((k, v) {
        if (v is Map<String, dynamic>) {
          parsedTrips[k] = v;
        }
      });

      final rawIssues = decoded['stopDataIssues'] as List<dynamic>? ?? const [];
      final parsedIssues = rawIssues
          .whereType<Map<String, dynamic>>()
          .map(StopDataIssue.fromJson)
          .toList();

      state = state.copyWith(
        stopsByKey: parsedStops,
        activeStopIdByTrip: parsedActive,
        cachedPlacesById: parsedPlaces,
        cachedTripsJsonById: parsedTrips,
        stopDataIssues: parsedIssues,
        loadedFromDisk: true,
      );
    } catch (_) {
      if (mounted) {
        state = state.copyWith(loadedFromDisk: true);
      }
    }
  }

  Future<void> _persistToPrefs() async {
    if (_ownerUserId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode({
        'stops': {
          for (final e in state.stopsByKey.entries) e.key: e.value.toJson(),
        },
        'activeStopIdByTrip': state.activeStopIdByTrip,
        'cachedPlaces': {
          for (final e in state.cachedPlacesById.entries)
            e.key: e.value.toJson(),
        },
        'cachedTrips': state.cachedTripsJsonById,
        'stopDataIssues': state.stopDataIssues.map((e) => e.toJson()).toList(),
      });
      await prefs.setString(_prefsStorageKey, payload);
    } catch (_) {
      // Safe fallback in isolated unit tests without SharedPreferences mock.
    }
  }

  void resetForSessionSwitch() {
    final ids = state.stopsByKey.values
        .map((e) => e.notificationId)
        .where((id) => id != 0)
        .toList();
    if (_ownerUserId.isNotEmpty || ids.isNotEmpty) {
      unawaited(
        purgeOwnerRemindersOnLogout(
          ownerUserId: _ownerUserId,
          reminderService: _reminderService,
          additionalNotificationIds: ids,
        ),
      );
    }
    state = const OnTripCompanionState(loadedFromDisk: true);
  }

  OnTripStopState _ensureStopEntry({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
  }) {
    final key = OnTripCompanionState.stopKey(trip.id, item.id);
    final existing = state.stopsByKey[key];
    if (existing != null) {
      return existing.copyWith(
        dayNumber: day.dayNumber,
        orderIndex: item.orderIndex,
        placeId: item.placeId,
        tripTitle: trip.title,
        stopTitle: resolveStopDisplayName(item),
      );
    }
    return OnTripStopState(
      ownerUserId: _ownerUserId,
      tripId: trip.id,
      itemId: item.id,
      dayNumber: day.dayNumber,
      orderIndex: item.orderIndex,
      placeId: item.placeId,
      tripTitle: trip.title,
      stopTitle: resolveStopDisplayName(item),
      notificationId: deterministicReminderNotificationId(
        ownerUserId: _ownerUserId,
        tripId: trip.id,
        itemId: item.id,
      ),
    );
  }

  Future<void> selectActiveStop(String tripId, String itemId) async {
    if (tripId.isEmpty || itemId.isEmpty) return;
    if (state.activeStopIdByTrip[tripId] == itemId) return;
    state = state.copyWith(
      activeStopIdByTrip: {
        ...state.activeStopIdByTrip,
        tripId: itemId,
      },
    );
    await _persistToPrefs();
  }

  Future<void> cacheResolvedPlace(PlaceModel place) async {
    state = state.copyWith(
      cachedPlacesById: {
        ...state.cachedPlacesById,
        place.id: place,
      },
    );
    await _persistToPrefs();
  }

  PlaceModel? getCachedPlace(String? placeId) {
    if (placeId == null || placeId.trim().isEmpty) return null;
    return state.cachedPlacesById[placeId.trim()];
  }

  Future<void> cacheTripSnapshot(TripModel trip) async {
    final serialized = _serializeTripForOfflineCache(trip);
    state = state.copyWith(
      cachedTripsJsonById: {
        ...state.cachedTripsJsonById,
        trip.id: serialized,
      },
    );
    await _persistToPrefs();
  }

  TripModel? getCachedTrip(String tripId) {
    final raw = state.cachedTripsJsonById[tripId];
    if (raw == null) return null;
    try {
      return TripModel.fromJson(raw);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _serializeTripForOfflineCache(TripModel trip) {
    return {
      'id': trip.id,
      'userId': trip.userId,
      'title': trip.title,
      'description': trip.description,
      'destinationId': trip.destinationId,
      if (trip.destinationName != null)
        'destination': {'name': trip.destinationName},
      'startDate': trip.startDate?.toIso8601String(),
      'endDate': trip.endDate?.toIso8601String(),
      'totalBudget': trip.totalBudget,
      'currency': trip.currency,
      'travelStyle': trip.travelStyle,
      'interests': trip.interests,
      'status': trip.status,
      'costSummaryText': trip.costSummaryText,
      'itineraries': trip.itineraries
          .map(
            (d) => {
              'id': d.id,
              'tripId': d.tripId,
              'dayNumber': d.dayNumber,
              'date': d.date?.toIso8601String(),
              'title': d.title,
              'items': d.items
                  .map(
                    (it) => {
                      'id': it.id,
                      'itineraryId': it.itineraryId,
                      'placeId': it.placeId,
                      'orderIndex': it.orderIndex,
                      'startTime': it.startTime,
                      'endTime': it.endTime,
                      'activity': it.activity,
                      'notes': it.notes,
                      'estimatedCost': it.estimatedCost,
                      'costStatus': it.costStatus,
                      'costBadgeVi': it.costBadgeVi,
                      'isVerifiedFree': it.isVerifiedFree,
                      'costSourceVerified': it.costSourceVerified,
                      'transportMode': it.transportMode,
                      if (it.placeName != null ||
                          it.placeAddress != null ||
                          it.placeLatitude != null)
                        'place': {
                          'id': it.placeId,
                          'name': it.placeName,
                          'address': it.placeAddress,
                          'latitude': it.placeLatitude,
                          'longitude': it.placeLongitude,
                        },
                    },
                  )
                  .toList(),
            },
          )
          .toList(),
    };
  }

  Future<void> recordStopDataIssue({
    required String tripId,
    required String itemId,
    String? placeId,
    required String stopName,
    required String issueCode,
    String? verifiedAddress,
  }) async {
    final alreadyRecorded = state.stopDataIssues.any(
      (e) =>
          e.tripId == tripId &&
          e.itemId == itemId &&
          e.issueCode == issueCode,
    );
    debugPrint(
      '[GoMate][StopDataGap] tripId=$tripId itemId=$itemId '
      'placeId=${placeId ?? "-"} issue=$issueCode stop="$stopName"',
    );
    if (alreadyRecorded) return;
    final issue = StopDataIssue(
      tripId: tripId,
      itemId: itemId,
      placeId: placeId,
      stopName: stopName,
      issueCode: issueCode,
      verifiedAddress: verifiedAddress,
      detectedAtIso: DateTime.now().toIso8601String(),
    );
    state = state.copyWith(
      stopDataIssues: [...state.stopDataIssues, issue],
    );
    await _persistToPrefs();
  }

  Future<OnTripStopState> toggleArrived({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    DateTime? now,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final clock = now ?? DateTime.now();
    final nextArrived = !base.arrived;
    final updated = nextArrived
        ? base.copyWith(
            arrived: true,
            arrivedAtHm: formatHmDigits(clock.hour, clock.minute),
          )
        : base.copyWith(arrived: false, clearArrivedAt: true);
    final key = OnTripCompanionState.stopKey(trip.id, item.id);
    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );
    await _persistToPrefs();
    return updated;
  }

  Future<OnTripStopState> saveStopNote({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    required String note,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final trimmed = note.trim();
    final updated = trimmed.isEmpty
        ? base.copyWith(clearCustomNote: true)
        : base.copyWith(customNote: trimmed);
    final key = OnTripCompanionState.stopKey(trip.id, item.id);
    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );

    if (updated.hasActiveReminder && updated.triggerAtEpochMs != null) {
      await _reminderService.scheduleReminder(
        ScheduledPlatformReminderRecord(
          notificationId: updated.notificationId,
          reminderKey: key,
          ownerUserId: _ownerUserId,
          tripId: trip.id,
          itemId: item.id,
          tripTitle: trip.title,
          stopTitle: updated.stopTitle,
          scheduledTimeLabel:
              updated.overrideStartTime ?? item.startTime ?? updated.reminderHmLabel ?? '',
          note: updated.customNote ?? '',
          triggerAtEpochMs: updated.triggerAtEpochMs!,
        ),
      );
    }

    await _persistToPrefs();
    return updated;
  }

  /// Updates the stop's start/end hours and automatically recalculates &
  /// reschedules any active reminder for that stop.
  Future<OnTripStopState> updateStopTime({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    required String newStartTime,
    String? newEndTime,
    DateTime? now,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final parsedStart = parseHmTime(newStartTime);
    if (parsedStart == null) return base;
    final normalizedStart = formatHmDigits(parsedStart.hour, parsedStart.minute);
    final parsedEnd = parseHmTime(newEndTime);
    final normalizedEnd = parsedEnd != null
        ? formatHmDigits(parsedEnd.hour, parsedEnd.minute)
        : (newEndTime?.trim().isEmpty == true ? null : base.overrideEndTime ?? item.endTime);

    var updated = base.copyWith(
      overrideStartTime: normalizedStart,
      overrideEndTime: normalizedEnd,
    );
    final key = OnTripCompanionState.stopKey(trip.id, item.id);

    if (updated.hasActiveReminder) {
      final clockNow = now ?? DateTime.now();
      final hm = computeReminderHmLabel(normalizedStart, updated.leadMinutes);
      final triggerDt = computeReminderTriggerDateTime(
        startTimeHm: normalizedStart,
        leadMinutes: updated.leadMinutes,
        referenceDay: day.date ?? trip.startDate,
        now: clockNow,
      );
      if (hm != null && triggerDt != null && triggerDt.isAfter(clockNow)) {
        final effectiveEpochMs = triggerDt.millisecondsSinceEpoch;
        updated = updated.copyWith(
          reminderStatus: StopReminderStatus.scheduled,
          reminderHmLabel: hm,
          triggerAtEpochMs: effectiveEpochMs,
          clearSnoozed: true,
        );
        await _reminderService.scheduleReminder(
          ScheduledPlatformReminderRecord(
            notificationId: updated.notificationId,
            reminderKey: key,
            ownerUserId: _ownerUserId,
            tripId: trip.id,
            itemId: item.id,
            tripTitle: trip.title,
            stopTitle: updated.stopTitle,
            scheduledTimeLabel: normalizedStart,
            note: updated.customNote ?? '',
            triggerAtEpochMs: effectiveEpochMs,
          ),
        );
      } else {
        // New reminder time has already passed (or is invalid): cancel the old
        // pending OS alarm instead of scheduling a surprise 5-second fallback!
        await _reminderService.cancelReminder(updated.notificationId);
        updated = updated.copyWith(
          reminderStatus: StopReminderStatus.cancelled,
          clearReminderHm: true,
          clearTriggerAt: true,
          clearSnoozed: true,
        );
      }
    }

    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );
    await _persistToPrefs();
    return updated;
  }

  /// Assigns or updates verified coordinates / place metadata for an itinerary
  /// stop that originally lacked a location (M13).
  Future<OnTripStopState> assignStopLocation({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    String? placeId,
    String? placeName,
    String? address,
    required double latitude,
    required double longitude,
    PlaceModel? resolvedPlace,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final cleanPid = placeId?.trim();
    final cleanName = placeName?.trim();
    final cleanAddr = address?.trim();
    final updated = base.copyWith(
      placeId:
          (cleanPid != null && cleanPid.isNotEmpty) ? cleanPid : base.placeId,
      overridePlaceId:
          (cleanPid != null && cleanPid.isNotEmpty) ? cleanPid : null,
      overridePlaceName:
          (cleanName != null && cleanName.isNotEmpty) ? cleanName : null,
      overrideAddress:
          (cleanAddr != null && cleanAddr.isNotEmpty) ? cleanAddr : null,
      overrideLatitude: latitude,
      overrideLongitude: longitude,
    );
    final key = OnTripCompanionState.stopKey(trip.id, item.id);
    final nextPlaces = resolvedPlace != null
        ? {...state.cachedPlacesById, resolvedPlace.id: resolvedPlace}
        : state.cachedPlacesById;
    final remainingIssues = state.stopDataIssues
        .where((e) => !(e.tripId == trip.id && e.itemId == item.id))
        .toList();
    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
      cachedPlacesById: nextPlaces,
      stopDataIssues: remainingIssues,
    );
    await _persistToPrefs();
    return updated;
  }

  /// Schedules (or updates) an OS reminder [leadMinutes] before the stop's
  /// effective start time (e.g. `08:00` minus `15` min = `07:45`).
  /// Optional [fireAfterDurationOverride] allows QA / automated verification to
  /// trigger the real Android notification after a short countdown (e.g. 6s)
  /// while still computing and displaying the exact schedule math (`07:45`).
  Future<OnTripStopState?> scheduleOrUpdateReminder({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    required int leadMinutes,
    DateTime? now,
    Duration? fireAfterDurationOverride,
    bool requireFutureTrigger = false,
    String? noteIfEmpty,
    String? noteOverride,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final effectiveStart = base.overrideStartTime ?? item.startTime;
    final hmLabel = computeReminderHmLabel(effectiveStart, leadMinutes);
    if (hmLabel == null) return null;

    final clockNow = now ?? DateTime.now();
    final reminderDay = day.date ?? trip.startDate;
    final computedDt = computeReminderTriggerDateTime(
      startTimeHm: effectiveStart,
      leadMinutes: leadMinutes,
      referenceDay: reminderDay,
      now: clockNow,
    );

    if (requireFutureTrigger &&
        (reminderDay == null ||
            computedDt == null ||
            !computedDt.isAfter(clockNow))) {
      return null;
    }
    if (fireAfterDurationOverride == null &&
        (computedDt == null || !computedDt.isAfter(clockNow))) {
      return null;
    }
    await _reminderService.requestPermission();
    final afterPermClock = now ?? DateTime.now();
    if (requireFutureTrigger && !computedDt!.isAfter(afterPermClock)) {
      return null;
    }
    if (fireAfterDurationOverride == null &&
        !computedDt!.isAfter(afterPermClock)) {
      return null;
    }

    final int triggerEpochMs;
    if (fireAfterDurationOverride != null) {
      triggerEpochMs =
          afterPermClock.add(fireAfterDurationOverride).millisecondsSinceEpoch;
    } else {
      triggerEpochMs = computedDt!.millisecondsSinceEpoch;
    }

    final key = OnTripCompanionState.stopKey(trip.id, item.id);
    final String? resolvedNote;
    bool shouldClearNote = false;
    if (noteOverride != null) {
      final trimmedOverride = noteOverride.trim();
      if (trimmedOverride.isEmpty) {
        resolvedNote = null;
        shouldClearNote = true;
      } else {
        resolvedNote = trimmedOverride;
      }
    } else if (base.customNote?.trim().isEmpty ?? true) {
      resolvedNote = noteIfEmpty;
    } else {
      resolvedNote = base.customNote;
    }
    final updated = base.copyWith(
      customNote: resolvedNote,
      clearCustomNote: shouldClearNote,
      reminderStatus: StopReminderStatus.scheduled,
      leadMinutes: leadMinutes,
      reminderHmLabel: hmLabel,
      triggerAtEpochMs: triggerEpochMs,
      clearSnoozed: true,
    );

    await _reminderService.scheduleReminder(
      ScheduledPlatformReminderRecord(
        notificationId: updated.notificationId,
        reminderKey: key,
        ownerUserId: _ownerUserId,
        tripId: trip.id,
        itemId: item.id,
        tripTitle: trip.title,
        stopTitle: updated.stopTitle,
        scheduledTimeLabel: effectiveStart ?? hmLabel,
        note: updated.customNote ?? '',
        triggerAtEpochMs: triggerEpochMs,
      ),
    );

    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );
    await _persistToPrefs();
    return updated;
  }

  /// Snoozes (`Hoãn`) an active reminder by [snoozeMinutes] from [now].
  Future<OnTripStopState?> snoozeReminder({
    required TripModel trip,
    required ItineraryModel day,
    required ItineraryItemModel item,
    required int snoozeMinutes,
    DateTime? now,
  }) async {
    final base = _ensureStopEntry(trip: trip, day: day, item: item);
    final clockNow = now ?? DateTime.now();
    final snoozeTarget = clockNow.add(Duration(minutes: snoozeMinutes));
    final snoozeHm = formatHmDigits(snoozeTarget.hour, snoozeTarget.minute);
    final key = OnTripCompanionState.stopKey(trip.id, item.id);

    final updated = base.copyWith(
      reminderStatus: StopReminderStatus.snoozed,
      reminderHmLabel: snoozeHm,
      triggerAtEpochMs: snoozeTarget.millisecondsSinceEpoch,
      snoozedMinutes: snoozeMinutes,
    );

    await _reminderService.scheduleReminder(
      ScheduledPlatformReminderRecord(
        notificationId: updated.notificationId,
        reminderKey: key,
        ownerUserId: _ownerUserId,
        tripId: trip.id,
        itemId: item.id,
        tripTitle: trip.title,
        stopTitle: updated.stopTitle,
        scheduledTimeLabel:
            '${base.overrideStartTime ?? item.startTime ?? snoozeHm} (hoãn +${snoozeMinutes}p)',
        note: updated.customNote ?? '',
        triggerAtEpochMs: snoozeTarget.millisecondsSinceEpoch,
      ),
    );

    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );
    await _persistToPrefs();
    return updated;
  }

  /// Cancels (`Hủy`) a stop's reminder and removes its scheduled OS alarm.
  Future<OnTripStopState?> cancelReminder({
    required String tripId,
    required String itemId,
  }) async {
    final key = OnTripCompanionState.stopKey(tripId, itemId);
    final existing = state.stopsByKey[key];
    final notifId = existing?.notificationId ??
        deterministicReminderNotificationId(
          ownerUserId: _ownerUserId,
          tripId: tripId,
          itemId: itemId,
        );
    await _reminderService.cancelReminder(notifId);
    if (existing == null) return null;
    final updated = existing.copyWith(
      reminderStatus: StopReminderStatus.cancelled,
      clearReminderHm: true,
      clearTriggerAt: true,
      clearSnoozed: true,
    );
    state = state.copyWith(
      stopsByKey: {...state.stopsByKey, key: updated},
    );
    await _persistToPrefs();
    return updated;
  }

  /// Invoked when an itinerary stop is deleted: cancels any scheduled OS alarm
  /// and removes the deleted stop's state.
  Future<void> onItineraryItemDeleted({
    required String tripId,
    required String itemId,
  }) async {
    final key = OnTripCompanionState.stopKey(tripId, itemId);
    final existing = state.stopsByKey[key];
    final notifId = existing?.notificationId ??
        deterministicReminderNotificationId(
          ownerUserId: _ownerUserId,
          tripId: tripId,
          itemId: itemId,
        );
    await _reminderService.cancelReminder(notifId);
    final nextMap = Map<String, OnTripStopState>.from(state.stopsByKey)
      ..remove(key);
    final nextActive = Map<String, String>.from(state.activeStopIdByTrip);
    if (nextActive[tripId] == itemId) {
      nextActive.remove(tripId);
    }
    state = state.copyWith(
      stopsByKey: nextMap,
      activeStopIdByTrip: nextActive,
    );
    await _persistToPrefs();
  }

  /// Invoked when an entire trip is deleted: cancels every OS alarm for `tripId`.
  Future<void> onTripDeleted(String tripId) async {
    final keysToRemove = <String>[];
    for (final entry in state.stopsByKey.entries) {
      if (entry.value.tripId == tripId) {
        await _reminderService.cancelReminder(entry.value.notificationId);
        keysToRemove.add(entry.key);
      }
    }
    final nextMap = Map<String, OnTripStopState>.from(state.stopsByKey);
    for (final k in keysToRemove) {
      nextMap.remove(k);
    }
    final nextActive = Map<String, String>.from(state.activeStopIdByTrip)
      ..remove(tripId);
    final nextTrips =
        Map<String, Map<String, dynamic>>.from(state.cachedTripsJsonById)
          ..remove(tripId);
    state = state.copyWith(
      stopsByKey: nextMap,
      activeStopIdByTrip: nextActive,
      cachedTripsJsonById: nextTrips,
    );
    await _persistToPrefs();
  }

  /// Reconciles active reminders when a trip's itinerary is bulk-updated or
  /// reloaded: cancels OS alarms for stops that no longer exist, and migrates
  /// or recalculates reminders if `itemId` or `startTime` changed.
  Future<void> reconcileWithSavedTrip(TripModel updatedTrip) async {
    await cacheTripSnapshot(updatedTrip);
    final currentItemsById = <String, ({ItineraryModel day, ItineraryItemModel item})>{};
    for (final day in updatedTrip.itineraries) {
      for (final item in day.items) {
        currentItemsById[item.id] = (day: day, item: item);
      }
    }

    final tripEntries = state.stopsByKey.entries
        .where((e) => e.value.tripId == updatedTrip.id)
        .toList();
    if (tripEntries.isEmpty) return;

    final nextMap = Map<String, OnTripStopState>.from(state.stopsByKey);
    for (final entry in tripEntries) {
      final st = entry.value;
      final exact = currentItemsById[st.itemId];
      if (exact != null) {
        final effectiveStart = st.overrideStartTime ?? exact.item.startTime;
        if (st.hasActiveReminder && effectiveStart != null) {
          final newHm = computeReminderHmLabel(effectiveStart, st.leadMinutes);
          if (newHm != null && newHm != st.reminderHmLabel) {
            final newDt = computeReminderTriggerDateTime(
              startTimeHm: effectiveStart,
              leadMinutes: st.leadMinutes,
              referenceDay: exact.day.date ?? updatedTrip.startDate,
            );
            if (newDt != null) {
              final nextEpoch = newDt.isAfter(DateTime.now())
                  ? newDt.millisecondsSinceEpoch
                  : DateTime.now()
                      .add(const Duration(seconds: 6))
                      .millisecondsSinceEpoch;
              final refreshed = st.copyWith(
                stopTitle: resolveStopDisplayName(exact.item),
                reminderHmLabel: newHm,
                triggerAtEpochMs: nextEpoch,
              );
              nextMap[entry.key] = refreshed;
              await _reminderService.scheduleReminder(
                ScheduledPlatformReminderRecord(
                  notificationId: refreshed.notificationId,
                  reminderKey: entry.key,
                  ownerUserId: _ownerUserId,
                  tripId: updatedTrip.id,
                  itemId: exact.item.id,
                  tripTitle: updatedTrip.title,
                  stopTitle: refreshed.stopTitle,
                  scheduledTimeLabel: effectiveStart,
                  note: refreshed.customNote ?? '',
                  triggerAtEpochMs: nextEpoch,
                ),
              );
            }
          }
        }
        continue;
      }

      // Item ID no longer present (either deleted or bulk-replaced): cancel old alarm!
      await _reminderService.cancelReminder(st.notificationId);
      nextMap.remove(entry.key);

      // If bulkSaveItinerary replaced item IDs for the same placeId/slot, re-bind cleanly:
      ({ItineraryModel day, ItineraryItemModel item})? matchedReplacement;
      for (final candidate in currentItemsById.values) {
        final samePlace = st.placeId != null &&
            st.placeId!.isNotEmpty &&
            candidate.item.placeId == st.placeId &&
            candidate.day.dayNumber == st.dayNumber;
        if (samePlace) {
          matchedReplacement = candidate;
          break;
        }
      }
      if (matchedReplacement != null) {
        final newItem = matchedReplacement.item;
        final newDay = matchedReplacement.day;
        final newKey = OnTripCompanionState.stopKey(updatedTrip.id, newItem.id);
        final newNotifId = deterministicReminderNotificationId(
          ownerUserId: _ownerUserId,
          tripId: updatedTrip.id,
          itemId: newItem.id,
        );
        final effectiveStart = st.overrideStartTime ?? newItem.startTime;
        final newHm = st.hasActiveReminder
            ? computeReminderHmLabel(effectiveStart, st.leadMinutes)
            : null;
        final newDt = (st.hasActiveReminder && effectiveStart != null)
            ? computeReminderTriggerDateTime(
                startTimeHm: effectiveStart,
                leadMinutes: st.leadMinutes,
                referenceDay: newDay.date ?? updatedTrip.startDate,
              )
            : null;
        final migrated = st.copyWith(
          itemId: newItem.id,
          dayNumber: newDay.dayNumber,
          orderIndex: newItem.orderIndex,
          stopTitle: resolveStopDisplayName(newItem),
          notificationId: newNotifId,
          reminderHmLabel: newHm,
          triggerAtEpochMs: newDt?.millisecondsSinceEpoch,
        );
        nextMap[newKey] = migrated;
        if (migrated.hasActiveReminder && newHm != null) {
          final nextEpoch = (newDt != null && newDt.isAfter(DateTime.now()))
              ? newDt.millisecondsSinceEpoch
              : DateTime.now()
                  .add(const Duration(seconds: 6))
                  .millisecondsSinceEpoch;
          await _reminderService.scheduleReminder(
            ScheduledPlatformReminderRecord(
              notificationId: newNotifId,
              reminderKey: newKey,
              ownerUserId: _ownerUserId,
              tripId: updatedTrip.id,
              itemId: newItem.id,
              tripTitle: updatedTrip.title,
              stopTitle: migrated.stopTitle,
              scheduledTimeLabel: effectiveStart ?? newHm,
              note: migrated.customNote ?? '',
              triggerAtEpochMs: nextEpoch,
            ),
          );
        }
      }
    }

    state = state.copyWith(stopsByKey: nextMap);
    await _persistToPrefs();
  }
}

final onTripCompanionProvider =
    StateNotifierProvider<OnTripCompanionNotifier, OnTripCompanionState>((ref) {
  final viewerId = ref.watch(currentTripViewerIdProvider) ??
      (ref.exists(authProvider) ? (ref.watch(authProvider).userId ?? '') : '');
  final effectiveOwner = viewerId.trim();
  final reminderService = ref.watch(tripReminderPlatformServiceProvider);
  return OnTripCompanionNotifier(
    reminderService: reminderService,
    ownerUserId: effectiveOwner,
  );
});
