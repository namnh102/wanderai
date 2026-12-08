import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wanderai_mobile/core/theme/app_theme.dart';
import 'package:wanderai_mobile/features/auth/data/auth_repository.dart';
import 'package:wanderai_mobile/features/auth/providers/auth_provider.dart';
import 'package:wanderai_mobile/features/location/providers/user_location_provider.dart';
import 'package:wanderai_mobile/features/notifications/presentation/widgets/notification_bell_button.dart';
import 'package:wanderai_mobile/features/notifications/providers/notification_provider.dart';
import 'package:wanderai_mobile/features/safety/data/safety_models.dart';
import 'package:wanderai_mobile/features/safety/data/safety_repository.dart';
import 'package:wanderai_mobile/features/safety/data/safety_trusted_alert_client.dart';
import 'package:wanderai_mobile/features/safety/presentation/widgets/safety_tab_view.dart';
import 'package:wanderai_mobile/features/safety/providers/safety_provider.dart';

import 'location_navigation_test.dart' show FakeLocationService;

class _AlwaysAuthenticatedAuthRepo extends AuthRepository {
  _AlwaysAuthenticatedAuthRepo() : super(Dio());

  @override
  Future<bool> restoreSession() async => true;
}

class _InMemoryTrustedSafetyBackend {
  final List<PersonalSafetyContact> contactsA = [];
  final List<IncomingTrustedLinkRequest> incomingForB = [];
  final List<SafetyEventLogEntry> serverEventsA = [];
  final List<IncomingSafetyAlert> alertsForB = [];
  final List<String> displayedCalls = [];
  final List<String> acknowledgedCalls = [];
  final List<String> resendCalls = [];
  int _seq = 0;

  String nextUuid(String prefix) {
    _seq++;
    return '$prefix-0000-4000-8000-${_seq.toString().padLeft(12, '0')}';
  }
}

class _StubNetworkClientForA implements SafetyNetworkClient {
  final _InMemoryTrustedSafetyBackend backend;
  _StubNetworkClientForA(this.backend);

  @override
  Future<bool> checkReachability() async => true;

  @override
  Future<SafetyNetworkResult> createContact({
    required String name,
    required String phone,
    required String relation,
    required bool isAuthenticated,
  }) async {
    final id = backend.nextUuid('contact');
    return SafetyNetworkResult(
      status: SafetyNetworkSendStatus.sentOnline,
      message: 'Đã gửi thành công lên máy chủ',
      serverId: id,
    );
  }

  @override
  Future<SafetyNetworkResult> deleteContact({
    required String serverId,
    required bool isAuthenticated,
  }) async {
    backend.contactsA.removeWhere((c) => c.serverId == serverId);
    return const SafetyNetworkResult(
      status: SafetyNetworkSendStatus.sentOnline,
      message: 'Đã xóa',
    );
  }

  @override
  Future<SafetyNetworkResult> createCheckin({
    required double latitude,
    required double longitude,
    String? note,
    required bool isAuthenticated,
  }) async {
    return SafetyNetworkResult(
      status: SafetyNetworkSendStatus.sentOnline,
      message: 'OK',
      serverId: backend.nextUuid('checkin'),
    );
  }

  @override
  Future<SafetyNetworkResult> createEmergencyEvent({
    required double latitude,
    required double longitude,
    String? message,
    required bool isSandbox,
    required bool isAuthenticated,
    String? clientRequestId,
  }) async {
    final eventId = backend.nextUuid('event');
    final now = DateTime(2026, 12, 1, 13, 0, 0);
    final accepted = backend.contactsA
        .where((c) => c.consentStatus == SafetyContactConsentStatus.accepted)
        .toList();

    final recipients = isSandbox
        ? const <EmergencyRecipientProgress>[]
        : accepted
            .map(
              (c) => EmergencyRecipientProgress(
                recipientUserId: c.linkedUserId ?? 'user-b',
                recipientDisplayName: c.linkedUserDisplayName ?? c.name,
                recipientEmail: c.linkedUserEmail,
                status: EmergencyRecipientStatus.pendingDisplay,
                dispatchedAt: now,
              ),
            )
            .toList();

    final milestones = EmergencyEventMilestones(
      serverRecordedReached: true,
      serverRecordedAt: now,
      deviceDisplayedReached: false,
      totalRecipients: recipients.length,
      acknowledgedReached: false,
    );

    final srvEntry = SafetyEventLogEntry(
      id: 'srv_ev_$eventId',
      serverId: eventId,
      actionType: 'sos',
      targetNumber: 'SOS',
      targetLabel: isSandbox ? 'Kiểm thử SOS (Sandbox)' : 'Tín hiệu SOS khẩn cấp',
      isSandbox: isSandbox,
      latitude: latitude,
      longitude: longitude,
      sendStatus: isSandbox
          ? SafetyNetworkSendStatus.sandboxSimulated
          : SafetyNetworkSendStatus.sentOnline,
      statusMessage: message ?? 'SOS',
      createdAt: now,
      milestones: milestones,
      recipients: recipients,
    );
    backend.serverEventsA.insert(0, srvEntry);

    if (!isSandbox) {
      for (var i = 0; i < recipients.length; i++) {
        backend.alertsForB.insert(
          0,
          IncomingSafetyAlert(
            deliveryId: backend.nextUuid('deliv'),
            eventId: eventId,
            senderId: 'user-a',
            senderEmail: 'a@wanderai.test',
            senderDisplayName: 'Du khách A',
            latitude: latitude,
            longitude: longitude,
            message: message,
            deliveryStatus: EmergencyRecipientStatus.pendingDisplay,
            recordedAt: now,
          ),
        );
      }
    }

    return SafetyNetworkResult(
      status: SafetyNetworkSendStatus.sentOnline,
      message: isSandbox
          ? 'Chế độ kiểm thử (Sandbox): Đã ghi nhận kiểm thử lên máy chủ'
          : 'Đã gửi thành công lên máy chủ',
      serverId: eventId,
      rawData: {
        'id': eventId,
        'isSandbox': isSandbox,
        'milestones': milestones.toJson(),
        'recipients': recipients.map((r) => r.toJson()).toList(),
      },
    );
  }
}

class _StubTrustedClient implements SafetyTrustedAlertClient {
  final _InMemoryTrustedSafetyBackend backend;
  final bool isUserB;

  _StubTrustedClient(this.backend, {this.isUserB = false});

  @override
  bool get isEnabled => true;

  @override
  Future<List<PersonalSafetyContact>> fetchServerContacts() async =>
      isUserB ? const [] : List.of(backend.contactsA);

  @override
  Future<PersonalSafetyContact> createContactWithLink({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  }) async {
    final cid = backend.nextUuid('contact');
    final now = DateTime(2026, 12, 1, 12, 55, 0);
    final created = PersonalSafetyContact(
      id: cid,
      serverId: cid,
      name: name,
      phone: phone,
      relation: relation,
      createdAt: now,
      sendStatus: SafetyNetworkSendStatus.sentOnline,
      linkedUserId: 'user-b',
      linkedUserEmail: linkedEmail,
      linkedUserDisplayName: 'Người thân B',
      consentStatus: SafetyContactConsentStatus.pending,
      invitedAt: now,
    );
    backend.contactsA.add(created);
    backend.incomingForB.add(
      IncomingTrustedLinkRequest(
        contactId: cid,
        ownerId: 'user-a',
        ownerEmail: 'a@wanderai.test',
        ownerDisplayName: 'Du khách A',
        contactName: name,
        phone: phone,
        relation: relation,
        consentStatus: SafetyContactConsentStatus.pending,
        invitedAt: now,
      ),
    );
    return created;
  }

  @override
  Future<PersonalSafetyContact> linkContactAccount({
    required String serverContactId,
    required String email,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<List<IncomingTrustedLinkRequest>> fetchIncomingLinks() async =>
      isUserB ? List.of(backend.incomingForB) : const [];

  @override
  Future<PersonalSafetyContact> acceptContactLink(String contactId) async {
    final idx = backend.contactsA.indexWhere((c) => c.serverId == contactId);
    final updated = backend.contactsA[idx].copyWith(
      consentStatus: SafetyContactConsentStatus.accepted,
    );
    backend.contactsA[idx] = updated;
    final bIdx =
        backend.incomingForB.indexWhere((r) => r.contactId == contactId);
    if (bIdx >= 0) {
      final old = backend.incomingForB[bIdx];
      backend.incomingForB[bIdx] = IncomingTrustedLinkRequest(
        contactId: old.contactId,
        ownerId: old.ownerId,
        ownerEmail: old.ownerEmail,
        ownerDisplayName: old.ownerDisplayName,
        contactName: old.contactName,
        phone: old.phone,
        relation: old.relation,
        consentStatus: SafetyContactConsentStatus.accepted,
        invitedAt: old.invitedAt,
        respondedAt: DateTime(2026, 12, 1, 12, 56, 0),
      );
    }
    return updated;
  }

  @override
  Future<PersonalSafetyContact> declineContactLink(String contactId) async {
    throw UnimplementedError();
  }

  @override
  Future<PersonalSafetyContact> revokeContactLink(String contactId) async {
    final idx = backend.contactsA.indexWhere((c) => c.serverId == contactId);
    final updated = backend.contactsA[idx].copyWith(
      consentStatus: SafetyContactConsentStatus.revoked,
    );
    backend.contactsA[idx] = updated;
    backend.alertsForB.removeWhere((a) => a.isUnacknowledged);
    return updated;
  }

  @override
  Future<List<SafetyEventLogEntry>> fetchServerEmergencyEvents() async =>
      isUserB ? const [] : List.of(backend.serverEventsA);

  @override
  Future<SafetyEventLogEntry> resendEmergencyEvent(String eventId) async {
    backend.resendCalls.add(eventId);
    final idx =
        backend.serverEventsA.indexWhere((e) => e.serverId == eventId);
    final updated = backend.serverEventsA[idx].copyWith(
      resendCount: backend.serverEventsA[idx].resendCount + 1,
    );
    backend.serverEventsA[idx] = updated;
    return updated;
  }

  @override
  Future<SafetyEventLogEntry> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  }) async {
    final idx =
        backend.serverEventsA.indexWhere((e) => e.serverId == eventId);
    final existing = backend.serverEventsA[idx];
    final updated = existing.copyWith(
      eventStatus: resolution,
      locationSharingActive: false,
      resolvedAt: DateTime(2026, 12, 1, 13, 5, 0),
    );
    backend.serverEventsA[idx] = updated;
    return updated;
  }

  @override
  Future<List<IncomingSafetyAlert>> fetchIncomingAlerts() async =>
      isUserB ? List.of(backend.alertsForB) : const [];

  @override
  Future<void> markAlertDisplayed(String eventId) async {
    backend.displayedCalls.add(eventId);
    final dispAt = DateTime(2026, 12, 1, 13, 0, 2);
    final aIdx = backend.alertsForB.indexWhere((a) => a.eventId == eventId);
    if (aIdx >= 0) {
      backend.alertsForB[aIdx] = backend.alertsForB[aIdx].copyWith(
        deliveryStatus: EmergencyRecipientStatus.displayed,
        displayedAt: dispAt,
      );
    }
    final eIdx =
        backend.serverEventsA.indexWhere((e) => e.serverId == eventId);
    if (eIdx >= 0) {
      final ev = backend.serverEventsA[eIdx];
      final oldM = ev.milestones!;
      backend.serverEventsA[eIdx] = ev.copyWith(
        milestones: EmergencyEventMilestones(
          serverRecordedReached: true,
          serverRecordedAt: oldM.serverRecordedAt,
          deviceDisplayedReached: true,
          deviceDisplayedAt: dispAt,
          deviceDisplayedCount: 1,
          totalRecipients: 1,
          acknowledgedReached: oldM.acknowledgedReached,
          acknowledgedAt: oldM.acknowledgedAt,
          acknowledgedCount: oldM.acknowledgedCount,
        ),
        recipients: ev.recipients
            .map(
              (r) => EmergencyRecipientProgress(
                recipientUserId: r.recipientUserId,
                recipientDisplayName: r.recipientDisplayName,
                recipientEmail: r.recipientEmail,
                status: EmergencyRecipientStatus.displayed,
                dispatchedAt: r.dispatchedAt,
                displayedAt: dispAt,
              ),
            )
            .toList(),
      );
    }
  }

  @override
  Future<void> acknowledgeAlert(String eventId) async {
    backend.acknowledgedCalls.add(eventId);
    final ackAt = DateTime(2026, 12, 1, 13, 0, 5);
    final aIdx = backend.alertsForB.indexWhere((a) => a.eventId == eventId);
    if (aIdx >= 0) {
      backend.alertsForB[aIdx] = backend.alertsForB[aIdx].copyWith(
        deliveryStatus: EmergencyRecipientStatus.acknowledged,
        displayedAt: backend.alertsForB[aIdx].displayedAt ?? ackAt,
        acknowledgedAt: ackAt,
      );
    }
    final eIdx =
        backend.serverEventsA.indexWhere((e) => e.serverId == eventId);
    if (eIdx >= 0) {
      final ev = backend.serverEventsA[eIdx];
      final oldM = ev.milestones!;
      backend.serverEventsA[eIdx] = ev.copyWith(
        milestones: EmergencyEventMilestones(
          serverRecordedReached: true,
          serverRecordedAt: oldM.serverRecordedAt,
          deviceDisplayedReached: true,
          deviceDisplayedAt: oldM.deviceDisplayedAt ?? ackAt,
          deviceDisplayedCount: 1,
          totalRecipients: 1,
          acknowledgedReached: true,
          acknowledgedAt: ackAt,
          acknowledgedCount: 1,
        ),
        recipients: ev.recipients
            .map(
              (r) => EmergencyRecipientProgress(
                recipientUserId: r.recipientUserId,
                recipientDisplayName: r.recipientDisplayName,
                recipientEmail: r.recipientEmail,
                status: EmergencyRecipientStatus.acknowledged,
                dispatchedAt: r.dispatchedAt,
                displayedAt: r.displayedAt ?? ackAt,
                acknowledgedAt: ackAt,
              ),
            )
            .toList(),
      );
    }
  }
}

class _NoopNotificationsNotifier extends NotificationsNotifier {
  _NoopNotificationsNotifier(super.repo);

  @override
  Future<void> load({bool silent = false}) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'A links B -> B accepts consent -> Sandbox stays control -> Real SOS walks Mốc 1 -> Mốc 2 (B displays) -> Resend same eventId -> Mốc 3 (B acknowledges) -> A revokes link',
    (tester) async {
      final backend = _InMemoryTrustedSafetyBackend();
      final locSvc = FakeLocationService();

      // 1. Mount Device A SafetyTabView
      final containerA = ProviderContainer(
        overrides: [
          authRepositoryProvider
              .overrideWithValue(_AlwaysAuthenticatedAuthRepo()),
          safetyScopeOverrideProvider.overrideWithValue('user:user-a'),
          safetyNetworkClientProvider
              .overrideWithValue(_StubNetworkClientForA(backend)),
          safetyTrustedAlertClientProvider
              .overrideWithValue(_StubTrustedClient(backend, isUserB: false)),
          locationServiceProvider.overrideWithValue(locSvc),
        ],
      );
      addTearDown(containerA.dispose);
      containerA.read(authProvider);
      await tester.pump();
      await containerA.read(safetyProvider.notifier).load();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerA,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SafetyTabView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // A adds contact linked to B's email -> PENDING ("Chờ B đồng ý")
      await containerA.read(safetyProvider.notifier).addContact(
            name: 'Người thân B',
            phone: '0902345678',
            relation: 'family',
            linkedEmail: 'b@wanderai.test',
          );
      await tester.pumpAndSettle();
      expect(find.text('Chờ B đồng ý'), findsOneWidget);

      // 2. Mount Device B SafetyTabView -> B sees consent request and accepts!
      final containerB = ProviderContainer(
        overrides: [
          authRepositoryProvider
              .overrideWithValue(_AlwaysAuthenticatedAuthRepo()),
          safetyScopeOverrideProvider.overrideWithValue('user:user-b'),
          safetyNetworkClientProvider
              .overrideWithValue(_StubNetworkClientForA(backend)),
          safetyTrustedAlertClientProvider
              .overrideWithValue(_StubTrustedClient(backend, isUserB: true)),
          locationServiceProvider.overrideWithValue(locSvc),
          notificationsProvider.overrideWith(
            (ref) => _NoopNotificationsNotifier(
              ref.watch(notificationRepositoryProvider),
            ),
          ),
        ],
      );
      addTearDown(containerB.dispose);
      containerB.read(authProvider);
      await tester.pump();
      await containerB.read(safetyProvider.notifier).load();

      final contactServerId = backend.contactsA.single.serverId!;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerB,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SafetyTabView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(Key('safety_accept_link_$contactServerId')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(Key('safety_accept_link_$contactServerId')));
      await tester.pumpAndSettle();
      expect(find.text('Đã đồng ý nhận cảnh báo'), findsWidgets);

      // 3. Switch back to Device A: sync -> contact shows "Đã đồng ý nhận cảnh báo"
      await containerA.read(safetyProvider.notifier).syncLiveSafetyState();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerA,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SafetyTabView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Đã đồng ý nhận cảnh báo'), findsOneWidget);

      // Sandbox control case: trigger SOS while Sandbox ON -> B gets 0 alerts!
      await tester.tap(find.byKey(const Key('safety_sos_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety_confirm_proceed')));
      await tester.pumpAndSettle();
      expect(find.text('Đối chứng Sandbox'), findsWidgets);
      expect(backend.alertsForB, isEmpty);

      // Turn Sandbox OFF -> trigger REAL SOS -> Milestone 1 reached, M2 & M3 waiting!
      await tester.tap(find.byKey(const Key('safety_sandbox_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety_sos_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('safety_confirm_proceed')));
      await tester.pumpAndSettle();

      final realEventId =
          backend.serverEventsA.firstWhere((e) => !e.isSandbox).serverId!;
      expect(find.textContaining('eventId:'), findsNothing);
      expect(find.textContaining('Mốc 1 · Máy chủ ghi nhận sự kiện'), findsWidgets);
      expect(find.text('Chờ thiết bị B hiển thị cảnh báo...'), findsWidgets);
      expect(find.text('Chờ B bấm xác nhận đã xem...'), findsWidgets);

      // 4. Mount Device B inside NotificationAutoSyncHost (foreground) -> Banner displays & auto-reports Mốc 2!
      await containerB.read(safetyProvider.notifier).syncLiveSafetyState();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerB,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const NotificationAutoSyncHost(
              enabled: true,
              child: Scaffold(body: Center(child: Text('Màn hình chính B'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(Key('global_incoming_sos_banner_$realEventId')),
        findsOneWidget,
      );
      expect(find.textContaining('eventId:'), findsNothing);
      expect(backend.displayedCalls, contains(realEventId));

      // Verify Device A UI now shows Mốc 1 = ĐẠT, Mốc 2 = ĐẠT, Mốc 3 = Chờ!
      await containerA.read(safetyProvider.notifier).syncLiveSafetyState();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerA,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SafetyTabView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chờ thiết bị B hiển thị cảnh báo...'), findsNothing);
      expect(find.textContaining('ĐẠT lúc 13:00:02 (1/1)'), findsWidgets);
      expect(find.text('Chờ B bấm xác nhận đã xem...'), findsWidgets);

      // Resend same event on A -> keeps exact same eventId & increments resendCount!
      final resendBtn = find.byKey(Key('safety_top_resend_$realEventId'));
      await tester.ensureVisible(resendBtn);
      await tester.pumpAndSettle();
      await tester.tap(resendBtn);
      await tester.pumpAndSettle();
      expect(backend.resendCalls, [realEventId]);
      expect(find.text('Đã gửi lại: 1 lần'), findsWidgets);

      // 5. Device B taps "Xác nhận đã xem" -> Mốc 3 reached!
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerB,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const NotificationAutoSyncHost(
              enabled: true,
              child: Scaffold(body: Center(child: Text('Màn hình chính B'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('global_ack_sos_button_$realEventId')));
      await tester.pumpAndSettle();
      expect(backend.acknowledgedCalls, [realEventId]);
      expect(
        find.byKey(Key('global_incoming_sos_banner_$realEventId')),
        findsNothing,
      );

      // Verify Device A UI now shows ALL 3 milestones = ĐẠT!
      await containerA.read(safetyProvider.notifier).syncLiveSafetyState();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerA,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SafetyTabView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chờ B bấm xác nhận đã xem...'), findsNothing);
      expect(find.textContaining('ĐẠT lúc 13:00:05 (1/1)'), findsWidgets);

      // 6. A revokes link -> badge becomes "Đã thu hồi liên kết"
      final contactLocalId = containerA.read(safetyProvider).contacts.single.id;
      await containerA
          .read(safetyProvider.notifier)
          .revokeContactLink(contactLocalId);
      await tester.pumpAndSettle();
      expect(find.text('Đã thu hồi liên kết'), findsOneWidget);
    },
  );

  testWidgets(
    'TalkBack accessibility on Home: incoming SOS banner exposes spoken summary + >=48x48dp Xác nhận đã xem button in semantics tree, ordered before Home AppBar, and transfers focus to NotificationBellButton after acknowledgment',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final semanticsHandle = tester.ensureSemantics();
      try {

      final backend = _InMemoryTrustedSafetyBackend();
      final locSvc = FakeLocationService();
      const eventId = 'sos-talkback-0000-4000-8000-000000000099';
      backend.alertsForB.add(
        IncomingSafetyAlert(
          deliveryId: 'deliv-talkback-99',
          eventId: eventId,
          senderId: 'user-a',
          senderDisplayName: 'Người dùng A',
          senderEmail: 'a@wanderai.test',
          latitude: 20.95120,
          longitude: 107.08230,
          message: 'Cần hỗ trợ y tế tại Bãi Cháy',
          deliveryStatus: EmergencyRecipientStatus.pendingDisplay,
          recordedAt: DateTime.utc(2026, 12, 2, 5, 0),
        ),
      );

      final containerB = ProviderContainer(
        overrides: [
          authRepositoryProvider
              .overrideWithValue(_AlwaysAuthenticatedAuthRepo()),
          safetyScopeOverrideProvider.overrideWithValue('user:user-b'),
          safetyNetworkClientProvider
              .overrideWithValue(_StubNetworkClientForA(backend)),
          safetyTrustedAlertClientProvider
              .overrideWithValue(_StubTrustedClient(backend, isUserB: true)),
          locationServiceProvider.overrideWithValue(locSvc),
          notificationsProvider.overrideWith(
            (ref) => _NoopNotificationsNotifier(
              ref.watch(notificationRepositoryProvider),
            ),
          ),
        ],
      );
      addTearDown(containerB.dispose);
      containerB.read(authProvider);
      await tester.pump();
      await containerB.read(safetyProvider.notifier).syncLiveSafetyState();

      // Mount Device B Home shell with inner Scaffold + AppBar + NotificationBellButton
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerB,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: NotificationAutoSyncHost(
                enabled: true,
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('GoMate'),
                    actions: const [NotificationBellButton()],
                  ),
                  body: const Center(child: Text('Nội dung trang chủ Khám phá')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify alert content node is exposed in the accessibility tree with full Vietnamese summary
      final alertContentFinder =
          find.byKey(const Key('global_sos_content_semantics_$eventId'));
      expect(alertContentFinder, findsOneWidget);
      final alertSemantics = tester.getSemantics(alertContentFinder);
      expect(
        alertSemantics.label,
        allOf(
          contains('Cảnh báo SOS khẩn cấp từ Người dùng A'),
          contains('Người gửi: Người dùng A'),
          contains('Nội dung cảnh báo: Cần hỗ trợ y tế tại Bãi Cháy'),
        ),
      );
      // ignore: deprecated_member_use
      expect(alertSemantics.hasFlag(SemanticsFlag.isLiveRegion), isTrue);
      // ignore: deprecated_member_use
      expect(alertSemantics.hasFlag(SemanticsFlag.isFocusable), isTrue);

      // 2. Verify "Xác nhận đã xem" button is exposed as an enabled tappable button >= 48x48dp
      final ackBtnFinder =
          find.byKey(const Key('global_ack_sos_button_$eventId'));
      expect(ackBtnFinder, findsOneWidget);
      final ackSize = tester.getSize(ackBtnFinder);
      expect(ackSize.width, greaterThanOrEqualTo(48.0));
      expect(ackSize.height, greaterThanOrEqualTo(48.0));

      final ackSemantics = tester.getSemantics(ackBtnFinder);
      expect(ackSemantics.label, contains('Xác nhận đã xem'));
      // ignore: deprecated_member_use
      expect(ackSemantics.hasFlag(SemanticsFlag.isButton), isTrue);
      // ignore: deprecated_member_use
      expect(ackSemantics.hasFlag(SemanticsFlag.isEnabled), isTrue);
      expect(
        ackSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );

      // 3. Verify TalkBack traversal order: Alert Summary -> Xác nhận đã xem -> Mở tab An toàn -> Home AppBar
      final collectedLabels = <String>[];
      void collectInTraversalOrder(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.label.trim().isNotEmpty) {
          collectedLabels.add(data.label.trim());
        }
        node.visitChildren((child) {
          collectInTraversalOrder(child);
          return true;
        });
      }

      final semanticsOwner = ackSemantics.owner!;
      collectInTraversalOrder(semanticsOwner.rootSemanticsNode!);

      final summaryIdx = collectedLabels.indexWhere(
        (l) => l.contains('Cảnh báo SOS khẩn cấp từ'),
      );
      final ackIdx = collectedLabels.indexWhere(
        (l) => l.contains('Xác nhận đã xem'),
      );
      final openSafetyIdx = collectedLabels.indexWhere(
        (l) => l.contains('Mở tab An toàn'),
      );
      final homeTitleIdx = collectedLabels.indexWhere(
        (l) => l == 'GoMate',
      );

      expect(summaryIdx, isNonNegative);
      expect(ackIdx, greaterThan(summaryIdx));
      expect(openSafetyIdx, greaterThan(ackIdx));
      expect(homeTitleIdx, greaterThan(openSafetyIdx));

      // 4. Perform TalkBack semantic tap on "Xác nhận đã xem" -> banner unmounts & focus lands on NotificationBellButton!
      semanticsOwner.performAction(
        ackSemantics.id,
        SemanticsAction.tap,
      );
      await tester.pumpAndSettle();

      expect(backend.acknowledgedCalls, contains(eventId));
      expect(
        find.byKey(const Key('global_incoming_sos_banner_$eventId')),
        findsNothing,
      );
      final bellFocusNode = containerB.read(notificationBellFocusNodeProvider);
      expect(bellFocusNode.hasFocus, isTrue);
      } finally {
        semanticsHandle.dispose();
      }
    },
  );

  testWidgets(
    'T2 TalkBack Home reproduction & fix: dynamic first appearance on Home does not remount child, survives Android redraws + background polls, and A receives acknowledged milestone of same eventId',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final semanticsHandle = tester.ensureSemantics();
      try {
        final backend = _InMemoryTrustedSafetyBackend();
        final locSvc = FakeLocationService();

        final containerA = ProviderContainer(
          overrides: [
            authRepositoryProvider
                .overrideWithValue(_AlwaysAuthenticatedAuthRepo()),
            safetyScopeOverrideProvider.overrideWithValue('user:user-a'),
            safetyInitialSandboxModeProvider.overrideWithValue(false),
            safetyNetworkClientProvider
                .overrideWithValue(_StubNetworkClientForA(backend)),
            safetyTrustedAlertClientProvider
                .overrideWithValue(_StubTrustedClient(backend, isUserB: false)),
            locationServiceProvider.overrideWithValue(locSvc),
          ],
        );
        addTearDown(containerA.dispose);
        containerA.read(authProvider);
        await tester.pump();
        await containerA.read(safetyProvider.notifier).syncLiveSafetyState();

        // Link & accept B so A -> B live SOS alert routes with same eventId
        await containerA.read(safetyProvider.notifier).addContact(
              name: 'Trần Thu B',
              phone: '0912345678',
              relation: 'friend',
              linkedEmail: 'b@wanderai.test',
            );

        final containerB = ProviderContainer(
          overrides: [
            authRepositoryProvider
                .overrideWithValue(_AlwaysAuthenticatedAuthRepo()),
            safetyScopeOverrideProvider.overrideWithValue('user:user-b'),
            safetyNetworkClientProvider
                .overrideWithValue(_StubNetworkClientForA(backend)),
            safetyTrustedAlertClientProvider
                .overrideWithValue(_StubTrustedClient(backend, isUserB: true)),
            locationServiceProvider.overrideWithValue(locSvc),
            notificationsProvider.overrideWith(
              (ref) => _NoopNotificationsNotifier(
                ref.watch(notificationRepositoryProvider),
              ),
            ),
          ],
        );
        addTearDown(containerB.dispose);
        containerB.read(authProvider);
        await tester.pump();
        await containerB.read(safetyProvider.notifier).syncLiveSafetyState();
        final linkId =
            containerB.read(safetyProvider).incomingLinks.single.contactId;
        await containerB.read(safetyProvider.notifier).acceptIncomingLink(linkId);

        // Mount Device B Home BEFORE any SOS alert exists (0 unacknowledged alerts)
        var homeMountCount = 0;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: containerB,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: NotificationAutoSyncHost(
                  enabled: true,
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => _MountCountingHomeStub(
                        onInit: () => homeMountCount++,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(homeMountCount, 1);

        // Device A triggers live SOS -> eventId recorded
        final createdA = await containerA
            .read(safetyProvider.notifier)
            .triggerEmergencyAction(
              actionType: 'sos',
              targetNumber: '112',
              targetLabel: 'Cứu nạn khẩn cấp tại Hạ Long',
              latitude: 20.95092,
              longitude: 107.08236,
            );
        final eventId = createdA!.serverId!;

        // Device B receives alert on Home for the FIRST time
        await containerB.read(safetyProvider.notifier).syncLiveSafetyState();
        await tester.pumpAndSettle();

        // Home child must NOT be unmounted/remounted when banner appears!
        expect(homeMountCount, 1);
        expect(backend.displayedCalls, contains(eventId));

        void verifyTalkBackSemanticsIntact() {
          final summarySemantics = tester.getSemantics(
            find.byKey(Key('global_sos_content_semantics_$eventId')),
          );
          expect(summarySemantics.label, contains('Người gửi:'));
          expect(summarySemantics.label, contains('Nội dung cảnh báo:'));
          // ignore: deprecated_member_use
          expect(summarySemantics.hasFlag(SemanticsFlag.isFocusable), isTrue);

          final ackSemantics = tester.getSemantics(
            find.byKey(Key('global_ack_sos_button_$eventId')),
          );
          expect(ackSemantics.label, contains('Xác nhận đã xem'));
          // ignore: deprecated_member_use
          expect(ackSemantics.hasFlag(SemanticsFlag.isButton), isTrue);
          // ignore: deprecated_member_use
          expect(ackSemantics.hasFlag(SemanticsFlag.isEnabled), isTrue);
          expect(
            ackSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          // Also verify rootSemanticsNode traversal is NOT wiped by nested ShellRoute Navigator's RenderBlockSemantics!
          final rootNode =
              // ignore: deprecated_member_use
              tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
          final treeLabels = <String>[];
          void walk(SemanticsNode n) {
            final d = n.getSemanticsData();
            if (d.label.isNotEmpty) treeLabels.add(d.label);
            n.visitChildren((c) {
              walk(c);
              return true;
            });
          }
          walk(rootNode);
          expect(
            treeLabels.any((l) => l.contains('Cảnh báo SOS khẩn cấp từ')),
            isTrue,
          );
          expect(
            treeLabels.any((l) => l.contains('Xác nhận đã xem')),
            isTrue,
          );
        }

        // Check on first appearance
        verifyTalkBackSemanticsIntact();

        // Simulate Android window/metrics redraw + repeated background poll
        tester.view.physicalSize = const Size(1080, 2200);
        addTearDown(tester.view.resetPhysicalSize);
        tester.binding.handleMetricsChanged();
        await containerB
            .read(safetyProvider.notifier)
            .syncLiveSafetyState(silent: true);
        await tester.pumpAndSettle();

        // Check after Android redraw
        expect(homeMountCount, 1);
        verifyTalkBackSemanticsIntact();

        // Activate "Xác nhận đã xem" via TalkBack SemanticsAction.tap directly on Home
        final ackNode = tester.getSemantics(
          find.byKey(Key('global_ack_sos_button_$eventId')),
        );
        ackNode.owner!.performAction(ackNode.id, SemanticsAction.tap);
        await tester.pumpAndSettle();

        expect(
          find.byKey(Key('global_incoming_sos_banner_$eventId')),
          findsNothing,
        );
        expect(homeMountCount, 1);

        // Verify Device A receives exact acknowledged milestone for the SAME eventId
        await containerA.read(safetyProvider.notifier).syncLiveSafetyState();
        final updatedEventOnA = containerA
            .read(safetyProvider)
            .events
            .singleWhere((e) => e.serverId == eventId);
        expect(updatedEventOnA.milestones?.serverRecordedReached, isTrue);
        expect(updatedEventOnA.milestones?.deviceDisplayedReached, isTrue);
        expect(updatedEventOnA.milestones?.acknowledgedReached, isTrue);
      } finally {
        semanticsHandle.dispose();
      }
    },
  );
}

class _MountCountingHomeStub extends StatefulWidget {
  final VoidCallback onInit;
  const _MountCountingHomeStub({required this.onInit});

  @override
  State<_MountCountingHomeStub> createState() => _MountCountingHomeStubState();
}

class _MountCountingHomeStubState extends State<_MountCountingHomeStub> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('GoMate'),
        actions: const [NotificationBellButton()],
      ),
      body: const Center(child: Text('Trang chủ Khám phá')),
    );
  }
}
