import 'trip_models.dart';

enum StopReminderStatus {
  none,
  scheduled,
  snoozed,
  cancelled,
}

class StopDataIssue {
  final String tripId;
  final String itemId;
  final String? placeId;
  final String stopName;
  final String issueCode;
  final String? verifiedAddress;
  final String detectedAtIso;

  const StopDataIssue({
    required this.tripId,
    required this.itemId,
    this.placeId,
    required this.stopName,
    required this.issueCode,
    this.verifiedAddress,
    required this.detectedAtIso,
  });

  Map<String, dynamic> toJson() => {
        'tripId': tripId,
        'itemId': itemId,
        'placeId': placeId,
        'stopName': stopName,
        'issueCode': issueCode,
        'verifiedAddress': verifiedAddress,
        'detectedAtIso': detectedAtIso,
      };

  factory StopDataIssue.fromJson(Map<String, dynamic> json) {
    return StopDataIssue(
      tripId: json['tripId'] as String? ?? '',
      itemId: json['itemId'] as String? ?? '',
      placeId: json['placeId'] as String?,
      stopName: json['stopName'] as String? ?? '',
      issueCode: json['issueCode'] as String? ?? 'MISSING_COORDINATES',
      verifiedAddress: json['verifiedAddress'] as String?,
      detectedAtIso: json['detectedAtIso'] as String? ?? '',
    );
  }
}

class ReminderTapPayload {
  final int notificationId;
  final String reminderKey;
  final String ownerUserId;
  final String tripId;
  final String itemId;
  final String tripTitle;
  final String stopTitle;
  final String scheduledTimeLabel;
  final String note;

  const ReminderTapPayload({
    this.notificationId = 0,
    required this.reminderKey,
    required this.ownerUserId,
    required this.tripId,
    required this.itemId,
    this.tripTitle = '',
    this.stopTitle = '',
    this.scheduledTimeLabel = '',
    this.note = '',
  });

  factory ReminderTapPayload.fromMap(Map<dynamic, dynamic> raw) {
    return ReminderTapPayload(
      notificationId: (raw['notificationId'] as num?)?.toInt() ?? 0,
      reminderKey: (raw['reminderKey'] as String?)?.trim() ?? '',
      ownerUserId: (raw['ownerUserId'] as String?)?.trim() ?? '',
      tripId: (raw['tripId'] as String?)?.trim() ?? '',
      itemId: (raw['itemId'] as String?)?.trim() ?? '',
      tripTitle: (raw['tripTitle'] as String?)?.trim() ?? '',
      stopTitle: (raw['stopTitle'] as String?)?.trim() ?? '',
      scheduledTimeLabel: (raw['scheduledTimeLabel'] as String?)?.trim() ?? '',
      note: (raw['note'] as String?)?.trim() ?? '',
    );
  }
}

class OnTripStopState {
  final String ownerUserId;
  final String tripId;
  final String itemId;
  final int dayNumber;
  final int orderIndex;
  final String? placeId;
  final String tripTitle;
  final String stopTitle;
  final bool arrived;
  final String? arrivedAtHm;
  final String? customNote;
  final String? overrideStartTime;
  final String? overrideEndTime;
  final String? overridePlaceId;
  final String? overridePlaceName;
  final String? overrideAddress;
  final double? overrideLatitude;
  final double? overrideLongitude;
  final StopReminderStatus reminderStatus;
  final int leadMinutes;
  final String? reminderHmLabel;
  final int? triggerAtEpochMs;
  final int? snoozedMinutes;
  final int notificationId;

  const OnTripStopState({
    required this.ownerUserId,
    required this.tripId,
    required this.itemId,
    this.dayNumber = 1,
    this.orderIndex = 1,
    this.placeId,
    this.tripTitle = '',
    this.stopTitle = '',
    this.arrived = false,
    this.arrivedAtHm,
    this.customNote,
    this.overrideStartTime,
    this.overrideEndTime,
    this.overridePlaceId,
    this.overridePlaceName,
    this.overrideAddress,
    this.overrideLatitude,
    this.overrideLongitude,
    this.reminderStatus = StopReminderStatus.none,
    this.leadMinutes = 15,
    this.reminderHmLabel,
    this.triggerAtEpochMs,
    this.snoozedMinutes,
    required this.notificationId,
  });

  bool get hasOverrideCoordinates =>
      overrideLatitude != null &&
      overrideLongitude != null &&
      overrideLatitude!.isFinite &&
      overrideLongitude!.isFinite &&
      overrideLatitude! >= -90.0 &&
      overrideLatitude! <= 90.0 &&
      overrideLongitude! >= -180.0 &&
      overrideLongitude! <= 180.0;

  bool get hasActiveReminder =>
      reminderStatus == StopReminderStatus.scheduled ||
      reminderStatus == StopReminderStatus.snoozed;

  OnTripStopState copyWith({
    String? itemId,
    int? dayNumber,
    int? orderIndex,
    String? placeId,
    String? tripTitle,
    String? stopTitle,
    bool? arrived,
    String? arrivedAtHm,
    bool clearArrivedAt = false,
    String? customNote,
    bool clearCustomNote = false,
    String? overrideStartTime,
    String? overrideEndTime,
    bool clearTimeOverride = false,
    String? overridePlaceId,
    String? overridePlaceName,
    String? overrideAddress,
    double? overrideLatitude,
    double? overrideLongitude,
    bool clearLocationOverride = false,
    StopReminderStatus? reminderStatus,
    int? leadMinutes,
    String? reminderHmLabel,
    bool clearReminderHm = false,
    int? triggerAtEpochMs,
    bool clearTriggerAt = false,
    int? snoozedMinutes,
    bool clearSnoozed = false,
    int? notificationId,
  }) {
    return OnTripStopState(
      ownerUserId: ownerUserId,
      tripId: tripId,
      itemId: itemId ?? this.itemId,
      dayNumber: dayNumber ?? this.dayNumber,
      orderIndex: orderIndex ?? this.orderIndex,
      placeId: placeId ?? this.placeId,
      tripTitle: tripTitle ?? this.tripTitle,
      stopTitle: stopTitle ?? this.stopTitle,
      arrived: arrived ?? this.arrived,
      arrivedAtHm: clearArrivedAt ? null : (arrivedAtHm ?? this.arrivedAtHm),
      customNote: clearCustomNote ? null : (customNote ?? this.customNote),
      overrideStartTime: clearTimeOverride
          ? null
          : (overrideStartTime ?? this.overrideStartTime),
      overrideEndTime:
          clearTimeOverride ? null : (overrideEndTime ?? this.overrideEndTime),
      overridePlaceId: clearLocationOverride
          ? null
          : (overridePlaceId ?? this.overridePlaceId),
      overridePlaceName: clearLocationOverride
          ? null
          : (overridePlaceName ?? this.overridePlaceName),
      overrideAddress: clearLocationOverride
          ? null
          : (overrideAddress ?? this.overrideAddress),
      overrideLatitude: clearLocationOverride
          ? null
          : (overrideLatitude ?? this.overrideLatitude),
      overrideLongitude: clearLocationOverride
          ? null
          : (overrideLongitude ?? this.overrideLongitude),
      reminderStatus: reminderStatus ?? this.reminderStatus,
      leadMinutes: leadMinutes ?? this.leadMinutes,
      reminderHmLabel:
          clearReminderHm ? null : (reminderHmLabel ?? this.reminderHmLabel),
      triggerAtEpochMs:
          clearTriggerAt ? null : (triggerAtEpochMs ?? this.triggerAtEpochMs),
      snoozedMinutes:
          clearSnoozed ? null : (snoozedMinutes ?? this.snoozedMinutes),
      notificationId: notificationId ?? this.notificationId,
    );
  }

  Map<String, dynamic> toJson() => {
        'ownerUserId': ownerUserId,
        'tripId': tripId,
        'itemId': itemId,
        'dayNumber': dayNumber,
        'orderIndex': orderIndex,
        'placeId': placeId,
        'tripTitle': tripTitle,
        'stopTitle': stopTitle,
        'arrived': arrived,
        'arrivedAtHm': arrivedAtHm,
        'customNote': customNote,
        'overrideStartTime': overrideStartTime,
        'overrideEndTime': overrideEndTime,
        'overridePlaceId': overridePlaceId,
        'overridePlaceName': overridePlaceName,
        'overrideAddress': overrideAddress,
        'overrideLatitude': overrideLatitude,
        'overrideLongitude': overrideLongitude,
        'reminderStatus': reminderStatus.name,
        'leadMinutes': leadMinutes,
        'reminderHmLabel': reminderHmLabel,
        'triggerAtEpochMs': triggerAtEpochMs,
        'snoozedMinutes': snoozedMinutes,
        'notificationId': notificationId,
      };

  factory OnTripStopState.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['reminderStatus'] as String? ?? 'none';
    final status = StopReminderStatus.values.firstWhere(
      (e) => e.name == rawStatus,
      orElse: () => StopReminderStatus.none,
    );
    final owner = json['ownerUserId'] as String? ?? '';
    final tid = json['tripId'] as String? ?? '';
    final iid = json['itemId'] as String? ?? '';
    return OnTripStopState(
      ownerUserId: owner,
      tripId: tid,
      itemId: iid,
      dayNumber: (json['dayNumber'] as num?)?.toInt() ?? 1,
      orderIndex: (json['orderIndex'] as num?)?.toInt() ?? 1,
      placeId: json['placeId'] as String?,
      tripTitle: json['tripTitle'] as String? ?? '',
      stopTitle: json['stopTitle'] as String? ?? '',
      arrived: json['arrived'] as bool? ?? false,
      arrivedAtHm: json['arrivedAtHm'] as String?,
      customNote: json['customNote'] as String?,
      overrideStartTime: json['overrideStartTime'] as String?,
      overrideEndTime: json['overrideEndTime'] as String?,
      overridePlaceId: json['overridePlaceId'] as String?,
      overridePlaceName: json['overridePlaceName'] as String?,
      overrideAddress: json['overrideAddress'] as String?,
      overrideLatitude: (json['overrideLatitude'] as num?)?.toDouble(),
      overrideLongitude: (json['overrideLongitude'] as num?)?.toDouble(),
      reminderStatus: status,
      leadMinutes: (json['leadMinutes'] as num?)?.toInt() ?? 15,
      reminderHmLabel: json['reminderHmLabel'] as String?,
      triggerAtEpochMs: (json['triggerAtEpochMs'] as num?)?.toInt(),
      snoozedMinutes: (json['snoozedMinutes'] as num?)?.toInt(),
      notificationId: (json['notificationId'] as num?)?.toInt() ??
          deterministicReminderNotificationId(
            ownerUserId: owner,
            tripId: tid,
            itemId: iid,
          ),
    );
  }
}

/// Deterministic positive 31-bit notification ID scoped to `(ownerUserId, tripId, itemId)`.
int deterministicReminderNotificationId({
  required String ownerUserId,
  required String tripId,
  required String itemId,
}) {
  final raw = '$ownerUserId|$tripId|$itemId';
  var hash = 0x811c9dc5;
  for (var i = 0; i < raw.length; i++) {
    hash ^= raw.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash == 0 ? 1001 : hash;
}

/// Parses `"HH:mm"` or `"H:mm"` into `(hour, minute)` or returns `null`.
({int hour, int minute})? parseHmTime(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'^\s*(\d{1,2}):(\d{2})\s*$').firstMatch(raw);
  if (m == null) return null;
  final h = int.tryParse(m.group(1)!);
  final min = int.tryParse(m.group(2)!);
  if (h == null || min == null || h < 0 || h > 23 || min < 0 || min > 59) {
    return null;
  }
  return (hour: h, minute: min);
}

String formatHmDigits(int hour, int minute) {
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

/// Computes the exact `"HH:mm"` reminder wall-clock label when subtracting
/// [leadMinutes] from [startTimeHm]. For example:
/// `computeReminderHmLabel('08:00', 15) == '07:45'`.
String? computeReminderHmLabel(String? startTimeHm, int leadMinutes) {
  final parsed = parseHmTime(startTimeHm);
  if (parsed == null) return null;
  final safeLead = leadMinutes < 0 ? 0 : leadMinutes;
  var totalMinutes = parsed.hour * 60 + parsed.minute - safeLead;
  while (totalMinutes < 0) {
    totalMinutes += 24 * 60;
  }
  totalMinutes = totalMinutes % (24 * 60);
  final h = totalMinutes ~/ 60;
  final m = totalMinutes % 60;
  return formatHmDigits(h, m);
}

/// Computes the exact local [DateTime] when the reminder should fire.
/// When [referenceDay] is null or in the past relative to [now], rolls onto
/// today (or tomorrow if today's slot has already passed by more than 1 minute),
/// ensuring live reminders set by the traveler always fire reliably.
DateTime? computeReminderTriggerDateTime({
  required String? startTimeHm,
  required int leadMinutes,
  DateTime? referenceDay,
  DateTime? now,
}) {
  final parsed = parseHmTime(startTimeHm);
  if (parsed == null) return null;
  final clockNow = now ?? DateTime.now();
  final baseDay = referenceDay != null
      ? DateTime(referenceDay.year, referenceDay.month, referenceDay.day)
      : DateTime(clockNow.year, clockNow.month, clockNow.day);
  var candidate = DateTime(
    baseDay.year,
    baseDay.month,
    baseDay.day,
    parsed.hour,
    parsed.minute,
  ).subtract(Duration(minutes: leadMinutes < 0 ? 0 : leadMinutes));

  if (referenceDay == null && !candidate.isAfter(clockNow)) {
    candidate = candidate.add(const Duration(days: 1));
  }
  return candidate;
}

/// Resolves the concise place/stop display name for headers and buttons.
String resolveStopDisplayName(ItineraryItemModel item) {
  final pname = item.placeName?.trim() ?? '';
  if (pname.isNotEmpty) return pname;
  final act = item.activity.trim();
  if (act.isNotEmpty) return act;
  return 'Chặng ${item.orderIndex}';
}

/// Formats per-stop cost copy for the On-Trip screen following C4 provenance
/// rules and the student scenario requirements:
/// - Verified museum ticket (`Bảo tàng Đà Nẵng`, `20000`) -> `"Vé bảo tàng: 20.000đ"`
/// - Unverified/unknown market cost (`Chợ Cồn`, `null`) -> `"Chi phí tại Chợ Cồn: chưa có giá xác minh"`
String formatOnTripStopCostLine(
  ItineraryItemModel item, {
  String currency = 'VND',
}) {
  final stopLabel = resolveStopDisplayName(item);
  final lowerLabel = stopLabel.toLowerCase();
  if (item.estimatedCost == null) {
    return 'Chi phí tại $stopLabel: chưa có giá xác minh';
  }
  final formattedAmount = formatVndCurrencyAmount(item.estimatedCost!, currency);
  if (item.effectiveCostStatus == 'VERIFIED') {
    if (lowerLabel.contains('bảo tàng') || lowerLabel.contains('bao tang')) {
      return 'Vé bảo tàng: $formattedAmount';
    }
    if (item.estimatedCost == 0) {
      return 'Chi phí tại $stopLabel: Miễn phí (đã xác minh)';
    }
    return 'Vé / Chi phí tại $stopLabel: $formattedAmount (đã xác minh)';
  }
  return 'Chi phí tại $stopLabel: $formattedAmount (tạm tính)';
}
