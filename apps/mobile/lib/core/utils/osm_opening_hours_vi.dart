/// Pure Vietnamese humanizer for OpenStreetMap `opening_hours` strings,
/// photo author attribution markup, and date deduplication.
library;

const Map<String, String> _osmDayLabelsVi = {
  'mo': 'Thứ Hai',
  'tu': 'Thứ Ba',
  'we': 'Thứ Tư',
  'th': 'Thứ Năm',
  'fr': 'Thứ Sáu',
  'sa': 'Thứ Bảy',
  'su': 'Chủ Nhật',
  'ph': 'Ngày lễ',
};

String _normalizeEnDash(String timeRange) {
  return timeRange.replaceAllMapped(
    RegExp(r'(\d{1,2}:\d{2})\s*-\s*(\d{1,2}:\d{2})'),
    (m) => '${m.group(1)}–${m.group(2)}',
  );
}

String? _humanizeDaySelector(String rawSelector) {
  final trimmed = rawSelector.trim();
  if (trimmed.isEmpty) return null;
  final parts = trimmed.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty);
  final out = <String>[];
  for (final part in parts) {
    final rangeMatch =
        RegExp(r'^([A-Za-z]{2})\s*-\s*([A-Za-z]{2})$').firstMatch(part);
    if (rangeMatch != null) {
      final start = _osmDayLabelsVi[rangeMatch.group(1)!.toLowerCase()];
      final end = _osmDayLabelsVi[rangeMatch.group(2)!.toLowerCase()];
      if (start == null || end == null) return null;
      if (rangeMatch.group(1)!.toLowerCase() == 'mo' &&
          rangeMatch.group(2)!.toLowerCase() == 'su') {
        out.add('Hằng ngày');
      } else {
        out.add('$start – $end');
      }
      continue;
    }
    final single = _osmDayLabelsVi[part.toLowerCase()];
    if (single == null) return null;
    out.add(single);
  }
  return out.isEmpty ? null : out.join(', ');
}

String? _humanizeTimeSpec(String rawTimes) {
  final trimmed = rawTimes.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (lower == 'off' || lower == 'closed') return 'Nghỉ';
  if (lower == 'open') return 'Mở cửa';
  if (lower == '24/7' || lower == '00:00-24:00') return 'Cả ngày (24/7)';

  final intervals =
      trimmed.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  if (intervals.isEmpty) return null;
  for (final iv in intervals) {
    if (!RegExp(r'^\d{1,2}:\d{2}\s*[-–]\s*\d{1,2}:\d{2}\+?').hasMatch(iv)) {
      return null;
    }
  }
  return intervals.map(_normalizeEnDash).join(', ');
}

/// Converts standard OSM `opening_hours` expressions (e.g. `Tu-Su 08:00-17:00`,
/// `Mo-Su 07:30-11:30,13:30-17:00; Mo off`, `24/7`, `08:00-22:00`) into clear
/// Vietnamese while safely returning [raw] unchanged when custom prose or
/// unparseable rules appear.
String? humanizeOsmOpeningHoursVi(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.trim();
  if (cleaned.isEmpty) return null;

  if (cleaned == '24/7') return 'Mở cửa cả ngày (24/7)';

  // Already Vietnamese / multi-source provenance prose -> only normalize time dashes.
  if (RegExp(r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđĐ]')
          .hasMatch(cleaned) ||
      cleaned.contains('·')) {
    return cleaned;
  }

  // Pure time interval(s) without day selector, e.g. `08:00-17:00` or `07:30-11:30, 13:30-17:00`
  final pureTimes = _humanizeTimeSpec(cleaned);
  if (pureTimes != null) {
    return 'Hằng ngày: $pureTimes';
  }

  final clauses = cleaned
      .split(';')
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toList();
  if (clauses.isEmpty) return cleaned;

  final translatedClauses = <String>[];
  for (final clause in clauses) {
    if (clause == '24/7') {
      translatedClauses.add('Mở cửa cả ngày (24/7)');
      continue;
    }
    final pureClauseTime = _humanizeTimeSpec(clause);
    if (pureClauseTime != null) {
      translatedClauses.add(pureClauseTime);
      continue;
    }
    final match = RegExp(
      r'^([A-Za-z]{2}(?:\s*-\s*[A-Za-z]{2})?(?:\s*,\s*[A-Za-z]{2}(?:\s*-\s*[A-Za-z]{2})?)*)\s+(.+)$',
    ).firstMatch(clause);
    if (match == null) {
      return cleaned;
    }
    final dayVi = _humanizeDaySelector(match.group(1)!);
    final timeVi = _humanizeTimeSpec(match.group(2)!);
    if (dayVi == null || timeVi == null) {
      return cleaned;
    }
    translatedClauses.add('$dayVi: $timeVi');
  }

  return translatedClauses.join(' · ');
}

/// Concise one-line opening-hours cue for discovery cards when verified/known.
String? conciseOpeningHoursCardLabelVi({
  String? openingHours,
  String? provenanceSummary,
  bool hasConflict = false,
}) {
  if (hasConflict) return null; // Handled by explicit conflict warning pill
  final source = (provenanceSummary != null && provenanceSummary.trim().isNotEmpty)
      ? provenanceSummary.trim()
      : openingHours?.trim();
  if (source == null || source.isEmpty) return null;
  final humanized = humanizeOsmOpeningHoursVi(source) ?? source;
  if (humanized.length <= 42) return humanized;
  return '${humanized.substring(0, 40).trimRight()}…';
}

/// Strips raw HTML tags, Commons `User:` prefixes, and HTML entities from
/// Wikimedia/OSM author strings while keeping the human-readable creator name.
String? cleanAttributionAuthorName(String? rawArtist) {
  if (rawArtist == null) return null;
  var text = rawArtist
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\bUser:\s*', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*\(talk\s*\|\s*contribs\)', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) return null;
  if (text.length > 60) {
    text = '${text.substring(0, 58).trimRight()}…';
  }
  return text;
}
