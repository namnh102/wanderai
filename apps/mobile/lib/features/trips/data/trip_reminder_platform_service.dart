import 'dart:async';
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

  void _ensureMethodCallHandler() {
    if (_initializedHandler) return;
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
  Stream<ReminderTapPayload> get onReminderTapped => _tapController.stream;

  @override
  Future<bool> requestPermission() async {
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
    try {
      await _channel.invokeMethod('cancelReminder', {
        'notificationId': notificationId,
      });
    } on MissingPluginException {
      // Safe no-op in non-Android / isolated widget test environments.
    }
  }

  @override
  Future<ReminderTapPayload?> consumeInitialLaunchPayload() async {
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
  final List<int> cancelledNotificationIds = [];
  ReminderTapPayload? pendingInitialPayload;
  bool permissionGranted = true;

  final StreamController<ReminderTapPayload> _tapController =
      StreamController<ReminderTapPayload>.broadcast();

  @override
  Stream<ReminderTapPayload> get onReminderTapped => _tapController.stream;

  void simulateNotificationTap(ReminderTapPayload payload) {
    _tapController.add(payload);
  }

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<void> scheduleReminder(ScheduledPlatformReminderRecord record) async {
    scheduledByNotificationId[record.notificationId] = record;
  }

  @override
  Future<void> cancelReminder(int notificationId) async {
    scheduledByNotificationId.remove(notificationId);
    cancelledNotificationIds.add(notificationId);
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
