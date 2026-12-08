const int kMaxPersonalSafetyContacts = 3;

enum MetadataEvidenceState {
  verified,
  unknown;

  static MetadataEvidenceState fromString(String? value) {
    if (value?.toUpperCase() == 'VERIFIED') {
      return MetadataEvidenceState.verified;
    }
    return MetadataEvidenceState.unknown;
  }
}

enum ChargeStatus {
  verifiedFree,
  verifiedCharged,
  unknown;

  static ChargeStatus fromString(String? value) {
    switch (value?.toUpperCase()) {
      case 'VERIFIED_FREE':
        return ChargeStatus.verifiedFree;
      case 'VERIFIED_CHARGED':
        return ChargeStatus.verifiedCharged;
      default:
        return ChargeStatus.unknown;
    }
  }
}

enum EmergencyCategory {
  emergencyNational,
  protectionSocial,
  touristSupport;

  static EmergencyCategory fromString(String? value) {
    switch (value) {
      case 'emergency_national':
        return EmergencyCategory.emergencyNational;
      case 'protection_social':
        return EmergencyCategory.protectionSocial;
      case 'tourist_support':
      default:
        return EmergencyCategory.touristSupport;
    }
  }

  String get apiValue {
    switch (this) {
      case EmergencyCategory.emergencyNational:
        return 'emergency_national';
      case EmergencyCategory.protectionSocial:
        return 'protection_social';
      case EmergencyCategory.touristSupport:
        return 'tourist_support';
    }
  }
}

enum SafetyNetworkSendStatus {
  sandboxSimulated,
  sentOnline,
  notSentOffline,
  localOnly,
  dialerOpened,
  dialerFailed;

  static SafetyNetworkSendStatus fromString(String? value) {
    return SafetyNetworkSendStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SafetyNetworkSendStatus.localOnly,
    );
  }
}

class EmergencyDirectoryEntry {
  final String id;
  final String countryCode;
  final String? regionCode;
  final EmergencyCategory category;
  final String displayName;
  final String phoneNumber;
  final String displayNumber;
  final String governingAuthority;
  final String? operatingHours;
  final MetadataEvidenceState hoursStatus;
  final ChargeStatus chargeStatus;
  final String? description;
  final String? coordinationNote;
  final String? physicalAddress;
  final String? secondaryAddress;
  final String? legacyHotline;
  final MetadataEvidenceState legacyStatus;
  final String? secondaryPhone;
  final ChargeStatus secondaryChargeStatus;
  final String? dialNote;
  final String? neutralBadge;
  final String sourceName;
  final String sourceUrl;
  final String verifiedAt;

  const EmergencyDirectoryEntry({
    required this.id,
    required this.countryCode,
    this.regionCode,
    required this.category,
    required this.displayName,
    required this.phoneNumber,
    required this.displayNumber,
    required this.governingAuthority,
    this.operatingHours,
    required this.hoursStatus,
    required this.chargeStatus,
    this.description,
    this.coordinationNote,
    this.physicalAddress,
    this.secondaryAddress,
    this.legacyHotline,
    this.legacyStatus = MetadataEvidenceState.unknown,
    this.secondaryPhone,
    this.secondaryChargeStatus = ChargeStatus.unknown,
    this.dialNote,
    this.neutralBadge,
    required this.sourceName,
    required this.sourceUrl,
    required this.verifiedAt,
  });

  bool get isVerified24x7 =>
      hoursStatus == MetadataEvidenceState.verified &&
      (operatingHours?.trim().isNotEmpty ?? false);

  bool get isVerifiedFree => chargeStatus == ChargeStatus.verifiedFree;

  bool get hasUnknownMetadata =>
      hoursStatus == MetadataEvidenceState.unknown ||
      chargeStatus == ChargeStatus.unknown;

  factory EmergencyDirectoryEntry.fromJson(Map<String, dynamic> json) {
    final phone = (json['phoneNumber'] as String? ?? '').trim();
    final displayNum = (json['displayNumber'] as String?)?.trim();
    return EmergencyDirectoryEntry(
      id: (json['id'] as String? ?? phone).trim(),
      countryCode: (json['countryCode'] as String? ?? 'VN').trim(),
      regionCode: (json['regionCode'] as String?)?.trim(),
      category: EmergencyCategory.fromString(json['category'] as String?),
      displayName: (json['displayName'] as String? ?? '').trim(),
      phoneNumber: phone,
      displayNumber: (displayNum != null && displayNum.isNotEmpty)
          ? displayNum
          : phone,
      governingAuthority:
          (json['governingAuthority'] as String? ?? '').trim(),
      operatingHours: (json['operatingHours'] as String?)?.trim(),
      hoursStatus:
          MetadataEvidenceState.fromString(json['hoursStatus'] as String?),
      chargeStatus: ChargeStatus.fromString(json['chargeStatus'] as String?),
      description: (json['description'] as String?)?.trim(),
      coordinationNote: (json['coordinationNote'] as String?)?.trim(),
      physicalAddress: (json['physicalAddress'] as String?)?.trim(),
      secondaryAddress: (json['secondaryAddress'] as String?)?.trim(),
      legacyHotline: (json['legacyHotline'] as String?)?.trim(),
      legacyStatus:
          MetadataEvidenceState.fromString(json['legacyStatus'] as String?),
      secondaryPhone: (json['secondaryPhone'] as String?)?.trim(),
      secondaryChargeStatus:
          ChargeStatus.fromString(json['secondaryChargeStatus'] as String?),
      dialNote: (json['dialNote'] as String?)?.trim(),
      neutralBadge: (json['neutralBadge'] as String?)?.trim(),
      sourceName: (json['sourceName'] as String? ?? '').trim(),
      sourceUrl: (json['sourceUrl'] as String? ?? '').trim(),
      verifiedAt: (json['verifiedAt'] as String? ?? '').trim(),
    );
  }
}

class EmergencyDirectoryBundle {
  final int schemaVersion;
  final String snapshotDate;
  final String disclaimer;
  final String offlineTelecomNotice;
  final String transitionRoadmapNote;
  final List<EmergencyDirectoryEntry> entries;

  const EmergencyDirectoryBundle({
    required this.schemaVersion,
    required this.snapshotDate,
    required this.disclaimer,
    required this.offlineTelecomNotice,
    required this.transitionRoadmapNote,
    required this.entries,
  });

  static const String defaultDisclaimer =
      'GoMate hỗ trợ bạn truy cập nhanh thông tin an toàn và danh bạ cứu nạn. '
      'GoMate không phải cơ quan điều phối cứu hộ. Trong tình huống khẩn cấp, '
      'vui lòng liên hệ ngay cơ quan chức năng hoặc người hỗ trợ tại địa phương.';

  static const String defaultOfflineTelecomNotice =
      'Cuộc gọi khẩn cấp sử dụng dịch vụ thoại của nhà mạng và không cần kết nối Internet. '
      'Khả năng gọi vẫn phụ thuộc vùng phủ sóng và dịch vụ viễn thông trên thiết bị.';

  factory EmergencyDirectoryBundle.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'];
    final parsedEntries = rawEntries is List
        ? rawEntries
            .whereType<Map>()
            .map(
              (item) => EmergencyDirectoryEntry.fromJson(
                Map<String, dynamic>.from(item),
              ),
            )
            .toList()
        : const <EmergencyDirectoryEntry>[];

    return EmergencyDirectoryBundle(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
      snapshotDate:
          (json['snapshotDate'] as String? ?? '2026-10-05').trim(),
      disclaimer:
          (json['disclaimer'] as String?)?.trim().isNotEmpty == true
              ? (json['disclaimer'] as String).trim()
              : defaultDisclaimer,
      offlineTelecomNotice:
          (json['offlineTelecomNotice'] as String?)?.trim().isNotEmpty == true
              ? (json['offlineTelecomNotice'] as String).trim()
              : defaultOfflineTelecomNotice,
      transitionRoadmapNote:
          (json['transitionRoadmapNote'] as String? ?? '').trim(),
      entries: parsedEntries.isEmpty
          ? EmergencyDirectoryBundle.fallback().entries
          : parsedEntries,
    );
  }

  factory EmergencyDirectoryBundle.fallback() {
    return const EmergencyDirectoryBundle(
      schemaVersion: 1,
      snapshotDate: '2026-10-05',
      disclaimer: defaultDisclaimer,
      offlineTelecomNotice: defaultOfflineTelecomNotice,
      transitionRoadmapNote:
          'Đề án tích hợp các đầu số khẩn cấp đang triển khai theo lộ trình đến 2027–2028; hiện toàn bộ đầu số quốc gia đều hoạt động song song.',
      entries: [
        EmergencyDirectoryEntry(
          id: 'vn-112',
          countryCode: 'VN',
          category: EmergencyCategory.emergencyNational,
          displayName: 'Cứu nạn & tình huống nguy cấp',
          phoneNumber: '112',
          displayNumber: '112',
          governingAuthority: 'Bộ Quốc phòng (chủ trì)',
          operatingHours: '24/7',
          hoursStatus: MetadataEvidenceState.verified,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Tiếp nhận sự cố, thiên tai, thảm họa, tình huống nguy cấp trên phạm vi toàn quốc.',
          coordinationNote:
              'Liên thông với các tổng đài khẩn cấp quốc gia theo quy định hiện hành.',
          sourceName:
              'NĐ 200/2025/NĐ-CP, QĐ 2023/QĐ-TTg, QĐ 2024/QĐ-TTg, TT 22/2014/TT-BTTTT',
          sourceUrl: 'https://bocongan.gov.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-113',
          countryCode: 'VN',
          category: EmergencyCategory.emergencyNational,
          displayName: 'Cảnh sát phản ứng nhanh',
          phoneNumber: '113',
          displayNumber: '113',
          governingAuthority: 'Bộ Công an',
          operatingHours: '24/7',
          hoursStatus: MetadataEvidenceState.verified,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Can thiệp an ninh trật tự, tội phạm, trộm cướp, bạo lực, tai nạn giao thông nghiêm trọng.',
          sourceName: 'TT 22/2014/TT-BTTTT · Cổng TTĐT Bộ Công an',
          sourceUrl: 'https://bocongan.gov.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-114',
          countryCode: 'VN',
          category: EmergencyCategory.emergencyNational,
          displayName: 'Cứu hộ, Cứu nạn & PCCC',
          phoneNumber: '114',
          displayNumber: '114',
          governingAuthority: 'Cục CS PCCC & CNCH — Bộ Công an',
          operatingHours: '24/7',
          hoursStatus: MetadataEvidenceState.verified,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Hỏa hoạn tại nơi lưu trú, tai nạn mắc kẹt, đuối nước, cứu nạn cứu hộ khẩn cấp.',
          sourceName: 'Luật PCCC, NĐ 136/2020/NĐ-CP, TT 22/2014/TT-BTTTT',
          sourceUrl: 'http://canhsatpccc.gov.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-115',
          countryCode: 'VN',
          category: EmergencyCategory.emergencyNational,
          displayName: 'Cấp cứu Y tế',
          phoneNumber: '115',
          displayNumber: '115',
          governingAuthority: 'Bộ Y tế',
          operatingHours: '24/7',
          hoursStatus: MetadataEvidenceState.verified,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Chấn thương nặng, ngộ độc cấp, đột quỵ, sốc nhiệt, tai nạn đe dọa tính mạng.',
          sourceName: 'QĐ 01/2008/QĐ-BYT · Cổng TTĐT Bộ Y tế',
          sourceUrl: 'https://moh.gov.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-111',
          countryCode: 'VN',
          category: EmergencyCategory.protectionSocial,
          displayName: 'Tổng đài Quốc gia Bảo vệ Trẻ em',
          phoneNumber: '111',
          displayNumber: '111',
          governingAuthority: 'Cục Bà mẹ và Trẻ em — Bộ Y tế',
          operatingHours: '24/7',
          hoursStatus: MetadataEvidenceState.verified,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Hỗ trợ khẩn cấp bảo vệ trẻ em thất lạc, tai nạn, bạo lực, xâm hại.',
          sourceName: 'Luật Trẻ em 2016, NĐ 56/2017/NĐ-CP',
          sourceUrl: 'https://tongdai111.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-dad-8899',
          countryCode: 'VN',
          regionCode: 'DAD',
          category: EmergencyCategory.touristSupport,
          displayName: 'Hỗ trợ Du khách TP. Đà Nẵng',
          phoneNumber: '*8899',
          displayNumber: '*8899',
          governingAuthority:
              'Trung tâm Hỗ trợ Du khách Đà Nẵng — Sở Du lịch TP. Đà Nẵng',
          hoursStatus: MetadataEvidenceState.unknown,
          chargeStatus: ChargeStatus.unknown,
          description:
              'Đầu số ngắn tiếp nhận thông tin hỗ trợ du khách tại TP. Đà Nẵng.',
          physicalAddress: '18 Hùng Vương, phường Hải Châu, Đà Nẵng',
          secondaryAddress: '49 Phan Châu Trinh, phường Hội An, Đà Nẵng',
          legacyHotline: '0236 3550 111',
          legacyStatus: MetadataEvidenceState.unknown,
          neutralBadge: 'Thông tin hỗ trợ du khách',
          sourceName: 'Trung tâm Xúc tiến Du lịch Đà Nẵng (26/09/2026)',
          sourceUrl: 'https://danangfantasticity.com',
          verifiedAt: '2026-09-26',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-han-1800556896',
          countryCode: 'VN',
          regionCode: 'HAN',
          category: EmergencyCategory.touristSupport,
          displayName: 'Hỗ trợ Du khách Thủ đô Hà Nội',
          phoneNumber: '1800556896',
          displayNumber: '1800 556 896',
          governingAuthority:
              'Trung tâm Thông tin & Hỗ trợ Khách Du lịch — Sở Du lịch Hà Nội',
          hoursStatus: MetadataEvidenceState.unknown,
          chargeStatus: ChargeStatus.verifiedFree,
          description:
              'Đường dây hỗ trợ thông tin du khách tại Thủ đô Hà Nội.',
          secondaryPhone: '024 3926 1515',
          secondaryChargeStatus: ChargeStatus.unknown,
          neutralBadge: 'Thông tin hỗ trợ du khách',
          sourceName: 'Sở Du lịch Hà Nội',
          sourceUrl: 'http://sodulich.hanoi.gov.vn',
          verifiedAt: '2026-10-05',
        ),
        EmergencyDirectoryEntry(
          id: 'vn-sgn-1022',
          countryCode: 'VN',
          regionCode: 'SGN',
          category: EmergencyCategory.touristSupport,
          displayName: 'Hỗ trợ Du khách TP. Hồ Chí Minh',
          phoneNumber: '1022',
          displayNumber: '1022',
          governingAuthority: 'Sở Du lịch TP. Hồ Chí Minh',
          hoursStatus: MetadataEvidenceState.unknown,
          chargeStatus: ChargeStatus.unknown,
          description:
              'Tổng đài hỗ trợ thông tin du khách tại TP. Hồ Chí Minh.',
          dialNote: 'Nhánh 8 · Đường dây dự phòng: (+84) 28 3825 8558',
          neutralBadge: 'Thông tin hỗ trợ du khách',
          sourceName: 'Sở Du lịch TP.HCM',
          sourceUrl: 'https://visithcmc.vn',
          verifiedAt: '2026-10-05',
        ),
      ],
    );
  }
}

enum SafetyContactConsentStatus {
  unlinked,
  pending,
  accepted,
  declined,
  revoked;

  static SafetyContactConsentStatus fromRaw(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'PENDING':
        return SafetyContactConsentStatus.pending;
      case 'ACCEPTED':
        return SafetyContactConsentStatus.accepted;
      case 'DECLINED':
        return SafetyContactConsentStatus.declined;
      case 'REVOKED':
        return SafetyContactConsentStatus.revoked;
      case 'UNLINKED':
      default:
        return SafetyContactConsentStatus.unlinked;
    }
  }

  String get apiValue {
    switch (this) {
      case SafetyContactConsentStatus.unlinked:
        return 'UNLINKED';
      case SafetyContactConsentStatus.pending:
        return 'PENDING';
      case SafetyContactConsentStatus.accepted:
        return 'ACCEPTED';
      case SafetyContactConsentStatus.declined:
        return 'DECLINED';
      case SafetyContactConsentStatus.revoked:
        return 'REVOKED';
    }
  }

  String get labelVi {
    switch (this) {
      case SafetyContactConsentStatus.unlinked:
        return 'Chưa liên kết TK';
      case SafetyContactConsentStatus.pending:
        return 'Chờ B đồng ý';
      case SafetyContactConsentStatus.accepted:
        return 'Đã đồng ý nhận cảnh báo';
      case SafetyContactConsentStatus.declined:
        return 'Từ chối nhận cảnh báo';
      case SafetyContactConsentStatus.revoked:
        return 'Đã thu hồi liên kết';
    }
  }
}

enum EmergencyRecipientStatus {
  pendingDisplay,
  displayed,
  acknowledged,
  revoked;

  static EmergencyRecipientStatus fromRaw(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'DISPLAYED':
        return EmergencyRecipientStatus.displayed;
      case 'ACKNOWLEDGED':
        return EmergencyRecipientStatus.acknowledged;
      case 'REVOKED':
        return EmergencyRecipientStatus.revoked;
      case 'PENDING_DISPLAY':
      default:
        return EmergencyRecipientStatus.pendingDisplay;
    }
  }

  String get apiValue {
    switch (this) {
      case EmergencyRecipientStatus.pendingDisplay:
        return 'PENDING_DISPLAY';
      case EmergencyRecipientStatus.displayed:
        return 'DISPLAYED';
      case EmergencyRecipientStatus.acknowledged:
        return 'ACKNOWLEDGED';
      case EmergencyRecipientStatus.revoked:
        return 'REVOKED';
    }
  }

  String get labelVi {
    switch (this) {
      case EmergencyRecipientStatus.pendingDisplay:
        return 'Chờ hiển thị trên máy nhận';
      case EmergencyRecipientStatus.displayed:
        return 'Đã hiển thị trên máy nhận';
      case EmergencyRecipientStatus.acknowledged:
        return 'Đã bấm xác nhận xem';
      case EmergencyRecipientStatus.revoked:
        return 'Đã thu hồi liên kết';
    }
  }
}

class EmergencyEventMilestones {
  final bool serverRecordedReached;
  final DateTime? serverRecordedAt;
  final bool deviceDisplayedReached;
  final DateTime? deviceDisplayedAt;
  final int deviceDisplayedCount;
  final int totalRecipients;
  final bool acknowledgedReached;
  final DateTime? acknowledgedAt;
  final int acknowledgedCount;
  final bool cancelledOrResolvedReached;
  final DateTime? cancelledOrResolvedAt;
  final String? finalStatus;

  const EmergencyEventMilestones({
    required this.serverRecordedReached,
    this.serverRecordedAt,
    required this.deviceDisplayedReached,
    this.deviceDisplayedAt,
    this.deviceDisplayedCount = 0,
    this.totalRecipients = 0,
    required this.acknowledgedReached,
    this.acknowledgedAt,
    this.acknowledgedCount = 0,
    this.cancelledOrResolvedReached = false,
    this.cancelledOrResolvedAt,
    this.finalStatus,
  });

  Map<String, dynamic> toJson() => {
        'serverRecorded': {
          'reached': serverRecordedReached,
          'at': serverRecordedAt?.toIso8601String(),
        },
        'deviceDisplayed': {
          'reached': deviceDisplayedReached,
          'at': deviceDisplayedAt?.toIso8601String(),
          'count': deviceDisplayedCount,
          'totalRecipients': totalRecipients,
        },
        'acknowledged': {
          'reached': acknowledgedReached,
          'at': acknowledgedAt?.toIso8601String(),
          'count': acknowledgedCount,
          'totalRecipients': totalRecipients,
        },
        'cancelledOrResolved': {
          'reached': cancelledOrResolvedReached,
          'at': cancelledOrResolvedAt?.toIso8601String(),
          'finalStatus': finalStatus,
        },
      };

  factory EmergencyEventMilestones.fromJson(Map<String, dynamic> json) {
    final s = json['serverRecorded'] is Map
        ? Map<String, dynamic>.from(json['serverRecorded'] as Map)
        : const <String, dynamic>{};
    final d = json['deviceDisplayed'] is Map
        ? Map<String, dynamic>.from(json['deviceDisplayed'] as Map)
        : const <String, dynamic>{};
    final a = json['acknowledged'] is Map
        ? Map<String, dynamic>.from(json['acknowledged'] as Map)
        : const <String, dynamic>{};
    final c = json['cancelledOrResolved'] is Map
        ? Map<String, dynamic>.from(json['cancelledOrResolved'] as Map)
        : const <String, dynamic>{};

    return EmergencyEventMilestones(
      serverRecordedReached: s['reached'] == true,
      serverRecordedAt: DateTime.tryParse(s['at']?.toString() ?? ''),
      deviceDisplayedReached: d['reached'] == true,
      deviceDisplayedAt: DateTime.tryParse(d['at']?.toString() ?? ''),
      deviceDisplayedCount: (d['count'] as num?)?.toInt() ?? 0,
      totalRecipients: (d['totalRecipients'] as num?)?.toInt() ??
          (a['totalRecipients'] as num?)?.toInt() ??
          0,
      acknowledgedReached: a['reached'] == true,
      acknowledgedAt: DateTime.tryParse(a['at']?.toString() ?? ''),
      acknowledgedCount: (a['count'] as num?)?.toInt() ?? 0,
      cancelledOrResolvedReached: c['reached'] == true,
      cancelledOrResolvedAt: DateTime.tryParse(c['at']?.toString() ?? ''),
      finalStatus: (c['finalStatus'] as String?)?.trim(),
    );
  }
}

class EmergencyRecipientProgress {
  final String recipientUserId;
  final String recipientDisplayName;
  final String? recipientEmail;
  final EmergencyRecipientStatus status;
  final DateTime? dispatchedAt;
  final DateTime? displayedAt;
  final DateTime? acknowledgedAt;
  final int resendCount;

  const EmergencyRecipientProgress({
    required this.recipientUserId,
    required this.recipientDisplayName,
    this.recipientEmail,
    required this.status,
    this.dispatchedAt,
    this.displayedAt,
    this.acknowledgedAt,
    this.resendCount = 0,
  });

  Map<String, dynamic> toJson() => {
        'recipientUserId': recipientUserId,
        'recipientDisplayName': recipientDisplayName,
        'recipientEmail': recipientEmail,
        'status': status.apiValue,
        'dispatchedAt': dispatchedAt?.toIso8601String(),
        'displayedAt': displayedAt?.toIso8601String(),
        'acknowledgedAt': acknowledgedAt?.toIso8601String(),
        'resendCount': resendCount,
      };

  factory EmergencyRecipientProgress.fromJson(Map<String, dynamic> json) {
    return EmergencyRecipientProgress(
      recipientUserId: (json['recipientUserId'] as String? ?? '').trim(),
      recipientDisplayName:
          (json['recipientDisplayName'] as String? ?? 'Liên hệ tin cậy').trim(),
      recipientEmail: (json['recipientEmail'] as String?)?.trim(),
      status: EmergencyRecipientStatus.fromRaw(json['status'] as String?),
      dispatchedAt: DateTime.tryParse(json['dispatchedAt']?.toString() ?? ''),
      displayedAt: DateTime.tryParse(json['displayedAt']?.toString() ?? ''),
      acknowledgedAt:
          DateTime.tryParse(json['acknowledgedAt']?.toString() ?? ''),
      resendCount: (json['resendCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class IncomingTrustedLinkRequest {
  final String contactId;
  final String ownerId;
  final String ownerEmail;
  final String ownerDisplayName;
  final String contactName;
  final String phone;
  final String relation;
  final SafetyContactConsentStatus consentStatus;
  final DateTime invitedAt;
  final DateTime? respondedAt;
  final DateTime? revokedAt;

  const IncomingTrustedLinkRequest({
    required this.contactId,
    required this.ownerId,
    required this.ownerEmail,
    required this.ownerDisplayName,
    required this.contactName,
    required this.phone,
    required this.relation,
    required this.consentStatus,
    required this.invitedAt,
    this.respondedAt,
    this.revokedAt,
  });

  factory IncomingTrustedLinkRequest.fromJson(Map<String, dynamic> json) {
    return IncomingTrustedLinkRequest(
      contactId: (json['contactId'] as String? ?? '').trim(),
      ownerId: (json['ownerId'] as String? ?? '').trim(),
      ownerEmail: (json['ownerEmail'] as String? ?? '').trim(),
      ownerDisplayName:
          (json['ownerDisplayName'] as String? ?? 'Người dùng GoMate').trim(),
      contactName: (json['contactName'] as String? ?? '').trim(),
      phone: (json['phone'] as String? ?? '').trim(),
      relation: (json['relation'] as String? ?? 'family').trim(),
      consentStatus:
          SafetyContactConsentStatus.fromRaw(json['consentStatus'] as String?),
      invitedAt: DateTime.tryParse(json['invitedAt']?.toString() ?? '') ??
          DateTime.now(),
      respondedAt: DateTime.tryParse(json['respondedAt']?.toString() ?? ''),
      revokedAt: DateTime.tryParse(json['revokedAt']?.toString() ?? ''),
    );
  }
}

class IncomingSafetyAlert {
  final String deliveryId;
  final String eventId;
  final String senderId;
  final String senderEmail;
  final String senderDisplayName;
  final double latitude;
  final double longitude;
  final bool hasCoordinates;
  final bool locationSharingActive;
  final String eventStatus;
  final String? message;
  final EmergencyRecipientStatus deliveryStatus;
  final DateTime recordedAt;
  final DateTime? displayedAt;
  final DateTime? acknowledgedAt;
  final int resendCount;
  final DateTime? lastResentAt;

  const IncomingSafetyAlert({
    required this.deliveryId,
    required this.eventId,
    required this.senderId,
    required this.senderEmail,
    required this.senderDisplayName,
    required this.latitude,
    required this.longitude,
    this.hasCoordinates = true,
    this.locationSharingActive = true,
    this.eventStatus = 'ACTIVE',
    this.message,
    required this.deliveryStatus,
    required this.recordedAt,
    this.displayedAt,
    this.acknowledgedAt,
    this.resendCount = 0,
    this.lastResentAt,
  });

  bool get isEventCancelledOrResolved =>
      eventStatus == 'FALSE_ALARM' || eventStatus == 'RESOLVED';

  bool get isUnacknowledged =>
      !isEventCancelledOrResolved &&
      deliveryStatus != EmergencyRecipientStatus.acknowledged &&
      deliveryStatus != EmergencyRecipientStatus.revoked;

  IncomingSafetyAlert copyWith({
    EmergencyRecipientStatus? deliveryStatus,
    DateTime? displayedAt,
    DateTime? acknowledgedAt,
    String? eventStatus,
    bool? locationSharingActive,
    bool? hasCoordinates,
  }) {
    return IncomingSafetyAlert(
      deliveryId: deliveryId,
      eventId: eventId,
      senderId: senderId,
      senderEmail: senderEmail,
      senderDisplayName: senderDisplayName,
      latitude: latitude,
      longitude: longitude,
      hasCoordinates: hasCoordinates ?? this.hasCoordinates,
      locationSharingActive:
          locationSharingActive ?? this.locationSharingActive,
      eventStatus: eventStatus ?? this.eventStatus,
      message: message,
      deliveryStatus: deliveryStatus ?? this.deliveryStatus,
      recordedAt: recordedAt,
      displayedAt: displayedAt ?? this.displayedAt,
      acknowledgedAt: acknowledgedAt ?? this.acknowledgedAt,
      resendCount: resendCount,
      lastResentAt: lastResentAt,
    );
  }

  factory IncomingSafetyAlert.fromJson(Map<String, dynamic> json) {
    final rawLat = (json['latitude'] as num?)?.toDouble();
    final rawLng = (json['longitude'] as num?)?.toDouble();
    final evStatus =
        (json['eventStatus'] as String? ?? 'ACTIVE').trim().toUpperCase();
    return IncomingSafetyAlert(
      deliveryId: (json['deliveryId'] as String? ?? '').trim(),
      eventId: (json['eventId'] as String? ?? '').trim(),
      senderId: (json['senderId'] as String? ?? '').trim(),
      senderEmail: (json['senderEmail'] as String? ?? '').trim(),
      senderDisplayName:
          (json['senderDisplayName'] as String? ?? 'Người dùng GoMate').trim(),
      latitude: rawLat ?? 0.0,
      longitude: rawLng ?? 0.0,
      hasCoordinates: rawLat != null && rawLng != null,
      locationSharingActive: json['locationSharingActive'] is bool
          ? json['locationSharingActive'] as bool
          : (evStatus == 'ACTIVE'),
      eventStatus: evStatus.isEmpty ? 'ACTIVE' : evStatus,
      message: (json['message'] as String?)?.trim(),
      deliveryStatus:
          EmergencyRecipientStatus.fromRaw(json['deliveryStatus'] as String?),
      recordedAt: DateTime.tryParse(json['recordedAt']?.toString() ?? '') ??
          DateTime.now(),
      displayedAt: DateTime.tryParse(json['displayedAt']?.toString() ?? ''),
      acknowledgedAt:
          DateTime.tryParse(json['acknowledgedAt']?.toString() ?? ''),
      resendCount: (json['resendCount'] as num?)?.toInt() ?? 0,
      lastResentAt: DateTime.tryParse(json['lastResentAt']?.toString() ?? ''),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is IncomingSafetyAlert &&
        other.deliveryId == deliveryId &&
        other.eventId == eventId &&
        other.senderId == senderId &&
        other.senderEmail == senderEmail &&
        other.senderDisplayName == senderDisplayName &&
        other.latitude == latitude &&
        other.longitude == longitude &&
        other.message == message &&
        other.deliveryStatus == deliveryStatus &&
        other.displayedAt == displayedAt &&
        other.acknowledgedAt == acknowledgedAt &&
        other.resendCount == resendCount;
  }

  @override
  int get hashCode => Object.hash(
        deliveryId,
        eventId,
        senderId,
        senderEmail,
        senderDisplayName,
        latitude,
        longitude,
        message,
        deliveryStatus,
        displayedAt,
        acknowledgedAt,
        resendCount,
      );
}

class PersonalSafetyContact {
  final String id;
  final String? serverId;
  final String name;
  final String phone;
  final String relation;
  final DateTime createdAt;
  final SafetyNetworkSendStatus sendStatus;
  final String? statusMessage;
  final String? linkedUserId;
  final String? linkedUserEmail;
  final String? linkedUserDisplayName;
  final SafetyContactConsentStatus consentStatus;
  final DateTime? invitedAt;
  final DateTime? respondedAt;
  final DateTime? revokedAt;

  const PersonalSafetyContact({
    required this.id,
    this.serverId,
    required this.name,
    required this.phone,
    required this.relation,
    required this.createdAt,
    this.sendStatus = SafetyNetworkSendStatus.localOnly,
    this.statusMessage,
    this.linkedUserId,
    this.linkedUserEmail,
    this.linkedUserDisplayName,
    this.consentStatus = SafetyContactConsentStatus.unlinked,
    this.invitedAt,
    this.respondedAt,
    this.revokedAt,
  });

  PersonalSafetyContact copyWith({
    String? id,
    String? serverId,
    String? name,
    String? phone,
    String? relation,
    DateTime? createdAt,
    SafetyNetworkSendStatus? sendStatus,
    String? statusMessage,
    String? linkedUserId,
    String? linkedUserEmail,
    String? linkedUserDisplayName,
    SafetyContactConsentStatus? consentStatus,
    DateTime? invitedAt,
    DateTime? respondedAt,
    DateTime? revokedAt,
  }) {
    return PersonalSafetyContact(
      id: id ?? this.id,
      serverId: serverId ?? this.serverId,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      relation: relation ?? this.relation,
      createdAt: createdAt ?? this.createdAt,
      sendStatus: sendStatus ?? this.sendStatus,
      statusMessage: statusMessage ?? this.statusMessage,
      linkedUserId: linkedUserId ?? this.linkedUserId,
      linkedUserEmail: linkedUserEmail ?? this.linkedUserEmail,
      linkedUserDisplayName:
          linkedUserDisplayName ?? this.linkedUserDisplayName,
      consentStatus: consentStatus ?? this.consentStatus,
      invitedAt: invitedAt ?? this.invitedAt,
      respondedAt: respondedAt ?? this.respondedAt,
      revokedAt: revokedAt ?? this.revokedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'name': name,
        'phone': phone,
        'relation': relation,
        'createdAt': createdAt.toIso8601String(),
        'sendStatus': sendStatus.name,
        'statusMessage': statusMessage,
        'linkedUserId': linkedUserId,
        'linkedUserEmail': linkedUserEmail,
        'linkedUserDisplayName': linkedUserDisplayName,
        'consentStatus': consentStatus.apiValue,
        'invitedAt': invitedAt?.toIso8601String(),
        'respondedAt': respondedAt?.toIso8601String(),
        'revokedAt': revokedAt?.toIso8601String(),
      };

  factory PersonalSafetyContact.fromJson(Map<String, dynamic> json) {
    final linkedMap = json['linkedUser'] is Map
        ? Map<String, dynamic>.from(json['linkedUser'] as Map)
        : null;
    final rawServerId = (json['serverId'] as String?)?.trim();
    final rawId = (json['id'] as String? ?? '').trim();
    return PersonalSafetyContact(
      id: rawId,
      serverId: rawServerId,
      name: (json['name'] as String? ?? '').trim(),
      phone: (json['phone'] as String? ?? '').trim(),
      relation: (json['relation'] as String? ?? 'family').trim(),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      sendStatus:
          SafetyNetworkSendStatus.fromString(json['sendStatus'] as String?),
      statusMessage: (json['statusMessage'] as String?)?.trim(),
      linkedUserId: (json['linkedUserId'] as String?)?.trim() ??
          (linkedMap?['id'] as String?)?.trim(),
      linkedUserEmail: (json['linkedUserEmail'] as String?)?.trim() ??
          (linkedMap?['email'] as String?)?.trim(),
      linkedUserDisplayName:
          (json['linkedUserDisplayName'] as String?)?.trim() ??
              (linkedMap?['displayName'] as String?)?.trim(),
      consentStatus:
          SafetyContactConsentStatus.fromRaw(json['consentStatus'] as String?),
      invitedAt: DateTime.tryParse(json['invitedAt']?.toString() ?? ''),
      respondedAt: DateTime.tryParse(json['respondedAt']?.toString() ?? ''),
      revokedAt: DateTime.tryParse(json['revokedAt']?.toString() ?? ''),
    );
  }

  factory PersonalSafetyContact.fromServerJson(Map<String, dynamic> json) {
    final linkedMap = json['linkedUser'] is Map
        ? Map<String, dynamic>.from(json['linkedUser'] as Map)
        : null;
    final srvId = (json['id'] as String? ?? '').trim();
    return PersonalSafetyContact(
      id: srvId,
      serverId: srvId,
      name: (json['name'] as String? ?? '').trim(),
      phone: (json['phone'] as String? ?? '').trim(),
      relation: (json['relation'] as String? ?? 'family').trim(),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      sendStatus: SafetyNetworkSendStatus.sentOnline,
      statusMessage: 'Đã đồng bộ trên máy chủ',
      linkedUserId: (json['linkedUserId'] as String?)?.trim() ??
          (linkedMap?['id'] as String?)?.trim(),
      linkedUserEmail: (linkedMap?['email'] as String?)?.trim(),
      linkedUserDisplayName: (linkedMap?['displayName'] as String?)?.trim(),
      consentStatus:
          SafetyContactConsentStatus.fromRaw(json['consentStatus'] as String?),
      invitedAt: DateTime.tryParse(json['invitedAt']?.toString() ?? ''),
      respondedAt: DateTime.tryParse(json['respondedAt']?.toString() ?? ''),
      revokedAt: DateTime.tryParse(json['revokedAt']?.toString() ?? ''),
    );
  }

  static String relationLabel(String relation) {
    switch (relation) {
      case 'family':
        return 'Gia đình';
      case 'friend':
        return 'Bạn bè';
      case 'colleague':
        return 'Đồng nghiệp';
      case 'embassy':
        return 'Đại sứ quán / Lãnh sự';
      default:
        return 'Khác';
    }
  }
}

class SafetyCheckinNote {
  final String id;
  final String? serverId;
  final String title;
  final String note;
  final double? latitude;
  final double? longitude;
  final String? locationLabel;
  final DateTime createdAt;
  final SafetyNetworkSendStatus sendStatus;
  final String statusMessage;

  const SafetyCheckinNote({
    required this.id,
    this.serverId,
    required this.title,
    required this.note,
    this.latitude,
    this.longitude,
    this.locationLabel,
    required this.createdAt,
    required this.sendStatus,
    required this.statusMessage,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'title': title,
        'note': note,
        'latitude': latitude,
        'longitude': longitude,
        'locationLabel': locationLabel,
        'createdAt': createdAt.toIso8601String(),
        'sendStatus': sendStatus.name,
        'statusMessage': statusMessage,
      };

  factory SafetyCheckinNote.fromJson(Map<String, dynamic> json) {
    return SafetyCheckinNote(
      id: (json['id'] as String? ?? '').trim(),
      serverId: (json['serverId'] as String?)?.trim(),
      title: (json['title'] as String? ?? '').trim(),
      note: (json['note'] as String? ?? '').trim(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      locationLabel: (json['locationLabel'] as String?)?.trim(),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      sendStatus:
          SafetyNetworkSendStatus.fromString(json['sendStatus'] as String?),
      statusMessage: (json['statusMessage'] as String? ?? '').trim(),
    );
  }
}

class SafetyEventLogEntry {
  final String id;
  final String? serverId;
  final String actionType;
  final String targetNumber;
  final String targetLabel;
  final bool isSandbox;
  final double? latitude;
  final double? longitude;
  final SafetyNetworkSendStatus sendStatus;
  final String statusMessage;
  final DateTime createdAt;
  final EmergencyEventMilestones? milestones;
  final List<EmergencyRecipientProgress> recipients;
  final int resendCount;
  final DateTime? lastResentAt;
  final String? clientRequestId;
  final String eventStatus;
  final bool? locationSharingActive;
  final DateTime? resolvedAt;
  final bool cancelPendingConfirmation;
  final String? serverCancelSummaryVi;

  const SafetyEventLogEntry({
    required this.id,
    this.serverId,
    required this.actionType,
    required this.targetNumber,
    required this.targetLabel,
    required this.isSandbox,
    this.latitude,
    this.longitude,
    required this.sendStatus,
    required this.statusMessage,
    required this.createdAt,
    this.milestones,
    this.recipients = const [],
    this.resendCount = 0,
    this.lastResentAt,
    this.clientRequestId,
    this.eventStatus = 'ACTIVE',
    this.locationSharingActive,
    this.resolvedAt,
    this.cancelPendingConfirmation = false,
    this.serverCancelSummaryVi,
  });

  bool get isUnsentWithoutServerId =>
      sendStatus == SafetyNetworkSendStatus.notSentOffline &&
      (serverId == null || serverId!.trim().isEmpty);

  bool get isCancelledOrResolved {
    final norm = eventStatus.trim().toUpperCase();
    return norm == 'FALSE_ALARM' ||
        norm == 'RESOLVED' ||
        (milestones?.cancelledOrResolvedReached == true);
  }

  bool get canCancelOnServer =>
      actionType == 'sos' &&
      serverId != null &&
      serverId!.trim().isNotEmpty &&
      !isCancelledOrResolved;

  String get honestStatusBadgeLabelVi {
    if (isUnsentWithoutServerId) {
      return 'Chưa gửi · Thử gửi lại';
    }
    if (cancelPendingConfirmation) {
      return 'Yêu cầu hủy chưa được xác nhận';
    }
    if (isCancelledOrResolved) {
      return 'Đã hủy cảnh báo (${eventStatus.trim().toUpperCase()})';
    }
    if (isSandbox) {
      return 'Đối chứng Sandbox';
    }
    if (milestones?.acknowledgedReached == true) {
      return 'Người nhận đã xác nhận';
    }
    if (milestones?.serverRecordedReached == true ||
        sendStatus == SafetyNetworkSendStatus.sentOnline) {
      return 'Máy chủ đã ghi nhận';
    }
    return 'Lưu cục bộ';
  }

  SafetyEventLogEntry copyWith({
    String? serverId,
    SafetyNetworkSendStatus? sendStatus,
    String? statusMessage,
    EmergencyEventMilestones? milestones,
    List<EmergencyRecipientProgress>? recipients,
    int? resendCount,
    DateTime? lastResentAt,
    String? clientRequestId,
    String? eventStatus,
    bool? locationSharingActive,
    DateTime? resolvedAt,
    bool? cancelPendingConfirmation,
    String? serverCancelSummaryVi,
    bool clearCancelSummary = false,
  }) {
    return SafetyEventLogEntry(
      id: id,
      serverId: serverId ?? this.serverId,
      actionType: actionType,
      targetNumber: targetNumber,
      targetLabel: targetLabel,
      isSandbox: isSandbox,
      latitude: latitude,
      longitude: longitude,
      sendStatus: sendStatus ?? this.sendStatus,
      statusMessage: statusMessage ?? this.statusMessage,
      createdAt: createdAt,
      milestones: milestones ?? this.milestones,
      recipients: recipients ?? this.recipients,
      resendCount: resendCount ?? this.resendCount,
      lastResentAt: lastResentAt ?? this.lastResentAt,
      clientRequestId: clientRequestId ?? this.clientRequestId,
      eventStatus: eventStatus ?? this.eventStatus,
      locationSharingActive:
          locationSharingActive ?? this.locationSharingActive,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      cancelPendingConfirmation:
          cancelPendingConfirmation ?? this.cancelPendingConfirmation,
      serverCancelSummaryVi: clearCancelSummary
          ? null
          : (serverCancelSummaryVi ?? this.serverCancelSummaryVi),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'actionType': actionType,
        'targetNumber': targetNumber,
        'targetLabel': targetLabel,
        'isSandbox': isSandbox,
        'latitude': latitude,
        'longitude': longitude,
        'sendStatus': sendStatus.name,
        'statusMessage': statusMessage,
        'createdAt': createdAt.toIso8601String(),
        if (milestones != null) 'milestones': milestones!.toJson(),
        if (recipients.isNotEmpty)
          'recipients': recipients.map((r) => r.toJson()).toList(),
        'resendCount': resendCount,
        if (lastResentAt != null)
          'lastResentAt': lastResentAt!.toIso8601String(),
        if (clientRequestId != null) 'clientRequestId': clientRequestId,
        'eventStatus': eventStatus,
        if (locationSharingActive != null)
          'locationSharingActive': locationSharingActive,
        if (resolvedAt != null) 'resolvedAt': resolvedAt!.toIso8601String(),
        'cancelPendingConfirmation': cancelPendingConfirmation,
        if (serverCancelSummaryVi != null)
          'serverCancelSummaryVi': serverCancelSummaryVi,
      };

  factory SafetyEventLogEntry.fromJson(Map<String, dynamic> json) {
    final rawMilestones = json['milestones'];
    final rawRecipients = json['recipients'];
    return SafetyEventLogEntry(
      id: (json['id'] as String? ?? '').trim(),
      serverId: (json['serverId'] as String?)?.trim(),
      actionType: (json['actionType'] as String? ?? 'sos').trim(),
      targetNumber: (json['targetNumber'] as String? ?? '').trim(),
      targetLabel: (json['targetLabel'] as String? ?? '').trim(),
      isSandbox: json['isSandbox'] == true,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      sendStatus:
          SafetyNetworkSendStatus.fromString(json['sendStatus'] as String?),
      statusMessage: (json['statusMessage'] as String? ?? '').trim(),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      milestones: rawMilestones is Map
          ? EmergencyEventMilestones.fromJson(
              Map<String, dynamic>.from(rawMilestones),
            )
          : null,
      recipients: rawRecipients is List
          ? rawRecipients
              .whereType<Map>()
              .map(
                (r) => EmergencyRecipientProgress.fromJson(
                  Map<String, dynamic>.from(r),
                ),
              )
              .toList()
          : const [],
      resendCount: (json['resendCount'] as num?)?.toInt() ?? 0,
      lastResentAt: DateTime.tryParse(json['lastResentAt']?.toString() ?? ''),
      clientRequestId: (json['clientRequestId'] as String?)?.trim(),
      eventStatus:
          (json['eventStatus'] as String? ?? 'ACTIVE').trim().toUpperCase(),
      locationSharingActive: json['locationSharingActive'] is bool
          ? json['locationSharingActive'] as bool
          : null,
      resolvedAt: DateTime.tryParse(json['resolvedAt']?.toString() ?? ''),
      cancelPendingConfirmation: json['cancelPendingConfirmation'] == true,
      serverCancelSummaryVi: (json['serverCancelSummaryVi'] as String?)?.trim(),
    );
  }

  factory SafetyEventLogEntry.fromServerEventJson(Map<String, dynamic> json) {
    final srvId =
        ((json['id'] ?? json['eventId']) as String? ?? '').trim();
    final isSandbox = json['isSandbox'] == true;
    final rawMessage = (json['message'] as String? ?? '').trim();
    final rawStatus =
        (json['status'] as String? ?? 'ACTIVE').trim().toUpperCase();
    final rawMilestones = json['milestones'];
    final rawRecipients = json['recipients'];
    final parsedMilestones = rawMilestones is Map
        ? EmergencyEventMilestones.fromJson(
            Map<String, dynamic>.from(rawMilestones),
          )
        : null;
    final parsedRecipients = rawRecipients is List
        ? rawRecipients
            .whereType<Map>()
            .map(
              (r) => EmergencyRecipientProgress.fromJson(
                Map<String, dynamic>.from(r),
              ),
            )
            .toList()
        : const <EmergencyRecipientProgress>[];
    final resolvedAt = DateTime.tryParse(
          json['resolvedAt']?.toString() ?? '',
        ) ??
        parsedMilestones?.cancelledOrResolvedAt;
    final locSharing = json['locationSharingActive'] is bool
        ? json['locationSharingActive'] as bool
        : (rawStatus == 'ACTIVE' && !isSandbox);
    final isCancelled = rawStatus == 'FALSE_ALARM' ||
        rawStatus == 'RESOLVED' ||
        (parsedMilestones?.cancelledOrResolvedReached == true);

    return SafetyEventLogEntry(
      id: 'srv_ev_$srvId',
      serverId: srvId,
      actionType: 'sos',
      targetNumber: 'SOS',
      targetLabel: isSandbox ? 'Kiểm thử SOS (Sandbox)' : 'Tín hiệu SOS khẩn cấp',
      isSandbox: isSandbox,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      sendStatus: isSandbox
          ? SafetyNetworkSendStatus.sandboxSimulated
          : SafetyNetworkSendStatus.sentOnline,
      statusMessage: isCancelled
          ? 'Máy chủ xác nhận đã hủy cảnh báo SOS (trạng thái: $rawStatus · Chia sẻ vị trí trực tiếp: ${locSharing ? "Đang bật" : "Đã đóng"}).'
          : (isSandbox
              ? 'Chế độ kiểm thử (Sandbox): Đã ghi nhận kiểm thử lên máy chủ — không gửi cảnh báo tới liên hệ.'
              : (rawMessage.isNotEmpty
                  ? rawMessage
                  : 'Đã ghi nhận sự kiện SOS trên máy chủ.')),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      milestones: parsedMilestones,
      recipients: parsedRecipients,
      resendCount: (json['resendCount'] as num?)?.toInt() ?? 0,
      lastResentAt: DateTime.tryParse(json['lastResentAt']?.toString() ?? ''),
      clientRequestId: (json['clientRequestId'] as String?)?.trim(),
      eventStatus: rawStatus.isEmpty ? 'ACTIVE' : rawStatus,
      locationSharingActive: locSharing,
      resolvedAt: resolvedAt,
      cancelPendingConfirmation: false,
      serverCancelSummaryVi: isCancelled
          ? 'Máy chủ xác nhận đã hủy cảnh báo SOS (trạng thái: $rawStatus · Chia sẻ vị trí trực tiếp: ${locSharing ? "Đang bật" : "Đã đóng"}).'
          : null,
    );
  }
}

class SafetyUserStoreSnapshot {
  final List<PersonalSafetyContact> contacts;
  final List<SafetyCheckinNote> notes;
  final List<SafetyEventLogEntry> events;
  final bool? isSandboxMode;

  const SafetyUserStoreSnapshot({
    this.contacts = const [],
    this.notes = const [],
    this.events = const [],
    this.isSandboxMode,
  });

  SafetyUserStoreSnapshot copyWith({
    List<PersonalSafetyContact>? contacts,
    List<SafetyCheckinNote>? notes,
    List<SafetyEventLogEntry>? events,
    bool? isSandboxMode,
  }) {
    return SafetyUserStoreSnapshot(
      contacts: contacts ?? this.contacts,
      notes: notes ?? this.notes,
      events: events ?? this.events,
      isSandboxMode: isSandboxMode ?? this.isSandboxMode,
    );
  }

  Map<String, dynamic> toJson() => {
        'contacts': contacts.map((c) => c.toJson()).toList(),
        'notes': notes.map((n) => n.toJson()).toList(),
        'events': events.map((e) => e.toJson()).toList(),
        if (isSandboxMode != null) 'isSandboxMode': isSandboxMode,
      };

  factory SafetyUserStoreSnapshot.fromJson(Map<String, dynamic> json) {
    final rawContacts = json['contacts'];
    final rawNotes = json['notes'];
    final rawEvents = json['events'];

    return SafetyUserStoreSnapshot(
      contacts: rawContacts is List
          ? rawContacts
              .whereType<Map>()
              .map(
                (item) => PersonalSafetyContact.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const [],
      notes: rawNotes is List
          ? rawNotes
              .whereType<Map>()
              .map(
                (item) => SafetyCheckinNote.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const [],
      events: rawEvents is List
          ? rawEvents
              .whereType<Map>()
              .map(
                (item) => SafetyEventLogEntry.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const [],
      isSandboxMode:
          json['isSandboxMode'] is bool ? json['isSandboxMode'] as bool : null,
    );
  }
}
