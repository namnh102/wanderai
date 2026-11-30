/// Strongly typed AI Chat models matching NestJS and FastAPI contracts.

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

  const WandyPlanningContext({
    required this.rawPrompt,
    this.partySize,
    this.partyDescription,
    this.timeWindowStart,
    this.timeWindowEnd,
    this.totalBudget,
    this.interests = const [],
  });

  factory WandyPlanningContext.fromJson(
    Map<String, dynamic> json, {
    String fallbackPrompt = '',
  }) {
    final rawInterests = json['interests'] as List<dynamic>? ?? const [];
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
    );
  }

  static WandyPlanningContext? extractFromPrompt(
    String rawPrompt, {
    String assistantReply = '',
  }) {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    final planIntent = RegExp(
      r'(lập\s+(?:giúp\s+(?:tôi|mình)\s+)?(?:một\s+)?lịch|lịch\s*trình|lên\s+lịch|kế\s*hoạch|đi\s+.+\s+từ\s+\d{1,2}\s*(?:h|:|giờ))',
      caseSensitive: false,
    );
    final replyHasSchedule = assistantReply.isNotEmpty &&
        RegExp(r'lịch\s*trình', caseSensitive: false)
            .hasMatch(assistantReply) &&
        RegExp(r'\b\d{1,2}:\d{2}\s*-\s*\d{1,2}:\d{2}\b')
            .hasMatch(assistantReply);

    if (!planIntent.hasMatch(lower) && !replyHasSchedule) {
      return null;
    }

    int? partySize;
    String? partyDesc;
    final mNumParty = RegExp(
      r'\b(\d{1,2})\s*(người\s*cao\s*tuổi|người\s*lớn|sinh\s*viên|học\s*viên|học\s*sinh|trẻ\s*em|người|khách|bạn)\b',
      caseSensitive: false,
    ).firstMatch(lower);
    if (mNumParty != null) {
      partySize = int.tryParse(mNumParty.group(1)!);
      if (partySize != null) {
        partyDesc = '$partySize ${mNumParty.group(2)!.replaceAll(RegExp(r'\s+'), ' ').trim()}';
      }
    } else {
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
      for (final entry in wordNums.entries) {
        final mWord = RegExp(
          '\\b${entry.key}\\s+(người\\s*cao\\s*tuổi|người\\s*lớn|sinh\\s*viên|học\\s*viên|học\\s*sinh|trẻ\\s*em|người|khách)\\b',
          caseSensitive: false,
        ).firstMatch(lower);
        if (mWord != null) {
          partySize = entry.value;
          partyDesc =
              '${entry.value} ${mWord.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim()}';
          break;
        }
      }
    }

    String? timeStart;
    String? timeEnd;
    final mTime = RegExp(
      r'từ\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?\s*(?:đến|tới|-)\s*(\d{1,2})(?:[:hgiờ\s]*(\d{2}))?\s*(?:h|giờ)?',
      caseSensitive: false,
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
    final mTrieu =
        RegExp(r'(\d+(?:[.,]\d+)?)\s*(?:triệu|tr)\b').firstMatch(lower);
    final mVnd = RegExp(
      r'(\d{1,3}(?:[.,]\d{3})+|\d{5,9})\s*(?:đồng|vnd|vnđ|đ)\b',
    ).firstMatch(lower);
    final mK = RegExp(r'\b(\d{2,5})\s*k\b').firstMatch(lower);
    if (mTrieu != null) {
      final v = double.tryParse(mTrieu.group(1)!.replaceAll(',', '.'));
      if (v != null) budget = (v * 1000000).round();
    } else if (mVnd != null) {
      final digits = mVnd.group(1)!.replaceAll(RegExp(r'[^\d]'), '');
      budget = int.tryParse(digits);
    } else if (mK != null) {
      final k = int.tryParse(mK.group(1)!);
      if (k != null) budget = k * 1000;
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
  });

  factory ChatResponse.fromJson(Map<String, dynamic> json) {
    final toolsList = json['tools_used'] as List<dynamic>? ?? [];
    final sourcesList = json['sources'] as List<dynamic>? ?? [];
    final videosList = json['videos'] as List<dynamic>? ?? [];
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
    );
  }
}
