/// Strongly typed AI Chat models matching NestJS and FastAPI contracts.
import '../../map/data/place_model.dart';
import '../../trips/data/wandy_ontrip_action_models.dart';

const String kEmptyVerifiedPoiPhotosText =
    'GoMate chưa có ảnh đã xác minh cho địa điểm này';

final RegExp _localPhotoQueryRe = RegExp(
  r'(xem\s*ảnh|xem\s*anh|xem\s*hình|xem\s*hinh|'
  r'ảnh\s*và\s*video|anh\s*va\s*video|video\s*và\s*ảnh|video\s*va\s*anh|'
  r'có\s*ảnh|co\s*anh|có\s*hình|co\s*hinh|'
  r'ảnh\s*ở\s*đây|anh\s*o\s*day|ảnh\s*nơi\s*này|anh\s*noi\s*nay|'
  r'ảnh\s*địa\s*điểm|anh\s*dia\s*diem|ảnh\s*thực\s*tế|anh\s*thuc\s*te|'
  r'ảnh\s*bảo\s*tàng|anh\s*bao\s*tang|ảnh\s*quán|anh\s*quan|'
  r'hình\s*ảnh|hinh\s*anh|'
  r'trông\s*thế\s*nào|trong\s*the\s*nao|trông\s*ra\s*sao|trong\s*ra\s*sao|'
  r'nhìn\s*thế\s*nào|nhin\s*the\s*nao|nhìn\s*ra\s*sao|nhin\s*ra\s*sao|'
  r'bên\s*ngoài\s*thế\s*nào|bên\s*trong\s*thế\s*nào|không\s*gian\s*thế\s*nào)',
  caseSensitive: false,
);

bool isLocalPoiPhotoQuery(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  return _localPhotoQueryRe.hasMatch(t);
}

String _foldViForMatch(String raw) {
  var s = raw.toLowerCase();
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
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    sb.write(map[ch] ?? ch);
  }
  return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Formats `<placeName> · <city>` so same-name branches across cities
/// (e.g. "Bảo tàng Hồ Chí Minh · Đà Nẵng" vs "Bảo tàng Hồ Chí Minh · Huế")
/// are always distinguishable without duplicating a trailing city name.
String formatPlaceWithBranch(
  String? placeName,
  String? city, {
  String? streetDistinguisher,
}) {
  final p = placeName?.trim() ?? '';
  final c = city?.trim() ?? '';
  final st = streetDistinguisher?.trim() ?? '';
  String base;
  if (p.isEmpty) {
    base = c;
  } else if (c.isEmpty) {
    base = p;
  } else {
    final foldedPlace = _foldViForMatch(p);
    final foldedCity = _foldViForMatch(c);
    if (foldedPlace.endsWith('· $foldedCity') ||
        foldedPlace.endsWith(' $foldedCity') ||
        foldedPlace == foldedCity) {
      base = p;
    } else {
      base = '$p · $c';
    }
  }
  if (st.isEmpty) return base;
  final shortStreet = st.split(',').first.trim();
  if (shortStreet.isEmpty ||
      _foldViForMatch(base).contains(_foldViForMatch(shortStreet))) {
    return base;
  }
  return '$base ($shortStreet)';
}

final RegExp _pinnedDeicticQueryRe = RegExp(
  r'(?<![a-z0-9])(o\s+day|tai\s+day|noi\s+nay|cho\s+nay|dia\s+diem\s+nay|bao\s+tang\s+nay|co\s+so\s+nay|chi\s+nhanh\s+nay)(?![a-z0-9])',
);

bool isPinnedDeicticQuery(String text) {
  final folded = _foldViForMatch(text);
  if (folded.isEmpty) return false;
  return _pinnedDeicticQueryRe.hasMatch(folded);
}

final RegExp _comparisonQueryRe = RegExp(
  r'(?<![a-z0-9])(so\s+sanh|doi\s+chieu\s+(?:hai|2|cac)|khac\s+nhau\s+(?:gi|nhu\s+the\s+nao|the\s+nao)|hai\s+noi\s+khac)(?![a-z0-9])',
);

bool isComparisonQuery(String text) {
  final folded = _foldViForMatch(text);
  if (folded.isEmpty) return false;
  return _comparisonQueryRe.hasMatch(folded);
}

final RegExp _branchSwitchCueRe = RegExp(
  r'(?<![a-z0-9])(con\s+|the\s+con\s+|vay\s+con\s+|chi\s+nhanh|co\s+so|ben\s+hue|ben\s+ha\s+noi|ben\s+da\s+nang)(?![a-z0-9])',
);

bool hasBranchSwitchCue(String text) {
  final folded = _foldViForMatch(text);
  if (folded.isEmpty) return false;
  return _branchSwitchCueRe.hasMatch(folded);
}

final RegExp _generalAreaBrowseCueRe = RegExp(
  r'(?<![a-z0-9])(co\s+gi\s+choi|choi\s+gi|an\s+gi|an\s+toi|an\s+trua|an\s+sang|quan\s+nao|nha\s+hang\s+nao|khach\s+san|homestay|diem\s+du\s+lich|goi\s+y\s+\d+\s+diem|thoi\s+tiet)(?![a-z0-9])',
);

/// True when the user explicitly asks a general city-wide browse question
/// (e.g. "Còn ở Huế có gì chơi?", "Ở Huế ăn tối quán nào ngon?") rather than
/// asking about a sibling museum/POI branch ("Còn Huế?", "Còn Huế thì sao?", "còn Hue thì sao").
bool isExplicitGeneralAreaBrowseQuery(
  String text, {
  String? currentPlaceName,
}) {
  final folded = _foldViForMatch(text);
  if (folded.isEmpty) return false;
  if (currentPlaceName != null && currentPlaceName.trim().isNotEmpty) {
    final foldedPlace = _foldViForMatch(currentPlaceName);
    if (foldedPlace.isNotEmpty && folded.contains(foldedPlace)) {
      return false;
    }
  }
  if (RegExp(r'(?<![a-z0-9])(chi\s+nhanh|co\s+so|bao\s+tang)(?![a-z0-9])')
      .hasMatch(folded)) {
    return false;
  }
  return _generalAreaBrowseCueRe.hasMatch(folded);
}

/// Normalizes fold-comparable Vietnamese text for entity/city matching.
String foldViText(String? raw) => _foldViForMatch(raw ?? '');

/// Extracts 1-based candidate addresses from Backend's disambiguation markdown reply
/// (e.g. `1. **Name (Hà Nội)** — Địa chỉ: **216 Đường Trần Quang Khải...**`)
/// as a fallback when `place_candidates` JSON omits `address`.
List<String?> extractOrderedCandidateAddressesFromReply(String reply) {
  if (reply.trim().isEmpty) return const [];
  final results = <String?>[];
  final lineRe = RegExp(
    r'^\s*\d+\.\s*\*\*[^*]+\*\*\s*[—\-–]\s*(.+)$',
    multiLine: true,
  );
  for (final m in lineRe.allMatches(reply)) {
    var tail = (m.group(1) ?? '').trim();
    final addrMatch = RegExp(
      r'Địa\s+chỉ:\s*\*\*([^*]+)\*\*',
      caseSensitive: false,
    ).firstMatch(tail);
    if (addrMatch != null) {
      results.add(addrMatch.group(1)!.trim());
      continue;
    }
    cleanedTail:
    {
      tail = tail.replaceAll('*', '').replaceAll(RegExp(r'^\(|\)$'), '').trim();
      if (tail.isNotEmpty) {
        results.add(tail);
        break cleanedTail;
      }
      results.add(null);
    }
  }
  return results;
}

/// Maps each citation URL in a comparison reply (`1. **... (Đà Nẵng)** ... https://...`)
/// to its corresponding branch city so source chips clearly distinguish
/// `OpenStreetMap · Đà Nẵng` vs `OpenStreetMap · Huế`.
Map<String, String> extractComparisonSourceCities(
  String reply, {
  WandyEntityTrace? entityTrace,
  List<String> sources = const [],
}) {
  final map = <String, String>{};
  if (reply.trim().isNotEmpty) {
    final sectionRe = RegExp(
      r'(?:^|\n)\s*\d+\.\s*\*\*[^*\n]*\(([^)\n]+)\)\*\*([\s\S]*?)(?=(?:\n\s*\d+\.\s*\*\*)|$)',
    );
    final urlRe = RegExp(r'https?://[^\s\)\]]+');
    for (final m in sectionRe.allMatches(reply)) {
      final rawCity = (m.group(1) ?? '').trim();
      String? canonCity;
      for (final entry in _vietnamCityPatterns) {
        if (entry.pattern.hasMatch(rawCity)) {
          canonCity = entry.canonicalName;
          break;
        }
      }
      canonCity ??= rawCity;
      if (canonCity.isEmpty) continue;
      final body = m.group(2) ?? '';
      for (final um in urlRe.allMatches(body)) {
        final u = um.group(0)!.trim().replaceFirst(RegExp(r'[.,;]+$'), '');
        if (u.isNotEmpty) {
          map[u] = canonCity;
        }
      }
    }
  }
  if (map.length < 2 &&
      entityTrace != null &&
      entityTrace.searchReturnedPlaces.length == sources.length &&
      sources.length >= 2) {
    for (var i = 0; i < sources.length; i++) {
      final c = entityTrace.searchReturnedPlaces[i].city?.trim();
      if (c != null && c.isNotEmpty) {
        map.putIfAbsent(sources[i], () => c);
      }
    }
  }
  return map;
}

class _VietnamCityPattern {
  final String canonicalName;
  final RegExp pattern;
  final List<String> sameAreaAliases;

  const _VietnamCityPattern(
    this.canonicalName,
    this.pattern, {
    this.sameAreaAliases = const [],
  });
}

final List<_VietnamCityPattern> _vietnamCityPatterns = <_VietnamCityPattern>[
  _VietnamCityPattern(
    'Huế',
    RegExp(
      r'(?<!nguyễn\s)(?<!nguyen\s)(?<![\p{L}\p{N}])(thừa\s+thiên\s+huế|thua\s+thien\s+hue|tp\.?\s*huế|tp\.?\s*hue|thành\s+phố\s+huế|thanh\s+pho\s+hue|cố\s+đô\s+huế|co\s+do\s+hue|huế|hue)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Đà Nẵng',
    RegExp(
      r'(?<![\p{L}\p{N}])(đà\s+nẵng|da\s+nang)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Hạ Long',
    RegExp(
      r'(?<![\p{L}\p{N}])(vịnh\s+hạ\s+long|hạ\s+long|ha\s+long|bãi\s+cháy|hòn\s+gai)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
    sameAreaAliases: ['quang ninh'],
  ),
  _VietnamCityPattern(
    'Quảng Ninh',
    RegExp(
      r'(?<![\p{L}\p{N}])(quảng\s+ninh|quang\s+ninh)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
    sameAreaAliases: ['ha long'],
  ),
  _VietnamCityPattern(
    'Hà Nội',
    RegExp(
      r'(?<![\p{L}\p{N}])(hà\s+nội|ha\s+noi)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Hội An',
    RegExp(
      r'(?<![\p{L}\p{N}])(hội\s+an|hoi\s+an)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'TP. Hồ Chí Minh',
    RegExp(
      r'(?<![\p{L}\p{N}])(tp\.?\s*hồ\s+chí\s+minh|thành\s+phố\s+hồ\s+chí\s+minh|tp\.?\s*hcm|tphcm|sài\s+gòn|sai\s+gon)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Đà Lạt',
    RegExp(
      r'(?<![\p{L}\p{N}])(đà\s+lạt|da\s+lat)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Nha Trang',
    RegExp(
      r'(?<![\p{L}\p{N}])(nha\s+trang)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Phú Quốc',
    RegExp(
      r'(?<![\p{L}\p{N}])(phú\s+quốc|phu\s+quoc)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Cần Thơ',
    RegExp(
      r'(?<![\p{L}\p{N}])(cần\s+thơ|can\s+tho)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Sa Pa',
    RegExp(
      r'(?<![\p{L}\p{N}])(sa\s+pa|sapa)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
  _VietnamCityPattern(
    'Ninh Bình',
    RegExp(
      r'(?<![\p{L}\p{N}])(ninh\s+bình|ninh\s+binh)(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    ),
  ),
];

/// Detects when a user proactively switches to a different city/region inside
/// an active conversation (e.g. asking about "Huế" while previously anchored
/// to "Bảo tàng Hồ Chí Minh · Đà Nẵng"). Ignores pure distance questions anchored
/// to the current place ("từ đây đi Huế bao xa").
String? detectProactiveCitySwitch(
  String message, {
  String? currentCity,
  String? currentPlaceName,
}) {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return null;
  final foldedMsg = _foldViForMatch(trimmed);

  // Pure distance/route from current place keeps current place context
  final pureDistanceFromHere = RegExp(
    r'^(tu\s+day|o\s+day\s+cach|cach\s+.+\s+bao\s+xa|tu\s+day\s+di\s+.+\s+(bao\s+xa|bao\s+lau|mat\s+bao\s+lau))',
  );
  if (pureDistanceFromHere.hasMatch(foldedMsg)) {
    return null;
  }

  final foldedCurrentCity = _foldViForMatch(currentCity ?? '');
  final foldedCurrentPlace = _foldViForMatch(currentPlaceName ?? '');

  // Strip the current place name (e.g. "Bảo tàng Hồ Chí Minh") before matching
  // only if it doesn't hide an explicit city suffix like "ở Huế"
  for (final entry in _vietnamCityPatterns) {
    if (!entry.pattern.hasMatch(trimmed)) continue;
    final foldedTarget = _foldViForMatch(entry.canonicalName);
    if (foldedCurrentCity.isNotEmpty) {
      if (foldedCurrentCity == foldedTarget ||
          foldedCurrentCity.contains(foldedTarget) ||
          foldedTarget.contains(foldedCurrentCity) ||
          entry.sameAreaAliases.contains(foldedCurrentCity)) {
        continue;
      }
    } else if (foldedCurrentPlace.isNotEmpty &&
        foldedCurrentPlace.contains(foldedTarget)) {
      // Avoid triggering on "Bảo tàng Quảng Ninh" when user merely repeats its name
      final explicitSwitchCue = RegExp(
        r'(doi\s+sang|chuyen\s+sang|con\s+o|o\s+' +
            RegExp.escape(foldedTarget) +
            r'|tai\s+' +
            RegExp.escape(foldedTarget) +
            r'|di\s+' +
            RegExp.escape(foldedTarget) +
            r')',
      );
      if (!explicitSwitchCue.hasMatch(foldedMsg)) {
        continue;
      }
    }
    return entry.canonicalName;
  }
  return null;
}

/// Extracts the city explicitly resolved in Backend's verified dossier reply
/// (e.g. `Địa chỉ đã xác minh: 7 Lê Lợi, Huế.` or `cho **Bảo tàng Hồ Chí Minh** (Huế)`),
/// so UI labels and source chips never stay stale on an old city.
String? detectResolvedCityInReply(String reply) {
  if (reply.trim().isEmpty) return null;
  final addrMatch = RegExp(
    r'\*\*Địa\s+chỉ[^*]*:\*\*\s*([^\n]+)',
    caseSensitive: false,
  ).firstMatch(reply);
  if (addrMatch != null) {
    final addrLine = addrMatch.group(1) ?? '';
    for (final entry in _vietnamCityPatterns) {
      if (entry.pattern.hasMatch(addrLine)) {
        return entry.canonicalName;
      }
    }
  }
  final headerCityMatch = RegExp(
    r'kho\s+dữ\s+liệu\s+GoMate\**\s+cho\s+\*\*[^*]+\*\*\s*\(([^)]+)\)',
    caseSensitive: false,
  ).firstMatch(reply);
  if (headerCityMatch != null) {
    final candidate = headerCityMatch.group(1)?.trim() ?? '';
    for (final entry in _vietnamCityPatterns) {
      if (entry.pattern.hasMatch(candidate)) {
        return entry.canonicalName;
      }
    }
  }
  return null;
}

String friendlySourceLabelFromUrl(String rawUrl) {
  final u = rawUrl.trim().toLowerCase();
  if (u.contains('baotangdanang.vn')) return 'Bảo tàng Đà Nẵng';
  if (u.contains('danangfantasticity.com')) return 'Cổng Du lịch TP. Đà Nẵng';
  if (u.contains('chammuseum.vn')) return 'Bảo tàng Điêu khắc Chăm';
  if (u.contains('dnfam.vn')) return 'Bảo tàng Mỹ thuật Đà Nẵng';
  if (u.contains('halongbay.com.vn')) return 'Ban Quản lý Vịnh Hạ Long';
  if (u.contains('baochinhphu.vn')) return 'Báo Chính phủ';
  if (u.contains('openstreetmap.org')) return 'OpenStreetMap';
  if (u.contains('wikimedia.org')) return 'Wikimedia Commons';
  if (u.contains('wikipedia.org')) return 'Wikipedia';
  if (u.contains('wikivoyage.org')) return 'Wikivoyage';
  if (u.contains('sunworld.vn')) return 'Sun World';
  final host = Uri.tryParse(rawUrl.trim())?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '';
  return host.isNotEmpty ? host : 'Nguồn đối chiếu';
}

String _convertInlineUrlParensToMarkdown(String line) {
  // 0. Convert `theo Name (Alias): https://...` into `theo [Name](https://...)`
  var out = line.replaceAllMapped(
    RegExp(
      r'\b(theo|nguồn:?)\s+([A-ZÀ-Ỹa-zà-ỹ0-9][\wÀ-ỹ\s–\-/.]{1,52}?)(?:\s*\([A-Za-z0-9\s\-]+\))?\s*[:—\-]\s*(https?://[^\s\)\*]+)',
      caseSensitive: false,
      unicode: true,
    ),
    (m) {
      final prefix = m.group(1)!.trim();
      final label = m.group(2)!.replaceAll('*', '').trim();
      final cleanUrl = m.group(3)!.trim().replaceFirst(RegExp(r'[.,;]+$'), '');
      return '$prefix [$label]($cleanUrl)';
    },
  );
  // 1. Convert `Source Name (https://example.com/...)` into `[Source Name](https://example.com/...)`
  out = out.replaceAllMapped(
    RegExp(
      r'(?<!\])\b([A-ZÀ-Ỹa-zà-ỹ0-9][\wÀ-ỹ\s–\-/.]{1,48}?)\s*\((https?://[^\s\)]+)\)',
      unicode: true,
    ),
    (m) => '[${m.group(1)!.trim()}](${m.group(2)!.trim()})',
  );
  // 2. Convert `OpenStreetMap: https://...` into `[Name](url)`
  out = out.replaceAllMapped(
    RegExp(
      r'(?<!\[)\b(OpenStreetMap|Visit\s+Da\s+Nang|Wikipedia|Wikimedia\s+Commons|Wikivoyage|Cổng\s+Du\s+lịch[\wÀ-ỹ\s.]{0,24}|Ban\s+Quản\s+lý[\wÀ-ỹ\s]{0,30}|Bảo\s+tàng[\wÀ-ỹ\s–\-]{0,36}|Sun\s+World)\s*[:—\-]\s*(https?://[^\s\)\*]+)',
      caseSensitive: false,
      unicode: true,
    ),
    (m) => '[${m.group(1)!.trim()}](${m.group(2)!.trim().replaceFirst(RegExp(r'[.,;]+$'), '')})',
  );
  // 3. Convert any remaining bare `https?://...` (not inside Markdown `](url)`) into named `[Source](url)`
  final mdSpanRe = RegExp(r'\[[^\]]+\]\(https?://[^\s\)]+\)');
  final buf = StringBuffer();
  var cursor = 0;
  String convertBareUrls(String segment) {
    return segment.replaceAllMapped(
      RegExp(r'https?://[^\s\)\]\*,;]+'),
      (um) {
        var raw = um.group(0)!;
        var trailing = '';
        final tm = RegExp(r'([.]+)$').firstMatch(raw);
        if (tm != null) {
          trailing = tm.group(1)!;
          raw = raw.substring(0, raw.length - trailing.length);
        }
        return '[${friendlySourceLabelFromUrl(raw)}]($raw)$trailing';
      },
    );
  }

  for (final m in mdSpanRe.allMatches(out)) {
    if (m.start > cursor) {
      buf.write(convertBareUrls(out.substring(cursor, m.start)));
    }
    buf.write(m.group(0)!);
    cursor = m.end;
  }
  if (cursor < out.length) {
    buf.write(convertBareUrls(out.substring(cursor)));
  }
  return buf.toString();
}

/// Cleans technical jargon (`UNKNOWN`, `quy tắc C4`, duplicate arithmetic
/// `20.000đ → 20.000đ`, stray `*` around source notes, and raw URLs) from
/// customer-facing Wandy prose while keeping named source links and check dates.
String cleanWandyCustomerProse(String raw) {
  if (raw.trim().isEmpty) return raw;
  var s = raw;
  // Remove "(quy tắc C4)"
  s = s.replaceAll(
    RegExp(r'\s*\(\s*quy\s*tắc\s*C4\s*\)', caseSensitive: false),
    '',
  );
  // Clean verbose technical UNKNOWN clauses
  s = s.replaceAll(
    RegExp(
      r'\*?\*?Chưa\s+có\s+giá\s+xác\s+minh\*?\*?\s*\(\s*giữ\s+trạng\s+thái\s+UNKNOWN[^)]*\)',
      caseSensitive: false,
    ),
    'Chưa được xác minh',
  );
  s = s.replaceAll(
    RegExp(
      r'\*?\*?Chưa\s+biết\s+giá\*?\*?\s*\(\s*chưa\s+có\s+biểu\s+giá\s+cố\s+định[^)]*\)',
      caseSensitive: false,
    ),
    'Chưa được xác minh',
  );
  s = s.replaceAll(
    RegExp(
      r'còn\s+khoản\s+\*?\*?Chưa\s+có\s+giá\s+xác\s+minh[^:]*:\*?\*?\s*',
      caseSensitive: false,
    ),
    'còn khoản chưa xác minh: ',
  );
  s = s.replaceAll(
    RegExp(r'\s*\(\s*(?:giữ\s+)?trạng\s+thái\s+UNKNOWN[^)]*\)', caseSensitive: false),
    '',
  );
  s = s.replaceAll(RegExp(r'\bUNKNOWN\b\s*[/\-—]?\s*'), '');
  // Collapse duplicate arrow arithmetic `20.000đ → 20.000đ` and `1 sinh viên × 20.000đ = 20.000đ`
  s = s.replaceAllMapped(
    RegExp(r'(\d[\d.]*đ)\s*(?:→|->)\s*\*?\*?\1\*?\*?'),
    (m) => m.group(1)!,
  );
  s = s.replaceAllMapped(
    RegExp(
      r'(\d+\s+[A-Za-zÀ-ỹ\s]{2,22}?)\s*×\s*(\d[\d.]*đ(?:/lượt|/người)?)\s*=\s*(\d[\d.]*đ)',
      unicode: true,
    ),
    (m) {
      final party = m.group(1)!.trim();
      final total = m.group(3)!.trim();
      return '$total ($party)';
    },
  );
  // Strip outer single-asterisk wrapper around parenthetical citations `*(theo ...)*` -> `(theo ...)`
  s = s.replaceAllMapped(
    RegExp(r'(?<!\*)\*\(([^\n]+?)\)\*(?!\*)'),
    (m) => '(${m.group(1)!.trim()})',
  );
  // Strip raw technical coordinates tail `· Tọa độ xác minh: 16.0748319, 108.2239805`
  s = s.replaceAll(
    RegExp(
      r'\s*[·•\-—]\s*Tọa\s+độ\s+xác\s+minh:\s*`?-?\d+\.\d+\s*,\s*-?\d+\.\d+`?',
      caseSensitive: false,
    ),
    '',
  );
  s = s
      .split('\n')
      .map(_convertInlineUrlParensToMarkdown)
      .join('\n');
  return s;
}

class ParsedWandyStop {
  final int orderIndex;
  final String? suggestedTimeRange;
  final String placeName;
  final String? address;
  final String? openingHoursLine;
  final String? costLine;
  final String? verifiedAmountVi;
  final bool isCostUnverified;

  const ParsedWandyStop({
    required this.orderIndex,
    this.suggestedTimeRange,
    required this.placeName,
    this.address,
    this.openingHoursLine,
    this.costLine,
    this.verifiedAmountVi,
    required this.isCostUnverified,
  });
}

class ParsedWandyMultiPoiCard {
  final List<ParsedWandyStop> stops;
  final String? partyDescription;
  final String? city;
  final String? dateVi;
  final String? verifiedTotalVi;
  final String? footerSourcesLine;

  const ParsedWandyMultiPoiCard({
    required this.stops,
    this.partyDescription,
    this.city,
    this.dateVi,
    this.verifiedTotalVi,
    this.footerSourcesLine,
  });

  bool get hasScheduleTimes =>
      stops.any((s) => (s.suggestedTimeRange ?? '').trim().isNotEmpty);

  String buildConciseCostSummaryVi() {
    final party = (partyDescription ?? '').trim();
    final forParty = party.isNotEmpty ? ' cho $party' : '';
    final verifiedStops = stops
        .where((s) => !s.isCostUnverified && (s.verifiedAmountVi ?? '').isNotEmpty)
        .toList();
    final unknownStops = stops.where((s) => s.isCostUnverified).toList();

    final parts = <String>[];
    if (verifiedStops.length == 1) {
      final st = verifiedStops.first;
      final isMuseum = _foldViForMatch(st.placeName).startsWith('bao tang');
      final noun = isMuseum ? 'Vé ${st.placeName}' : 'Vé ${st.placeName}';
      parts.add('$noun$forParty: **${st.verifiedAmountVi}**');
    } else if (verifiedStops.length >= 2) {
      final breakdown = verifiedStops
          .map((s) => '${s.placeName}: ${s.verifiedAmountVi}')
          .join(' · ');
      final tot = (verifiedTotalVi ?? '').isNotEmpty ? verifiedTotalVi! : null;
      if (tot != null) {
        parts.add('Tổng vé đã xác minh$forParty: **$tot** ($breakdown)');
      } else {
        parts.add('Vé đã xác minh$forParty: $breakdown');
      }
    }

    if (unknownStops.isNotEmpty) {
      final names = unknownStops.map((s) => s.placeName).join(', ');
      parts.add('Chi phí tại $names chưa được xác minh');
    }

    if (parts.isEmpty) return '';
    return '${parts.join('. ')}.';
  }

  /// Lead block for Mục 10 + Mục 12:
  /// 1) 2-stop schedule (`1. 08:30–10:00 · Bảo tàng Đà Nẵng`, `2. 10:30–12:00 · Chợ Cồn`)
  /// 2) Concise known-cost summary (`Vé Bảo tàng Đà Nẵng cho 1 sinh viên: 20.000đ. Chi phí tại Chợ Cồn chưa được xác minh.`)
  String get leadMarkdown {
    final lines = <String>[];
    for (final st in stops) {
      final timePart = (st.suggestedTimeRange ?? '').trim();
      if (timePart.isNotEmpty) {
        lines.add('${st.orderIndex}. **$timePart · ${st.placeName}**');
      } else {
        lines.add('${st.orderIndex}. **${st.placeName}**');
      }
    }
    final costLine = buildConciseCostSummaryVi();
    if (costLine.isNotEmpty) {
      lines.add('');
      lines.add(costLine);
    }
    return lines.join('\n');
  }

  /// Expanded details block for Mục 10 + Mục 11 + Mục 12:
  /// Titled sections per place (`**Bảo tàng Đà Nẵng**`, `**Chợ Cồn**`) so each
  /// opening-hours & source line is unmistakably bound to its own place.
  String get expandedDetailsMarkdown {
    final party = (partyDescription ?? '').trim();
    final sections = <String>[];
    for (final st in stops) {
      final itemLines = <String>['**${st.placeName}**'];
      if ((st.openingHoursLine ?? '').trim().isNotEmpty) {
        itemLines.add('* Giờ mở cửa: ${st.openingHoursLine!.trim()}');
      }
      if (st.isCostUnverified) {
        itemLines.add('* Chi phí: Chưa được xác minh');
      } else if ((st.verifiedAmountVi ?? '').trim().isNotEmpty) {
        final label = party.isNotEmpty ? 'Vé ($party)' : 'Vé';
        itemLines.add('* $label: **${st.verifiedAmountVi!.trim()}**');
      } else if ((st.costLine ?? '').trim().isNotEmpty) {
        itemLines.add('* Chi phí: ${st.costLine!.trim()}');
      }
      if ((st.address ?? '').trim().isNotEmpty) {
        itemLines.add('* Địa chỉ: ${st.address!.trim()}');
      }
      sections.add(itemLines.join('\n'));
    }
    if ((footerSourcesLine ?? '').trim().isNotEmpty) {
      sections.add(footerSourcesLine!.trim());
    }
    return sections.join('\n\n');
  }

  /// Full clean titled display when `canPlanTrip == false` (pure multi-POI fact answer).
  String get fullTitledFactsMarkdown {
    final parts = <String>[expandedDetailsMarkdown];
    final costSummary = buildConciseCostSummaryVi();
    if (costSummary.isNotEmpty) {
      parts.add(costSummary);
    }
    return parts.join('\n\n');
  }
}

ParsedWandyMultiPoiCard? parseWandyMultiPoiReply(
  String rawReply, {
  String? partyDescriptionHint,
}) {
  final trimmed = rawReply.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains('bảng đối chiếu riêng từng cơ sở') ||
      trimmed.contains('cơ sở cùng tên')) {
    return null;
  }

  // Match numbered multi-POI headings:
  // `1. **08:30–10:00** · **Bảo tàng Đà Nẵng** · Đ/c: ...`
  // OR `1. **Bảo tàng Đà Nẵng** · Đ/c: ...`
  final headerRe = RegExp(
    r'^\s*(\d+)\.\s*(?:\*\*(\d{1,2}:\d{2}\s*[–\-]\s*\d{1,2}:\d{2})\*\*\s*[·•\-—]\s*)?\*\*([^*\n]+)\*\*(?:\s*[·•\-—]\s*Đ/c:\s*([^\n]+))?\s*$',
    multiLine: true,
  );
  final matches = headerRe.allMatches(trimmed).toList();
  if (matches.length < 2) return null;

  // Reject single-POI numbered fact lists like `1. **Giờ mở cửa:**` / `2. **Bảng giá:**`
  final singlePoiFieldRe = RegExp(
    r'^(?:giờ\s+mở\s+cửa|gio\s+mo\s+cua|giờ\s+hoạt\s+động|bảng\s+giá|giá\s+vé|chi\s+phí|địa\s+chỉ|nguồn|khung\s+giờ|lưu\s+ý|mục\s+\d)',
    caseSensitive: false,
  );
  for (final m in matches) {
    final titleCandidate = (m.group(3) ?? '').replaceAll('*', '').trim();
    if (titleCandidate.endsWith(':') ||
        singlePoiFieldRe.hasMatch(titleCandidate)) {
      return null;
    }
  }

  String? partyDesc = partyDescriptionHint?.trim();
  if (partyDesc == null || partyDesc.isEmpty) {
    final pm = RegExp(
      r'cho\s+\*\*(\d+\s+[^*\n]{2,24})\*\*',
      caseSensitive: false,
    ).firstMatch(trimmed);
    partyDesc = pm?.group(1)?.trim();
  }

  String? verifiedTotalVi;
  final totMatch = RegExp(
    r'Tổng\s+chi\s+phí\s+vé\s+đã\s+xác\s+minh[^:]*:\*?\*?\s*\*\*(\d[\d.]*đ)\*\*',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (totMatch != null) {
    verifiedTotalVi = totMatch.group(1)?.trim();
  }

  String? footerSourcesLine;
  for (final rawLine in trimmed.split('\n')) {
    final l = rawLine.trim();
    if (RegExp(r'^[\*\-]\s*\*\*Nguồn\s+đối\s+chiếu', caseSensitive: false)
        .hasMatch(l)) {
      final cleaned = cleanWandyCustomerProse(l)
          .replaceFirst(RegExp(r'^[\*\-]\s*'), '')
          .replaceAll('**', '')
          .replaceFirst(
            RegExp(r'^Nguồn\s+đối\s+chiếu(?:\s+đã\s+xác\s+minh)?:\s*', caseSensitive: false),
            '',
          )
          .trim();
      // Deduplicate identical consecutive named links (e.g. two OpenStreetMap links)
      final linkMatches =
          RegExp(r'\[([^\]]+)\]\((https?://[^\s\)]+)\)').allMatches(cleaned).toList();
      if (linkMatches.isNotEmpty) {
        final seenLabels = <String>{};
        final dedupLinks = <String>[];
        for (final lm in linkMatches) {
          final lbl = lm.group(1)!.trim();
          final url = lm.group(2)!.trim();
          if (seenLabels.add(lbl.toLowerCase())) {
            dedupLinks.add('[$lbl]($url)');
          }
        }
        final dateMatch = RegExp(
          r'((?:Kiểm\s+tra|Ngày\s+kiểm)[^.\n]*)',
          caseSensitive: false,
        ).firstMatch(cleaned);
        final dateSuffix =
            dateMatch != null ? ' · ${dateMatch.group(1)!.trim()}' : '';
        footerSourcesLine = 'Nguồn kiểm chứng: ${dedupLinks.join(' · ')}$dateSuffix';
      }
    }
  }

  final stops = <ParsedWandyStop>[];
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final idx = int.tryParse(m.group(1) ?? '') ?? (i + 1);
    final timeRange = m.group(2)?.trim();
    final placeName = (m.group(3) ?? '').replaceAll('**', '').trim();
    final address = m.group(4)?.replaceAll('**', '').trim();

    final bodyStart = m.end;
    final bodyEnd = (i + 1 < matches.length)
        ? matches[i + 1].start
        : trimmed.length;
    final rawSection = trimmed.substring(bodyStart, bodyEnd);

    String? hoursVal;
    String? costVal;
    for (final rawLine in rawSection.split('\n')) {
      final l = rawLine.trim();
      if (l.isEmpty) continue;
      // Stop reading stop-body once we hit global summary bullets (`* **Tổng...`, `* **Nguồn...`, `Bạn bấm...`)
      if (RegExp(
        r'^(?:[\*\-]\s*\*\*(?:Tổng|Nguồn)|Bạn\s+bấm\b)',
        caseSensitive: false,
      ).hasMatch(l)) {
        break;
      }
      final hm = RegExp(
        r'^[\*\-]\s*\*\*Giờ\s+mở\s+cửa:\*\*\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(l);
      if (hm != null) {
        hoursVal = cleanWandyCustomerProse(hm.group(1)!.trim())
            .replaceAll('**', '')
            .trim();
        continue;
      }
      final cm = RegExp(
        r'^[\*\-]\s*\*\*(?:Chi\s+phí\s*/\s*Vé|Giá\s+vé|Chi\s+phí):\*\*\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(l);
      if (cm != null) {
        costVal = cleanWandyCustomerProse(cm.group(1)!.trim())
            .replaceAll('**', '')
            .trim();
        continue;
      }
    }

    final foldedCost = _foldViForMatch(costVal ?? '');
    final isUnverified = costVal == null ||
        foldedCost.contains('chua co gia') ||
        foldedCost.contains('chua biet gia') ||
        foldedCost.contains('chua duoc xac minh') ||
        foldedCost.contains('chua xac minh');

    String? verifiedAmount;
    if (!isUnverified) {
      if (foldedCost.contains('da gom trong ve tuyen')) {
        verifiedAmount = '0đ (đã gồm trong vé tuyến)';
      } else {
        final am = RegExp(r'(\d[\d.]*đ)').firstMatch(costVal);
        verifiedAmount = am?.group(1) ?? costVal;
      }
    }

    stops.add(
      ParsedWandyStop(
        orderIndex: idx,
        suggestedTimeRange: timeRange,
        placeName: placeName,
        address: address,
        openingHoursLine: hoursVal,
        costLine: costVal,
        verifiedAmountVi: verifiedAmount,
        isCostUnverified: isUnverified,
      ),
    );
  }

  if (stops.length < 2) return null;
  return ParsedWandyMultiPoiCard(
    stops: stops,
    partyDescription: partyDesc,
    verifiedTotalVi: verifiedTotalVi,
    footerSourcesLine: footerSourcesLine,
  );
}

/// Ensures hours (`giờ`), price (`giá`), and photo (`ảnh`) answers or explicit
/// `"Chưa xác minh"` status appear right at the beginning of Wandy's message,
/// with source & check date placed directly adjacent to the related fact.
String reorderWandyReplyAnswerFirst(
  String rawReply, {
  String? userPrompt,
}) {
  final trimmed = rawReply.trim();
  if (trimmed.isEmpty) return trimmed;

  // Multi-POI schedule or multi-POI fact reply: keep each place's facts under its own heading (Mục 11 & 12)
  final multiPoi = parseWandyMultiPoiReply(trimmed);
  if (multiPoi != null) {
    return multiPoi.fullTitledFactsMarkdown;
  }

  // Preserve side-by-side numbered blocks on comparison & multi-branch disambiguation replies
  final isMultiEntityComparisonOrDisambig = trimmed.contains(
        'bảng đối chiếu riêng từng cơ sở',
      ) ||
      (RegExp(r'(?:^|\n)\s*1\.\s*\*\*[^*\n]+\*\*\s*\n\s+[\*\-]')
              .hasMatch(trimmed) &&
          RegExp(r'(?:^|\n)\s*2\.\s*\*\*[^*\n]+\*\*\s*\n\s+[\*\-]')
              .hasMatch(trimmed)) ||
      (RegExp(r'(?:^|\n)\s*1\.\s*\*\*[^*\n]+\*\*\s*[—\-–]').hasMatch(trimmed) &&
          RegExp(r'(?:^|\n)\s*2\.\s*\*\*[^*\n]+\*\*\s*[—\-–]')
              .hasMatch(trimmed));
  if (isMultiEntityComparisonOrDisambig) {
    return cleanWandyCustomerProse(trimmed);
  }

  final promptFolded = _foldViForMatch(userPrompt ?? '');
  final asksHours = RegExp(
    r'\b(gio|mo\s+cua|dong\s+cua|may\s+gio|con\s+mo|hoat\s+dong)\b',
  ).hasMatch(promptFolded);
  final asksPrice = RegExp(
    r'\b(gia|gia\s+ve|bang\s+gia|chi\s+phi|bao\s+nhieu|mien\s+phi|ve\s+vao)\b',
  ).hasMatch(promptFolded);
  final asksPhotos = isLocalPoiPhotoQuery(userPrompt ?? '');

  // Extract global check date & primary source if present in fallback header / footer
  String? headerCheckedDate;
  final headerDateMatch = RegExp(
    r'ngày\s+kiểm\s+tra(?:/cập\s+nhật)?(?:\s+dữ\s+liệu)?:\s*\*\*?([0-9]{1,2}/[0-9]{1,2}/[0-9]{4}|[^*)\n]+?)\*\*?(?:\)|\*|$)',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (headerDateMatch != null) {
    headerCheckedDate = headerDateMatch.group(1)?.replaceAll('*', '').trim();
  }

  String? footerSourceLabel;
  String? footerSourceUrl;
  String? footerCheckedDate;
  final rawLines = trimmed.split('\n');
  for (final rawLine in rawLines) {
    final l = rawLine.trim();
    if (RegExp(r'^[\*\-\d.]+\s*\*\*Nguồn\s+đối\s+chiếu:?\*\*', caseSensitive: false)
        .hasMatch(l)) {
      final mdMatch = RegExp(r'\[([^\]]+)\]\((https?://[^\s\)]+)\)').firstMatch(l);
      final parenMatch =
          RegExp(r':\**\s*([^(]+?)\s*\((https?://[^\s\)]+)\)').firstMatch(l);
      if (mdMatch != null) {
        footerSourceLabel = mdMatch.group(1)?.trim();
        footerSourceUrl = mdMatch.group(2)?.trim();
      } else if (parenMatch != null) {
        footerSourceLabel = parenMatch.group(1)?.replaceAll('*', '').trim();
        footerSourceUrl = parenMatch.group(2)?.trim();
      }
      final dm = RegExp(
        r'(?:kiểm\s+tra(?:/cập\s+nhật)?|cập\s+nhật):\s*\*\*?([0-9]{1,2}/[0-9]{1,2}/[0-9]{4}|[^*.\n]+)',
        caseSensitive: false,
      ).firstMatch(l);
      if (dm != null) {
        footerCheckedDate = dm.group(1)?.replaceAll('*', '').trim();
      }
    }
  }

  final effectiveDate = footerCheckedDate ?? headerCheckedDate;
  String buildAdjacentProvenanceSuffix(String line) {
    final lowerLine = line.toLowerCase();
    final hasSource = lowerLine.contains('nguồn') ||
        lowerLine.contains('theo ') ||
        lowerLine.contains('http://') ||
        lowerLine.contains('https://');
    final hasDate = lowerLine.contains('kiểm tra') ||
        lowerLine.contains('cập nhật') ||
        RegExp(r'\b\d{1,2}/\d{1,2}/\d{4}\b').hasMatch(line);

    final parts = <String>[];
    if (!hasSource && footerSourceLabel != null && footerSourceLabel.isNotEmpty) {
      parts.add(
        footerSourceUrl != null && footerSourceUrl.isNotEmpty
            ? 'Nguồn: [$footerSourceLabel]($footerSourceUrl)'
            : 'Nguồn: $footerSourceLabel',
      );
    }
    if (!hasDate && effectiveDate != null && effectiveDate.isNotEmpty) {
      parts.add('Ngày kiểm: $effectiveDate');
    }
    if (parts.isEmpty) return '';
    return ' *(${parts.join(' · ')})*';
  }

  String normalizeFactLine(String line) {
    var s = _convertInlineUrlParensToMarkdown(line.trim());
    // Strip numbered prefix like `1. ` into bullet `* ` for cleaner scannability
    s = s.replaceFirst(RegExp(r'^\d+\.\s+'), '* ');
    // Make unverified status immediately scannable right after the field label
    s = s.replaceFirstMapped(
      RegExp(
        r'^([\*\-]\s*\*\*[^*]+:\*\*)\s*(?:Hiện\s+)?\*\*(?:đang\s+thiếu\s+[^*]+|chưa\s+có\s+thông\s+tin\s+[^*]+)\*\*',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)} **Chưa xác minh**',
    );
    s = s.replaceFirstMapped(
      RegExp(
        r'^([\*\-]\s*\*\*[^*]+:\*\*)\s*Chưa\s+có\s+thông\s+tin\s+giá\s+đã\s+xác\s+minh',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)} **Chưa xác minh** — chưa có giá đã xác minh',
    );
    s = s.replaceFirstMapped(
      RegExp(
        r'^([\*\-]\s*\*\*[^*]+:\*\*)\s*Chưa\s+xác\s+minh',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)} **Chưa xác minh**',
    );
    return s;
  }

  bool isAiFallbackPreamble(String p) =>
      p.startsWith('Mô hình hội thoại AI ') && p.contains('kho dữ liệu GoMate');
  bool isGenericIntroPreamble(String p) => RegExp(
        r'^(Dưới\s+đây\s+là\s+thông\s+tin\s+(?:đối\s+chiếu|đã\s+xác\s+minh)|Thông\s+tin\s+đối\s+chiếu\s+từ\s+kho\s+dữ\s+liệu)',
        caseSensitive: false,
      ).hasMatch(p.trim());

  final blocks = trimmed.split(RegExp(r'\n\s*\n'));
  var hadFallbackPreamble = false;
  var strippedIntro = false;
  final keptBlocks = <String>[];

  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i].trim();
    if (b.isEmpty) continue;
    if (i == 0 && isAiFallbackPreamble(b)) {
      hadFallbackPreamble = true;
      continue;
    }
    if (i == 0 && isGenericIntroPreamble(b) && blocks.length > 1) {
      strippedIntro = true;
      continue;
    }
    keptBlocks.add(b);
  }

  // Collect individual lines to see if this is a structured operational answer
  final allLines = keptBlocks.join('\n').split('\n');
  final hoursLines = <String>[];
  final priceLines = <String>[];
  final photoLines = <String>[];
  final videoLines = <String>[];
  final addressLines = <String>[];
  final reviewLines = <String>[];
  final otherLines = <String>[];
  var attachedProvenanceInline = false;

  final structuredBulletRe = RegExp(
    r'^(?:[\*\-]|\d+\.)\s*\*\*([^*]+)\*\*',
  );

  int structuredCount = 0;
  for (final l in allLines) {
    if (structuredBulletRe.hasMatch(l.trim())) {
      structuredCount++;
    }
  }

  // If not a structured multi-bullet operational reply, only move AI fallback preamble below direct answer
  if (structuredCount == 0) {
    if (!hadFallbackPreamble && !strippedIntro) {
      return _convertInlineUrlParensToMarkdown(trimmed);
    }
    final body = keptBlocks.map(_convertInlineUrlParensToMarkdown).join('\n\n');
    final suffix = buildAdjacentProvenanceSuffix(body);
    return '$body$suffix';
  }

  for (final rawLine in allLines) {
    final l = rawLine.trim();
    if (l.isEmpty) continue;
    final m = structuredBulletRe.firstMatch(l);
    if (m == null) {
      if (l.startsWith('*(Lưu ý:') ||
          l.startsWith('*(Để lập lịch trình') ||
          l.contains('Mô hình ngôn ngữ tạm') ||
          RegExp(
            r'^(Thông\s+tin\s+thực\s+tế\s+hiện\s+có|Dưới\s+đây\s+là\s+thông\s+tin).*:$',
            caseSensitive: false,
          ).hasMatch(l) ||
          RegExp(
            r'^Mình\s+chưa\s+có\s+nguồn\s+xác\s+minh\s+giờ\s+mở\s+cửa',
            caseSensitive: false,
          ).hasMatch(l)) {
        continue;
      }
      otherLines.add(_convertInlineUrlParensToMarkdown(l));
      continue;
    }
    final labelFolded = _foldViForMatch(m.group(1) ?? '');
    if (labelFolded.contains('nguon doi chieu')) {
      // Will keep only if we didn't attach provenance directly adjacent to facts
      continue;
    }
    var norm = normalizeFactLine(l);
    if (labelFolded.contains('gio mo cua') ||
        labelFolded.contains('gio hoat dong')) {
      final prov = buildAdjacentProvenanceSuffix(norm);
      if (prov.isNotEmpty) attachedProvenanceInline = true;
      hoursLines.add('$norm$prov');
    } else if (labelFolded.contains('gia ve') ||
        labelFolded.contains('bang gia') ||
        labelFolded.contains('chi phi')) {
      final prov = buildAdjacentProvenanceSuffix(norm);
      if (prov.isNotEmpty) attachedProvenanceInline = true;
      priceLines.add('$norm$prov');
    } else if (labelFolded.contains('hinh anh')) {
      final prov = buildAdjacentProvenanceSuffix(norm);
      if (prov.isNotEmpty) attachedProvenanceInline = true;
      photoLines.add('$norm$prov');
    } else if (labelFolded.contains('video')) {
      videoLines.add(norm);
    } else if (labelFolded.contains('dia chi')) {
      addressLines.add(norm);
    } else if (labelFolded.contains('danh gia')) {
      reviewLines.add(norm);
    } else {
      otherLines.add(norm);
    }
  }

  final ordered = <String>[];
  final prioritizedGroups = <List<String>>[];
  final secondaryGroups = <List<String>>[];

  if (asksPrice && !asksHours && !asksPhotos) {
    prioritizedGroups.addAll([priceLines, hoursLines, photoLines]);
  } else if (asksPhotos && !asksHours && !asksPrice) {
    prioritizedGroups.addAll([photoLines, hoursLines, priceLines]);
  } else {
    // Hours + Price + Photos right at the very top
    if (asksHours) prioritizedGroups.add(hoursLines);
    if (asksPrice) prioritizedGroups.add(priceLines);
    if (asksPhotos) prioritizedGroups.add(photoLines);
    if (!asksHours) secondaryGroups.add(hoursLines);
    if (!asksPrice) secondaryGroups.add(priceLines);
    if (!asksPhotos) secondaryGroups.add(photoLines);
  }

  for (final g in prioritizedGroups) {
    ordered.addAll(g);
  }
  for (final g in secondaryGroups) {
    ordered.addAll(g);
  }
  ordered.addAll(videoLines);
  ordered.addAll(addressLines);
  ordered.addAll(otherLines);
  // Only include unrequested 0-review filler if user explicitly asked about reviews or nothing else matched
  final asksReviews =
      RegExp(r'\b(danh\s+gia|review|nhan\s+xet|khen|che)\b').hasMatch(promptFolded);
  if (asksReviews || ordered.isEmpty) {
    ordered.addAll(reviewLines);
  }

  if (!attachedProvenanceInline &&
      footerSourceLabel != null &&
      footerSourceLabel.isNotEmpty) {
    final srcPart = footerSourceUrl != null && footerSourceUrl.isNotEmpty
        ? '[$footerSourceLabel]($footerSourceUrl)'
        : footerSourceLabel;
    final datePart = (effectiveDate != null && effectiveDate.isNotEmpty)
        ? ' · Ngày kiểm: $effectiveDate'
        : '';
    ordered.add('* **Nguồn đối chiếu:** $srcPart$datePart');
  }

  return cleanWandyCustomerProse(ordered.join('\n'));
}

enum MessageRole { user, assistant }

/// Tri-state RAG grounding status from FastAPI `/chat`.
enum RetrievalStatus {
  ok,
  empty,
  error;

  static RetrievalStatus fromJsonValue(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'empty':
        return RetrievalStatus.empty;
      case 'error':
        return RetrievalStatus.error;
      case 'ok':
      default:
        return RetrievalStatus.ok;
    }
  }
}

class WandySuggestedStopSlot {
  final String? placeId;
  final String? placeName;
  final String? startTime;
  final String? endTime;
  final bool isSingleStopWindowFallback;

  const WandySuggestedStopSlot({
    this.placeId,
    this.placeName,
    this.startTime,
    this.endTime,
    this.isSingleStopWindowFallback = false,
  });

  factory WandySuggestedStopSlot.fromJson(Map<String, dynamic> json) {
    final rawPid =
        ((json['place_id'] as String?) ?? (json['placeId'] as String?))?.trim();
    final rawPname =
        ((json['place_name'] as String?) ?? (json['placeName'] as String?))
            ?.trim();
    final rawStart = (json['start_time'] as String?) ??
        (json['startTime'] as String?) ??
        (json['time_window_start'] as String?) ??
        (json['timeWindowStart'] as String?);
    final rawEnd = (json['end_time'] as String?) ??
        (json['endTime'] as String?) ??
        (json['time_window_end'] as String?) ??
        (json['timeWindowEnd'] as String?);
    return WandySuggestedStopSlot(
      placeId: (rawPid != null && rawPid.isNotEmpty) ? rawPid : null,
      placeName: (rawPname != null && rawPname.isNotEmpty) ? rawPname : null,
      startTime: normalizeWandyHmTime(rawStart),
      endTime: normalizeWandyHmTime(rawEnd),
    );
  }
}

String? normalizeWandyHmTime(String? raw) {
  final t = raw?.trim();
  if (t == null || t.isEmpty) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t);
  if (m == null) return null;
  final h = int.tryParse(m.group(1)!);
  final min = int.tryParse(m.group(2)!);
  if (h == null || min == null || h < 0 || h > 23 || min < 0 || min > 59) {
    return null;
  }
  return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
}

bool _isNonPlaceScheduleHeadingLabel(String rawLabel) {
  final cleaned = rawLabel.replaceAll('*', '').trim();
  if (cleaned.isEmpty || cleaned.endsWith(':')) return true;
  final folded = _foldViForMatch(cleaned);
  if (folded.isEmpty) return true;
  return RegExp(
    r'^(?:gio\s+mo\s+cua|mo\s+cua|dong\s+cua|tinh\s+trang|lich\s+da\s+xac\s+minh|'
    r'bang\s+gia|chi\s+phi|gia\s+ve|dia\s+chi|nguon|khung\s+gio|goi\s+y|'
    r'buoi\s+sang|buoi\s+chieu|buoi\s+toi|luu\s+y|tong\s+hop|food\s+court|nghi\s+trua)\b',
  ).hasMatch(folded);
}

/// Extracts reliable suggested or customer-chosen per-stop schedule slots
/// while strictly ignoring opening-hours facts (`Giờ mở cửa: 08:00–17:00`).
/// Priority:
///   1. Structured `planningContext.suggestedStops` from server contract.
///   2. Explicit numbered/bulleted stop schedule headings in `initialChatReply`
///      (correlated with `recommendedPlaceIds` / single `placeId` when available).
///   3. Structured single-stop time window (`timeWindowStart`/`End`,
///      `proposedTimeWindowStart`/`End`, `preservedTimeStart`/`End`, or explicit
///      customer range in `rawPrompt`).
List<WandySuggestedStopSlot> extractReliableSuggestedStopsFromChat({
  required String initialChatReply,
  String? rawPrompt,
  WandyPlanningContext? planningContext,
  String? preservedPlaceId,
  String? preservedPlaceName,
  String? preservedTimeStart,
  String? preservedTimeEnd,
}) {
  final structuredStops = planningContext?.suggestedStops
          .where((s) => s.startTime != null || s.endTime != null)
          .toList() ??
      const <WandySuggestedStopSlot>[];
  if (structuredStops.isNotEmpty) {
    return structuredStops;
  }

  final recommendedIds =
      planningContext?.recommendedPlaceIds ?? const <String>[];
  final parsedReplyStops = <WandySuggestedStopSlot>[];

  if (initialChatReply.trim().isNotEmpty) {
    final timeFirstRe = RegExp(
      r'^\s*(?:\d+\.|[\*\-•])\s*\*{0,2}(\d{1,2}:\d{2})\s*[-–—]\s*(\d{1,2}:\d{2})\*{0,2}\s*[·•|—–\-:]+\s*\*{0,2}([^*\n·|(:]+?)\*{0,2}(?=\s*(?:[·•|(\n:]|$))',
    );
    final placeFirstRe = RegExp(
      r'^\s*(?:\d+\.|[\*\-•])\s*\*{0,2}([^*\n·|(:]+?)\*{0,2}\s*(?:[·•|—–\-]+|\()\s*\*{0,2}(\d{1,2}:\d{2})\s*[-–—]\s*(\d{1,2}:\d{2})\*{0,2}\)?',
    );

    for (final rawLine in initialChatReply.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final mTimeFirst = timeFirstRe.firstMatch(line);
      if (mTimeFirst != null) {
        final st = normalizeWandyHmTime(mTimeFirst.group(1));
        final et = normalizeWandyHmTime(mTimeFirst.group(2));
        final place = mTimeFirst.group(3)!.replaceAll('*', '').trim();
        if (st != null && !_isNonPlaceScheduleHeadingLabel(place)) {
          parsedReplyStops.add(
            WandySuggestedStopSlot(
              placeName: place,
              startTime: st,
              endTime: et,
            ),
          );
          continue;
        }
      }

      final mPlaceFirst = placeFirstRe.firstMatch(line);
      if (mPlaceFirst != null) {
        final place = mPlaceFirst.group(1)!.replaceAll('*', '').trim();
        final st = normalizeWandyHmTime(mPlaceFirst.group(2));
        final et = normalizeWandyHmTime(mPlaceFirst.group(3));
        if (st != null && !_isNonPlaceScheduleHeadingLabel(place)) {
          parsedReplyStops.add(
            WandySuggestedStopSlot(
              placeName: place,
              startTime: st,
              endTime: et,
            ),
          );
        }
      }
    }
  }

  if (parsedReplyStops.isNotEmpty) {
    if (recommendedIds.length == parsedReplyStops.length) {
      return [
        for (var i = 0; i < parsedReplyStops.length; i++)
          WandySuggestedStopSlot(
            placeId: recommendedIds[i],
            placeName: parsedReplyStops[i].placeName,
            startTime: parsedReplyStops[i].startTime,
            endTime: parsedReplyStops[i].endTime,
          ),
      ];
    }
    if (parsedReplyStops.length == 1) {
      final singlePid = (planningContext?.placeId?.trim().isNotEmpty == true)
          ? planningContext!.placeId!.trim()
          : ((preservedPlaceId?.trim().isNotEmpty == true)
              ? preservedPlaceId!.trim()
              : (recommendedIds.length == 1 ? recommendedIds.first : null));
      return [
        WandySuggestedStopSlot(
          placeId: singlePid,
          placeName: parsedReplyStops.first.placeName,
          startTime: parsedReplyStops.first.startTime,
          endTime: parsedReplyStops.first.endTime,
        ),
      ];
    }
    return parsedReplyStops;
  }

  if (recommendedIds.length <= 1) {
    final promptCtx = (rawPrompt != null && rawPrompt.trim().isNotEmpty)
        ? WandyPlanningContext.extractFromPrompt(rawPrompt)
        : null;
    final st = normalizeWandyHmTime(planningContext?.timeWindowStart) ??
        normalizeWandyHmTime(preservedTimeStart) ??
        normalizeWandyHmTime(promptCtx?.timeWindowStart) ??
        normalizeWandyHmTime(planningContext?.proposedTimeWindowStart);
    final et = normalizeWandyHmTime(planningContext?.timeWindowEnd) ??
        normalizeWandyHmTime(preservedTimeEnd) ??
        normalizeWandyHmTime(promptCtx?.timeWindowEnd) ??
        normalizeWandyHmTime(planningContext?.proposedTimeWindowEnd);
    if (st != null || et != null) {
      final singlePid = (planningContext?.placeId?.trim().isNotEmpty == true)
          ? planningContext!.placeId!.trim()
          : ((preservedPlaceId?.trim().isNotEmpty == true)
              ? preservedPlaceId!.trim()
              : (recommendedIds.length == 1 ? recommendedIds.first : null));
      final singlePname =
          (planningContext?.placeName?.trim().isNotEmpty == true)
              ? planningContext!.placeName!.trim()
              : (preservedPlaceName?.trim().isNotEmpty == true
                  ? preservedPlaceName!.trim()
                  : null);
      return [
        WandySuggestedStopSlot(
          placeId: singlePid,
          placeName: singlePname,
          startTime: st,
          endTime: et,
          isSingleStopWindowFallback: true,
        ),
      ];
    }
  }

  return const [];
}

/// True only when a planning Chat message actually presents suggested schedule
/// visit hours (not merely static opening-hours lines like `08:00–17:00`).
bool hasReliableSuggestedScheduleInChat(ChatMessage message) {
  if (!message.canPlanTrip) return false;
  final ctx = message.planningContext;
  if (ctx != null &&
      ctx.suggestedStops.any((s) => s.startTime != null || s.endTime != null)) {
    return true;
  }
  final replyStops = extractReliableSuggestedStopsFromChat(
    initialChatReply: message.content,
  );
  return replyStops.isNotEmpty;
}

/// Matches a Preview stop to its baseline suggested/chosen stop by `placeId` or
/// normalized `placeName` (never by `orderIndex` on multi-stop plans, so
/// reordered stops still match accurately) and returns a customer-facing
/// change description containing the place name, old time, and new time, or
/// `null` when hours are unchanged or lack a reliable baseline.
String? describePreviewStopScheduleShift({
  required String? itemPlaceId,
  required String? itemPlaceName,
  required String itemActivity,
  required String? itemStartTime,
  required String? itemEndTime,
  required List<WandySuggestedStopSlot> baselineStops,
  required int totalPlanItems,
}) {
  if (baselineStops.isEmpty) return null;
  final newStart = normalizeWandyHmTime(itemStartTime);
  final newEnd = normalizeWandyHmTime(itemEndTime);
  if (newStart == null && newEnd == null) return null;

  final cleanPid = itemPlaceId?.trim();
  final foldedItemPlace = _foldViForMatch(itemPlaceName ?? '');
  final foldedActivity = _foldViForMatch(itemActivity);

  WandySuggestedStopSlot? matched;
  if (cleanPid != null && cleanPid.isNotEmpty) {
    for (final s in baselineStops) {
      if (s.placeId != null && s.placeId!.trim() == cleanPid) {
        matched = s;
        break;
      }
    }
  }

  if (matched == null) {
    for (final s in baselineStops) {
      final foldedBase = _foldViForMatch(s.placeName ?? '');
      if (foldedBase.isEmpty) continue;
      if (foldedItemPlace.isNotEmpty && foldedItemPlace == foldedBase) {
        matched = s;
        break;
      }
    }
  }

  if (matched == null) {
    final candidates = <WandySuggestedStopSlot>[];
    for (final s in baselineStops) {
      final foldedBase = _foldViForMatch(s.placeName ?? '');
      if (foldedBase.isEmpty) continue;
      final placeContains = foldedItemPlace.isNotEmpty &&
          (foldedItemPlace.contains(foldedBase) ||
              foldedBase.contains(foldedItemPlace));
      final actContains =
          foldedActivity.isNotEmpty && foldedActivity.contains(foldedBase);
      if (placeContains || actContains) {
        candidates.add(s);
      }
    }
    if (candidates.length == 1) {
      matched = candidates.first;
    }
  }

  if (matched == null && totalPlanItems == 1 && baselineStops.length == 1) {
    final only = baselineStops.first;
    final samePid = cleanPid == null ||
        cleanPid.isEmpty ||
        only.placeId == null ||
        only.placeId == cleanPid;
    if (samePid) {
      matched = only;
    }
  }

  if (matched == null) return null;
  if (matched.isSingleStopWindowFallback && totalPlanItems != 1) {
    return null;
  }

  final oldStart = matched.startTime;
  final oldEnd = matched.endTime;
  final startChanged =
      oldStart != null && newStart != null && oldStart != newStart;
  final endChanged = oldEnd != null && newEnd != null && oldEnd != newEnd;
  if (!startChanged && !endChanged) return null;

  final displayPlace = (itemPlaceName != null && itemPlaceName.trim().isNotEmpty)
      ? itemPlaceName.trim()
      : ((matched.placeName != null && matched.placeName!.trim().isNotEmpty)
          ? matched.placeName!.trim()
          : itemActivity.trim());

  if (startChanged && !endChanged) {
    return '$displayPlace: giờ bắt đầu đổi từ $oldStart sang $newStart';
  }
  if (!startChanged && endChanged) {
    return '$displayPlace: giờ kết thúc đổi từ $oldEnd sang $newEnd';
  }
  return '$displayPlace: khung giờ đổi từ $oldStart–$oldEnd sang $newStart–$newEnd';
}

class WandyPlanningContext {
  final String rawPrompt;
  final int? partySize;
  final String? partyDescription;
  final String? timeWindowStart;
  final String? timeWindowEnd;
  final String? proposedTimeWindowStart;
  final String? proposedTimeWindowEnd;
  final int? totalBudget;
  final List<String> interests;
  final String? placeId;
  final String? placeName;
  final String? sessionLabelVi;
  final String? timeWindowStatus;
  final List<String> recommendedPlaceIds;
  final List<WandySuggestedStopSlot> suggestedStops;

  const WandyPlanningContext({
    required this.rawPrompt,
    this.partySize,
    this.partyDescription,
    this.timeWindowStart,
    this.timeWindowEnd,
    this.proposedTimeWindowStart,
    this.proposedTimeWindowEnd,
    this.totalBudget,
    this.interests = const [],
    this.placeId,
    this.placeName,
    this.sessionLabelVi,
    this.timeWindowStatus,
    this.recommendedPlaceIds = const [],
    this.suggestedStops = const [],
  });

  bool get hasSufficientContext =>
      rawPrompt.trim().isNotEmpty ||
      (placeId != null && placeId!.trim().isNotEmpty) ||
      (placeName != null && placeName!.trim().isNotEmpty) ||
      recommendedPlaceIds.isNotEmpty ||
      partySize != null ||
      (partyDescription != null && partyDescription!.trim().isNotEmpty) ||
      (timeWindowStart != null && timeWindowStart!.trim().isNotEmpty) ||
      totalBudget != null ||
      interests.isNotEmpty ||
      (sessionLabelVi != null && sessionLabelVi!.trim().isNotEmpty);

  WandyPlanningContext copyWith({
    String? rawPrompt,
    int? partySize,
    String? partyDescription,
    String? timeWindowStart,
    String? timeWindowEnd,
    String? proposedTimeWindowStart,
    String? proposedTimeWindowEnd,
    int? totalBudget,
    List<String>? interests,
    String? placeId,
    String? placeName,
    bool clearPlace = false,
    String? sessionLabelVi,
    String? timeWindowStatus,
    List<String>? recommendedPlaceIds,
    List<WandySuggestedStopSlot>? suggestedStops,
  }) {
    return WandyPlanningContext(
      rawPrompt: rawPrompt ?? this.rawPrompt,
      partySize: partySize ?? this.partySize,
      partyDescription: partyDescription ?? this.partyDescription,
      timeWindowStart: timeWindowStart ?? this.timeWindowStart,
      timeWindowEnd: timeWindowEnd ?? this.timeWindowEnd,
      proposedTimeWindowStart:
          proposedTimeWindowStart ?? this.proposedTimeWindowStart,
      proposedTimeWindowEnd:
          proposedTimeWindowEnd ?? this.proposedTimeWindowEnd,
      totalBudget: totalBudget ?? this.totalBudget,
      interests: interests ?? this.interests,
      placeId: clearPlace ? null : (placeId ?? this.placeId),
      placeName: clearPlace ? null : (placeName ?? this.placeName),
      sessionLabelVi: sessionLabelVi ?? this.sessionLabelVi,
      timeWindowStatus: timeWindowStatus ?? this.timeWindowStatus,
      recommendedPlaceIds: recommendedPlaceIds ?? this.recommendedPlaceIds,
      suggestedStops: suggestedStops ?? this.suggestedStops,
    );
  }

  static String? extractSessionLabelVi(String? rawText) {
    final text = rawText?.trim();
    if (text == null || text.isEmpty) return null;
    final lower = text.toLowerCase();
    if (lower == 'morning') return '1 buổi sáng';
    if (lower == 'afternoon') return '1 buổi chiều';
    if (lower == 'evening' || lower == 'night') return '1 buổi tối';
    final match = RegExp(
      r'(?:(?:một|mot|1)\s+)?buổi\s+(sáng|sang|chiều|chieu|tối|toi)\b|'
      r'(?:(?:một|mot|1)\s+)?buoi\s+(sang|chieu|toi)\b|'
      r'\b(sáng|sang|chiều|chieu|tối|toi)\s+(?:nay|mai)\b',
      caseSensitive: false,
    ).firstMatch(lower);
    if (match == null) return null;
    final token =
        (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').toLowerCase();
    if (token == 'sáng' || token == 'sang') return '1 buổi sáng';
    if (token == 'chiều' || token == 'chieu') return '1 buổi chiều';
    if (token == 'tối' || token == 'toi') return '1 buổi tối';
    return null;
  }

  factory WandyPlanningContext.fromJson(
    Map<String, dynamic> json, {
    String fallbackPrompt = '',
  }) {
    final rawInterests = json['interests'] as List<dynamic>? ?? const [];
    final rawPid =
        ((json['place_id'] as String?) ?? (json['placeId'] as String?))?.trim();
    final rawPname =
        ((json['place_name'] as String?) ?? (json['placeName'] as String?))
            ?.trim();
    final resolvedPrompt =
        (json['raw_prompt'] as String?)?.trim().isNotEmpty == true
            ? (json['raw_prompt'] as String).trim()
            : ((json['rawPrompt'] as String?)?.trim().isNotEmpty == true
                ? (json['rawPrompt'] as String).trim()
                : fallbackPrompt.trim());
    final rawSession = ((json['session_label_vi'] as String?) ??
            (json['sessionLabelVi'] as String?) ??
            (json['session_scope_vi'] as String?) ??
            (json['day_part_vi'] as String?) ??
            (json['session_scope'] as String?) ??
            (json['sessionScope'] as String?) ??
            (json['day_part'] as String?) ??
            (json['dayPart'] as String?))
        ?.trim();
    final resolvedSessionLabel = (rawSession != null && rawSession.isNotEmpty)
        ? (extractSessionLabelVi(rawSession) ?? rawSession)
        : extractSessionLabelVi(resolvedPrompt);
    final rawRecommendedIds = (json['recommended_place_ids'] as List<dynamic>?) ??
        (json['recommendedPlaceIds'] as List<dynamic>?) ??
        const [];
    final rawStops = (json['stops'] as List<dynamic>?) ??
        (json['suggested_stops'] as List<dynamic>?) ??
        (json['suggestedStops'] as List<dynamic>?) ??
        (json['schedule_items'] as List<dynamic>?) ??
        (json['scheduleItems'] as List<dynamic>?) ??
        const [];
    return WandyPlanningContext(
      rawPrompt: resolvedPrompt,
      partySize: (json['party_size'] as num?)?.toInt() ??
          (json['partySize'] as num?)?.toInt(),
      partyDescription: (json['party_description'] as String?) ??
          (json['partyDescription'] as String?),
      timeWindowStart: (json['time_window_start'] as String?) ??
          (json['timeWindowStart'] as String?),
      timeWindowEnd: (json['time_window_end'] as String?) ??
          (json['timeWindowEnd'] as String?),
      proposedTimeWindowStart:
          (json['proposed_time_window_start'] as String?) ??
              (json['proposedTimeWindowStart'] as String?),
      proposedTimeWindowEnd: (json['proposed_time_window_end'] as String?) ??
          (json['proposedTimeWindowEnd'] as String?),
      totalBudget: (json['total_budget'] as num?)?.toInt() ??
          (json['totalBudget'] as num?)?.toInt(),
      interests: rawInterests.map((e) => e.toString()).toList(),
      placeId: (rawPid != null && rawPid.isNotEmpty) ? rawPid : null,
      placeName: (rawPname != null && rawPname.isNotEmpty) ? rawPname : null,
      sessionLabelVi: resolvedSessionLabel,
      timeWindowStatus: ((json['time_window_status'] as String?) ??
              (json['timeWindowStatus'] as String?))
          ?.trim(),
      recommendedPlaceIds: rawRecommendedIds
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      suggestedStops: rawStops
          .whereType<Map<String, dynamic>>()
          .map(WandySuggestedStopSlot.fromJson)
          .toList(),
    );
  }

  /// Pure parameter extractor for prompts already confirmed as planning requests
  /// (e.g. manual TripDetail AI-plan dialog or fallback constraint hydration).
  /// Never used as an independent keyword gate for `canPlanTrip` on Wandy cards;
  /// Backend `can_plan_trip` + `planning_context` is the single source of truth.
  static WandyPlanningContext? extractFromPrompt(String rawPrompt) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();

    int? partySize;
    String? partyDesc;
    const wordNums = <String, int>{
      'một': 1,
      'hai': 2,
      'ba': 3,
      'bốn': 4,
      'năm': 5,
      'sáu': 6,
      'bảy': 7,
      'tám': 8,
      'chín': 9,
      'mười': 10,
    };
    final tierRe = RegExp(
      r'\b(\d{1,2}|một|mot|hai|ba|bốn|bon|năm|nam|sáu|sau|bảy|bay|tám|tam|chín|chin|mười|muoi)\s+(người\s*cao\s*tuổi|nguoi\s*cao\s*tuoi|người\s*già|nguoi\s*gia|người\s*lớn|nguoi\s*lon|sinh\s*viên|sinh\s*vien|học\s*viên|hoc\s*vien|học\s*sinh|hoc\s*sinh|trẻ\s*em|tre\s*em|bé)\b',
      caseSensitive: false,
    );
    final tierCounts = <String, int>{};
    for (final m in tierRe.allMatches(lower)) {
      final qtyStr = m.group(1)!.toLowerCase();
      final qty = int.tryParse(qtyStr) ??
          wordNums[qtyStr] ??
          const {
            'mot': 1,
            'bon': 4,
            'nam': 5,
            'sau': 6,
            'bay': 7,
            'tam': 8,
            'chin': 9,
            'muoi': 10,
          }[qtyStr];
      if (qty == null || qty <= 0) continue;
      final roleRaw = m.group(2)!.replaceAll(RegExp(r'\s+'), ' ').trim();
      String canonLabel = roleRaw;
      if (roleRaw.contains('người lớn') || roleRaw.contains('nguoi lon')) {
        canonLabel = 'người lớn';
      } else if (roleRaw.contains('sinh viên') ||
          roleRaw.contains('sinh vien') ||
          roleRaw.contains('học viên') ||
          roleRaw.contains('hoc vien')) {
        canonLabel = 'sinh viên';
      } else if (roleRaw.contains('học sinh') ||
          roleRaw.contains('hoc sinh') ||
          roleRaw.contains('trẻ em') ||
          roleRaw.contains('tre em') ||
          roleRaw == 'bé') {
        canonLabel = 'trẻ em';
      } else if (roleRaw.contains('cao tuổi') ||
          roleRaw.contains('cao tuoi') ||
          roleRaw.contains('người già') ||
          roleRaw.contains('nguoi gia')) {
        canonLabel = 'người cao tuổi';
      }
      tierCounts[canonLabel] = (tierCounts[canonLabel] ?? 0) + qty;
    }
    if (tierCounts.isNotEmpty) {
      const order = ['người lớn', 'sinh viên', 'trẻ em', 'người cao tuổi'];
      final parts = <String>[];
      var sum = 0;
      for (final k in order) {
        final c = tierCounts[k] ?? 0;
        if (c > 0) {
          parts.add('$c $k');
          sum += c;
        }
      }
      partySize = sum;
      partyDesc = parts.join(' + ');
    } else {
      final hasSoloStudent = RegExp(
        r'\b(sinh\s*viên|sinh\s*vien)\b',
        caseSensitive: false,
      ).hasMatch(lower);
      final hasSoloCue = RegExp(
        r'\b(một\s*mình|mot\s*minh|1\s*người|1\s*nguoi|một\s*người|mot\s*nguoi|mình\s*là\s*sinh\s*viên|em\s*là\s*sinh\s*viên)\b',
        caseSensitive: false,
      ).hasMatch(lower);
      final mGeneric = RegExp(
        r'\b(\d{1,2}|một|hai|ba|bốn|năm|sáu|bảy|tám|chín|mười)\s*(người|khách|bạn)\b',
        caseSensitive: false,
      ).firstMatch(lower);
      if (hasSoloStudent && (hasSoloCue || mGeneric == null)) {
        partySize = 1;
        partyDesc = '1 sinh viên';
      } else if (mGeneric != null) {
        final qStr = mGeneric.group(1)!.toLowerCase();
        partySize = int.tryParse(qStr) ?? wordNums[qStr];
        if (partySize != null) {
          partyDesc = hasSoloStudent && partySize == 1
              ? '1 sinh viên'
              : '$partySize người';
        }
      } else if (RegExp(r'\b(một\s*mình|mot\s*minh)\b', caseSensitive: false)
          .hasMatch(lower)) {
        partySize = 1;
        partyDesc = '1 người';
      }
    }

    String? timeStart;
    String? timeEnd;
    final mTime = RegExp(
          r'(?:từ|tu)\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ|gio)?\s*(?:đến|den|tới|toi|[-–—])\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ|gio)?',
          caseSensitive: false,
        ).firstMatch(lower) ??
        RegExp(
          r'\b(\d{1,2}):(\d{2})\s*[-–—]\s*(\d{1,2}):(\d{2})\b',
        ).firstMatch(lower);
    if (mTime != null) {
      final sh = int.tryParse(mTime.group(1)!) ?? -1;
      final sm = int.tryParse(mTime.group(2) ?? '0') ?? 0;
      final eh = int.tryParse(mTime.group(3)!) ?? -1;
      final em = int.tryParse(mTime.group(4) ?? '0') ?? 0;
      if (sh >= 0 && sh <= 23 && eh >= 0 && eh <= 23) {
        timeStart =
            '${sh.toString().padLeft(2, '0')}:${sm.toString().padLeft(2, '0')}';
        timeEnd =
            '${eh.toString().padLeft(2, '0')}:${em.toString().padLeft(2, '0')}';
      }
    }

    int? budget;
    final mTrieuCompound = RegExp(
      r'(?<![\p{L}\p{N}_.,/])(\d{1,4})\s*(?:triệu|trieu|tr)\s*(\d{1,2})(?![\p{L}\p{N}_])',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(lower);
    final mTrieu = RegExp(
      r'(?<![\p{L}\p{N}_.,/])(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:triệu|trieu|tr)(?![\p{L}\p{N}_])',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(lower);
    final mVnd = RegExp(
      r'(?<![\p{L}\p{N}_.,/])(\d{1,3}(?:[.,]\d{3})+|\d{5,9})\s*(?:đồng|dong|vnd|vnđ|đ)(?![\p{L}\p{N}_])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(lower);
    final mK = RegExp(
      r'(?<![\p{L}\p{N}_.,/])(\d{2,5})\s*(?:nghìn|nghin|ngàn|ngan|k)(?![\p{L}\p{N}_])(?![\s/]*(?:lượt|luot|người|nguoi|vé|ve|khách|khach))',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(lower);
    if (mTrieuCompound != null) {
      final whole = int.tryParse(mTrieuCompound.group(1)!);
      final fracStr = mTrieuCompound.group(2)!;
      final fracNum = int.tryParse(fracStr);
      if (whole != null && fracNum != null) {
        var scale = 1;
        for (var i = 0; i < fracStr.length; i++) {
          scale *= 10;
        }
        budget = ((whole + fracNum / scale) * 1000000).round();
      }
    } else if (mTrieu != null) {
      final v = double.tryParse(mTrieu.group(1)!.replaceAll(',', '.'));
      if (v != null && v > 0) budget = (v * 1000000).round();
    } else if (mVnd != null) {
      final digits = mVnd.group(1)!.replaceAll(RegExp(r'[^\d]'), '');
      budget = int.tryParse(digits);
    } else if (mK != null) {
      final k = int.tryParse(mK.group(1)!);
      if (k != null && k > 0) budget = k * 1000;
    }

    final interests = <String>[];
    const interestKeywords = <String, List<String>>{
      'museum': ['bảo tàng', 'museum'],
      'culture': ['văn hóa', 'lịch sử', 'di tích', 'chùa', 'đền'],
      'beach': ['biển', 'bãi tắm', 'đảo'],
      'food': ['ẩm thực', 'ăn uống', 'quán ăn', 'đặc sản'],
      'nature': ['thiên nhiên', 'núi', 'hang động', 'vịnh'],
      'photography': ['chụp ảnh', 'check-in', 'sống ảo'],
      'shopping': ['chợ', 'mua sắm'],
    };
    for (final entry in interestKeywords.entries) {
      if (entry.value.any(lower.contains)) {
        interests.add(entry.key);
      }
    }

    return WandyPlanningContext(
      rawPrompt: trimmed,
      partySize: partySize,
      partyDescription: partyDesc,
      timeWindowStart: timeStart,
      timeWindowEnd: timeEnd,
      totalBudget: budget,
      interests: interests,
      sessionLabelVi: extractSessionLabelVi(trimmed),
    );
  }
}

class WandyVideoItem {
  final String? videoId;
  final String title;
  final String channelName;
  final String url;
  final String sourceMode;
  final bool isFallback;
  final String badgeLabel;
  final String openButtonLabel;

  const WandyVideoItem({
    this.videoId,
    required this.title,
    required this.channelName,
    required this.url,
    this.sourceMode = 'curated_fallback',
    this.isFallback = true,
    this.badgeLabel = 'Video đã chọn',
    this.openButtonLabel = 'Mở nguồn',
  });

  factory WandyVideoItem.fromJson(Map<String, dynamic> json) {
    final fallback = json['is_fallback'] as bool? ??
        json['isFallback'] as bool? ??
        ((json['source_mode'] ?? json['sourceMode']) == 'curated_fallback');
    final rawBadge =
        (json['badge_label'] as String?) ?? (json['badgeLabel'] as String?);
    final rawOpen = (json['open_button_label'] as String?) ??
        (json['openButtonLabel'] as String?);
    final rawVid =
        (json['video_id'] as String?) ?? (json['videoId'] as String?);
    return WandyVideoItem(
      videoId: (rawVid != null && rawVid.trim().isNotEmpty)
          ? rawVid.trim()
          : null,
      title: (json['title'] as String?)?.trim() ?? '',
      channelName: ((json['channel_name'] as String?) ??
                  (json['channelName'] as String?))
              ?.trim() ??
          'YouTube',
      url: (json['url'] as String?)?.trim() ?? '',
      sourceMode: ((json['source_mode'] as String?) ??
                  (json['sourceMode'] as String?))
              ?.trim() ??
          'curated_fallback',
      isFallback: fallback,
      badgeLabel: (rawBadge != null && rawBadge.trim().isNotEmpty)
          ? rawBadge.trim()
          : (fallback ? 'Video đã chọn' : 'YouTube trực tiếp'),
      openButtonLabel: (rawOpen != null && rawOpen.trim().isNotEmpty)
          ? rawOpen.trim()
          : 'Mở nguồn',
    );
  }
}

class WandyVideoTrace {
  final String? placeId;
  final String placeName;
  final String? city;
  final String? address;
  final String actualQuery;
  final String toolCalled;
  final String searchMode;
  final List<String> missingConfig;
  final String? fallbackReason;
  final Map<String, dynamic>? providerResponse;
  final List<String> videoIdsReturned;
  final List<String> urlsReturned;

  const WandyVideoTrace({
    this.placeId,
    required this.placeName,
    this.city,
    this.address,
    required this.actualQuery,
    required this.toolCalled,
    required this.searchMode,
    this.missingConfig = const [],
    this.fallbackReason,
    this.providerResponse,
    this.videoIdsReturned = const [],
    this.urlsReturned = const [],
  });

  factory WandyVideoTrace.fromJson(Map<String, dynamic> json) {
    final rawMissing = (json['missing_config'] as List<dynamic>?) ??
        (json['missingConfig'] as List<dynamic>?) ??
        const [];
    final rawVideoIds = (json['video_ids_returned'] as List<dynamic>?) ??
        (json['videoIdsReturned'] as List<dynamic>?) ??
        const [];
    final rawUrls = (json['urls_returned'] as List<dynamic>?) ??
        (json['urlsReturned'] as List<dynamic>?) ??
        const [];
    final rawProvider = (json['provider_response'] as Map<String, dynamic>?) ??
        (json['providerResponse'] as Map<String, dynamic>?);
    return WandyVideoTrace(
      placeId: (json['place_id'] as String?) ?? (json['placeId'] as String?),
      placeName: ((json['place_name'] as String?) ??
                  (json['placeName'] as String?))
              ?.trim() ??
          '',
      city: (json['city'] as String?)?.trim(),
      address: (json['address'] as String?)?.trim(),
      actualQuery: ((json['actual_query'] as String?) ??
                  (json['actualQuery'] as String?))
              ?.trim() ??
          '',
      toolCalled: ((json['tool_called'] as String?) ??
                  (json['toolCalled'] as String?))
              ?.trim() ??
          'search_poi_experience_videos',
      searchMode: ((json['search_mode'] as String?) ??
                  (json['searchMode'] as String?))
              ?.trim() ??
          'curated_fallback',
      missingConfig: rawMissing.map((e) => e.toString()).toList(),
      fallbackReason: ((json['fallback_reason'] as String?) ??
              (json['fallbackReason'] as String?))
          ?.trim(),
      providerResponse: rawProvider,
      videoIdsReturned: rawVideoIds.map((e) => e.toString()).toList(),
      urlsReturned: rawUrls.map((e) => e.toString()).toList(),
    );
  }
}

class WandyPhotoItem {
  final String imageUrl;
  final String caption;
  final String? artist;
  final String? license;
  final String sourceName;
  final String sourceUrl;
  final String placeId;
  final String placeName;
  final String? placeCity;

  const WandyPhotoItem({
    required this.imageUrl,
    required this.caption,
    this.artist,
    this.license,
    required this.sourceName,
    required this.sourceUrl,
    required this.placeId,
    required this.placeName,
    this.placeCity,
  });

  factory WandyPhotoItem.fromJson(Map<String, dynamic> json) {
    final rawArtist = (json['artist'] as String?)?.trim();
    final rawLicense = (json['license'] as String?)?.trim();
    final rawCity = ((json['place_city'] as String?) ??
            (json['placeCity'] as String?) ??
            (json['city'] as String?))
        ?.trim();
    return WandyPhotoItem(
      imageUrl: ((json['image_url'] as String?) ??
                  (json['imageUrl'] as String?))
              ?.trim() ??
          '',
      caption: (json['caption'] as String?)?.trim() ?? '',
      artist: (rawArtist != null && rawArtist.isNotEmpty) ? rawArtist : null,
      license:
          (rawLicense != null && rawLicense.isNotEmpty) ? rawLicense : null,
      sourceName: ((json['source_name'] as String?) ??
                  (json['sourceName'] as String?))
              ?.trim() ??
          'Nguồn đã xác minh',
      sourceUrl: ((json['source_url'] as String?) ??
                  (json['sourceUrl'] as String?))
              ?.trim() ??
          '',
      placeId: ((json['place_id'] as String?) ?? (json['placeId'] as String?))
              ?.trim() ??
          '',
      placeName: ((json['place_name'] as String?) ??
                  (json['placeName'] as String?))
              ?.trim() ??
          '',
      placeCity: (rawCity != null && rawCity.isNotEmpty) ? rawCity : null,
    );
  }

  /// Reuse existing [PlaceModel] image, attribution, and provenance fields (`GET /places/:id`).
  static List<WandyPhotoItem> fromPlaceModel(
    PlaceModel place, {
    int maxPhotos = 3,
  }) {
    final rawUrls = <String>[
      ...place.images,
      if (place.coverImage != null && place.coverImage!.trim().isNotEmpty)
        place.coverImage!.trim(),
    ];
    final seen = <String>{};
    final uniqueUrls = <String>[];
    for (final raw in rawUrls) {
      final u = raw.trim();
      if (u.isEmpty || !(u.startsWith('https://') || u.startsWith('http://'))) {
        continue;
      }
      if (seen.add(u.split('?').first)) {
        uniqueUrls.add(u);
        if (uniqueUrls.length >= maxPhotos) break;
      }
    }
    if (uniqueUrls.isEmpty) return const [];

    final attrMap = <String, PlaceImageAttribution>{};
    for (final attr
        in place.enrichmentMeta?.imageAttributions ??
            const <PlaceImageAttribution>[]) {
      if (attr.url.isNotEmpty) {
        attrMap[attr.url] = attr;
        attrMap[attr.url.split('?').first] = attr;
      }
      if (attr.fullUrl != null && attr.fullUrl!.isNotEmpty) {
        attrMap[attr.fullUrl!] = attr;
        attrMap[attr.fullUrl!.split('?').first] = attr;
      }
    }

    final fallbackSourceName =
        place.operationalProvenance?.primarySourceName.isNotEmpty == true
            ? place.operationalProvenance!.primarySourceName
            : (place.source?.name ?? 'OpenStreetMap');
    final fallbackSourceUrl =
        place.operationalProvenance?.primarySourceUrl.isNotEmpty == true
            ? place.operationalProvenance!.primarySourceUrl
            : (place.enrichmentMeta?.descriptionSourceUrl ??
                place.source?.canonicalUrl ??
                '');

    final items = <WandyPhotoItem>[];
    final destCity = place.destinationName?.trim();
    for (var i = 0; i < uniqueUrls.length; i++) {
      final imgUrl = uniqueUrls[i];
      final attr = attrMap[imgUrl] ?? attrMap[imgUrl.split('?').first];
      final commonsUrl = attr?.commonsPageUrl;
      final lic = attr?.license ?? place.enrichmentMeta?.firstImageLicense;
      final artist = attr?.artist ?? place.enrichmentMeta?.firstImageArtist;

      String resolvedSourceName = fallbackSourceName;
      String resolvedSourceUrl =
        fallbackSourceUrl.isNotEmpty ? fallbackSourceUrl : imgUrl;

      if (commonsUrl != null && commonsUrl.isNotEmpty) {
        resolvedSourceUrl = commonsUrl;
        resolvedSourceName = (lic != null && lic.isNotEmpty)
            ? 'Wikimedia Commons ($lic)'
            : 'Wikimedia Commons';
      } else if (imgUrl.contains('wikimedia.org')) {
        resolvedSourceName = (lic != null && lic.isNotEmpty)
            ? 'Wikimedia Commons ($lic)'
            : 'Wikimedia Commons';
      }

      final caption = _cleanPhotoCaption(attr?.title, place.name, i + 1);
      items.add(
        WandyPhotoItem(
          imageUrl: imgUrl,
          caption: caption,
          artist: (artist != null && artist.trim().isNotEmpty)
              ? artist.trim()
              : null,
          license: (lic != null && lic.trim().isNotEmpty) ? lic.trim() : null,
          sourceName: resolvedSourceName,
          sourceUrl: resolvedSourceUrl,
          placeId: place.id,
          placeName: place.name,
          placeCity:
              (destCity != null && destCity.isNotEmpty) ? destCity : null,
        ),
      );
    }
    return items;
  }

  static String _cleanPhotoCaption(
    String? rawTitle,
    String placeName,
    int index1,
  ) {
    if (rawTitle != null && rawTitle.trim().isNotEmpty) {
      var cleaned = rawTitle.trim();
      if (cleaned.toLowerCase().startsWith('file:')) {
        cleaned = cleaned.substring(5).trim();
      }
      cleaned = cleaned
          .replaceFirstMapped(
            RegExp(r'^([^()]+?)\.[a-zA-Z0-9]{2,5}(\s*\()'),
            (m) => '${m.group(1)}${m.group(2)}',
          )
          .replaceFirst(RegExp(r'\.[a-zA-Z0-9]{2,5}$'), '')
          .replaceAll('_', ' ')
          .replaceFirst(
            RegExp(r'\s*[-–]\s*DSC\d+.*$', caseSensitive: false),
            '',
          )
          .trim();
      if (cleaned.length >= 4) {
        return cleaned.length > 220
            ? '${cleaned.substring(0, 217).trimRight()}...'
            : cleaned;
      }
    }
    return '$placeName — Ảnh tư liệu xác minh #$index1';
  }
}

class WandyPlaceCandidate {
  final String placeId;
  final String placeName;
  final String? city;
  final String? address;

  const WandyPlaceCandidate({
    required this.placeId,
    required this.placeName,
    this.city,
    this.address,
  });

  WandyPlaceCandidate copyWith({
    String? placeId,
    String? placeName,
    String? city,
    String? address,
  }) {
    return WandyPlaceCandidate(
      placeId: placeId ?? this.placeId,
      placeName: placeName ?? this.placeName,
      city: city ?? this.city,
      address: address ?? this.address,
    );
  }

  String get displayTitle => formatPlaceWithBranch(placeName, city);

  factory WandyPlaceCandidate.fromJson(Map<String, dynamic> json) {
    final rawAddr = (json['address'] as String?)?.trim();
    return WandyPlaceCandidate(
      placeId: ((json['place_id'] as String?) ?? (json['placeId'] as String?))
              ?.trim() ??
          '',
      placeName: ((json['place_name'] as String?) ??
                  (json['placeName'] as String?) ??
                  (json['title'] as String?))
              ?.trim() ??
          '',
      city: (json['city'] as String?)?.trim(),
      address: (rawAddr != null && rawAddr.isNotEmpty) ? rawAddr : null,
    );
  }
}

class WandyEntityTrace {
  final String? appPlaceId;
  final String? confirmedPlaceId;
  final String? confirmedPlaceName;
  final String? confirmedCity;
  final List<WandyPlaceCandidate> searchReturnedPlaces;
  final List<String> sourcesFedToModel;

  const WandyEntityTrace({
    this.appPlaceId,
    this.confirmedPlaceId,
    this.confirmedPlaceName,
    this.confirmedCity,
    this.searchReturnedPlaces = const [],
    this.sourcesFedToModel = const [],
  });

  List<String> get confirmedPlaceIds {
    final raw = confirmedPlaceId?.trim() ?? '';
    if (raw.isEmpty) return const [];
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  factory WandyEntityTrace.fromJson(Map<String, dynamic> json) {
    final rawReturned = json['search_returned_places'] as List<dynamic>? ??
        json['searchReturnedPlaces'] as List<dynamic>? ??
        const [];
    final rawSources = json['sources_fed_to_model'] as List<dynamic>? ??
        json['sourcesFedToModel'] as List<dynamic>? ??
        const [];
    return WandyEntityTrace(
      appPlaceId: ((json['app_place_id'] as String?) ??
              (json['appPlaceId'] as String?))
          ?.trim(),
      confirmedPlaceId: ((json['confirmed_place_id'] as String?) ??
              (json['confirmedPlaceId'] as String?))
          ?.trim(),
      confirmedPlaceName: ((json['confirmed_place_name'] as String?) ??
              (json['confirmedPlaceName'] as String?))
          ?.trim(),
      confirmedCity: ((json['confirmed_city'] as String?) ??
              (json['confirmedCity'] as String?))
          ?.trim(),
      searchReturnedPlaces: rawReturned
          .whereType<Map<String, dynamic>>()
          .map(WandyPlaceCandidate.fromJson)
          .where((c) => c.placeId.isNotEmpty)
          .toList(growable: false),
      sourcesFedToModel:
          rawSources.map((e) => e.toString()).toList(growable: false),
    );
  }
}

class WandyServerTiming {
  final String? traceId;
  final double? retrievalMs;
  final double? llmWaitMs;
  final int retryCount;
  final double? retryWaitMs;
  final int? sdkHttpAttemptsPerCall;
  final double? totalMs;
  final WandyEntityTrace? entityTrace;

  const WandyServerTiming({
    this.traceId,
    this.retrievalMs,
    this.llmWaitMs,
    this.retryCount = 0,
    this.retryWaitMs,
    this.sdkHttpAttemptsPerCall,
    this.totalMs,
    this.entityTrace,
  });

  factory WandyServerTiming.fromJson(Map<String, dynamic> json) {
    final rawEntity = json['entity_trace'] ?? json['entityTrace'];
    return WandyServerTiming(
      traceId:
          ((json['trace_id'] as String?) ?? (json['traceId'] as String?))?.trim(),
      retrievalMs: (json['retrieval_ms'] as num?)?.toDouble() ??
          (json['retrievalMs'] as num?)?.toDouble(),
      llmWaitMs: (json['llm_wait_ms'] as num?)?.toDouble() ??
          (json['llmWaitMs'] as num?)?.toDouble(),
      retryCount: (json['retry_count'] as num?)?.toInt() ??
          (json['retryCount'] as num?)?.toInt() ??
          0,
      retryWaitMs: (json['retry_wait_ms'] as num?)?.toDouble() ??
          (json['retryWaitMs'] as num?)?.toDouble(),
      sdkHttpAttemptsPerCall:
          (json['sdk_http_attempts_per_call'] as num?)?.toInt(),
      totalMs: (json['total_ms'] as num?)?.toDouble() ??
          (json['totalMs'] as num?)?.toDouble(),
      entityTrace: rawEntity is Map<String, dynamic>
          ? WandyEntityTrace.fromJson(rawEntity)
          : null,
    );
  }
}

class ChatMessage {
  final String id;
  final MessageRole role;
  final String content;
  final DateTime timestamp;
  final bool isError;
  /// Candidate source URLs retrieved from the RAG corpus for the query (not claim-level verified answer citations).
  final List<String> sources;
  final RetrievalStatus retrievalStatus;
  final bool canPlanTrip;
  final String? sourceUserPrompt;
  final WandyPlanningContext? planningContext;
  final List<WandyVideoItem> videos;
  final WandyVideoTrace? videoTrace;
  // Optional POI verified photo fields (backward-compatible defaults)
  final List<WandyPhotoItem> photos;
  final String? photoStatus;
  final String? photoPlaceId;
  final String? photoPlaceName;
  final String? photoPlaceCity;
  final String? contextPlaceId;
  final String? contextPlaceName;
  final String? contextPlaceCity;
  final String? contextAreaName;
  final String? scopeKey;
  final List<WandyPlaceCandidate> placeCandidates;
  final bool isLoadingPhotos;
  final String? answerMode;
  final WandyServerTiming? serverTiming;
  final Map<String, String> sourceCityByUrl;
  final List<WandyPlaceCandidate> comparisonPlaces;
  final WandyOnTripActionProposal? onTripProposal;

  const ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestamp,
    this.isError = false,
    this.sources = const [],
    this.retrievalStatus = RetrievalStatus.ok,
    this.canPlanTrip = false,
    this.sourceUserPrompt,
    this.planningContext,
    this.videos = const [],
    this.videoTrace,
    this.photos = const [],
    this.photoStatus,
    this.photoPlaceId,
    this.photoPlaceName,
    this.photoPlaceCity,
    this.contextPlaceId,
    this.contextPlaceName,
    this.contextPlaceCity,
    this.contextAreaName,
    this.scopeKey,
    this.placeCandidates = const [],
    this.isLoadingPhotos = false,
    this.answerMode,
    this.serverTiming,
    this.sourceCityByUrl = const {},
    this.comparisonPlaces = const [],
    this.onTripProposal,
  });

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;

  ChatMessage copyWith({
    String? id,
    MessageRole? role,
    String? content,
    DateTime? timestamp,
    bool? isError,
    List<String>? sources,
    RetrievalStatus? retrievalStatus,
    bool? canPlanTrip,
    String? sourceUserPrompt,
    WandyPlanningContext? planningContext,
    List<WandyVideoItem>? videos,
    WandyVideoTrace? videoTrace,
    List<WandyPhotoItem>? photos,
    String? photoStatus,
    String? photoPlaceId,
    String? photoPlaceName,
    String? photoPlaceCity,
    String? contextPlaceId,
    String? contextPlaceName,
    String? contextPlaceCity,
    String? contextAreaName,
    String? scopeKey,
    List<WandyPlaceCandidate>? placeCandidates,
    bool? isLoadingPhotos,
    String? answerMode,
    WandyServerTiming? serverTiming,
    Map<String, String>? sourceCityByUrl,
    List<WandyPlaceCandidate>? comparisonPlaces,
    WandyOnTripActionProposal? onTripProposal,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      role: role ?? this.role,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      isError: isError ?? this.isError,
      sources: sources ?? this.sources,
      retrievalStatus: retrievalStatus ?? this.retrievalStatus,
      canPlanTrip: canPlanTrip ?? this.canPlanTrip,
      sourceUserPrompt: sourceUserPrompt ?? this.sourceUserPrompt,
      planningContext: planningContext ?? this.planningContext,
      videos: videos ?? this.videos,
      videoTrace: videoTrace ?? this.videoTrace,
      photos: photos ?? this.photos,
      photoStatus: photoStatus ?? this.photoStatus,
      photoPlaceId: photoPlaceId ?? this.photoPlaceId,
      photoPlaceName: photoPlaceName ?? this.photoPlaceName,
      photoPlaceCity: photoPlaceCity ?? this.photoPlaceCity,
      contextPlaceId: contextPlaceId ?? this.contextPlaceId,
      contextPlaceName: contextPlaceName ?? this.contextPlaceName,
      contextPlaceCity: contextPlaceCity ?? this.contextPlaceCity,
      contextAreaName: contextAreaName ?? this.contextAreaName,
      scopeKey: scopeKey ?? this.scopeKey,
      placeCandidates: placeCandidates ?? this.placeCandidates,
      isLoadingPhotos: isLoadingPhotos ?? this.isLoadingPhotos,
      answerMode: answerMode ?? this.answerMode,
      serverTiming: serverTiming ?? this.serverTiming,
      sourceCityByUrl: sourceCityByUrl ?? this.sourceCityByUrl,
      comparisonPlaces: comparisonPlaces ?? this.comparisonPlaces,
      onTripProposal: onTripProposal ?? this.onTripProposal,
    );
  }
}

class ChatRequest {
  final String message;
  final String? sessionId;
  final String? placeId;
  final String? placeName;
  final String? tripId;
  final String? itemId;

  const ChatRequest({
    required this.message,
    this.sessionId,
    this.placeId,
    this.placeName,
    this.tripId,
    this.itemId,
  });

  Map<String, dynamic> toJson() => {
        'message': message,
        if (sessionId != null) 'session_id': sessionId,
        if (placeId != null) 'place_id': placeId,
        if (placeName != null) 'place_name': placeName,
        if (tripId != null) 'trip_id': tripId,
        if (itemId != null) 'item_id': itemId,
      };
}

class ChatResponse {
  final String reply;
  final String sessionId;
  final List<String> toolsUsed;
  final List<String> sources;
  final RetrievalStatus retrievalStatus;
  final bool canPlanTrip;
  final WandyPlanningContext? planningContext;
  final List<WandyVideoItem> videos;
  final WandyVideoTrace? videoTrace;
  // Optional verified POI photo fields (backward-compatible defaults for older messages/servers)
  final List<WandyPhotoItem> photos;
  final String? photoStatus;
  final String? photoPlaceId;
  final String? photoPlaceName;
  final String? photoPlaceCity;
  final List<WandyPlaceCandidate> placeCandidates;
  final String? answerMode;
  final WandyServerTiming? timingMs;
  final Map<String, dynamic>? stopReminderProposal;
  final Map<String, dynamic>? stopContext;

  const ChatResponse({
    required this.reply,
    required this.sessionId,
    this.toolsUsed = const [],
    this.sources = const [],
    this.retrievalStatus = RetrievalStatus.ok,
    this.canPlanTrip = false,
    this.planningContext,
    this.videos = const [],
    this.videoTrace,
    this.photos = const [],
    this.photoStatus,
    this.photoPlaceId,
    this.photoPlaceName,
    this.photoPlaceCity,
    this.placeCandidates = const [],
    this.answerMode,
    this.timingMs,
    this.stopReminderProposal,
    this.stopContext,
  });

  factory ChatResponse.fromJson(Map<String, dynamic> json) {
    final toolsList = json['tools_used'] as List<dynamic>? ?? [];
    final sourcesList = json['sources'] as List<dynamic>? ?? [];
    final videosList = json['videos'] as List<dynamic>? ?? [];
    final photosList = json['photos'] as List<dynamic>? ?? [];
    final candidatesList = json['place_candidates'] as List<dynamic>? ??
        json['placeCandidates'] as List<dynamic>? ??
        [];
    final status = RetrievalStatus.fromJsonValue(
      json['retrieval_status'] as String?,
    );
    final parsedSources = status == RetrievalStatus.ok
        ? sourcesList.map((e) => e.toString()).toList()
        : const <String>[];
    final rawPlanCtx = json['planning_context'];
    final rawVideoTrace = json['video_trace'];
    final parsedVideos = videosList
        .whereType<Map<String, dynamic>>()
        .map(WandyVideoItem.fromJson)
        .where((v) => v.url.isNotEmpty)
        .take(3)
        .toList();
    final parsedPhotos = photosList
        .whereType<Map<String, dynamic>>()
        .map(WandyPhotoItem.fromJson)
        .where((p) => p.imageUrl.isNotEmpty && p.placeId.isNotEmpty)
        .take(3)
        .toList();
    final rawAddresses = extractOrderedCandidateAddressesFromReply(
      json['reply'] as String? ?? '',
    );
    final rawCandidates = candidatesList
        .whereType<Map<String, dynamic>>()
        .map(WandyPlaceCandidate.fromJson)
        .where((c) => c.placeId.isNotEmpty && c.placeName.isNotEmpty)
        .toList();
    final parsedCandidates = <WandyPlaceCandidate>[];
    for (var i = 0; i < rawCandidates.length; i++) {
      final cand = rawCandidates[i];
      if ((cand.address == null || cand.address!.isEmpty) &&
          i < rawAddresses.length &&
          rawAddresses[i] != null) {
        parsedCandidates.add(cand.copyWith(address: rawAddresses[i]));
      } else {
        parsedCandidates.add(cand);
      }
    }
    final rawTiming = json['timing_ms'] ?? json['timingMs'];
    final rawStopProposal =
        json['stop_reminder_proposal'] ?? json['stopReminderProposal'];
    final rawStopContext = json['stop_context'] ?? json['stopContext'];

    return ChatResponse(
      reply: json['reply'] as String? ?? '',
      sessionId: json['session_id'] as String? ?? '',
      toolsUsed: toolsList.map((e) => e.toString()).toList(),
      sources: parsedSources,
      retrievalStatus: status,
      canPlanTrip:
          (json['can_plan_trip'] as bool?) ?? (json['canPlanTrip'] as bool?) ?? false,
      planningContext: rawPlanCtx is Map<String, dynamic>
          ? WandyPlanningContext.fromJson(rawPlanCtx)
          : null,
      videos: parsedVideos,
      videoTrace: rawVideoTrace is Map<String, dynamic>
          ? WandyVideoTrace.fromJson(rawVideoTrace)
          : null,
      photos: parsedPhotos,
      photoStatus: ((json['photo_status'] as String?) ??
              (json['photoStatus'] as String?))
          ?.trim(),
      photoPlaceId: ((json['photo_place_id'] as String?) ??
              (json['photoPlaceId'] as String?))
          ?.trim(),
      photoPlaceName: ((json['photo_place_name'] as String?) ??
              (json['photoPlaceName'] as String?))
          ?.trim(),
      photoPlaceCity: ((json['photo_place_city'] as String?) ??
              (json['photoPlaceCity'] as String?) ??
              (parsedPhotos.isNotEmpty ? parsedPhotos.first.placeCity : null))
          ?.trim(),
      placeCandidates: parsedCandidates,
      answerMode: ((json['answer_mode'] as String?) ??
              (json['answerMode'] as String?))
          ?.trim(),
      timingMs: rawTiming is Map<String, dynamic>
          ? WandyServerTiming.fromJson(rawTiming)
          : null,
      stopReminderProposal: rawStopProposal is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawStopProposal)
          : null,
      stopContext: rawStopContext is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawStopContext)
          : null,
    );
  }
}
