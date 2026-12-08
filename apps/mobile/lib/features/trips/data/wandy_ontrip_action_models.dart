import '../../map/data/place_model.dart';
import '../providers/on_trip_companion_provider.dart';
import 'on_trip_companion_models.dart';
import 'trip_models.dart';

/// Context passed from `OnTripScreen` to Wandy (`AiChatScreen`) so Wandy knows
/// which saved trip (`tripId`) and active stop (`itemId`) the traveler is on.
class WandyOnTripHandoffContext {
  final String tripId;
  final String itemId;
  final String? tripTitle;
  final String? stopName;
  final String? placeId;

  const WandyOnTripHandoffContext({
    required this.tripId,
    required this.itemId,
    this.tripTitle,
    this.stopName,
    this.placeId,
  });

  String get scopeKey => 'ontrip:$tripId:$itemId';
}

enum WandyOnTripIntentKind {
  reminder,
  note,
  directions,
  generalQuestion,
}

enum WandyOnTripProposalKind {
  reminder,
  note,
  directions,
  disambiguation,
}

class WandyOnTripStopOption {
  final String tripId;
  final String itemId;
  final int dayNumber;
  final String dateLabel;
  final String timeRangeLabel;
  final String stopName;
  final String? placeId;
  final String? verifiedAddress;
  final bool hasCoordinates;

  const WandyOnTripStopOption({
    required this.tripId,
    required this.itemId,
    required this.dayNumber,
    required this.dateLabel,
    required this.timeRangeLabel,
    required this.stopName,
    this.placeId,
    this.verifiedAddress,
    required this.hasCoordinates,
  });
}

class WandyOnTripActionProposal {
  final String proposalId;
  final WandyOnTripProposalKind kind;
  final WandyOnTripIntentKind pendingIntentKind;
  final String rawUserPrompt;
  final String tripId;
  final String tripTitle;
  final String itemId;
  final String stopName;
  final String? placeId;
  final String? verifiedAddress;
  final int dayNumber;
  final String dateLabel;
  final String stopTimeRangeLabel;
  final String? effectiveStartTimeHm;
  final int leadMinutes;
  final String? reminderHmLabel;
  final String proposedContent;
  final bool hasCoordinates;
  final String? missingCoordinatesReason;
  final List<WandyOnTripStopOption> disambiguationOptions;
  final bool isConfirmed;
  final String? confirmedSummaryVi;

  const WandyOnTripActionProposal({
    required this.proposalId,
    required this.kind,
    required this.pendingIntentKind,
    required this.rawUserPrompt,
    required this.tripId,
    required this.tripTitle,
    required this.itemId,
    required this.stopName,
    this.placeId,
    this.verifiedAddress,
    required this.dayNumber,
    required this.dateLabel,
    required this.stopTimeRangeLabel,
    this.effectiveStartTimeHm,
    this.leadMinutes = 15,
    this.reminderHmLabel,
    this.proposedContent = '',
    this.hasCoordinates = false,
    this.missingCoordinatesReason,
    this.disambiguationOptions = const [],
    this.isConfirmed = false,
    this.confirmedSummaryVi,
  });

  WandyOnTripActionProposal copyWith({
    bool? isConfirmed,
    String? confirmedSummaryVi,
    String? proposedContent,
    int? leadMinutes,
    String? reminderHmLabel,
  }) {
    return WandyOnTripActionProposal(
      proposalId: proposalId,
      kind: kind,
      pendingIntentKind: pendingIntentKind,
      rawUserPrompt: rawUserPrompt,
      tripId: tripId,
      tripTitle: tripTitle,
      itemId: itemId,
      stopName: stopName,
      placeId: placeId,
      verifiedAddress: verifiedAddress,
      dayNumber: dayNumber,
      dateLabel: dateLabel,
      stopTimeRangeLabel: stopTimeRangeLabel,
      effectiveStartTimeHm: effectiveStartTimeHm,
      leadMinutes: leadMinutes ?? this.leadMinutes,
      reminderHmLabel: reminderHmLabel ?? this.reminderHmLabel,
      proposedContent: proposedContent ?? this.proposedContent,
      hasCoordinates: hasCoordinates,
      missingCoordinatesReason: missingCoordinatesReason,
      disambiguationOptions: disambiguationOptions,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      confirmedSummaryVi: confirmedSummaryVi ?? this.confirmedSummaryVi,
    );
  }
}

class ResolvedWandyOnTripTurn {
  final WandyOnTripIntentKind intentKind;
  final String assistantReplyVi;
  final WandyOnTripActionProposal? proposal;
  /// Non-null when this turn is a general grounded POI question that should be
  /// forwarded to live `POST /ai/chat` with `place_id` & `place_name`.
  final ({String? placeId, String stopName})? forwardToLiveWandyStop;

  const ResolvedWandyOnTripTurn({
    required this.intentKind,
    required this.assistantReplyVi,
    this.proposal,
    this.forwardToLiveWandyStop,
  });
}

String _foldVi(String raw) {
  final lower = raw.toLowerCase();
  const map = <String, String>{
    'à': 'a', 'á': 'a', 'ả': 'a', 'ã': 'a', 'ạ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ẩ': 'a', 'ẫ': 'a', 'ậ': 'a',
    'è': 'e', 'é': 'e', 'ẻ': 'e', 'ẽ': 'e', 'ẹ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ể': 'e', 'ễ': 'e', 'ệ': 'e',
    'ì': 'i', 'í': 'i', 'ỉ': 'i', 'ĩ': 'i', 'ị': 'i',
    'ò': 'o', 'ó': 'o', 'ỏ': 'o', 'õ': 'o', 'ọ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ổ': 'o', 'ỗ': 'o', 'ộ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ở': 'o', 'ỡ': 'o', 'ợ': 'o',
    'ù': 'u', 'ú': 'u', 'ủ': 'u', 'ũ': 'u', 'ụ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỷ': 'y', 'ỹ': 'y', 'ỵ': 'y',
    'đ': 'd',
  };
  final sb = StringBuffer();
  for (final r in lower.runes) {
    final ch = String.fromCharCode(r);
    sb.write(map[ch] ?? ch);
  }
  return sb
      .toString()
      .replaceAll(RegExp(r'[^\w\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

final RegExp _deicticCurrentStopRe = RegExp(
  r'(?<![a-z0-9])(chang nay|diem nay|noi nay|cho nay|o day|tai day|dia diem nay)(?![a-z0-9])',
);

final RegExp _reminderIntentRe = RegExp(
  r'(?<![a-z0-9])(nhac|loi nhac|dat nhac|hen nhac|bao thuc|hen gio|nhac lich)(?![a-z0-9])',
);

final RegExp _directionsIntentRe = RegExp(
  r'(?<![a-z0-9])(chi duong|dan duong|duong di|mo ban do|xem ban do|duong toi|duong den)(?![a-z0-9])',
);

final RegExp _noteIntentRe = RegExp(
  r'(?<![a-z0-9])(ghi chu|them ghi chu|luu ghi chu|sua ghi chu|ghi lai|luu y|note)(?![a-z0-9])',
);

const List<String> _genericPlaceGroupPrefixes = <String>[
  'bao tang',
  'museum',
  'chua',
  'bai bien',
  'my quang',
  'mi quang',
  'nha hang',
  'quan',
  'cho',
  'cong vien',
  'nha tho',
  'cau',
];

const Set<String> _stopMatchNoiseTokens = <String>{
  'tham',
  'quan',
  'tai',
  'den',
  'toi',
  'di',
  'ghe',
  'vao',
  'luc',
  'truoc',
  'phut',
  'gio',
  'nhac',
  'minh',
  'cho',
  'chang',
  'nay',
  'ghi',
  'chu',
  'luu',
  'sua',
  'them',
  'chi',
  'duong',
  'ban',
  'do',
  'mo',
  'dan',
  'tp',
  'thanh',
  'pho',
};

/// Formats the itinerary day label (e.g. `Ngày 1 · 09/12/2026` or `Ngày 1`).
String formatOnTripDayDateLabel(TripModel trip, ItineraryModel day) {
  DateTime? effectiveDate = day.date;
  if (effectiveDate == null && trip.startDate != null) {
    effectiveDate = trip.startDate!.add(Duration(days: day.dayNumber - 1));
  }
  if (effectiveDate == null) {
    return 'Ngày ${day.dayNumber}';
  }
  final dd = effectiveDate.day.toString().padLeft(2, '0');
  final mm = effectiveDate.month.toString().padLeft(2, '0');
  final yyyy = effectiveDate.year.toString();
  return 'Ngày ${day.dayNumber} · $dd/$mm/$yyyy';
}

/// Classifies the user's Vietnamese utterance when conversing with Wandy from `OnTripScreen`.
WandyOnTripIntentKind classifyWandyOnTripIntent(String userPrompt) {
  final folded = _foldVi(userPrompt);
  if (folded.isEmpty) return WandyOnTripIntentKind.generalQuestion;
  if (_directionsIntentRe.hasMatch(folded)) {
    return WandyOnTripIntentKind.directions;
  }
  if (_reminderIntentRe.hasMatch(folded)) {
    return WandyOnTripIntentKind.reminder;
  }
  if (_noteIntentRe.hasMatch(folded)) {
    return WandyOnTripIntentKind.note;
  }
  return WandyOnTripIntentKind.generalQuestion;
}

class _FlattenedTripStop {
  final ItineraryModel day;
  final ItineraryItemModel item;
  final OnTripStopState? stopState;
  final PlaceModel? cachedPlace;
  final String stopName;
  final String foldedStopName;
  final bool hasCoordinates;

  const _FlattenedTripStop({
    required this.day,
    required this.item,
    required this.stopState,
    required this.cachedPlace,
    required this.stopName,
    required this.foldedStopName,
    required this.hasCoordinates,
  });

  String? get effectiveStart => stopState?.overrideStartTime ?? item.startTime;
  String? get effectiveEnd => stopState?.overrideEndTime ?? item.endTime;
}

List<_FlattenedTripStop> _flattenStops(
  TripModel trip,
  OnTripCompanionState companionState,
) {
  final result = <_FlattenedTripStop>[];
  final sortedDays = [...trip.itineraries]
    ..sort((a, b) => a.dayNumber.compareTo(b.dayNumber));
  for (final day in sortedDays) {
    final sortedItems = [...day.items]
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    for (final item in sortedItems) {
      final st = companionState.stopState(trip.id, item.id);
      final pid = item.placeId?.trim();
      final cachedPlace =
          (pid != null && pid.isNotEmpty) ? companionState.cachedPlacesById[pid] : null;
      final hasCoords =
          item.hasPlaceCoordinates || (cachedPlace?.hasCoordinates ?? false);
      final name = resolveStopDisplayName(item);
      result.add(
        _FlattenedTripStop(
          day: day,
          item: item,
          stopState: st,
          cachedPlace: cachedPlace,
          stopName: name,
          foldedStopName: _foldVi(name),
          hasCoordinates: hasCoords,
        ),
      );
    }
  }
  return result;
}

/// Extracts `(leadMinutes, reminderHmLabel)` from a Vietnamese reminder prompt
/// relative to `effectiveStartHm` (defaults to `15` minutes before start, or
/// `08:00` fallback start if the stop has no scheduled start time yet).
({int leadMinutes, String effectiveStartHm, String reminderHmLabel})
    parseReminderTimingFromPrompt({
  required String userPrompt,
  required String? stopStartTimeHm,
}) {
  final baseStart =
      (parseHmTime(stopStartTimeHm) != null) ? stopStartTimeHm!.trim() : '08:00';
  final parsedBase = parseHmTime(baseStart)!;
  final baseTotalMin = parsedBase.hour * 60 + parsedBase.minute;
  final folded = _foldVi(userPrompt);

  // 1. "trước X phút" / "sớm X phút"
  final leadMinMatch = RegExp(
    r'(?:truoc|som)\s+(\d{1,3})\s*(?:phut|p|ph)\b',
  ).firstMatch(folded);
  if (leadMinMatch != null) {
    final mins = int.tryParse(leadMinMatch.group(1)!) ?? 15;
    final clamped = mins.clamp(1, 360);
    final hm = computeReminderHmLabel(baseStart, clamped) ?? baseStart;
    return (
      leadMinutes: clamped,
      effectiveStartHm: formatHmDigits(parsedBase.hour, parsedBase.minute),
      reminderHmLabel: hm,
    );
  }

  // 2. "trước X tiếng / giờ"
  final leadHourMatch = RegExp(
    r'(?:truoc|som)\s+(\d{1,2})\s*(?:tieng|gio)\b',
  ).firstMatch(folded);
  if (leadHourMatch != null) {
    final hrs = int.tryParse(leadHourMatch.group(1)!) ?? 1;
    final clamped = (hrs * 60).clamp(5, 360);
    final hm = computeReminderHmLabel(baseStart, clamped) ?? baseStart;
    return (
      leadMinutes: clamped,
      effectiveStartHm: formatHmDigits(parsedBase.hour, parsedBase.minute),
      reminderHmLabel: hm,
    );
  }

  // 3. Explicit clock time "lúc HH:mm" / "lúc HHhMM" / "lúc 7h"
  final rawLower = userPrompt.toLowerCase();
  final clockMatch = RegExp(
    r'(?:lúc|luc|vào|vao)\s*(\d{1,2})(?:\s*[:h]\s*(\d{1,2}))?(?:\s*giờ|\s*gio)?',
  ).firstMatch(rawLower);
  if (clockMatch != null) {
    final hh = int.tryParse(clockMatch.group(1)!);
    final mm = int.tryParse(clockMatch.group(2) ?? '0') ?? 0;
    if (hh != null && hh >= 0 && hh <= 23 && mm >= 0 && mm <= 59) {
      final targetMin = hh * 60 + mm;
      var diff = baseTotalMin - targetMin;
      if (diff < 0) diff += 1440;
      return (
        leadMinutes: diff,
        effectiveStartHm: formatHmDigits(parsedBase.hour, parsedBase.minute),
        reminderHmLabel: formatHmDigits(hh, mm),
      );
    }
  }

  // 4. Default: 15 minutes before stop start time
  final defaultHm = computeReminderHmLabel(baseStart, 15) ?? baseStart;
  return (
    leadMinutes: 15,
    effectiveStartHm: formatHmDigits(parsedBase.hour, parsedBase.minute),
    reminderHmLabel: defaultHm,
  );
}

String extractCleanReminderContent({
  required String userPrompt,
  required String stopName,
  required String effectiveStartHm,
}) {
  var cleaned = userPrompt.trim();
  // Look for explicit separator `:`, `-`, `là`, `nội dung`
  final colonMatch = RegExp(
    r'(?:nội\s*dung|noi\s*dung|nhớ|nho)\s*[:\-]?\s*(.+)$',
    caseSensitive: false,
  ).firstMatch(cleaned);
  if (colonMatch != null) {
    final tail = colonMatch.group(1)!.trim();
    if (tail.isNotEmpty) {
      final matchedHead = _foldVi(colonMatch.group(0)!);
      final prefix = matchedHead.startsWith('nho ') ? 'Nhớ ' : '';
      final full = '$prefix$tail'.trim();
      return full[0].toUpperCase() + full.substring(1);
    }
  }

  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:wandy\s*(?:ơi|oi)?[,\s]*)?(?:hãy\s+|hay\s+|giúp\s+mình\s+|giup\s+minh\s+)?'
      r'(?:đặt\s+lời\s+nhắc|dat\s+loi\s+nhac|đặt\s+nhắc|dat\s+nhac|tạo\s+lời\s+nhắc|tao\s+loi\s+nhac|nhắc\s+lịch|nhac\s+lich|nhắc\s+mình|nhac\s+minh|nhắc\s+tôi|nhac\s+toi|nhắc|nhac)\s*',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:trước|truoc|sớm|som)\s+\d{1,3}\s*(?:phút|phut|p|ph|tiếng|tieng|giờ|gio)\s*',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:lúc|luc|vào|vao)\s+\d{1,2}(?:[:h]\d{1,2})?(?:\s*giờ|\s*gio)?\s*',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:cho\s+chặng\s+này|cho\s+chang\s+nay|chặng\s+này|chang\s+nay|ở\s+đây|o\s+day|tại\s+đây|tai\s+day)\s*[:,\-]?\s*',
      caseSensitive: false,
    ),
    '',
  );
  // Also strip trailing "trước X phút" if placed at the end
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'\s*(?:trước|truoc|sớm|som)\s+\d{1,3}\s*(?:phút|phut|p|ph|tiếng|tieng|giờ|gio)\s*$',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.trim();
  if (cleaned.isEmpty ||
      _foldVi(cleaned) == _foldVi(stopName) ||
      _foldVi(cleaned) == 'cho ${_foldVi(stopName)}' ||
      _foldVi(cleaned) == 'di ${_foldVi(stopName)}') {
    return 'Chuẩn bị xuất phát đi $stopName (giờ chặng $effectiveStartHm)';
  }
  return cleaned[0].toUpperCase() + cleaned.substring(1);
}

String extractCleanNoteDraft({
  required String userPrompt,
  required String stopName,
  String? existingNote,
}) {
  var cleaned = userPrompt.trim();
  final colonIdx = cleaned.indexOf(':');
  if (colonIdx >= 0 && colonIdx + 1 < cleaned.length) {
    final afterColon = cleaned.substring(colonIdx + 1).trim();
    if (afterColon.isNotEmpty) {
      return afterColon[0].toUpperCase() + afterColon.substring(1);
    }
  }

  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:wandy\s*(?:ơi|oi)?[,\s]*)?(?:hãy\s+|hay\s+|giúp\s+mình\s+|giup\s+minh\s+)?'
      r'(?:thêm\s+ghi\s+chú|them\s+ghi\s+chu|lưu\s+ghi\s+chú|luu\s+ghi\s+chu|sửa\s+ghi\s+chú|sua\s+ghi\s+chu|ghi\s+chú|ghi\s+chu|lưu\s+ý|luu\s+y|ghi\s+lại|ghi\s+lai|note)\s*',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:cho\s+chặng\s+này|cho\s+chang\s+nay|chặng\s+này|chang\s+nay|ở\s+đây|o\s+day|tại\s+đây|tai\s+day)\s*(?:là|la)?\s*[:,\-]?\s*',
      caseSensitive: false,
    ),
    '',
  );
  final foldedStop = _foldVi(stopName);
  if (foldedStop.isNotEmpty) {
    final escapedStop = RegExp.escape(stopName);
    cleaned = cleaned.replaceFirst(
      RegExp('^(?:cho\\s+|tại\\s+|tai\\s+|ở\\s+|o\\s+)?$escapedStop\\s*(?:là|la)?\\s*[:,\\-]?\\s*',
          caseSensitive: false),
      '',
    );
  }
  cleaned = cleaned.trim();
  if (cleaned.isEmpty) {
    final fallback = existingNote?.trim() ?? '';
    return fallback.isNotEmpty ? fallback : 'Mang thẻ sinh viên / giấy tờ cần thiết';
  }
  return cleaned[0].toUpperCase() + cleaned.substring(1);
}

/// Resolves which stop in [trip] the prompt targets, returning either:
/// - a single resolved stop, OR
/// - 2+ ambiguous stops when e.g. the trip contains two museums (`Bảo tàng Đà Nẵng`
///   and `Bảo tàng Điêu khắc Chăm`) and the prompt mentions `"bảo tàng"` without
///   identifying which one!
({
  _FlattenedTripStop? singleStop,
  List<_FlattenedTripStop> ambiguousStops,
}) _resolveTargetStopInTrip({
  required List<_FlattenedTripStop> allStops,
  required String defaultItemId,
  required String userPrompt,
  String? forcedItemId,
}) {
  if (allStops.isEmpty) {
    return (singleStop: null, ambiguousStops: const []);
  }

  if (forcedItemId != null && forcedItemId.trim().isNotEmpty) {
    final forced = allStops.where((s) => s.item.id == forcedItemId.trim()).toList();
    if (forced.isNotEmpty) {
      return (singleStop: forced.first, ambiguousStops: const []);
    }
  }

  final defaultStop = allStops.firstWhere(
    (s) => s.item.id == defaultItemId,
    orElse: () => allStops.first,
  );

  final foldedPrompt = _foldVi(userPrompt);
  if (foldedPrompt.isEmpty || _deicticCurrentStopRe.hasMatch(foldedPrompt)) {
    return (singleStop: defaultStop, ambiguousStops: const []);
  }

  // 1. Check exact full stop-name containment first (longest stop name wins if one is a superstring)
  final exactNameMatches = allStops
      .where(
        (s) =>
            s.foldedStopName.isNotEmpty &&
            RegExp('(?<![a-z0-9])${RegExp.escape(s.foldedStopName)}(?![a-z0-9])')
                .hasMatch(foldedPrompt),
      )
      .toList();
  if (exactNameMatches.length == 1) {
    return (singleStop: exactNameMatches.first, ambiguousStops: const []);
  }
  if (exactNameMatches.length >= 2) {
    // Sort by longest name; if strictly longest exists, pick it, else ambiguous
    exactNameMatches.sort(
      (a, b) => b.foldedStopName.length.compareTo(a.foldedStopName.length),
    );
    if (exactNameMatches[0].foldedStopName.length >
        exactNameMatches[1].foldedStopName.length) {
      return (singleStop: exactNameMatches.first, ambiguousStops: const []);
    }
    return (singleStop: null, ambiguousStops: exactNameMatches);
  }

  // 2. Check generic place-type group keywords (e.g. "bao tang" when trip has 2 museums!)
  for (final groupPrefix in _genericPlaceGroupPrefixes) {
    final mentionsGroup =
        RegExp('(?<![a-z0-9])${RegExp.escape(groupPrefix)}(?![a-z0-9])')
            .hasMatch(foldedPrompt);
    if (!mentionsGroup) continue;

    final groupStops = allStops.where((s) {
      final actFolded = _foldVi(s.item.activity);
      return s.foldedStopName.contains(groupPrefix) ||
          actFolded.contains(groupPrefix);
    }).toList();

    if (groupStops.length >= 2) {
      // Check whether distinguishing tokens (tokens outside the shared group prefix) uniquely identify one stop!
      final groupPrefixTokens = groupPrefix.split(' ').toSet();
      final scored = <({_FlattenedTripStop stop, int uniqueHits})>[];
      for (final candidate in groupStops) {
        final otherTokens = <String>{};
        for (final sibling in groupStops) {
          if (identical(sibling, candidate)) continue;
          otherTokens.addAll(sibling.foldedStopName.split(' '));
        }
        final distinguishingTokens = candidate.foldedStopName
            .split(' ')
            .where(
              (t) =>
                  t.length >= 2 &&
                  !groupPrefixTokens.contains(t) &&
                  !_stopMatchNoiseTokens.contains(t) &&
                  !otherTokens.contains(t),
            )
            .toSet();
        var hits = 0;
        for (final tok in distinguishingTokens) {
          if (RegExp('(?<![a-z0-9])${RegExp.escape(tok)}(?![a-z0-9])')
              .hasMatch(foldedPrompt)) {
            hits++;
          }
        }
        scored.add((stop: candidate, uniqueHits: hits));
      }

      final positive = scored.where((e) => e.uniqueHits > 0).toList()
        ..sort((a, b) => b.uniqueHits.compareTo(a.uniqueHits));
      if (positive.length == 1 ||
          (positive.length >= 2 &&
              positive[0].uniqueHits > positive[1].uniqueHits)) {
        return (singleStop: positive.first.stop, ambiguousStops: const []);
      }

      // Ambiguous! E.g. trip has 2 museums and user asked about "bảo tàng" without distinguishing which one!
      return (singleStop: null, ambiguousStops: groupStops);
    } else if (groupStops.length == 1) {
      return (singleStop: groupStops.first, ambiguousStops: const []);
    }
  }

  // 3. Token overlap matching against all stops in the trip
  final promptTokens = foldedPrompt
      .split(' ')
      .where((t) => t.length >= 2 && !_stopMatchNoiseTokens.contains(t))
      .toSet();
  if (promptTokens.isNotEmpty) {
    final tokenScores = <({_FlattenedTripStop stop, int hits})>[];
    for (final s in allStops) {
      final stopTokens = s.foldedStopName
          .split(' ')
          .where((t) => t.length >= 2 && !_stopMatchNoiseTokens.contains(t))
          .toSet();
      final hits = stopTokens.intersection(promptTokens).length;
      if (hits >= 2 || (stopTokens.length == 1 && hits == 1)) {
        tokenScores.add((stop: s, hits: hits));
      }
    }
    tokenScores.sort((a, b) => b.hits.compareTo(a.hits));
    if (tokenScores.length == 1 ||
        (tokenScores.length >= 2 && tokenScores[0].hits > tokenScores[1].hits)) {
      return (singleStop: tokenScores.first.stop, ambiguousStops: const []);
    }
    if (tokenScores.length >= 2 && tokenScores[0].hits == tokenScores[1].hits) {
      final topHits = tokenScores[0].hits;
      return (
        singleStop: null,
        ambiguousStops: tokenScores
            .where((e) => e.hits == topHits)
            .map((e) => e.stop)
            .toList(),
      );
    }
  }

  // 4. Default to the active stop passed from OnTripScreen (`itemId`)
  return (singleStop: defaultStop, ambiguousStops: const []);
}

/// Pure resolver producing an On-Trip Wandy turn (Reminder Card, Note Editor Card,
/// Directions Reuse Card, 2-Museum Disambiguation Card, or Live Grounded Question).
ResolvedWandyOnTripTurn resolveWandyOnTripTurn({
  required String proposalId,
  required TripModel trip,
  required OnTripCompanionState companionState,
  required String defaultItemId,
  required String userPrompt,
  WandyOnTripIntentKind? forcedIntentKind,
  String? forcedItemId,
}) {
  final allStops = _flattenStops(trip, companionState);
  final intent = forcedIntentKind ?? classifyWandyOnTripIntent(userPrompt);
  final target = _resolveTargetStopInTrip(
    allStops: allStops,
    defaultItemId: defaultItemId,
    userPrompt: userPrompt,
    forcedItemId: forcedItemId,
  );

  // Ambiguous stop (e.g. 2 museums in trip and prompt doesn't specify which museum):
  if (target.ambiguousStops.length >= 2) {
    final options = target.ambiguousStops
        .map(
          (s) => WandyOnTripStopOption(
            tripId: trip.id,
            itemId: s.item.id,
            dayNumber: s.day.dayNumber,
            dateLabel: formatOnTripDayDateLabel(trip, s.day),
            timeRangeLabel:
                formatItineraryTimeRange(s.effectiveStart, s.effectiveEnd) ??
                    'Chưa chốt giờ',
            stopName: s.stopName,
            placeId: s.item.placeId,
            verifiedAddress: s.item.placeAddress ?? s.cachedPlace?.address,
            hasCoordinates: s.hasCoordinates,
          ),
        )
        .toList();
    final namesJoined = options.map((o) => '**${o.stopName}**').join(' và ');
    return ResolvedWandyOnTripTurn(
      intentKind: intent,
      assistantReplyVi:
          'Trong chuyến **${trip.title}** có ${options.length} địa điểm phù hợp ($namesJoined). Bạn muốn chọn địa điểm nào?',
      proposal: WandyOnTripActionProposal(
        proposalId: proposalId,
        kind: WandyOnTripProposalKind.disambiguation,
        pendingIntentKind: intent,
        rawUserPrompt: userPrompt,
        tripId: trip.id,
        tripTitle: trip.title,
        itemId: defaultItemId,
        stopName: options.first.stopName,
        dayNumber: options.first.dayNumber,
        dateLabel: options.first.dateLabel,
        stopTimeRangeLabel: options.first.timeRangeLabel,
        disambiguationOptions: options,
      ),
    );
  }

  final resolved = target.singleStop;
  if (resolved == null) {
    return const ResolvedWandyOnTripTurn(
      intentKind: WandyOnTripIntentKind.generalQuestion,
      assistantReplyVi: '',
      forwardToLiveWandyStop: (placeId: null, stopName: ''),
    );
  }

  final dateLabel = formatOnTripDayDateLabel(trip, resolved.day);
  final timeRange = formatItineraryTimeRange(
        resolved.effectiveStart,
        resolved.effectiveEnd,
      ) ??
      'Chưa chốt giờ';
  final verifiedAddr =
      resolved.item.placeAddress ?? resolved.cachedPlace?.address;

  switch (intent) {
    case WandyOnTripIntentKind.reminder:
      final timing = parseReminderTimingFromPrompt(
        userPrompt: userPrompt,
        stopStartTimeHm: resolved.effectiveStart,
      );
      final content = extractCleanReminderContent(
        userPrompt: userPrompt,
        stopName: resolved.stopName,
        effectiveStartHm: timing.effectiveStartHm,
      );
      return ResolvedWandyOnTripTurn(
        intentKind: intent,
        assistantReplyVi:
            'Mình đã chuẩn bị lời nhắc cho chặng **${resolved.stopName}** ($dateLabel · nhắc lúc **${timing.reminderHmLabel}**). Bạn kiểm tra thông tin và bấm xác nhận bên dưới nhé.',
        proposal: WandyOnTripActionProposal(
          proposalId: proposalId,
          kind: WandyOnTripProposalKind.reminder,
          pendingIntentKind: intent,
          rawUserPrompt: userPrompt,
          tripId: trip.id,
          tripTitle: trip.title,
          itemId: resolved.item.id,
          stopName: resolved.stopName,
          placeId: resolved.item.placeId,
          verifiedAddress: verifiedAddr,
          dayNumber: resolved.day.dayNumber,
          dateLabel: dateLabel,
          stopTimeRangeLabel: timeRange,
          effectiveStartTimeHm: timing.effectiveStartHm,
          leadMinutes: timing.leadMinutes,
          reminderHmLabel: timing.reminderHmLabel,
          proposedContent: content,
          hasCoordinates: resolved.hasCoordinates,
        ),
      );

    case WandyOnTripIntentKind.note:
      final cleanedItemNote = (resolved.item.notes ?? '')
          .replaceAll(RegExp(r'\s*\[[^\]]*\]'), '')
          .trim();
      final existingNote = resolved.stopState?.customNote ?? cleanedItemNote;
      final draft = extractCleanNoteDraft(
        userPrompt: userPrompt,
        stopName: resolved.stopName,
        existingNote: existingNote,
      );
      return ResolvedWandyOnTripTurn(
        intentKind: intent,
        assistantReplyVi:
            'Mình đã soạn sẵn ghi chú cho chặng **${resolved.stopName}**. Bạn có thể xem lại hoặc chỉnh sửa nội dung bên dưới trước khi bấm **Lưu ghi chú**.',
        proposal: WandyOnTripActionProposal(
          proposalId: proposalId,
          kind: WandyOnTripProposalKind.note,
          pendingIntentKind: intent,
          rawUserPrompt: userPrompt,
          tripId: trip.id,
          tripTitle: trip.title,
          itemId: resolved.item.id,
          stopName: resolved.stopName,
          placeId: resolved.item.placeId,
          verifiedAddress: verifiedAddr,
          dayNumber: resolved.day.dayNumber,
          dateLabel: dateLabel,
          stopTimeRangeLabel: timeRange,
          proposedContent: draft,
          hasCoordinates: resolved.hasCoordinates,
        ),
      );

    case WandyOnTripIntentKind.directions:
      final missingReason = resolved.hasCoordinates
          ? null
          : ((resolved.item.placeId == null ||
                  resolved.item.placeId!.trim().isEmpty)
              ? 'Chưa thể chỉ đường: chặng này chưa gắn mã địa điểm (placeId) nên chưa có tọa độ bản đồ.'
              : 'Chưa thể chỉ đường: địa điểm này còn thiếu tọa độ bản đồ đã xác minh.');
      final reply = resolved.hasCoordinates
          ? 'Đã xác định điểm đến **${resolved.stopName}**${verifiedAddr != null && verifiedAddr.trim().isNotEmpty ? ' ($verifiedAddr)' : ''}. Bạn bấm nút mở bản đồ bên dưới để xem đúng ghim và chỉ đường.'
          : 'Chặng **${resolved.stopName}** hiện chưa có tọa độ xác minh để mở bản đồ chỉ đường.';
      return ResolvedWandyOnTripTurn(
        intentKind: intent,
        assistantReplyVi: reply,
        proposal: WandyOnTripActionProposal(
          proposalId: proposalId,
          kind: WandyOnTripProposalKind.directions,
          pendingIntentKind: intent,
          rawUserPrompt: userPrompt,
          tripId: trip.id,
          tripTitle: trip.title,
          itemId: resolved.item.id,
          stopName: resolved.stopName,
          placeId: resolved.item.placeId,
          verifiedAddress: verifiedAddr,
          dayNumber: resolved.day.dayNumber,
          dateLabel: dateLabel,
          stopTimeRangeLabel: timeRange,
          hasCoordinates: resolved.hasCoordinates,
          missingCoordinatesReason: missingReason,
        ),
      );

    case WandyOnTripIntentKind.generalQuestion:
      return ResolvedWandyOnTripTurn(
        intentKind: intent,
        assistantReplyVi: '',
        forwardToLiveWandyStop: (
          placeId: resolved.item.placeId,
          stopName: resolved.stopName,
        ),
      );
  }
}
