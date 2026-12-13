import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'on_trip_companion_models.dart';

class ScheduledPlatformReminderRecord {
  final int notificationId;
  final String reminderKey;
  final String ownerUserId;
  final String tripId;
  final String itemId;
  final String tripTitle;
  final String stopTitle;
  final String scheduledTimeLabel;
  final String note;
  final int triggerAtEpochMs;

  const ScheduledPlatformReminderRecord({
    required this.notificationId,
    required this.reminderKey,
    required this.ownerUserId,
    required this.tripId,
    required this.itemId,
    required this.tripTitle,
    required this.stopTitle,
    required this.scheduledTimeLabel,
    required this.note,
    required this.triggerAtEpochMs,
  });
}

abstract class TripReminderPlatformService {
  Stream<ReminderTapPayload> get onReminderTapped;

  Future<bool> requestPermission();

  Future<void> scheduleReminder(ScheduledPlatformReminderRecord record);

  Future<void> cancelReminder(int notificationId);

  /// Updates the native active signed-in user so background alarms belonging to
  /// a logged-out account are suppressed before posting private notes.
  Future<void> syncActiveOwner(String? ownerUserId);

  /// Cancels every pending OS alarm AND clears every already-posted reminder
  /// notification in the Android notification shade belonging to [ownerUserId].
  Future<void> clearRemindersForOwner(
    String ownerUserId, {
    List<int> knownNotificationIds = const [],
  });

  Future<ReminderTapPayload?> consumeInitialLaunchPayload();
}

class MethodChannelTripReminderService implements TripReminderPlatformService {
  static const MethodChannel _channel =
      MethodChannel('com.wanderai.mobile/trip_reminders');

  final StreamController<ReminderTapPayload> _tapController =
      StreamController<ReminderTapPayload>.broadcast();
  bool _initializedHandler = false;

  MethodChannelTripReminderService() {
    _ensureMethodCallHandler();
  }

  /// Resolves whether the platform binary messenger is ready across all build
  /// modes. Note: `BindingBase.debugBindingType()` always returns `null` in
  /// release/profile builds, so checking only `debugBindingType() != null`
  /// would silently disable all native reminders in release APKs.
  @visibleForTesting
  static bool resolveHasPlatformMessenger({
    bool isReleaseMode = kReleaseMode,
    bool isProfileMode = kProfileMode,
    Type? debugBindingType,
    bool Function()? checkServicesBinding,
  }) {
    if (isReleaseMode || isProfileMode) {
      try {
        if (checkServicesBinding != null) {
          return checkServicesBinding();
        }
        ServicesBinding.instance;
        return true;
      } catch (_) {
        return false;
      }
    }
    return (debugBindingType ?? BindingBase.debugBindingType()) != null;
  }

  bool get _hasPlatformMessenger => resolveHasPlatformMessenger();

  void _ensureMethodCallHandler() {
    if (_initializedHandler || !_hasPlatformMessenger) return;
    _initializedHandler = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onReminderTapped' && call.arguments is Map) {
        final payload =
            ReminderTapPayload.fromMap(call.arguments as Map<dynamic, dynamic>);
        if (payload.tripId.isNotEmpty && payload.itemId.isNotEmpty) {
          _tapController.add(payload);
        }
      }
      return null;
    });
  }

  @override
  Stream<ReminderTapPayload> get onReminderTapped {
    _ensureMethodCallHandler();
    return _tapController.stream;
  }

  @override
  Future<bool> requestPermission() async {
    if (!_hasPlatformMessenger) return true;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> scheduleReminder(ScheduledPlatformReminderRecord record) async {
    if (!_hasPlatformMessenger) return;
    try {
      await _channel.invokeMethod('scheduleReminder', {
        'notificationId': record.notificationId,
        'reminderKey': record.reminderKey,
        'ownerUserId': record.ownerUserId,
        'tripId': record.tripId,
        'itemId': record.itemId,
        'tripTitle': record.tripTitle,
        'stopTitle': record.stopTitle,
        'scheduledTimeLabel': record.scheduledTimeLabel,
        'note': record.note,
        'triggerAtEpochMs': record.triggerAtEpochMs,
      });
    } on MissingPluginException {
      // Safe no-op in non-Android / isolated widget test environments.
    }
  }

  @override
  Future<void> cancelReminder(int notificationId) async {
    if (!_hasPlatformMessenger) return;
    try {
      await _channel.invokeMethod('cancelReminder', {
        'notificationId': notificationId,
      });
    } on MissingPluginException {
      // Safe no-op in non-Android / isolated widget test environments.
    }
  }

  @override
  Future<void> syncActiveOwner(String? ownerUserId) async {
    if (!_hasPlatformMessenger) return;
    try {
      await _channel.invokeMethod('syncActiveOwner', {
        'ownerUserId': ownerUserId?.trim() ?? '',
      });
    } on MissingPluginException {
      // Safe no-op in non-Android / isolated widget test environments.
    }
  }

  @override
  Future<void> clearRemindersForOwner(
    String ownerUserId, {
    List<int> knownNotificationIds = const [],
  }) async {
    if (!_hasPlatformMessenger) return;
    try {
      await _channel.invokeMethod('clearRemindersForOwner', {
        'ownerUserId': ownerUserId.trim(),
        'notificationIds': knownNotificationIds,
      });
    } on MissingPluginException {
      // Safe no-op in non-Android / isolated widget test environments.
    }
  }

  @override
  Future<ReminderTapPayload?> consumeInitialLaunchPayload() async {
    if (!_hasPlatformMessenger) return null;
    _ensureMethodCallHandler();
    try {
      final raw = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('consumeInitialLaunchPayload');
      if (raw == null) return null;
      final payload = ReminderTapPayload.fromMap(raw);
      if (payload.tripId.isEmpty || payload.itemId.isEmpty) return null;
      return payload;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Deterministic in-memory test double for unit & widget testing of all
/// reminder scheduling, rescheduling, snoozing, cancellation, and tap isolation.
class InMemoryTripReminderPlatformService
    implements TripReminderPlatformService {
  final Map<int, ScheduledPlatformReminderRecord> scheduledByNotificationId =
      {};
  /// Simulates notifications already posted in the Android status-bar shade,
  /// keyed by `notificationId` -> `ownerUserId`.
  final Map<int, String> postedShadeNotificationsById = {};
  final List<int> cancelledNotificationIds = [];
  final List<String> clearedOwners = [];
  int scheduleCallCount = 0;
  String activeOwnerUserId = '';
  ReminderTapPayload? pendingInitialPayload;
  bool permissionGranted = true;

  final StreamController<ReminderTapPayload> _tapController =
      StreamController<ReminderTapPayload>.broadcast();

  @override
  Stream<ReminderTapPayload> get onReminderTapped => _tapController.stream;

  void simulateNotificationTap(ReminderTapPayload payload) {
    _tapController.add(payload);
  }

  void simulatePostedShadeNotification({
    required int notificationId,
    required String ownerUserId,
  }) {
    postedShadeNotificationsById[notificationId] = ownerUserId.trim();
  }

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<void> scheduleReminder(ScheduledPlatformReminderRecord record) async {
    scheduleCallCount++;
    scheduledByNotificationId[record.notificationId] = record;
    if (record.ownerUserId.trim().isNotEmpty) {
      activeOwnerUserId = record.ownerUserId.trim();
    }
  }

  @override
  Future<void> cancelReminder(int notificationId) async {
    scheduledByNotificationId.remove(notificationId);
    postedShadeNotificationsById.remove(notificationId);
    cancelledNotificationIds.add(notificationId);
  }

  @override
  Future<void> syncActiveOwner(String? ownerUserId) async {
    activeOwnerUserId = ownerUserId?.trim() ?? '';
  }

  @override
  Future<void> clearRemindersForOwner(
    String ownerUserId, {
    List<int> knownNotificationIds = const [],
  }) async {
    final cleanOwner = ownerUserId.trim();
    clearedOwners.add(cleanOwner);
    final idsToRemove = <int>{...knownNotificationIds};

    scheduledByNotificationId.forEach((id, rec) {
      if (cleanOwner.isEmpty || rec.ownerUserId.trim() == cleanOwner) {
        idsToRemove.add(id);
      }
    });
    postedShadeNotificationsById.forEach((id, owner) {
      if (cleanOwner.isEmpty || owner.isEmpty || owner == cleanOwner) {
        idsToRemove.add(id);
      }
    });

    for (final id in idsToRemove) {
      if (id == 0) continue;
      scheduledByNotificationId.remove(id);
      postedShadeNotificationsById.remove(id);
      cancelledNotificationIds.add(id);
    }
    if (cleanOwner.isEmpty || activeOwnerUserId == cleanOwner) {
      activeOwnerUserId = '';
    }
  }

  @override
  Future<ReminderTapPayload?> consumeInitialLaunchPayload() async {
    final p = pendingInitialPayload;
    pendingInitialPayload = null;
    return p;
  }

  void dispose() {
    _tapController.close();
  }
}

final tripReminderPlatformServiceProvider =
    Provider<TripReminderPlatformService>((ref) {
  return MethodChannelTripReminderService();
});
