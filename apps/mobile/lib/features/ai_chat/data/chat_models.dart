/// Strongly typed AI Chat models matching NestJS and FastAPI contracts.
import '../../map/data/place_model.dart';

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

class WandyPlanningContext {
  final String rawPrompt;
  final int? partySize;
  final String? partyDescription;
  final String? timeWindowStart;
  final String? timeWindowEnd;
  final int? totalBudget;
  final List<String> interests;
  final String? placeId;
  final String? placeName;

  const WandyPlanningContext({
    required this.rawPrompt,
    this.partySize,
    this.partyDescription,
    this.timeWindowStart,
    this.timeWindowEnd,
    this.totalBudget,
    this.interests = const [],
    this.placeId,
    this.placeName,
  });

  WandyPlanningContext copyWith({
    String? rawPrompt,
    int? partySize,
    String? partyDescription,
    String? timeWindowStart,
    String? timeWindowEnd,
    int? totalBudget,
    List<String>? interests,
    String? placeId,
    String? placeName,
  }) {
    return WandyPlanningContext(
      rawPrompt: rawPrompt ?? this.rawPrompt,
      partySize: partySize ?? this.partySize,
      partyDescription: partyDescription ?? this.partyDescription,
      timeWindowStart: timeWindowStart ?? this.timeWindowStart,
      timeWindowEnd: timeWindowEnd ?? this.timeWindowEnd,
      totalBudget: totalBudget ?? this.totalBudget,
      interests: interests ?? this.interests,
      placeId: placeId ?? this.placeId,
      placeName: placeName ?? this.placeName,
    );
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
    return WandyPlanningContext(
      rawPrompt: (json['raw_prompt'] as String?)?.trim().isNotEmpty == true
          ? (json['raw_prompt'] as String).trim()
          : fallbackPrompt,
      partySize: (json['party_size'] as num?)?.toInt() ??
          (json['partySize'] as num?)?.toInt(),
      partyDescription: (json['party_description'] as String?) ??
          (json['partyDescription'] as String?),
      timeWindowStart: (json['time_window_start'] as String?) ??
          (json['timeWindowStart'] as String?),
      timeWindowEnd: (json['time_window_end'] as String?) ??
          (json['timeWindowEnd'] as String?),
      totalBudget: (json['total_budget'] as num?)?.toInt() ??
          (json['totalBudget'] as num?)?.toInt(),
      interests: rawInterests.map((e) => e.toString()).toList(),
      placeId: (rawPid != null && rawPid.isNotEmpty) ? rawPid : null,
      placeName: (rawPname != null && rawPname.isNotEmpty) ? rawPname : null,
    );
  }

  static WandyPlanningContext? extractFromPrompt(
    String rawPrompt, {
    String assistantReply = '',
    bool requirePlanVerb = true,
  }) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    final planIntent = RegExp(
      r'(lập\s+(?:giúp\s+(?:tôi|mình)\s+)?(?:một\s+)?lịch|lịch\s*trình|lên\s+lịch|kế\s*hoạch|đi\s+.+\s+từ\s+\d{1,2}\s*(?:h|:|giờ)|đi\s+từ\s+\d{1,2}\s*(?:h|:|giờ))',
      caseSensitive: false,
    );
    final replyHasSchedule = assistantReply.isNotEmpty &&
        RegExp(r'lịch\s*trình', caseSensitive: false)
            .hasMatch(assistantReply) &&
        RegExp(r'\b\d{1,2}:\d{2}\s*[-–—]\s*\d{1,2}:\d{2}\b')
            .hasMatch(assistantReply);

    if (requirePlanVerb && !planIntent.hasMatch(lower) && !replyHasSchedule) {
      return null;
    }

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
      final mGeneric = RegExp(
        r'\b(\d{1,2}|một|hai|ba|bốn|năm|sáu|bảy|tám|chín|mười)\s*(người|khách|bạn)\b',
        caseSensitive: false,
      ).firstMatch(lower);
      if (mGeneric != null) {
        final qStr = mGeneric.group(1)!.toLowerCase();
        partySize = int.tryParse(qStr) ?? wordNums[qStr];
        if (partySize != null) {
          partyDesc = '$partySize người';
        }
      }
    }

    String? timeStart;
    String? timeEnd;
    final mTime = RegExp(
      r'từ\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\s*(?:đến|tới|[-–—])\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?',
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

  const WandyPhotoItem({
    required this.imageUrl,
    required this.caption,
    this.artist,
    this.license,
    required this.sourceName,
    required this.sourceUrl,
    required this.placeId,
    required this.placeName,
  });

  factory WandyPhotoItem.fromJson(Map<String, dynamic> json) {
    final rawArtist = (json['artist'] as String?)?.trim();
    final rawLicense = (json['license'] as String?)?.trim();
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

  const WandyPlaceCandidate({
    required this.placeId,
    required this.placeName,
    this.city,
  });

  factory WandyPlaceCandidate.fromJson(Map<String, dynamic> json) {
    return WandyPlaceCandidate(
      placeId: ((json['place_id'] as String?) ?? (json['placeId'] as String?))
              ?.trim() ??
          '',
      placeName: ((json['place_name'] as String?) ??
                  (json['placeName'] as String?))
              ?.trim() ??
          '',
      city: (json['city'] as String?)?.trim(),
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
  final String? contextPlaceId;
  final String? contextPlaceName;
  final String? scopeKey;
  final List<WandyPlaceCandidate> placeCandidates;
  final bool isLoadingPhotos;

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
    this.contextPlaceId,
    this.contextPlaceName,
    this.scopeKey,
    this.placeCandidates = const [],
    this.isLoadingPhotos = false,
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
    String? contextPlaceId,
    String? contextPlaceName,
    String? scopeKey,
    List<WandyPlaceCandidate>? placeCandidates,
    bool? isLoadingPhotos,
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
      contextPlaceId: contextPlaceId ?? this.contextPlaceId,
      contextPlaceName: contextPlaceName ?? this.contextPlaceName,
      scopeKey: scopeKey ?? this.scopeKey,
      placeCandidates: placeCandidates ?? this.placeCandidates,
      isLoadingPhotos: isLoadingPhotos ?? this.isLoadingPhotos,
    );
  }
}

class ChatRequest {
  final String message;
  final String? sessionId;
  final String? placeId;
  final String? placeName;

  const ChatRequest({
    required this.message,
    this.sessionId,
    this.placeId,
    this.placeName,
  });

  Map<String, dynamic> toJson() => {
        'message': message,
        if (sessionId != null) 'session_id': sessionId,
        if (placeId != null) 'place_id': placeId,
        if (placeName != null) 'place_name': placeName,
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
  final List<WandyPlaceCandidate> placeCandidates;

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
    this.placeCandidates = const [],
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
    final parsedCandidates = candidatesList
        .whereType<Map<String, dynamic>>()
        .map(WandyPlaceCandidate.fromJson)
        .where((c) => c.placeId.isNotEmpty && c.placeName.isNotEmpty)
        .toList();

    return ChatResponse(
      reply: json['reply'] as String? ?? '',
      sessionId: json['session_id'] as String? ?? '',
      toolsUsed: toolsList.map((e) => e.toString()).toList(),
      sources: parsedSources,
      retrievalStatus: status,
      canPlanTrip: json['can_plan_trip'] as bool? ?? false,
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
      placeCandidates: parsedCandidates,
    );
  }
}
