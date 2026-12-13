/// Strongly typed Trip domain models & TripContext abstraction.

enum TravelStyle { backpacker, budget, comfort, luxury }

enum TripStatus { draft, planned, ongoing, completed, cancelled }

/// Formats VND integer with dot thousands separator (e.g. 80000 -> '80.000').
String formatDotVndAmount(int amount) {
  final raw = (amount < 0 ? 0 : amount).toString();
  final buf = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) {
      buf.write('.');
    }
    buf.write(raw[i]);
  }
  return buf.toString();
}

/// Formats currency amount using unified Vietnamese dot-separated style
/// (e.g. `80.000đ`, `500.000đ` for VND; `1.500 USD` for non-VND currencies).
String formatVndCurrencyAmount(int amount, [String currency = 'VND']) {
  final formatted = formatDotVndAmount(amount);
  final normalized = currency.trim().toUpperCase();
  if (normalized.isEmpty ||
      normalized == 'VND' ||
      normalized == 'VNĐ' ||
      normalized == 'Đ') {
    return '$formattedđ';
  }
  return '$formatted $normalized';
}

/// Builds C4-compliant budget summary text avoiding false remaining-surplus claims when prices are unknown.
String formatC4BudgetSummary({
  required int knownCostTotal,
  required int unknownCostCount,
  int? totalBudget,
  bool isOverBudget = false,
}) {
  final knownStr = '${formatDotVndAmount(knownCostTotal)}đ';
  if (unknownCostCount > 0) {
    if (isOverBudget && totalBudget != null && totalBudget > 0) {
      final over = (knownCostTotal - totalBudget).abs();
      return 'Đã biết $knownStr; còn khoản chưa xác minh (vượt ít nhất ${formatDotVndAmount(over)}đ)';
    }
    return 'Đã biết $knownStr; còn khoản chưa xác minh';
  }
  return 'Chi phí ước tính $knownStr';
}

class CostProvenanceBreakdownModel {
  final int verifiedPlaceCostTotal;
  final int verifiedPlaceCostItemCount;
  final int verifiedFreeItemCount;
  final int unverifiedAiEstimatedCostTotal;
  final int unverifiedAiEstimatedItemCount;
  final int unknownCostItemCount;

  const CostProvenanceBreakdownModel({
    this.verifiedPlaceCostTotal = 0,
    this.verifiedPlaceCostItemCount = 0,
    this.verifiedFreeItemCount = 0,
    this.unverifiedAiEstimatedCostTotal = 0,
    this.unverifiedAiEstimatedItemCount = 0,
    this.unknownCostItemCount = 0,
  });

  factory CostProvenanceBreakdownModel.fromJson(Map<String, dynamic> json) {
    return CostProvenanceBreakdownModel(
      verifiedPlaceCostTotal:
          (json['verifiedPlaceCostTotal'] as num?)?.toInt() ?? 0,
      verifiedPlaceCostItemCount:
          (json['verifiedPlaceCostItemCount'] as num?)?.toInt() ?? 0,
      verifiedFreeItemCount:
          (json['verifiedFreeItemCount'] as num?)?.toInt() ?? 0,
      unverifiedAiEstimatedCostTotal:
          (json['unverifiedAiEstimatedCostTotal'] as num?)?.toInt() ?? 0,
      unverifiedAiEstimatedItemCount:
          (json['unverifiedAiEstimatedItemCount'] as num?)?.toInt() ?? 0,
      unknownCostItemCount:
          (json['unknownCostItemCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Formats provenance summary line with middle-dot (` · `) separators, e.g.:
/// `Đã xác minh 80.000đ · Tạm tính 120.000đ · 1 khoản chưa biết giá`.
String formatC4ProvenanceSummary({
  required CostProvenanceBreakdownModel breakdown,
  int? unknownCostCountOverride,
  int? totalBudget,
  bool isOverBudget = false,
  int? knownCostTotal,
}) {
  final segments = <String>[];
  if (breakdown.verifiedPlaceCostItemCount > 0) {
    if (breakdown.verifiedPlaceCostTotal == 0 &&
        breakdown.verifiedFreeItemCount > 0) {
      segments.pushIfNotEmpty('Đã xác minh 0đ (miễn phí)');
    } else {
      segments.pushIfNotEmpty(
        'Đã xác minh ${formatDotVndAmount(breakdown.verifiedPlaceCostTotal)}đ',
      );
    }
  }
  if (breakdown.unverifiedAiEstimatedItemCount > 0) {
    segments.pushIfNotEmpty(
      'Tạm tính ${formatDotVndAmount(breakdown.unverifiedAiEstimatedCostTotal)}đ',
    );
  }
  final effectiveUnknown =
      unknownCostCountOverride ?? breakdown.unknownCostItemCount;
  if (effectiveUnknown > 0) {
    segments.pushIfNotEmpty('$effectiveUnknown khoản chưa biết giá');
  }
  final base = segments.isNotEmpty ? segments.join(' · ') : 'Tạm tính 0đ';
  if (isOverBudget &&
      totalBudget != null &&
      totalBudget > 0 &&
      knownCostTotal != null &&
      knownCostTotal > totalBudget) {
    final over = knownCostTotal - totalBudget;
    return effectiveUnknown > 0
        ? '$base (vượt ngân sách ít nhất ${formatDotVndAmount(over)}đ)'
        : '$base (vượt ngân sách ${formatDotVndAmount(over)}đ)';
  }
  return base;
}

extension _StringListPush on List<String> {
  void pushIfNotEmpty(String value) {
    if (value.isNotEmpty) add(value);
  }
}

class AiPlanRequestOptions {
  final String? additionalPrompt;
  final int? partySize;
  final String? partyDescription;
  final String? timeWindowStart;
  final String? timeWindowEnd;
  final int? budgetOverride;
  final List<String>? interestsOverride;
  final String? contextPlaceId;
  final String? contextPlaceName;

  const AiPlanRequestOptions({
    this.additionalPrompt,
    this.partySize,
    this.partyDescription,
    this.timeWindowStart,
    this.timeWindowEnd,
    this.budgetOverride,
    this.interestsOverride,
    this.contextPlaceId,
    this.contextPlaceName,
  });

  Map<String, dynamic> toJson() => {
        if (additionalPrompt != null && additionalPrompt!.trim().isNotEmpty)
          'additionalPrompt': additionalPrompt!.trim(),
        if (partySize != null && partySize! > 0) 'partySize': partySize,
        if (partyDescription != null && partyDescription!.trim().isNotEmpty)
          'partyDescription': partyDescription!.trim(),
        if (timeWindowStart != null && timeWindowStart!.trim().isNotEmpty)
          'timeWindowStart': timeWindowStart!.trim(),
        if (timeWindowEnd != null && timeWindowEnd!.trim().isNotEmpty)
          'timeWindowEnd': timeWindowEnd!.trim(),
        if (budgetOverride != null && budgetOverride! >= 0)
          'budgetOverride': budgetOverride,
        if (interestsOverride != null && interestsOverride!.isNotEmpty)
          'interestsOverride': interestsOverride,
        if (contextPlaceId != null && contextPlaceId!.trim().isNotEmpty)
          'contextPlaceId': contextPlaceId!.trim(),
        if (contextPlaceName != null && contextPlaceName!.trim().isNotEmpty)
          'contextPlaceName': contextPlaceName!.trim(),
      };
}

/// Formats start and end times so both endpoints are visible when present.
String? formatItineraryTimeRange(String? startTime, String? endTime) {
  final s = startTime?.trim();
  final e = endTime?.trim();
  final hasStart = s != null && s.isNotEmpty;
  final hasEnd = e != null && e.isNotEmpty;
  if (hasStart && hasEnd) {
    return '$s - $e';
  }
  if (hasStart) {
    return s;
  }
  if (hasEnd) {
    return 'Đến $e';
  }
  return null;
}

class ItineraryItemModel {
  final String id;
  final String itineraryId;
  final String? placeId;
  final String? placeName;
  final String? placeAddress;
  final double? placeLatitude;
  final double? placeLongitude;
  final int orderIndex;
  final String? startTime;
  final String? endTime;
  final String activity;
  final String? notes;
  final int? estimatedCost;
  final String? costStatus;
  final String? costBadgeVi;
  final bool isVerifiedFree;
  final bool costSourceVerified;
  final String? transportMode;

  const ItineraryItemModel({
    required this.id,
    required this.itineraryId,
    this.placeId,
    this.placeName,
    this.placeAddress,
    this.placeLatitude,
    this.placeLongitude,
    required this.orderIndex,
    this.startTime,
    this.endTime,
    required this.activity,
    this.notes,
    this.estimatedCost,
    this.costStatus,
    this.costBadgeVi,
    this.isVerifiedFree = false,
    this.costSourceVerified = false,
    this.transportMode,
  });

  bool get hasPlaceCoordinates =>
      placeLatitude != null &&
      placeLongitude != null &&
      placeLatitude!.isFinite &&
      placeLongitude!.isFinite &&
      placeLatitude! >= -90 &&
      placeLatitude! <= 90 &&
      placeLongitude! >= -180 &&
      placeLongitude! <= 180;

  String get effectiveCostStatus {
    if (estimatedCost == null) return 'UNKNOWN';
    final normalized = costStatus?.trim().toUpperCase();
    if (normalized == 'VERIFIED' ||
        normalized == 'ESTIMATED' ||
        normalized == 'UNKNOWN') {
      return normalized!;
    }
    if (costSourceVerified || isVerifiedFree) return 'VERIFIED';
    if ((notes ?? '').contains('[Nguồn giá đã xác minh')) {
      return 'VERIFIED';
    }
    return 'ESTIMATED';
  }

  factory ItineraryItemModel.fromJson(Map<String, dynamic> json) {
    final place = json['place'] as Map<String, dynamic>?;
    return ItineraryItemModel(
      id: json['id'] as String? ?? '',
      itineraryId: json['itineraryId'] as String? ?? '',
      placeId: (json['placeId'] as String?) ?? (place?['id'] as String?),
      placeName: place?['name'] as String?,
      placeAddress: place?['address'] as String?,
      placeLatitude: (place?['latitude'] as num?)?.toDouble() ??
          (json['placeLatitude'] as num?)?.toDouble(),
      placeLongitude: (place?['longitude'] as num?)?.toDouble() ??
          (json['placeLongitude'] as num?)?.toDouble(),
      orderIndex: json['orderIndex'] as int? ?? 1,
      startTime: json['startTime'] as String?,
      endTime: json['endTime'] as String?,
      activity: json['activity'] as String? ?? '',
      notes: json['notes'] as String?,
      estimatedCost: (json['estimatedCost'] as num?)?.toInt(),
      costStatus: json['costStatus'] as String?,
      costBadgeVi: json['costBadgeVi'] as String?,
      isVerifiedFree: json['isVerifiedFree'] as bool? ?? false,
      costSourceVerified: json['costSourceVerified'] as bool? ?? false,
      transportMode: json['transportMode'] as String?,
    );
  }

  ItineraryItemModel copyWith({
    int? orderIndex,
    double? placeLatitude,
    double? placeLongitude,
  }) {
    return ItineraryItemModel(
      id: id,
      itineraryId: itineraryId,
      placeId: placeId,
      placeName: placeName,
      placeAddress: placeAddress,
      placeLatitude: placeLatitude ?? this.placeLatitude,
      placeLongitude: placeLongitude ?? this.placeLongitude,
      orderIndex: orderIndex ?? this.orderIndex,
      startTime: startTime,
      endTime: endTime,
      activity: activity,
      notes: notes,
      estimatedCost: estimatedCost,
      costStatus: costStatus,
      costBadgeVi: costBadgeVi,
      isVerifiedFree: isVerifiedFree,
      costSourceVerified: costSourceVerified,
      transportMode: transportMode,
    );
  }
}

class ItineraryModel {
  final String id;
  final String tripId;
  final int dayNumber;
  final DateTime? date;
  final String? title;
  final List<ItineraryItemModel> items;

  const ItineraryModel({
    required this.id,
    required this.tripId,
    required this.dayNumber,
    this.date,
    this.title,
    this.items = const [],
  });

  factory ItineraryModel.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List<dynamic>? ?? [];
    return ItineraryModel(
      id: json['id'] as String? ?? '',
      tripId: json['tripId'] as String? ?? '',
      dayNumber: json['dayNumber'] as int? ?? 1,
      date: json['date'] != null
          ? DateTime.tryParse(json['date'] as String)
          : null,
      title: json['title'] as String?,
      items: rawItems
          .map((i) => ItineraryItemModel.fromJson(i as Map<String, dynamic>))
          .toList(),
    );
  }

  ItineraryModel copyWith({
    List<ItineraryItemModel>? items,
  }) {
    return ItineraryModel(
      id: id,
      tripId: tripId,
      dayNumber: dayNumber,
      date: date,
      title: title,
      items: items ?? this.items,
    );
  }
}

class TripMemberSummaryModel {
  final String userId;
  final String role;
  final String displayName;
  final String? email;

  const TripMemberSummaryModel({
    required this.userId,
    required this.role,
    required this.displayName,
    this.email,
  });

  factory TripMemberSummaryModel.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>?;
    final profile = user?['profile'] as Map<String, dynamic>?;
    final email = user?['email'] as String?;
    final rawName = profile?['displayName'] as String?;
    final fallbackName = (email != null && email.contains('@'))
        ? email.split('@').first
        : 'Thành viên';
    return TripMemberSummaryModel(
      userId:
          (json['userId'] as String?) ?? (user?['id'] as String?) ?? '',
      role: json['role'] as String? ?? 'member',
      displayName: (rawName != null && rawName.trim().isNotEmpty)
          ? rawName.trim()
          : fallbackName,
      email: email,
    );
  }
}

class TripModel {
  final String id;
  final String userId;
  final String title;
  final String? description;
  final String? destinationId;
  final String? destinationName;
  final DateTime? startDate;
  final DateTime? endDate;
  final int? totalBudget;
  final String currency;
  final String? travelStyle;
  final List<String> interests;
  final String status;
  final List<ItineraryModel> itineraries;
  final List<TripMemberSummaryModel> members;
  final int memberCount;
  final String? costSummaryText;
  final CostProvenanceBreakdownModel? costProvenanceBreakdown;

  const TripModel({
    required this.id,
    required this.userId,
    required this.title,
    this.description,
    this.destinationId,
    this.destinationName,
    this.startDate,
    this.endDate,
    this.totalBudget,
    this.currency = 'VND',
    this.travelStyle,
    this.interests = const [],
    this.status = 'DRAFT',
    this.itineraries = const [],
    this.members = const [],
    this.memberCount = 1,
    this.costSummaryText,
    this.costProvenanceBreakdown,
  });

  factory TripModel.fromJson(Map<String, dynamic> json) {
    final dest = json['destination'] as Map<String, dynamic>?;
    final rawItin = json['itineraries'] as List<dynamic>? ?? [];
    final rawMembers = json['members'] as List<dynamic>? ?? [];
    final parsedMembers = rawMembers
        .whereType<Map<String, dynamic>>()
        .map(TripMemberSummaryModel.fromJson)
        .toList();
    final counts = json['_count'] as Map<String, dynamic>?;
    final rawBreakdown =
        json['costProvenanceBreakdown'] as Map<String, dynamic>?;

    return TripModel(
      id: json['id'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      title: json['title'] as String? ?? '',
      description: json['description'] as String?,
      destinationId: json['destinationId'] as String?,
      destinationName: dest?['name'] as String?,
      startDate: json['startDate'] != null
          ? DateTime.tryParse(json['startDate'] as String)
          : null,
      endDate: json['endDate'] != null
          ? DateTime.tryParse(json['endDate'] as String)
          : null,
      totalBudget: json['totalBudget'] as int?,
      currency: json['currency'] as String? ?? 'VND',
      travelStyle: json['travelStyle'] as String?,
      interests: (json['interests'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      status: json['status'] as String? ?? 'DRAFT',
      itineraries: rawItin
          .map((i) => ItineraryModel.fromJson(i as Map<String, dynamic>))
          .toList(),
      members: parsedMembers,
      memberCount: counts?['members'] as int? ??
          (parsedMembers.isNotEmpty ? parsedMembers.length : 1),
      costSummaryText: json['costSummaryText'] as String?,
      costProvenanceBreakdown: rawBreakdown != null
          ? CostProvenanceBreakdownModel.fromJson(rawBreakdown)
          : null,
    );
  }

  /// Converts this Trip to the standardized TripContext representation
  /// consumed by AI Agent, Recommendation, Booking, Matching, and Safety.
  TripContext toTripContext() {
    return TripContext(
      tripId: id,
      destination: destinationName ?? destinationId ?? '',
      startDate: startDate,
      endDate: endDate,
      budget: totalBudget,
      currency: currency,
      travelStyle: travelStyle,
      interests: interests,
      itinerary: itineraries,
    );
  }
}

/// Central TripContext abstraction.
class TripContext {
  final String tripId;
  final String destination;
  final DateTime? startDate;
  final DateTime? endDate;
  final int? budget;
  final String currency;
  final String? travelStyle;
  final List<String> interests;
  final List<ItineraryModel> itinerary;

  const TripContext({
    required this.tripId,
    required this.destination,
    this.startDate,
    this.endDate,
    this.budget,
    this.currency = 'VND',
    this.travelStyle,
    this.interests = const [],
    this.itinerary = const [],
  });

  Map<String, dynamic> toJson() => {
        'trip_id': tripId,
        'destination': destination,
        'start_date': startDate?.toIso8601String(),
        'end_date': endDate?.toIso8601String(),
        'budget': budget,
        'currency': currency,
        'travel_style': travelStyle,
        'interests': interests,
        'itinerary_days_count': itinerary.length,
      };
}

class CreateTripRequest {
  final String title;
  final String? description;
  final String? destinationId;
  final String? startDate;
  final String? endDate;
  final int? totalBudget;
  final String? currency;
  final String? travelStyle;
  final List<String>? interests;

  const CreateTripRequest({
    required this.title,
    this.description,
    this.destinationId,
    this.startDate,
    this.endDate,
    this.totalBudget,
    this.currency,
    this.travelStyle,
    this.interests,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        if (description != null && description!.isNotEmpty)
          'description': description,
        if (destinationId != null && destinationId!.isNotEmpty)
          'destinationId': destinationId,
        if (startDate != null && startDate!.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate!.isNotEmpty) 'endDate': endDate,
        if (totalBudget != null) 'totalBudget': totalBudget,
        if (currency != null) 'currency': currency,
        if (travelStyle != null) 'travelStyle': travelStyle,
        if (interests != null) 'interests': interests,
      };
}

class UpdateTripRequest {
  final String? title;
  final String? description;
  final String? destinationId;
  final String? startDate;
  final String? endDate;
  final int? totalBudget;
  final String? currency;
  final String? travelStyle;
  final List<String>? interests;
  final String? status;

  const UpdateTripRequest({
    this.title,
    this.description,
    this.destinationId,
    this.startDate,
    this.endDate,
    this.totalBudget,
    this.currency,
    this.travelStyle,
    this.interests,
    this.status,
  });

  Map<String, dynamic> toJson() => {
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (destinationId != null) 'destinationId': destinationId,
        if (startDate != null) 'startDate': startDate,
        if (endDate != null) 'endDate': endDate,
        if (totalBudget != null) 'totalBudget': totalBudget,
        if (currency != null) 'currency': currency,
        if (travelStyle != null) 'travelStyle': travelStyle,
        if (interests != null) 'interests': interests,
        if (status != null) 'status': status,
      };
}

class AddItineraryItemRequest {
  final int dayNumber;
  final String activity;
  final String? startTime;
  final String? endTime;
  final String? placeId;
  final String? notes;
  final int? estimatedCost;
  final String? transportMode;
  final String? clientRequestId;

  const AddItineraryItemRequest({
    required this.dayNumber,
    required this.activity,
    this.startTime,
    this.endTime,
    this.placeId,
    this.notes,
    this.estimatedCost,
    this.transportMode,
    this.clientRequestId,
  });

  Map<String, dynamic> toJson() => {
        'dayNumber': dayNumber,
        'activity': activity,
        if (startTime != null && startTime!.isNotEmpty) 'startTime': startTime,
        if (endTime != null && endTime!.isNotEmpty) 'endTime': endTime,
        if (placeId != null && placeId!.isNotEmpty) 'placeId': placeId,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        if (estimatedCost != null) 'estimatedCost': estimatedCost,
        if (transportMode != null && transportMode!.isNotEmpty)
          'transportMode': transportMode,
        if (clientRequestId != null && clientRequestId!.isNotEmpty)
          'clientRequestId': clientRequestId,
      };
}

class ReorderItineraryItemEntry {
  final String itemId;
  final int orderIndex;

  const ReorderItineraryItemEntry({
    required this.itemId,
    required this.orderIndex,
  });

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'orderIndex': orderIndex,
      };
}

class ReorderItineraryRequest {
  final int? dayNumber;
  final List<ReorderItineraryItemEntry> items;

  const ReorderItineraryRequest({
    this.dayNumber,
    required this.items,
  });

  Map<String, dynamic> toJson() => {
        if (dayNumber != null) 'dayNumber': dayNumber,
        'items': items.map((e) => e.toJson()).toList(),
      };
}

class ItineraryScheduleViolationModel {
  final String code;
  final String reasonCode;
  final int dayNumber;
  final int orderIndex;
  final int? conflictingOrderIndex;
  final String activity;
  final String? placeId;
  final String? placeName;
  final String? startTime;
  final String? endTime;
  final String? openingHours;
  final String message;

  const ItineraryScheduleViolationModel({
    required this.code,
    this.reasonCode = '',
    required this.dayNumber,
    required this.orderIndex,
    this.conflictingOrderIndex,
    required this.activity,
    this.placeId,
    this.placeName,
    this.startTime,
    this.endTime,
    this.openingHours,
    required this.message,
  });

  factory ItineraryScheduleViolationModel.fromJson(Map<String, dynamic> json) {
    return ItineraryScheduleViolationModel(
      code: json['code'] as String? ?? 'SCHEDULE_VIOLATION',
      reasonCode: (json['reasonCode'] as String?) ??
          (json['reason_code'] as String?) ??
          '',
      dayNumber:
          (json['dayNumber'] as int?) ?? (json['day_number'] as int?) ?? 1,
      orderIndex:
          (json['orderIndex'] as int?) ?? (json['order_index'] as int?) ?? 1,
      conflictingOrderIndex: (json['conflictingOrderIndex'] as int?) ??
          (json['conflicting_order_index'] as int?),
      activity: json['activity'] as String? ?? '',
      placeId: (json['placeId'] as String?) ?? (json['place_id'] as String?),
      placeName:
          (json['placeName'] as String?) ?? (json['place_name'] as String?),
      startTime:
          (json['startTime'] as String?) ?? (json['start_time'] as String?),
      endTime: (json['endTime'] as String?) ?? (json['end_time'] as String?),
      openingHours: (json['openingHours'] as String?) ??
          (json['opening_hours'] as String?),
      message: json['message'] as String? ?? 'Vi phạm ràng buộc lịch trình',
    );
  }
}

class AiPlanItemModel {
  final int orderIndex;
  final String? startTime;
  final String? endTime;
  final String activity;
  final String? placeId;
  final String? placeName;
  final String? notes;
  final int? estimatedCost;
  final String? costStatus;
  final String? costBadgeVi;
  final bool isVerifiedFree;
  final bool costSourceVerified;
  final String? verifiedSourceUrl;
  final String? transportMode;
  final String openingHoursStatus;
  final List<ItineraryScheduleViolationModel> violations;

  const AiPlanItemModel({
    required this.orderIndex,
    this.startTime,
    this.endTime,
    required this.activity,
    this.placeId,
    this.placeName,
    this.notes,
    this.estimatedCost,
    this.costStatus,
    this.costBadgeVi,
    this.isVerifiedFree = false,
    this.costSourceVerified = false,
    this.verifiedSourceUrl,
    this.transportMode,
    this.openingHoursStatus = 'UNKNOWN',
    this.violations = const [],
  });

  bool get isCostKnown => estimatedCost != null;

  String get effectiveCostStatus =>
      costStatus ?? (estimatedCost != null ? 'KNOWN' : 'UNKNOWN');

  factory AiPlanItemModel.fromJson(Map<String, dynamic> json) {
    final rawViolations = json['violations'] as List<dynamic>? ?? const [];
    final parsedCost = (json['estimatedCost'] as num?)?.toInt();
    return AiPlanItemModel(
      orderIndex: json['orderIndex'] as int? ?? 1,
      startTime: json['startTime'] as String?,
      endTime: json['endTime'] as String?,
      activity: json['activity'] as String? ?? '',
      placeId: json['placeId'] as String?,
      placeName: json['placeName'] as String?,
      notes: json['notes'] as String?,
      estimatedCost: parsedCost,
      costStatus: json['costStatus'] as String? ??
          (parsedCost != null ? 'KNOWN' : 'UNKNOWN'),
      costBadgeVi: json['costBadgeVi'] as String?,
      isVerifiedFree: json['isVerifiedFree'] as bool? ?? false,
      costSourceVerified: json['costSourceVerified'] as bool? ?? false,
      verifiedSourceUrl: (json['verifiedSourceUrl'] as String?) ??
          (json['verified_source_url'] as String?),
      transportMode: json['transportMode'] as String?,
      openingHoursStatus: json['openingHoursStatus'] as String? ?? 'UNKNOWN',
      violations: rawViolations
          .whereType<Map<String, dynamic>>()
          .map(ItineraryScheduleViolationModel.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toBulkItemJson() {
    final hasResolvedPlaceId = placeId != null && placeId!.trim().isNotEmpty;
    final effectiveNotes = hasResolvedPlaceId
        ? notes
        : (placeName != null
            ? (notes != null ? '$notes ($placeName)' : placeName)
            : notes);
    return {
      'orderIndex': orderIndex,
      'activity': activity,
      if (startTime != null && startTime!.isNotEmpty) 'startTime': startTime,
      if (endTime != null && endTime!.isNotEmpty) 'endTime': endTime,
      if (hasResolvedPlaceId) 'placeId': placeId!.trim(),
      if (effectiveNotes != null && effectiveNotes.isNotEmpty)
        'notes': effectiveNotes,
      'estimatedCost': estimatedCost,
      if (transportMode != null && transportMode!.isNotEmpty)
        'transportMode': transportMode,
    };
  }
}

class AiPlanDayModel {
  final int dayNumber;
  final String? date;
  final String title;
  final int dayCost;
  final int unknownCostItemCount;
  final List<AiPlanItemModel> items;

  const AiPlanDayModel({
    required this.dayNumber,
    this.date,
    required this.title,
    this.dayCost = 0,
    this.unknownCostItemCount = 0,
    this.items = const [],
  });

  int get effectiveUnknownCostCount => unknownCostItemCount > 0
      ? unknownCostItemCount
      : items.where((i) => i.estimatedCost == null).length;

  factory AiPlanDayModel.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List<dynamic>? ?? [];
    final parsedItems = rawItems
        .map((i) => AiPlanItemModel.fromJson(i as Map<String, dynamic>))
        .toList();
    return AiPlanDayModel(
      dayNumber: json['dayNumber'] as int? ?? 1,
      date: json['date'] as String?,
      title: json['title'] as String? ?? 'Ngày ${json['dayNumber'] ?? 1}',
      dayCost: json['dayCost'] as int? ?? 0,
      unknownCostItemCount: json['unknownCostItemCount'] as int? ??
          parsedItems.where((i) => i.estimatedCost == null).length,
      items: parsedItems,
    );
  }

  static final RegExp _isoCalendarDateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  String? get normalizedIsoDate {
    final raw = date?.trim();
    if (raw == null || raw.isEmpty || !_isoCalendarDateRe.hasMatch(raw)) {
      return null;
    }
    return DateTime.tryParse(raw) != null ? raw : null;
  }

  Map<String, dynamic> toBulkDayJson() {
    final validDate = normalizedIsoDate;
    return {
      'dayNumber': dayNumber,
      if (validDate != null) 'date': validDate,
      'title': title,
      'items': items.map((i) => i.toBulkItemJson()).toList(),
    };
  }
}

class BudgetAnalysisModel {
  final int? totalBudget;
  final int estimatedCost;
  final int? _knownCostTotal;
  final int unknownCostItemCount;
  final String? _costStatus;
  final bool? _hasSufficientBudgetBasis;
  final String currency;
  final bool isOverBudget;
  final int? variance;
  final String? summaryText;
  final CostProvenanceBreakdownModel? costProvenanceBreakdown;

  const BudgetAnalysisModel({
    this.totalBudget,
    this.estimatedCost = 0,
    int? knownCostTotal,
    this.unknownCostItemCount = 0,
    String? costStatus,
    bool? hasSufficientBudgetBasis,
    this.currency = 'VND',
    this.isOverBudget = false,
    this.variance,
    this.summaryText,
    this.costProvenanceBreakdown,
  })  : _knownCostTotal = knownCostTotal,
        _costStatus = costStatus,
        _hasSufficientBudgetBasis = hasSufficientBudgetBasis;

  int get knownCostTotal => _knownCostTotal ?? estimatedCost;

  String get costStatus =>
      _costStatus ??
      (unknownCostItemCount > 0 ? 'PARTIAL_UNKNOWN' : 'COMPLETE');

  bool get hasSufficientBudgetBasis =>
      _hasSufficientBudgetBasis ??
      (totalBudget != null && totalBudget! > 0 && unknownCostItemCount == 0);

  String? resolveSummaryLine({required int unknownCostCount}) {
    if (summaryText != null && summaryText!.trim().isNotEmpty) {
      return summaryText!.trim();
    }
    if (costProvenanceBreakdown != null) {
      return formatC4ProvenanceSummary(
        breakdown: costProvenanceBreakdown!,
        unknownCostCountOverride: unknownCostCount,
        totalBudget: totalBudget,
        isOverBudget: isOverBudget,
        knownCostTotal: knownCostTotal,
      );
    }
    if (unknownCostCount > 0) {
      return formatC4BudgetSummary(
        knownCostTotal: knownCostTotal,
        unknownCostCount: unknownCostCount,
        totalBudget: totalBudget,
        isOverBudget: isOverBudget,
      );
    }
    return null;
  }

  factory BudgetAnalysisModel.fromJson(Map<String, dynamic> json) {
    final totalBudget = (json['totalBudget'] as num?)?.toInt();
    final estimated = (json['estimatedCost'] as num?)?.toInt() ?? 0;
    final known = (json['knownCostTotal'] as num?)?.toInt() ?? estimated;
    final unknownCount = (json['unknownCostItemCount'] as num?)?.toInt() ?? 0;
    final rawBreakdown =
        json['costProvenanceBreakdown'] as Map<String, dynamic>?;
    return BudgetAnalysisModel(
      totalBudget: totalBudget,
      estimatedCost: estimated,
      knownCostTotal: known,
      unknownCostItemCount: unknownCount,
      costStatus: json['costStatus'] as String?,
      hasSufficientBudgetBasis: json['hasSufficientBudgetBasis'] as bool?,
      currency: json['currency'] as String? ?? 'VND',
      isOverBudget: json['isOverBudget'] as bool? ?? false,
      variance: (json['variance'] as num?)?.toInt(),
      summaryText: json['summaryText'] as String?,
      costProvenanceBreakdown: rawBreakdown != null
          ? CostProvenanceBreakdownModel.fromJson(rawBreakdown)
          : null,
    );
  }
}

class PreservedPlanContextModel {
  final int? partySize;
  final String? partyDescription;
  final String? timeWindowStart;
  final String? timeWindowEnd;
  final int? totalBudget;
  final List<String> interests;
  final String? contextPlaceId;
  final String? contextPlaceName;

  const PreservedPlanContextModel({
    this.partySize,
    this.partyDescription,
    this.timeWindowStart,
    this.timeWindowEnd,
    this.totalBudget,
    this.interests = const [],
    this.contextPlaceId,
    this.contextPlaceName,
  });

  bool get hasAnyCondition =>
      (partyDescription != null && partyDescription!.trim().isNotEmpty) ||
      (timeWindowStart != null && timeWindowEnd != null) ||
      totalBudget != null ||
      interests.isNotEmpty;

  factory PreservedPlanContextModel.fromJson(Map<String, dynamic> json) {
    final rawInterests = json['interests'] as List<dynamic>? ?? const [];
    return PreservedPlanContextModel(
      partySize: (json['partySize'] as num?)?.toInt(),
      partyDescription: (json['partyDescription'] as String?)?.trim(),
      timeWindowStart: (json['timeWindowStart'] as String?)?.trim(),
      timeWindowEnd: (json['timeWindowEnd'] as String?)?.trim(),
      totalBudget: (json['totalBudget'] as num?)?.toInt(),
      interests: rawInterests.map((e) => e.toString()).toList(),
      contextPlaceId: (json['contextPlaceId'] as String?)?.trim(),
      contextPlaceName: (json['contextPlaceName'] as String?)?.trim(),
    );
  }
}

class AiPlanPreviewModel {
  final String? requestId;
  final String tripId;
  final String destination;
  final int totalDays;
  final String? dayCountSource;
  final bool isDefaultDayCount;
  final String? dayCountNoticeVi;
  final String overview;
  final String bestTimeToVisit;
  final List<String> generalTips;
  final PreservedPlanContextModel? preservedContext;
  final BudgetAnalysisModel budgetAnalysis;
  final List<ItineraryScheduleViolationModel> scheduleViolations;
  final bool? _hasScheduleViolations;
  final bool? _canApply;
  final List<AiPlanDayModel> days;

  const AiPlanPreviewModel({
    this.requestId,
    required this.tripId,
    required this.destination,
    required this.totalDays,
    this.dayCountSource,
    this.isDefaultDayCount = false,
    this.dayCountNoticeVi,
    required this.overview,
    required this.bestTimeToVisit,
    this.generalTips = const [],
    this.preservedContext,
    required this.budgetAnalysis,
    this.scheduleViolations = const [],
    bool? hasScheduleViolations,
    bool? canApply,
    this.days = const [],
  })  : _hasScheduleViolations = hasScheduleViolations,
        _canApply = canApply;

  bool get hasScheduleViolations =>
      _hasScheduleViolations ??
      (scheduleViolations.isNotEmpty ||
          days.any((d) => d.items.any((i) => i.violations.isNotEmpty)));

  bool get canApply => _canApply ?? !hasScheduleViolations;

  factory AiPlanPreviewModel.fromJson(Map<String, dynamic> json) {
    final rawTips = json['generalTips'] as List<dynamic>? ?? [];
    final rawDays = json['days'] as List<dynamic>? ?? [];
    final rawViolations = json['scheduleViolations'] as List<dynamic>? ?? [];
    final rawPreserved = json['preservedContext'];
    final parsedDays = rawDays
        .map((d) => AiPlanDayModel.fromJson(d as Map<String, dynamic>))
        .toList();
    final totalDaysVal =
        (json['totalDays'] as int?) ?? (parsedDays.isNotEmpty ? parsedDays.length : 1);

    return AiPlanPreviewModel(
      requestId: (json['requestId'] as String?)?.trim(),
      tripId: json['tripId'] as String? ?? '',
      destination: json['destination'] as String? ?? '',
      totalDays: totalDaysVal,
      dayCountSource: (json['dayCountSource'] as String?)?.trim(),
      isDefaultDayCount: json['isDefaultDayCount'] as bool? ?? false,
      dayCountNoticeVi: (json['dayCountNoticeVi'] as String?)?.trim(),
      overview: json['overview'] as String? ?? '',
      bestTimeToVisit: json['bestTimeToVisit'] as String? ?? '',
      generalTips: rawTips.map((t) => t.toString()).toList(),
      preservedContext: rawPreserved is Map<String, dynamic>
          ? PreservedPlanContextModel.fromJson(rawPreserved)
          : null,
      budgetAnalysis: json['budgetAnalysis'] != null
          ? BudgetAnalysisModel.fromJson(
              json['budgetAnalysis'] as Map<String, dynamic>)
          : const BudgetAnalysisModel(),
      scheduleViolations: rawViolations
          .whereType<Map<String, dynamic>>()
          .map(ItineraryScheduleViolationModel.fromJson)
          .toList(),
      hasScheduleViolations: json['hasScheduleViolations'] as bool?,
      canApply: json['canApply'] as bool?,
      days: parsedDays,
    );
  }

  AiPlanPreviewModel withDayLimit(int dayLimit) {
    final safeLimit = dayLimit.clamp(1, days.isEmpty ? 1 : days.length);
    if (safeLimit >= days.length) return this;
    final slicedDays = days.take(safeLimit).toList();
    return AiPlanPreviewModel(
      tripId: tripId,
      destination: destination,
      totalDays: slicedDays.length,
      dayCountSource: dayCountSource,
      isDefaultDayCount: isDefaultDayCount,
      dayCountNoticeVi: dayCountNoticeVi,
      overview: overview,
      bestTimeToVisit: bestTimeToVisit,
      generalTips: generalTips,
      preservedContext: preservedContext,
      budgetAnalysis: budgetAnalysis,
      scheduleViolations: scheduleViolations
          .where((v) => v.dayNumber <= safeLimit)
          .toList(),
      days: slicedDays,
    );
  }

  BulkSaveItineraryRequest toBulkSaveRequest({
    bool replaceExisting = true,
    String? clientRequestId,
  }) {
    final resolvedBudget =
        preservedContext?.totalBudget ?? budgetAnalysis.totalBudget;
    return BulkSaveItineraryRequest(
      replaceExisting: replaceExisting,
      clientRequestId: clientRequestId,
      totalBudget: resolvedBudget,
      days: days.map((d) => d.toBulkDayJson()).toList(),
    );
  }
}

class BulkSaveItineraryRequest {
  final bool replaceExisting;
  final String? clientRequestId;
  final int? totalBudget;
  final List<Map<String, dynamic>> days;

  const BulkSaveItineraryRequest({
    this.replaceExisting = true,
    this.clientRequestId,
    this.totalBudget,
    required this.days,
  });

  Map<String, dynamic> toJson() => {
        'replaceExisting': replaceExisting,
        if (clientRequestId != null && clientRequestId!.trim().isNotEmpty)
          'clientRequestId': clientRequestId!.trim(),
        if (totalBudget != null && totalBudget! >= 0) 'totalBudget': totalBudget,
        'days': days,
      };
}
