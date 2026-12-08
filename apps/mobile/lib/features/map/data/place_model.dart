import '../../../core/utils/osm_opening_hours_vi.dart';

/// Place model for map display — reuses backend Place schema fields.
class PlaceModel {
  final String id;
  final String name;
  final String? nameEn;
  final String? description;
  final String? address;
  final double? latitude;
  final double? longitude;

  /// null = no rating available (never shown as 0 or a default).
  final double? rating;
  final int reviewCount;
  final String? coverImage;
  final List<String> images;
  final String? categoryName;
  final String? categoryIcon;
  final String? categoryColor;
  final String? destinationId;
  final String? destinationName;
  final bool isVerified;
  final int provenanceCount;
  final double? distanceKm;

  // Place Detail (TASK 08) & Wave C Enrichment — null/empty when unavailable.
  final String? openingHours;
  final String? website;
  final String? phone;
  final PlaceSourceInfo? source;
  final PlaceEnrichmentMeta? enrichmentMeta;
  final PlaceOperationalProvenance? operationalProvenance;
  final List<PlaceReviewModel> reviews;

  const PlaceModel({
    required this.id,
    required this.name,
    this.nameEn,
    this.description,
    this.address,
    this.latitude,
    this.longitude,
    this.rating,
    this.reviewCount = 0,
    this.coverImage,
    this.images = const [],
    this.categoryName,
    this.categoryIcon,
    this.categoryColor,
    this.destinationId,
    this.destinationName,
    this.isVerified = false,
    this.provenanceCount = 0,
    this.distanceKm,
    this.openingHours,
    this.website,
    this.phone,
    this.source,
    this.enrichmentMeta,
    this.operationalProvenance,
    this.reviews = const [],
  });

  /// Parse from GET /places response item (Prisma-formatted with relations).
  factory PlaceModel.fromJson(Map<String, dynamic> json) {
    final category = json['category'] as Map<String, dynamic>?;
    final destination = json['destination'] as Map<String, dynamic>?;
    final rawImages = json['images'];
    final parsedImages = rawImages is List
        ? rawImages
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final rawReviews = json['reviews'];
    final parsedReviews = rawReviews is List
        ? rawReviews
            .whereType<Map<String, dynamic>>()
            .map(PlaceReviewModel.fromJson)
            .toList()
        : const <PlaceReviewModel>[];
    final effectiveReviewCount = (json['reviewCount'] as num?)?.toInt() ??
        (json['_count'] != null
            ? ((json['_count'] as Map)['reviews'] as num?)?.toInt() ?? 0
            : parsedReviews.length);
    final rawCover = _nonBlank(json['coverImage'] ?? json['cover_image']);
    final effectiveCover =
        rawCover ?? (parsedImages.isNotEmpty ? parsedImages.first : null);

    return PlaceModel(
      id: json['id'] as String,
      name: json['name'] as String,
      nameEn: json['nameEn'] as String?,
      description: _nonBlank(json['description']),
      address: json['address'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      rating: (json['rating'] as num?)?.toDouble(),
      reviewCount: effectiveReviewCount,
      coverImage: effectiveCover,
      images: parsedImages,
      categoryName:
          category?['name'] as String? ?? json['categoryName'] as String?,
      categoryIcon: category?['icon'] as String?,
      categoryColor: category?['color'] as String?,
      destinationId:
          destination?['id'] as String? ?? json['destinationId'] as String?,
      destinationName:
          destination?['name'] as String? ?? json['destinationName'] as String?,
      isVerified: json['isVerified'] as bool? ?? false,
      provenanceCount: (json['provenanceCount'] as num?)?.toInt() ?? 0,
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      openingHours: _nonBlank(json['openingHours']),
      website: _nonBlank(json['website']),
      phone: _nonBlank(json['phone']),
      source: json['source'] is Map<String, dynamic>
          ? PlaceSourceInfo.fromJson(json['source'] as Map<String, dynamic>)
          : null,
      enrichmentMeta: json['enrichmentMeta'] is Map<String, dynamic>
          ? PlaceEnrichmentMeta.fromJson(
              json['enrichmentMeta'] as Map<String, dynamic>)
          : null,
      operationalProvenance:
          json['operationalProvenance'] is Map<String, dynamic>
              ? PlaceOperationalProvenance.fromJson(
                  json['operationalProvenance'] as Map<String, dynamic>)
              : null,
      reviews: parsedReviews,
    );
  }

  static String? _nonBlank(dynamic v) {
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  bool get hasCoordinates => latitude != null && longitude != null;

  /// True when at least one verified HTTP(S) photo URL is attached.
  bool get hasVerifiedPhoto =>
      (coverImage != null && coverImage!.startsWith('http')) ||
      images.any((u) => u.startsWith('http'));

  /// True when operational provenance carries an official verified or route-shared ticket price.
  bool get hasVerifiedPrice =>
      operationalProvenance?.ticketPriceStatus == 'verified' ||
      operationalProvenance?.ticketPriceStatus == 'route_shared';

  /// True when either openingHours or operationalProvenance.openingHoursSummary is present.
  bool get hasKnownOpeningHours =>
      (openingHours != null && openingHours!.trim().isNotEmpty) ||
      (operationalProvenance?.openingHoursSummary != null &&
          operationalProvenance!.openingHoursSummary!.trim().isNotEmpty);

  /// True when two sources report conflicting closing/opening times (e.g. Bánh Xèo Bà Dưỡng:
  /// Visit Da Nang 21:00 vs OpenStreetMap 21:30), detectable on both list and detail payloads.
  bool get hasDualHoursConflict {
    final prov = operationalProvenance;
    if (prov != null) {
      if (prov.missingOrUnverifiedFields
          .any((f) => f.field.toLowerCase().contains('conflict'))) {
        return true;
      }
      final note = (prov.openingHoursNote ?? '').toLowerCase();
      if (note.contains('hai nguồn') || note.contains('khác nhau')) {
        return true;
      }
      final summary = prov.openingHoursSummary ?? '';
      if (summary.contains('·') &&
          summary.contains('(') &&
          RegExp(r'\d{1,2}:\d{2}').allMatches(summary).length >= 4) {
        return true;
      }
      return false;
    }
    final rawHours = openingHours ?? '';
    return rawHours.contains('·') &&
        rawHours.contains('(') &&
        RegExp(r'\d{1,2}:\d{2}').allMatches(rawHours).length >= 4;
  }

  /// Explicit badge label on list & detail cards explaining what "verified" covers.
  String get listVerificationBadgeLabel {
    if (!isVerified) return '';
    if (hasVerifiedPrice) return 'Đã xác minh vị trí & giá';
    return 'Đã xác minh vị trí';
  }

  /// Primary verified photo URL when present.
  String? get primaryVerifiedPhotoUrl {
    if (coverImage != null && coverImage!.startsWith('http')) {
      return coverImage!;
    }
    for (final img in images) {
      if (img.startsWith('http')) return img;
    }
    return null;
  }

  /// Photo URL eligible for map pins: strictly requires explicit governed
  /// license metadata (`enrichmentMeta.imageAttributions[].license` or
  /// `enrichmentMeta.firstImageLicense`). Falls back to `null` (category icon)
  /// whenever photo or license rights are absent.
  String? get licensedPinPhotoUrl {
    final meta = enrichmentMeta;
    if (meta == null) return null;
    for (final attr in meta.imageAttributions) {
      final lic = attr.license?.trim() ?? '';
      final url = attr.url.trim();
      if (lic.isNotEmpty && url.startsWith('http')) {
        return url;
      }
      final full = attr.fullUrl?.trim() ?? '';
      if (lic.isNotEmpty && full.startsWith('http')) {
        return full;
      }
    }
    final firstLic = meta.firstImageLicense?.trim() ?? '';
    final primary = primaryVerifiedPhotoUrl;
    if (firstLic.isNotEmpty && primary != null) {
      return primary;
    }
    return null;
  }

  /// Concise attribution string (artist + license) for verified Commons/curated photos.
  String? get imageAttributionLine {
    if (!hasVerifiedPhoto) return null;
    final meta = enrichmentMeta;
    if (meta == null) return null;
    final artist = cleanAttributionAuthorName(meta.firstImageArtist);
    final license = meta.firstImageLicense?.trim();
    if ((artist == null || artist.isEmpty) &&
        (license == null || license.isEmpty)) {
      return null;
    }
    final parts = <String>[
      if (artist != null && artist.isNotEmpty) 'Ảnh: $artist' else 'Ảnh xác minh',
      if (license != null && license.isNotEmpty) license,
    ];
    return parts.join(' · ');
  }

  PlaceModel copyWith({
    double? distanceKm,
    bool clearDistanceKm = false,
  }) {
    return PlaceModel(
      id: id,
      name: name,
      nameEn: nameEn,
      description: description,
      address: address,
      latitude: latitude,
      longitude: longitude,
      rating: rating,
      reviewCount: reviewCount,
      coverImage: coverImage,
      images: images,
      categoryName: categoryName,
      categoryIcon: categoryIcon,
      categoryColor: categoryColor,
      destinationId: destinationId,
      destinationName: destinationName,
      isVerified: isVerified,
      provenanceCount: provenanceCount,
      distanceKm: clearDistanceKm ? null : (distanceKm ?? this.distanceKm),
      openingHours: openingHours,
      website: website,
      phone: phone,
      source: source,
      enrichmentMeta: enrichmentMeta,
      operationalProvenance: operationalProvenance,
      reviews: reviews,
    );
  }

  /// Concise decision-time notice for dual/conflicting closing hours on list & preview cards.
  String? get dualHoursDecisionNotice {
    if (!hasDualHoursConflict) return null;
    final raw =
        operationalProvenance?.openingHoursSummary ?? openingHours ?? '';
    final times = RegExp(r'\b\d{1,2}:\d{2}\b')
        .allMatches(raw)
        .map((m) => m.group(0)!)
        .toList();
    if (times.length >= 4 && times[1] != times[3]) {
      return 'Lưu ý giờ: 2 nguồn ghi đóng cửa ${times[1]} hoặc ${times[3]} · Nên ghé sớm / hỏi trước';
    }
    return 'Lưu ý giờ: Hai nguồn ghi giờ đóng cửa khác nhau · Nên xác nhận trước khi ghé muộn';
  }

  /// Exact text shown when the API has no factual (OSM-backed) address.
  static const addressUnavailableText = 'Chưa có thông tin địa chỉ.';

  /// True only when the API returned a real, non-blank address.
  bool get hasAddress => address != null && address!.trim().isNotEmpty;

  /// Address exactly as served by the API, or the honest unavailable text.
  /// Never composed from name/destination — shared by preview sheet and detail screen.
  String get addressDisplay =>
      hasAddress ? address!.trim() : addressUnavailableText;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (nameEn != null) 'nameEn': nameEn,
        if (description != null) 'description': description,
        if (address != null) 'address': address,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (rating != null) 'rating': rating,
        'reviewCount': reviewCount,
        if (coverImage != null) 'coverImage': coverImage,
        if (images.isNotEmpty) 'images': images,
        if (categoryName != null ||
            categoryIcon != null ||
            categoryColor != null)
          'category': {
            if (categoryName != null) 'name': categoryName,
            if (categoryIcon != null) 'icon': categoryIcon,
            if (categoryColor != null) 'color': categoryColor,
          },
        if (destinationId != null || destinationName != null)
          'destination': {
            if (destinationId != null) 'id': destinationId,
            if (destinationName != null) 'name': destinationName,
          },
        'isVerified': isVerified,
        'provenanceCount': provenanceCount,
        if (distanceKm != null) 'distanceKm': distanceKm,
        if (openingHours != null) 'openingHours': openingHours,
        if (website != null) 'website': website,
        if (phone != null) 'phone': phone,
        if (source != null) 'source': source!.toJson(),
        if (enrichmentMeta != null) 'enrichmentMeta': enrichmentMeta!.toJson(),
        if (operationalProvenance != null)
          'operationalProvenance': operationalProvenance!.toJson(),
        if (reviews.isNotEmpty)
          'reviews': reviews.map((r) => r.toJson()).toList(),
      };
}

/// Provenance of a place (OpenStreetMap). Only present for verified places.
class PlaceSourceInfo {
  final String name;
  final String sourceId;
  final String canonicalUrl;
  final String? license;
  final String? attribution;

  const PlaceSourceInfo({
    required this.name,
    required this.sourceId,
    required this.canonicalUrl,
    this.license,
    this.attribution,
  });

  factory PlaceSourceInfo.fromJson(Map<String, dynamic> json) {
    return PlaceSourceInfo(
      name: json['name'] as String? ?? 'OpenStreetMap',
      sourceId: json['sourceId'] as String? ?? '',
      canonicalUrl: json['canonicalUrl'] as String? ?? '',
      license: json['license'] as String?,
      attribution: json['attribution'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'sourceId': sourceId,
        'canonicalUrl': canonicalUrl,
        if (license != null) 'license': license,
        if (attribution != null) 'attribution': attribution,
      };
}

class PlaceImageAttribution {
  final String url;
  final String? fullUrl;
  final String? commonsPageUrl;
  final String? license;
  final String? artist;
  final String? title;

  const PlaceImageAttribution({
    required this.url,
    this.fullUrl,
    this.commonsPageUrl,
    this.license,
    this.artist,
    this.title,
  });

  factory PlaceImageAttribution.fromJson(Map<String, dynamic> json) {
    return PlaceImageAttribution(
      url: (json['url'] as String?)?.trim() ?? '',
      fullUrl: PlaceModel._nonBlank(json['fullUrl']),
      commonsPageUrl: PlaceModel._nonBlank(json['commonsPageUrl']),
      license: PlaceModel._nonBlank(json['license']),
      artist: PlaceModel._nonBlank(json['artist']),
      title: PlaceModel._nonBlank(json['title']),
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        if (fullUrl != null) 'fullUrl': fullUrl,
        if (commonsPageUrl != null) 'commonsPageUrl': commonsPageUrl,
        if (license != null) 'license': license,
        if (artist != null) 'artist': artist,
        if (title != null) 'title': title,
      };
}

/// Optional license & attribution metadata for curated Wikimedia/Wikipedia enrichment.
class PlaceEnrichmentMeta {
  final String? descriptionSourceUrl;
  final String? descriptionLicense;
  final String? firstImageLicense;
  final String? firstImageArtist;
  final List<PlaceImageAttribution> imageAttributions;

  const PlaceEnrichmentMeta({
    this.descriptionSourceUrl,
    this.descriptionLicense,
    this.firstImageLicense,
    this.firstImageArtist,
    this.imageAttributions = const [],
  });

  factory PlaceEnrichmentMeta.fromJson(Map<String, dynamic> json) {
    final attrs = json['imageAttributions'];
    final parsedAttrs = attrs is List
        ? attrs
            .whereType<Map>()
            .map((m) =>
                PlaceImageAttribution.fromJson(Map<String, dynamic>.from(m)))
            .where((a) => a.url.isNotEmpty)
            .toList()
        : const <PlaceImageAttribution>[];
    final firstAttr = parsedAttrs.isNotEmpty
        ? parsedAttrs.first
        : (attrs is List && attrs.isNotEmpty && attrs.first is Map
            ? PlaceImageAttribution.fromJson(
                Map<String, dynamic>.from(attrs.first as Map))
            : null);
    return PlaceEnrichmentMeta(
      descriptionSourceUrl: json['descriptionSourceUrl'] as String?,
      descriptionLicense: json['descriptionLicense'] as String?,
      firstImageLicense:
          firstAttr?.license ?? PlaceModel._nonBlank(json['firstImageLicense']),
      firstImageArtist:
          firstAttr?.artist ?? PlaceModel._nonBlank(json['firstImageArtist']),
      imageAttributions: parsedAttrs,
    );
  }

  Map<String, dynamic> toJson() => {
        if (descriptionSourceUrl != null)
          'descriptionSourceUrl': descriptionSourceUrl,
        if (descriptionLicense != null)
          'descriptionLicense': descriptionLicense,
        if (imageAttributions.isNotEmpty)
          'imageAttributions':
              imageAttributions.map((a) => a.toJson()).toList()
        else if (firstImageLicense != null || firstImageArtist != null)
          'imageAttributions': [
            {
              if (firstImageLicense != null) 'license': firstImageLicense,
              if (firstImageArtist != null) 'artist': firstImageArtist,
            },
          ],
      };
}

/// Verified traveler review parsed from public `GET /places/:id` or `/reviews`.
class PlaceReviewModel {
  final String id;
  final double rating;
  final String content;
  final String authorName;
  final DateTime? createdAt;
  final bool trusted;
  final String? userId;

  const PlaceReviewModel({
    required this.id,
    required this.rating,
    required this.content,
    required this.authorName,
    this.createdAt,
    this.trusted = true,
    this.userId,
  });

  /// True when the review has passed trust/publication checks.
  bool get isPublished => trusted;

  factory PlaceReviewModel.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>?;
    final profile = user?['profile'] as Map<String, dynamic>?;
    final rawName = (profile?['displayName'] as String?)?.trim();
    return PlaceReviewModel(
      id: json['id'] as String? ?? '',
      rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      content: json['content'] as String? ?? '',
      authorName:
          (rawName != null && rawName.isNotEmpty) ? rawName : 'Du khách GoMate',
      createdAt: json['createdAt'] is String
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      trusted: json['trusted'] as bool? ?? true,
      userId: (json['userId'] as String?) ?? (user?['id'] as String?),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'rating': rating,
        'content': content,
        'trusted': trusted,
        if (userId != null) 'userId': userId,
        'user': {
          if (userId != null) 'id': userId,
          'profile': {
            'displayName': authorName,
          },
        },
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };
}

class PlaceMissingFieldItem {
  final String field;
  final String label;
  final String status;
  final String reason;

  const PlaceMissingFieldItem({
    required this.field,
    required this.label,
    required this.status,
    required this.reason,
  });

  factory PlaceMissingFieldItem.fromJson(Map<String, dynamic> json) {
    return PlaceMissingFieldItem(
      field: json['field'] as String? ?? '',
      label: json['label'] as String? ?? '',
      status: json['status'] as String? ?? 'chưa xác minh',
      reason: json['reason'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'field': field,
        'label': label,
        'status': status,
        'reason': reason,
      };
}

class PlaceOperationalProvenance {
  final String checkedDate;
  final String checkedDateDisplay;
  final String primarySourceName;
  final String primarySourceUrl;
  final List<String> corroboratingUrls;
  final String ticketPriceStatus;
  final String? ticketPriceSummary;
  final String? ticketTiers;
  final String openingHoursStatus;
  final String? openingHoursSummary;
  final String? openingHoursNote;
  final List<PlaceMissingFieldItem> missingOrUnverifiedFields;

  const PlaceOperationalProvenance({
    required this.checkedDate,
    required this.checkedDateDisplay,
    required this.primarySourceName,
    required this.primarySourceUrl,
    this.corroboratingUrls = const [],
    this.ticketPriceStatus = 'unverified',
    this.ticketPriceSummary,
    this.ticketTiers,
    this.openingHoursStatus = 'unverified',
    this.openingHoursSummary,
    this.openingHoursNote,
    this.missingOrUnverifiedFields = const [],
  });

  factory PlaceOperationalProvenance.fromJson(Map<String, dynamic> json) {
    final rawCorroborating = json['corroboratingUrls'];
    final rawMissing = json['missingOrUnverifiedFields'];
    return PlaceOperationalProvenance(
      checkedDate: json['checkedDate'] as String? ?? '',
      checkedDateDisplay: json['checkedDateDisplay'] as String? ??
          (json['checkedDate'] as String? ?? ''),
      primarySourceName: json['primarySourceName'] as String? ?? '',
      primarySourceUrl: json['primarySourceUrl'] as String? ?? '',
      corroboratingUrls: rawCorroborating is List
          ? rawCorroborating.map((e) => e.toString()).toList()
          : const [],
      ticketPriceStatus: json['ticketPriceStatus'] as String? ?? 'unverified',
      ticketPriceSummary: PlaceModel._nonBlank(json['ticketPriceSummary']),
      ticketTiers: PlaceModel._nonBlank(json['ticketTiers']),
      openingHoursStatus: json['openingHoursStatus'] as String? ?? 'unverified',
      openingHoursSummary: PlaceModel._nonBlank(json['openingHoursSummary']),
      openingHoursNote: PlaceModel._nonBlank(json['openingHoursNote']),
      missingOrUnverifiedFields: rawMissing is List
          ? rawMissing
              .whereType<Map<String, dynamic>>()
              .map(PlaceMissingFieldItem.fromJson)
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'checkedDate': checkedDate,
        'checkedDateDisplay': checkedDateDisplay,
        'primarySourceName': primarySourceName,
        'primarySourceUrl': primarySourceUrl,
        'corroboratingUrls': corroboratingUrls,
        'ticketPriceStatus': ticketPriceStatus,
        if (ticketPriceSummary != null)
          'ticketPriceSummary': ticketPriceSummary,
        if (ticketTiers != null) 'ticketTiers': ticketTiers,
        'openingHoursStatus': openingHoursStatus,
        if (openingHoursSummary != null)
          'openingHoursSummary': openingHoursSummary,
        if (openingHoursNote != null) 'openingHoursNote': openingHoursNote,
        'missingOrUnverifiedFields':
            missingOrUnverifiedFields.map((e) => e.toJson()).toList(),
      };
}
