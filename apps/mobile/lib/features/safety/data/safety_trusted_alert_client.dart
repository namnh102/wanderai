import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import 'safety_models.dart';

final bool _isFlutterTestRuntime =
    Platform.environment.containsKey('FLUTTER_TEST');

abstract class SafetyTrustedAlertClient {
  bool get isEnabled;

  Future<List<PersonalSafetyContact>> fetchServerContacts();

  Future<PersonalSafetyContact> createContactWithLink({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  });

  Future<PersonalSafetyContact> linkContactAccount({
    required String serverContactId,
    required String email,
  });

  Future<List<IncomingTrustedLinkRequest>> fetchIncomingLinks();

  Future<PersonalSafetyContact> acceptContactLink(String contactId);

  Future<PersonalSafetyContact> declineContactLink(String contactId);

  Future<PersonalSafetyContact> revokeContactLink(String contactId);

  Future<List<SafetyEventLogEntry>> fetchServerEmergencyEvents();

  Future<SafetyEventLogEntry> resendEmergencyEvent(String eventId);

  Future<SafetyEventLogEntry> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  });

  Future<List<IncomingSafetyAlert>> fetchIncomingAlerts();

  Future<void> markAlertDisplayed(String eventId);

  Future<void> acknowledgeAlert(String eventId);
}

class DisabledSafetyTrustedAlertClient implements SafetyTrustedAlertClient {
  const DisabledSafetyTrustedAlertClient();

  @override
  bool get isEnabled => false;

  @override
  Future<List<PersonalSafetyContact>> fetchServerContacts() async => const [];

  @override
  Future<PersonalSafetyContact> createContactWithLink({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  }) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<PersonalSafetyContact> linkContactAccount({
    required String serverContactId,
    required String email,
  }) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<List<IncomingTrustedLinkRequest>> fetchIncomingLinks() async =>
      const [];

  @override
  Future<PersonalSafetyContact> acceptContactLink(String contactId) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<PersonalSafetyContact> declineContactLink(String contactId) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<PersonalSafetyContact> revokeContactLink(String contactId) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<List<SafetyEventLogEntry>> fetchServerEmergencyEvents() async =>
      const [];

  @override
  Future<SafetyEventLogEntry> resendEmergencyEvent(String eventId) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<SafetyEventLogEntry> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  }) {
    throw UnsupportedError('SafetyTrustedAlertClient disabled in test harness');
  }

  @override
  Future<List<IncomingSafetyAlert>> fetchIncomingAlerts() async => const [];

  @override
  Future<void> markAlertDisplayed(String eventId) async {}

  @override
  Future<void> acknowledgeAlert(String eventId) async {}
}

class DioSafetyTrustedAlertClient implements SafetyTrustedAlertClient {
  final Dio _dio;

  DioSafetyTrustedAlertClient(this._dio);

  @override
  bool get isEnabled => true;

  List<Map<String, dynamic>> _unwrapList(dynamic raw) {
    final list = (raw is Map && raw['data'] is List)
        ? raw['data'] as List
        : (raw is List ? raw : const []);
    return list
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Map<String, dynamic> _unwrapMap(dynamic raw) {
    if (raw is Map && raw['data'] is Map) {
      return Map<String, dynamic>.from(raw['data'] as Map);
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return const <String, dynamic>{};
  }

  @override
  Future<List<PersonalSafetyContact>> fetchServerContacts() async {
    final res = await _dio.get<dynamic>('/safety/contacts');
    return _unwrapList(res.data)
        .map(PersonalSafetyContact.fromServerJson)
        .toList();
  }

  @override
  Future<PersonalSafetyContact> createContactWithLink({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  }) async {
    final cleanEmail = linkedEmail?.trim().toLowerCase();
    final res = await _dio.post<dynamic>(
      '/safety/contacts',
      data: {
        'name': name,
        'phone': phone,
        'relation': relation,
        if (cleanEmail != null && cleanEmail.isNotEmpty)
          'linkedEmail': cleanEmail,
      },
    );
    return PersonalSafetyContact.fromServerJson(_unwrapMap(res.data));
  }

  @override
  Future<PersonalSafetyContact> linkContactAccount({
    required String serverContactId,
    required String email,
  }) async {
    final res = await _dio.post<dynamic>(
      '/safety/contacts/$serverContactId/link',
      data: {'email': email.trim().toLowerCase()},
    );
    return PersonalSafetyContact.fromServerJson(_unwrapMap(res.data));
  }

  @override
  Future<List<IncomingTrustedLinkRequest>> fetchIncomingLinks() async {
    final res = await _dio.get<dynamic>('/safety/incoming-links');
    return _unwrapList(res.data)
        .map(IncomingTrustedLinkRequest.fromJson)
        .toList();
  }

  @override
  Future<PersonalSafetyContact> acceptContactLink(String contactId) async {
    final res =
        await _dio.post<dynamic>('/safety/contacts/$contactId/accept');
    return PersonalSafetyContact.fromServerJson(_unwrapMap(res.data));
  }

  @override
  Future<PersonalSafetyContact> declineContactLink(String contactId) async {
    final res =
        await _dio.post<dynamic>('/safety/contacts/$contactId/decline');
    return PersonalSafetyContact.fromServerJson(_unwrapMap(res.data));
  }

  @override
  Future<PersonalSafetyContact> revokeContactLink(String contactId) async {
    final res =
        await _dio.post<dynamic>('/safety/contacts/$contactId/revoke');
    return PersonalSafetyContact.fromServerJson(_unwrapMap(res.data));
  }

  @override
  Future<List<SafetyEventLogEntry>> fetchServerEmergencyEvents() async {
    final res = await _dio.get<dynamic>('/safety/emergency-events');
    return _unwrapList(res.data)
        .map(SafetyEventLogEntry.fromServerEventJson)
        .toList();
  }

  @override
  Future<SafetyEventLogEntry> resendEmergencyEvent(String eventId) async {
    final res = await _dio.post<dynamic>(
      '/safety/emergency-events/$eventId/resend',
    );
    return SafetyEventLogEntry.fromServerEventJson(_unwrapMap(res.data));
  }

  @override
  Future<SafetyEventLogEntry> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  }) async {
    final cleanReason = reason?.trim();
    final res = await _dio.post<dynamic>(
      '/safety/emergency-events/$eventId/cancel',
      data: {
        'resolution': resolution,
        if (cleanReason != null && cleanReason.isNotEmpty)
          'reason': cleanReason,
      },
    );
    return SafetyEventLogEntry.fromServerEventJson(_unwrapMap(res.data));
  }

  @override
  Future<List<IncomingSafetyAlert>> fetchIncomingAlerts() async {
    final res = await _dio.get<dynamic>('/safety/alerts');
    return _unwrapList(res.data).map(IncomingSafetyAlert.fromJson).toList();
  }

  @override
  Future<void> markAlertDisplayed(String eventId) async {
    await _dio.post<dynamic>('/safety/emergency-events/$eventId/displayed');
  }

  @override
  Future<void> acknowledgeAlert(String eventId) async {
    await _dio.post<dynamic>('/safety/emergency-events/$eventId/acknowledge');
  }
}

final safetyTrustedAlertClientProvider =
    Provider<SafetyTrustedAlertClient>((ref) {
  if (_isFlutterTestRuntime) {
    return const DisabledSafetyTrustedAlertClient();
  }
  return DioSafetyTrustedAlertClient(ref.watch(apiClientProvider));
});
