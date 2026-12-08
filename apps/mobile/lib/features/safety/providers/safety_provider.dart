import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_error.dart';
import '../../auth/providers/auth_provider.dart';
import '../../places/data/navigation_service.dart';
import '../../profile/providers/profile_provider.dart';
import '../data/safety_models.dart';
import '../data/safety_repository.dart';
import '../data/safety_trusted_alert_client.dart';

/// Optional explicit scope override for isolated unit/widget testing.
final safetyScopeOverrideProvider = Provider<String?>((ref) => null);

/// Initial sandbox mode setting when no persisted user preference exists yet.
final safetyInitialSandboxModeProvider = Provider<bool>((ref) => true);

final bool _isFlutterTestEnv =
    Platform.environment.containsKey('FLUTTER_TEST');

/// Auto-refresh interval for live SOS milestone & trusted link polling while foregrounded.
final safetyPollIntervalProvider = Provider<Duration?>((ref) {
  if (_isFlutterTestEnv) return null;
  return const Duration(seconds: 2);
});

class SafetyState {
  final bool isLoading;
  final bool hasLoaded;
  final bool isOffline;
  final bool isSandboxMode;
  final bool isTriggerInFlight;
  final bool isSavingData;
  final String scopeKey;
  final EmergencyDirectoryBundle directoryBundle;
  final List<PersonalSafetyContact> contacts;
  final List<SafetyCheckinNote> notes;
  final List<SafetyEventLogEntry> events;
  final List<IncomingTrustedLinkRequest> incomingLinks;
  final List<IncomingSafetyAlert> incomingAlerts;
  final SafetyNetworkSendStatus? lastActionStatus;
  final String? lastActionBannerMessage;
  final String? errorMessage;

  const SafetyState({
    required this.isLoading,
    required this.hasLoaded,
    required this.isOffline,
    required this.isSandboxMode,
    required this.isTriggerInFlight,
    required this.isSavingData,
    required this.scopeKey,
    required this.directoryBundle,
    required this.contacts,
    required this.notes,
    required this.events,
    this.incomingLinks = const [],
    this.incomingAlerts = const [],
    this.lastActionStatus,
    this.lastActionBannerMessage,
    this.errorMessage,
  });

  factory SafetyState.initial({
    EmergencyDirectoryBundle? directoryBundle,
    bool isSandboxMode = true,
  }) {
    return SafetyState(
      isLoading: false,
      hasLoaded: false,
      isOffline: false,
      isSandboxMode: isSandboxMode,
      isTriggerInFlight: false,
      isSavingData: false,
      scopeKey: 'guest',
      directoryBundle: directoryBundle ?? EmergencyDirectoryBundle.fallback(),
      contacts: const [],
      notes: const [],
      events: const [],
      incomingLinks: const [],
      incomingAlerts: const [],
    );
  }

  bool get hasPersonalData =>
      contacts.isNotEmpty || notes.isNotEmpty || events.isNotEmpty;

  List<IncomingSafetyAlert> get unacknowledgedAlerts =>
      incomingAlerts.where((a) => a.isUnacknowledged).toList();

  List<EmergencyDirectoryEntry> get directory => directoryBundle.entries;

  List<EmergencyDirectoryEntry> get nationalEntries => directory
      .where((e) => e.category == EmergencyCategory.emergencyNational)
      .toList();

  List<EmergencyDirectoryEntry> get protectionEntries => directory
      .where((e) => e.category == EmergencyCategory.protectionSocial)
      .toList();

  List<EmergencyDirectoryEntry> get touristSupportEntries => directory
      .where((e) => e.category == EmergencyCategory.touristSupport)
      .toList();

  SafetyState copyWith({
    bool? isLoading,
    bool? hasLoaded,
    bool? isOffline,
    bool? isSandboxMode,
    bool? isTriggerInFlight,
    bool? isSavingData,
    String? scopeKey,
    EmergencyDirectoryBundle? directoryBundle,
    List<PersonalSafetyContact>? contacts,
    List<SafetyCheckinNote>? notes,
    List<SafetyEventLogEntry>? events,
    List<IncomingTrustedLinkRequest>? incomingLinks,
    List<IncomingSafetyAlert>? incomingAlerts,
    SafetyNetworkSendStatus? lastActionStatus,
    String? lastActionBannerMessage,
    String? errorMessage,
    bool clearError = false,
    bool clearLastAction = false,
  }) {
    return SafetyState(
      isLoading: isLoading ?? this.isLoading,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      isOffline: isOffline ?? this.isOffline,
      isSandboxMode: isSandboxMode ?? this.isSandboxMode,
      isTriggerInFlight: isTriggerInFlight ?? this.isTriggerInFlight,
      isSavingData: isSavingData ?? this.isSavingData,
      scopeKey: scopeKey ?? this.scopeKey,
      directoryBundle: directoryBundle ?? this.directoryBundle,
      contacts: contacts ?? this.contacts,
      notes: notes ?? this.notes,
      events: events ?? this.events,
      incomingLinks: incomingLinks ?? this.incomingLinks,
      incomingAlerts: incomingAlerts ?? this.incomingAlerts,
      lastActionStatus: clearLastAction
          ? null
          : (lastActionStatus ?? this.lastActionStatus),
      lastActionBannerMessage: clearLastAction
          ? null
          : (lastActionBannerMessage ?? this.lastActionBannerMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SafetyNotifier extends StateNotifier<SafetyState> {
  final Ref _ref;
  final SafetyRepository _repo;
  final SafetyNetworkClient _networkClient;
  final SafetyTrustedAlertClient _trustedAlertClient;
  final bool _defaultSandboxMode;
  final String? _scopeOverride;

  bool _inFlightLock = false;
  bool _isMutationInFlight = false;
  bool _liveSyncInFlight = false;
  int _sessionEpoch = 0;
  int _loadSeq = 0;
  int _idCounter = 0;
  final Set<String> _reportedDisplayedEventIds = <String>{};

  SafetyNotifier(
    this._ref,
    this._repo,
    this._networkClient, {
    SafetyTrustedAlertClient trustedAlertClient =
        const DisabledSafetyTrustedAlertClient(),
    bool defaultSandboxMode = true,
    String? scopeOverride,
  })  : _trustedAlertClient = trustedAlertClient,
        _defaultSandboxMode = defaultSandboxMode,
        _scopeOverride = scopeOverride,
        super(SafetyState.initial(isSandboxMode: defaultSandboxMode));

  bool get _isAuthenticated =>
      _ref.read(authProvider).status == AuthStatus.authenticated;

  String? get _loadedProfileUserId {
    if (!_ref.exists(profileProvider)) return null;
    return _ref.read(profileProvider).user?.id;
  }

  String _nextId(String prefix) {
    _idCounter++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  SafetyUserStoreSnapshot _currentSnapshot() {
    return SafetyUserStoreSnapshot(
      contacts: state.contacts,
      notes: state.notes,
      events: state.events,
      isSandboxMode: state.isSandboxMode,
    );
  }

  List<PersonalSafetyContact> _mergeContacts(
    List<PersonalSafetyContact> local,
    List<PersonalSafetyContact> server,
  ) {
    final localUnsynced = local.where((c) => c.serverId == null).toList();
    final localByServerId = {
      for (final c in local)
        if (c.serverId != null && c.serverId!.isNotEmpty) c.serverId!: c,
    };
    final mergedServer = server.map((srv) {
      final prev = srv.serverId != null ? localByServerId[srv.serverId!] : null;
      return prev != null ? srv.copyWith(id: prev.id) : srv;
    }).toList();
    return [...mergedServer, ...localUnsynced];
  }

  List<SafetyEventLogEntry> _mergeEvents(
    List<SafetyEventLogEntry> local,
    List<SafetyEventLogEntry> server,
  ) {
    final serverById = {
      for (final ev in server)
        if (ev.serverId != null && ev.serverId!.isNotEmpty) ev.serverId!: ev,
    };
    final serverByClientReqId = {
      for (final ev in server)
        if (ev.clientRequestId != null && ev.clientRequestId!.isNotEmpty)
          ev.clientRequestId!: ev,
    };
    final seenServerIds = <String>{};
    final updatedLocal = <SafetyEventLogEntry>[];

    for (final loc in local) {
      final sid = loc.serverId;
      SafetyEventLogEntry? matchedSrv;
      if (sid != null && serverById.containsKey(sid)) {
        matchedSrv = serverById[sid];
      } else if (loc.clientRequestId != null &&
          serverByClientReqId.containsKey(loc.clientRequestId)) {
        matchedSrv = serverByClientReqId[loc.clientRequestId!];
      }

      if (matchedSrv != null && matchedSrv.serverId != null) {
        seenServerIds.add(matchedSrv.serverId!);
        final nextCancelled = matchedSrv.isCancelledOrResolved;
        updatedLocal.add(
          loc.copyWith(
            serverId: matchedSrv.serverId,
            sendStatus: matchedSrv.sendStatus,
            statusMessage: nextCancelled
                ? (matchedSrv.serverCancelSummaryVi ?? matchedSrv.statusMessage)
                : loc.statusMessage,
            milestones: matchedSrv.milestones,
            recipients: matchedSrv.recipients,
            resendCount: matchedSrv.resendCount,
            lastResentAt: matchedSrv.lastResentAt,
            eventStatus: matchedSrv.eventStatus,
            locationSharingActive: matchedSrv.locationSharingActive,
            resolvedAt: matchedSrv.resolvedAt,
            cancelPendingConfirmation:
                nextCancelled ? false : loc.cancelPendingConfirmation,
            serverCancelSummaryVi:
                matchedSrv.serverCancelSummaryVi ?? loc.serverCancelSummaryVi,
          ),
        );
      } else {
        updatedLocal.add(loc);
      }
    }

    final brandNewFromServer = server
        .where((s) => s.serverId != null && !seenServerIds.contains(s.serverId))
        .toList();

    final combined = [...brandNewFromServer, ...updatedLocal];
    combined.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return combined;
  }

  Future<void> load({bool checkConnectivity = true}) async {
    final epoch = _sessionEpoch;
    final seq = ++_loadSeq;
    state = state.copyWith(isLoading: true, clearError: true);

    final scopeKey = await _repo.resolveScope(
      isAuthenticated: _isAuthenticated,
      loadedProfileUserId: _loadedProfileUserId,
      overrideScope: _scopeOverride,
    );
    if (!mounted || seq != _loadSeq || epoch != _sessionEpoch) return;

    final bundle = await _repo.loadEmergencyDirectory();
    if (!mounted || seq != _loadSeq || epoch != _sessionEpoch) return;

    final snapshot = await _repo.loadUserStore(scopeKey);
    if (!mounted || seq != _loadSeq || epoch != _sessionEpoch) return;

    final isOnline = checkConnectivity
        ? await _networkClient.checkReachability()
        : !state.isOffline;

    if (!mounted || seq != _loadSeq || epoch != _sessionEpoch) return;

    state = state.copyWith(
      isLoading: false,
      hasLoaded: true,
      isOffline: !isOnline,
      scopeKey: scopeKey,
      directoryBundle: bundle,
      contacts: snapshot.contacts,
      notes: snapshot.notes,
      events: snapshot.events,
      isSandboxMode: snapshot.isSandboxMode ?? _defaultSandboxMode,
    );

    if (isOnline && _isAuthenticated && _trustedAlertClient.isEnabled) {
      await syncLiveSafetyState(silent: true);
    }
  }

  Future<void> syncLiveSafetyState({bool silent = true}) async {
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return;
    if (_liveSyncInFlight) return;
    final epoch = _sessionEpoch;
    _liveSyncInFlight = true;
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return;

      final results = await Future.wait<dynamic>([
        _trustedAlertClient.fetchServerContacts(),
        _trustedAlertClient.fetchIncomingLinks(),
        _trustedAlertClient.fetchServerEmergencyEvents(),
        _trustedAlertClient.fetchIncomingAlerts(),
      ]);
      if (!mounted || epoch != _sessionEpoch) return;

      final srvContacts = results[0] as List<PersonalSafetyContact>;
      final incomingLinks = results[1] as List<IncomingTrustedLinkRequest>;
      final srvEvents = results[2] as List<SafetyEventLogEntry>;
      final incomingAlerts = results[3] as List<IncomingSafetyAlert>;

      final mergedContacts = _mergeContacts(state.contacts, srvContacts);
      final mergedEvents = _mergeEvents(state.events, srvEvents);

      await _repo.saveUserStore(
        scopeKey,
        _currentSnapshot().copyWith(
          contacts: mergedContacts,
          events: mergedEvents,
        ),
      );
      if (!mounted || epoch != _sessionEpoch) return;

      state = state.copyWith(
        scopeKey: scopeKey,
        isOffline: false,
        contacts: mergedContacts,
        events: mergedEvents,
        incomingLinks: incomingLinks,
        incomingAlerts: incomingAlerts,
      );
    } catch (e) {
      if (!silent && mounted && epoch == _sessionEpoch) {
        final msg = e is DioException
            ? (ApiErrorDetails.fromDioException(e).message ??
                'Không thể đồng bộ dữ liệu an toàn.')
            : 'Không thể đồng bộ dữ liệu an toàn.';
        state = state.copyWith(errorMessage: msg);
      }
    } finally {
      _liveSyncInFlight = false;
    }
  }

  Future<void> refreshConnectivity() async {
    final epoch = _sessionEpoch;
    final seq = _loadSeq;
    final online = await _networkClient.checkReachability();
    if (!mounted || seq != _loadSeq || epoch != _sessionEpoch) return;
    state = state.copyWith(isOffline: !online);
    if (online && _isAuthenticated && _trustedAlertClient.isEnabled) {
      await syncLiveSafetyState(silent: true);
    }
  }

  Future<void> setSandboxMode(bool enabled) async {
    final epoch = _sessionEpoch;
    final scopeKey = state.scopeKey;
    state = state.copyWith(
      isSandboxMode: enabled,
      clearError: true,
    );
    final snapshot = _currentSnapshot();
    if (!mounted || epoch != _sessionEpoch) return;
    await _repo.saveUserStore(scopeKey, snapshot);
  }

  Future<bool> addContact({
    required String name,
    required String phone,
    required String relation,
    String? linkedEmail,
  }) async {
    final epoch = _sessionEpoch;
    if (_isMutationInFlight || state.isSavingData) {
      return false;
    }

    final cleanName = name.trim();
    final cleanPhone = phone.trim();
    final cleanRelation = relation.trim().isEmpty ? 'family' : relation.trim();
    final cleanEmail = linkedEmail?.trim().toLowerCase();

    if (cleanName.isEmpty || cleanPhone.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Vui lòng nhập đầy đủ tên và số điện thoại liên hệ.',
      );
      return false;
    }

    if (state.contacts.length >= kMaxPersonalSafetyContacts) {
      state = state.copyWith(
        errorMessage:
            'Chỉ lưu tối đa $kMaxPersonalSafetyContacts người liên hệ tin cậy.',
      );
      return false;
    }

    _isMutationInFlight = true;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return false;

      if (cleanEmail != null &&
          cleanEmail.isNotEmpty &&
          _isAuthenticated &&
          _trustedAlertClient.isEnabled) {
        try {
          final created = await _trustedAlertClient.createContactWithLink(
            name: cleanName,
            phone: cleanPhone,
            relation: cleanRelation,
            linkedEmail: cleanEmail,
          );
          if (!mounted || epoch != _sessionEpoch) return false;
          final contact = created.copyWith(
            id: _nextId('contact'),
            statusMessage:
                'Đã gửi lời mời liên kết tới $cleanEmail (chờ đồng ý)',
          );
          final updatedContacts = [...state.contacts, contact];
          await _repo.saveUserStore(
            scopeKey,
            _currentSnapshot().copyWith(contacts: updatedContacts),
          );
          if (!mounted || epoch != _sessionEpoch) return false;
          state = state.copyWith(
            isSavingData: false,
            scopeKey: scopeKey,
            contacts: updatedContacts,
            lastActionStatus: SafetyNetworkSendStatus.sentOnline,
            lastActionBannerMessage:
                'Đã lưu "$cleanName" và gửi yêu cầu đồng ý nhận cảnh báo tới $cleanEmail.',
          );
          return true;
        } on DioException catch (e) {
          if (!mounted || epoch != _sessionEpoch) return false;
          final msg = ApiErrorDetails.fromDioException(e).message ??
              'Không thể liên kết tài khoản người liên hệ.';
          state = state.copyWith(isSavingData: false, errorMessage: msg);
          return false;
        }
      }

      final networkResult = await _networkClient.createContact(
        name: cleanName,
        phone: cleanPhone,
        relation: cleanRelation,
        isAuthenticated: _isAuthenticated,
      );
      if (!mounted || epoch != _sessionEpoch) return false;

      if (state.contacts.length >= kMaxPersonalSafetyContacts) {
        state = state.copyWith(
          errorMessage:
              'Chỉ lưu tối đa $kMaxPersonalSafetyContacts người liên hệ tin cậy.',
        );
        return false;
      }

      final contact = PersonalSafetyContact(
        id: _nextId('contact'),
        serverId: networkResult.serverId,
        name: cleanName,
        phone: cleanPhone,
        relation: cleanRelation,
        createdAt: DateTime.now(),
        sendStatus: networkResult.status,
        statusMessage: networkResult.message,
      );

      final updatedContacts = [...state.contacts, contact];
      final updatedSnapshot =
          _currentSnapshot().copyWith(contacts: updatedContacts);
      await _repo.saveUserStore(scopeKey, updatedSnapshot);

      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        scopeKey: scopeKey,
        contacts: updatedContacts,
        isOffline: networkResult.isOfflineError ? true : state.isOffline,
        lastActionStatus: networkResult.status,
        lastActionBannerMessage:
            'Đã lưu người liên hệ "$cleanName": ${networkResult.message}',
      );
      return true;
    } finally {
      if (epoch == _sessionEpoch) {
        _isMutationInFlight = false;
        if (mounted) {
          state = state.copyWith(isSavingData: false);
        }
      }
    }
  }

  Future<bool> linkContactAccount({
    required String contactId,
    required String email,
  }) async {
    final epoch = _sessionEpoch;
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Vui lòng nhập email tài khoản GoMate của người liên hệ.',
      );
      return false;
    }
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) {
      state = state.copyWith(
        errorMessage: 'Vui lòng đăng nhập để liên kết tài khoản tin cậy.',
      );
      return false;
    }

    final idx = state.contacts.indexWhere((c) => c.id == contactId);
    if (idx < 0 || state.contacts[idx].serverId == null) {
      state = state.copyWith(
        errorMessage:
            'Liên hệ này chưa đồng bộ lên máy chủ nên chưa thể liên kết tài khoản.',
      );
      return false;
    }
    final target = state.contacts[idx];

    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final updatedSrv = await _trustedAlertClient.linkContactAccount(
        serverContactId: target.serverId!,
        email: cleanEmail,
      );
      if (!mounted || epoch != _sessionEpoch) return false;
      final scopeKey = await _ensureActiveScope();
      final updatedContacts = List<PersonalSafetyContact>.from(state.contacts);
      updatedContacts[idx] = updatedSrv.copyWith(
        id: target.id,
        statusMessage: 'Đang chờ $cleanEmail xác nhận đồng ý',
      );
      await _repo.saveUserStore(
        scopeKey,
        _currentSnapshot().copyWith(contacts: updatedContacts),
      );
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        contacts: updatedContacts,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage:
            'Đã gửi yêu cầu liên kết nhận cảnh báo tới $cleanEmail.',
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final msg = ApiErrorDetails.fromDioException(e).message ??
          'Không thể gửi yêu cầu liên kết tài khoản.';
      state = state.copyWith(isSavingData: false, errorMessage: msg);
      return false;
    } catch (_) {
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        errorMessage: 'Không thể gửi yêu cầu liên kết tài khoản.',
      );
      return false;
    }
  }

  Future<bool> revokeContactLink(String contactId) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return false;

    final idx = state.contacts.indexWhere(
      (c) => c.id == contactId || c.serverId == contactId,
    );
    final serverContactId =
        idx >= 0 ? (state.contacts[idx].serverId ?? contactId) : contactId;

    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final updatedSrv =
          await _trustedAlertClient.revokeContactLink(serverContactId);
      if (!mounted || epoch != _sessionEpoch) return false;
      final scopeKey = await _ensureActiveScope();
      var updatedContacts = List<PersonalSafetyContact>.from(state.contacts);
      if (idx >= 0) {
        updatedContacts[idx] = updatedSrv.copyWith(
          id: state.contacts[idx].id,
          statusMessage: 'Đã thu hồi liên kết nhận cảnh báo',
        );
        await _repo.saveUserStore(
          scopeKey,
          _currentSnapshot().copyWith(contacts: updatedContacts),
        );
      }
      await syncLiveSafetyState(silent: true);
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage:
            'Đã thu hồi liên kết cảnh báo của "${updatedSrv.name}".',
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final msg = ApiErrorDetails.fromDioException(e).message ??
          'Không thể thu hồi liên kết lúc này.';
      state = state.copyWith(isSavingData: false, errorMessage: msg);
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  Future<bool> acceptIncomingLink(String contactId) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return false;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      await _trustedAlertClient.acceptContactLink(contactId);
      await syncLiveSafetyState(silent: true);
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage:
            'Đã đồng ý nhận cảnh báo khẩn cấp từ người liên hệ này.',
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final msg = ApiErrorDetails.fromDioException(e).message ??
          'Không thể xác nhận liên kết.';
      state = state.copyWith(isSavingData: false, errorMessage: msg);
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  Future<bool> declineIncomingLink(String contactId) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return false;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      await _trustedAlertClient.declineContactLink(contactId);
      await syncLiveSafetyState(silent: true);
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage: 'Đã từ chối lời mời liên kết tin cậy.',
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final msg = ApiErrorDetails.fromDioException(e).message ??
          'Không thể từ chối liên kết.';
      state = state.copyWith(isSavingData: false, errorMessage: msg);
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  /// Retries an offline-saved SOS event (`notSentOffline` without `serverId`)
  /// using the EXACT SAME `clientRequestId` for backend idempotency.
  Future<bool> retryUnsentEmergencyEvent(String localEventId) async {
    final epoch = _sessionEpoch;
    if (_inFlightLock || state.isSavingData) return false;
    final idx = state.events.indexWhere((e) => e.id == localEventId);
    if (idx < 0) return false;
    final target = state.events[idx];
    if (target.serverId != null && target.serverId!.trim().isNotEmpty) {
      return resendEmergencyEvent(target.serverId!);
    }

    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return false;

      final stableClientReqId =
          (target.clientRequestId != null && target.clientRequestId!.isNotEmpty)
              ? target.clientRequestId!
              : 'sos_retry_${target.id}';

      if (target.clientRequestId != stableClientReqId) {
        final preUpdated = List<SafetyEventLogEntry>.from(state.events);
        preUpdated[idx] = target.copyWith(clientRequestId: stableClientReqId);
        state = state.copyWith(events: preUpdated);
        await _repo.saveUserStore(
          scopeKey,
          _currentSnapshot().copyWith(events: preUpdated),
        );
      }

      final networkResult = await _networkClient.createEmergencyEvent(
        latitude: target.latitude ?? 0.0,
        longitude: target.longitude ?? 0.0,
        message: target.isSandbox
            ? 'Sandbox SOS: ${target.targetLabel}'
            : 'SOS: ${target.targetLabel}',
        isSandbox: target.isSandbox,
        isAuthenticated: _isAuthenticated,
        clientRequestId: stableClientReqId,
      );
      if (!mounted || epoch != _sessionEpoch) return false;

      if (networkResult.status == SafetyNetworkSendStatus.sentOnline) {
        EmergencyEventMilestones? parsedMilestones;
        List<EmergencyRecipientProgress> parsedRecipients = const [];
        String evStatus = 'ACTIVE';
        bool? locSharing = !target.isSandbox;
        final raw = networkResult.rawData;
        if (raw != null) {
          if (raw['milestones'] is Map) {
            parsedMilestones = EmergencyEventMilestones.fromJson(
              Map<String, dynamic>.from(raw['milestones'] as Map),
            );
          }
          if (raw['recipients'] is List) {
            parsedRecipients = (raw['recipients'] as List)
                .whereType<Map>()
                .map(
                  (r) => EmergencyRecipientProgress.fromJson(
                    Map<String, dynamic>.from(r),
                  ),
                )
                .toList();
          }
          if (raw['status'] is String && (raw['status'] as String).isNotEmpty) {
            evStatus = (raw['status'] as String).trim().toUpperCase();
          }
          if (raw['locationSharingActive'] is bool) {
            locSharing = raw['locationSharingActive'] as bool;
          }
        }

        final nextSendStatus = target.isSandbox
            ? SafetyNetworkSendStatus.sandboxSimulated
            : SafetyNetworkSendStatus.sentOnline;
        final nextMsg = target.isSandbox
            ? 'Chế độ kiểm thử (Sandbox): Đã gửi lại thành công lên máy chủ (mã yêu cầu $stableClientReqId).'
            : 'Đã gửi thành công tín hiệu SOS lên máy chủ (mã yêu cầu $stableClientReqId).';

        final curIdx = state.events.indexWhere((e) => e.id == localEventId);
        final updatedEvents = List<SafetyEventLogEntry>.from(state.events);
        if (curIdx >= 0) {
          updatedEvents[curIdx] = updatedEvents[curIdx].copyWith(
            serverId: networkResult.serverId,
            sendStatus: nextSendStatus,
            statusMessage: nextMsg,
            milestones: parsedMilestones,
            recipients: parsedRecipients,
            clientRequestId: stableClientReqId,
            eventStatus: evStatus,
            locationSharingActive: locSharing,
          );
        }
        await _repo.saveUserStore(
          scopeKey,
          _currentSnapshot().copyWith(events: updatedEvents),
        );
        if (!mounted || epoch != _sessionEpoch) return false;
        state = state.copyWith(
          isSavingData: false,
          isOffline: false,
          events: updatedEvents,
          lastActionStatus: nextSendStatus,
          lastActionBannerMessage: nextMsg,
        );
        if (_isAuthenticated && _trustedAlertClient.isEnabled) {
          await syncLiveSafetyState(silent: true);
        }
        return true;
      }

      // Still offline or failed
      final failMsg = networkResult.isOfflineError
          ? 'Chưa gửi lại được do vẫn mất mạng — giữ nguyên bản ghi "Chưa gửi · Thử gửi lại" (mã yêu cầu $stableClientReqId).'
          : networkResult.message;
      state = state.copyWith(
        isSavingData: false,
        isOffline: networkResult.isOfflineError ? true : state.isOffline,
        lastActionStatus: networkResult.status,
        lastActionBannerMessage: failMsg,
      );
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  Future<bool> resendEmergencyEvent(String eventId) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return false;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final updatedEvent =
          await _trustedAlertClient.resendEmergencyEvent(eventId);
      if (!mounted || epoch != _sessionEpoch) return false;
      final scopeKey = await _ensureActiveScope();
      final updatedEvents = state.events.map((ev) {
        if (ev.serverId == eventId) {
          return ev.copyWith(
            resendCount: updatedEvent.resendCount,
            lastResentAt: updatedEvent.lastResentAt ?? DateTime.now(),
            milestones: updatedEvent.milestones ?? ev.milestones,
            recipients: updatedEvent.recipients.isNotEmpty
                ? updatedEvent.recipients
                : ev.recipients,
          );
        }
        return ev;
      }).toList();
      await _repo.saveUserStore(
        scopeKey,
        _currentSnapshot().copyWith(events: updatedEvents),
      );
      await syncLiveSafetyState(silent: true);
      if (!mounted || epoch != _sessionEpoch) return false;
      // ignore: avoid_print
      print(
        '[GoMate][SOS] resent eventId=$eventId resendCount=${updatedEvent.resendCount}',
      );
      state = state.copyWith(
        isSavingData: false,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage:
            'Đã gửi lại cảnh báo SOS (lần gửi lại #${updatedEvent.resendCount}).',
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final details = ApiErrorDetails.fromDioException(e);
      final msg = details.isOfflineOrTransient
          ? 'Không thể gửi lại cảnh báo SOS do mất kết nối mạng. Vui lòng thử lại khi có mạng.'
          : (details.message ?? 'Không thể gửi lại sự kiện khẩn cấp.');
      state = state.copyWith(
        isSavingData: false,
        isOffline: details.isOfflineOrTransient ? true : state.isOffline,
        errorMessage: msg,
      );
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  /// Cancels an emitted SOS event on the server (`POST /safety/emergency-events/:id/cancel`),
  /// displaying the exact server confirmation result. If network drops right during
  /// cancellation, marks `cancelPendingConfirmation = true` and explicitly warns
  /// the user that cancellation has NOT been confirmed yet.
  Future<bool> cancelEmergencyEvent(
    String eventId, {
    String resolution = 'FALSE_ALARM',
    String? reason,
  }) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) {
      state = state.copyWith(
        errorMessage: 'Cần đăng nhập để gửi yêu cầu hủy cảnh báo lên máy chủ.',
      );
      return false;
    }

    final idx = state.events.indexWhere(
      (e) => e.serverId == eventId || e.id == eventId,
    );
    final srvId = idx >= 0 ? (state.events[idx].serverId ?? eventId) : eventId;
    if (srvId.trim().isEmpty) return false;

    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final cancelledSrv = await _trustedAlertClient.cancelEmergencyEvent(
        srvId,
        resolution: resolution,
        reason: reason,
      );
      if (!mounted || epoch != _sessionEpoch) return false;

      final scopeKey = await _ensureActiveScope();
      final locClosedText = cancelledSrv.locationSharingActive == false
          ? 'Đã đóng chia sẻ vị trí khẩn cấp'
          : 'Đã cập nhật quyền vị trí';
      final serverSummary =
          'Máy chủ xác nhận đã hủy cảnh báo SOS (trạng thái máy chủ: ${cancelledSrv.eventStatus} · $locClosedText).';

      final updatedEvents = state.events.map((ev) {
        if (ev.serverId == srvId || ev.id == eventId) {
          return ev.copyWith(
            eventStatus: cancelledSrv.eventStatus,
            locationSharingActive: cancelledSrv.locationSharingActive ?? false,
            resolvedAt: cancelledSrv.resolvedAt ?? DateTime.now(),
            milestones: cancelledSrv.milestones ?? ev.milestones,
            recipients: cancelledSrv.recipients.isNotEmpty
                ? cancelledSrv.recipients
                : ev.recipients,
            cancelPendingConfirmation: false,
            serverCancelSummaryVi: serverSummary,
            statusMessage: serverSummary,
          );
        }
        return ev;
      }).toList();

      await _repo.saveUserStore(
        scopeKey,
        _currentSnapshot().copyWith(events: updatedEvents),
      );
      await syncLiveSafetyState(silent: true);
      if (!mounted || epoch != _sessionEpoch) return false;

      // ignore: avoid_print
      print(
        '[GoMate][SOS] cancelled eventId=$srvId status=${cancelledSrv.eventStatus} locationSharingActive=${cancelledSrv.locationSharingActive}',
      );
      state = state.copyWith(
        isSavingData: false,
        isOffline: false,
        events: updatedEvents,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage: serverSummary,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final details = ApiErrorDetails.fromDioException(e);
      if (details.isOfflineOrTransient) {
        final scopeKey = await _ensureActiveScope();
        const unconfirmedMsg =
            'Mất mạng ngay lúc hủy: Yêu cầu hủy cảnh báo CHƯA ĐƯỢC XÁC NHẬN bởi máy chủ. Tín hiệu SOS vẫn chưa xác nhận dừng — vui lòng bấm "Hủy cảnh báo" lại ngay khi có mạng.';
        final updatedEvents = state.events.map((ev) {
          if (ev.serverId == srvId || ev.id == eventId) {
            return ev.copyWith(cancelPendingConfirmation: true);
          }
          return ev;
        }).toList();
        await _repo.saveUserStore(
          scopeKey,
          _currentSnapshot().copyWith(events: updatedEvents),
        );
        if (!mounted || epoch != _sessionEpoch) return false;
        state = state.copyWith(
          isSavingData: false,
          isOffline: true,
          events: updatedEvents,
          lastActionStatus: SafetyNetworkSendStatus.notSentOffline,
          lastActionBannerMessage: unconfirmedMsg,
          errorMessage: unconfirmedMsg,
        );
        return false;
      }

      final msg = details.message ?? 'Không thể hủy cảnh báo SOS lúc này.';
      state = state.copyWith(isSavingData: false, errorMessage: msg);
      return false;
    } catch (_) {
      if (!mounted || epoch != _sessionEpoch) return false;
      state = state.copyWith(
        isSavingData: false,
        errorMessage: 'Không thể hủy cảnh báo SOS lúc này.',
      );
      return false;
    } finally {
      if (mounted && epoch == _sessionEpoch) {
        state = state.copyWith(isSavingData: false);
      }
    }
  }

  Future<void> markIncomingAlertDisplayed(String eventId) async {
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return;
    if (_reportedDisplayedEventIds.contains(eventId)) return;
    _reportedDisplayedEventIds.add(eventId);
    final epoch = _sessionEpoch;
    try {
      await _trustedAlertClient.markAlertDisplayed(eventId);
      if (!mounted || epoch != _sessionEpoch) return;
      final now = DateTime.now();
      final updatedAlerts = state.incomingAlerts.map((a) {
        if (a.eventId == eventId &&
            a.deliveryStatus == EmergencyRecipientStatus.pendingDisplay) {
          return a.copyWith(
            deliveryStatus: EmergencyRecipientStatus.displayed,
            displayedAt: a.displayedAt ?? now,
          );
        }
        return a;
      }).toList();
      state = state.copyWith(incomingAlerts: updatedAlerts);
    } catch (_) {
      // Allow retry on next foreground render if network transiently failed
      _reportedDisplayedEventIds.remove(eventId);
    }
  }

  Future<bool> acknowledgeIncomingAlert(String eventId) async {
    final epoch = _sessionEpoch;
    if (!_isAuthenticated || !_trustedAlertClient.isEnabled) return false;
    try {
      await _trustedAlertClient.acknowledgeAlert(eventId);
      if (!mounted || epoch != _sessionEpoch) return false;
      final now = DateTime.now();
      final updatedAlerts = state.incomingAlerts.map((a) {
        if (a.eventId == eventId) {
          return a.copyWith(
            deliveryStatus: EmergencyRecipientStatus.acknowledged,
            displayedAt: a.displayedAt ?? now,
            acknowledgedAt: now,
          );
        }
        return a;
      }).toList();
      // ignore: avoid_print
      print('[GoMate][SOS] acknowledged eventId=$eventId');
      state = state.copyWith(
        incomingAlerts: updatedAlerts,
        lastActionStatus: SafetyNetworkSendStatus.sentOnline,
        lastActionBannerMessage: 'Đã xác nhận đã xem cảnh báo SOS.',
      );
      await syncLiveSafetyState(silent: true);
      return true;
    } on DioException catch (e) {
      if (!mounted || epoch != _sessionEpoch) return false;
      final msg = ApiErrorDetails.fromDioException(e).message ??
          'Không thể xác nhận đã xem cảnh báo.';
      state = state.copyWith(errorMessage: msg);
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> removeContact(String contactId) async {
    final epoch = _sessionEpoch;
    if (_isMutationInFlight || state.isSavingData) {
      return false;
    }

    final idx = state.contacts.indexWhere((c) => c.id == contactId);
    if (idx < 0) return false;
    final target = state.contacts[idx];

    _isMutationInFlight = true;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return false;

      SafetyNetworkResult? networkResult;
      if (target.serverId != null && _isAuthenticated) {
        networkResult = await _networkClient.deleteContact(
          serverId: target.serverId!,
          isAuthenticated: _isAuthenticated,
        );
        if (!mounted || epoch != _sessionEpoch) return false;
      }

      final updatedContacts =
          state.contacts.where((c) => c.id != contactId).toList();
      final updatedSnapshot =
          _currentSnapshot().copyWith(contacts: updatedContacts);
      await _repo.saveUserStore(scopeKey, updatedSnapshot);

      if (!mounted || epoch != _sessionEpoch) return false;
      final effectiveStatus =
          networkResult?.status ?? SafetyNetworkSendStatus.localOnly;
      final bannerMessage = networkResult != null
          ? 'Đã xóa người liên hệ "${target.name}": ${networkResult.message}'
          : 'Đã xóa người liên hệ "${target.name}" khỏi danh sách an toàn.';
      state = state.copyWith(
        isSavingData: false,
        scopeKey: scopeKey,
        contacts: updatedContacts,
        isOffline: (networkResult?.isOfflineError ?? false)
            ? true
            : state.isOffline,
        lastActionStatus: effectiveStatus,
        lastActionBannerMessage: bannerMessage,
      );
      return true;
    } finally {
      if (epoch == _sessionEpoch) {
        _isMutationInFlight = false;
        if (mounted) {
          state = state.copyWith(isSavingData: false);
        }
      }
    }
  }

  Future<SafetyCheckinNote?> addCheckinNote({
    required String title,
    required String note,
    double? latitude,
    double? longitude,
    String? locationLabel,
    bool syncOnline = true,
  }) async {
    final epoch = _sessionEpoch;
    if (_isMutationInFlight || state.isSavingData) {
      return null;
    }

    final cleanTitle =
        title.trim().isEmpty ? 'Ghi chú check-in an toàn' : title.trim();
    final cleanNote = note.trim();
    if (cleanNote.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Vui lòng nhập nội dung ghi chú an toàn.',
      );
      return null;
    }

    _isMutationInFlight = true;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return null;

      final SafetyNetworkResult networkResult;
      if (syncOnline) {
        networkResult = await _networkClient.createCheckin(
          latitude: latitude ?? 0.0,
          longitude: longitude ?? 0.0,
          note: '$cleanTitle: $cleanNote',
          isAuthenticated: _isAuthenticated,
        );
        if (!mounted || epoch != _sessionEpoch) return null;
      } else {
        networkResult = const SafetyNetworkResult(
          status: SafetyNetworkSendStatus.localOnly,
          message: 'Đã lưu cục bộ trên thiết bị',
        );
      }

      final item = SafetyCheckinNote(
        id: _nextId('note'),
        serverId: networkResult.serverId,
        title: cleanTitle,
        note: cleanNote,
        latitude: latitude,
        longitude: longitude,
        locationLabel: locationLabel?.trim().isNotEmpty == true
            ? locationLabel!.trim()
            : null,
        createdAt: DateTime.now(),
        sendStatus: networkResult.status,
        statusMessage: networkResult.message,
      );

      final updatedNotes = [item, ...state.notes];
      final updatedSnapshot = _currentSnapshot().copyWith(notes: updatedNotes);
      await _repo.saveUserStore(scopeKey, updatedSnapshot);

      if (!mounted || epoch != _sessionEpoch) return null;
      state = state.copyWith(
        isSavingData: false,
        scopeKey: scopeKey,
        notes: updatedNotes,
        isOffline: networkResult.isOfflineError ? true : state.isOffline,
        lastActionStatus: networkResult.status,
        lastActionBannerMessage:
            'Đã lưu "$cleanTitle": ${networkResult.message}',
      );
      return item;
    } finally {
      if (epoch == _sessionEpoch) {
        _isMutationInFlight = false;
        if (mounted) {
          state = state.copyWith(isSavingData: false);
        }
      }
    }
  }

  Future<void> removeNote(String noteId) async {
    final epoch = _sessionEpoch;
    if (_isMutationInFlight || state.isSavingData) {
      return;
    }

    _isMutationInFlight = true;
    state = state.copyWith(isSavingData: true, clearError: true);
    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return;

      final updatedNotes = state.notes.where((n) => n.id != noteId).toList();
      final updatedSnapshot = _currentSnapshot().copyWith(notes: updatedNotes);
      await _repo.saveUserStore(scopeKey, updatedSnapshot);

      if (!mounted || epoch != _sessionEpoch) return;
      state = state.copyWith(
        isSavingData: false,
        scopeKey: scopeKey,
        notes: updatedNotes,
      );
    } finally {
      if (epoch == _sessionEpoch) {
        _isMutationInFlight = false;
        if (mounted) {
          state = state.copyWith(isSavingData: false);
        }
      }
    }
  }

  /// Executes an emergency or dialer action under a synchronous single-trigger
  /// lock so double-taps can never trigger more than one execution.
  Future<SafetyEventLogEntry?> triggerEmergencyAction({
    required String actionType,
    required String targetNumber,
    required String targetLabel,
    double? latitude,
    double? longitude,
    bool syncToServer = true,
  }) async {
    final epoch = _sessionEpoch;
    if (_inFlightLock) {
      return null;
    }
    _inFlightLock = true;
    state = state.copyWith(isTriggerInFlight: true, clearError: true);

    try {
      final scopeKey = await _ensureActiveScope();
      if (!mounted || epoch != _sessionEpoch) return null;

      final isSandbox = state.isSandboxMode;
      final String? clientRequestId =
          actionType == 'sos' ? _nextId('sos_req') : null;

      late final SafetyNetworkSendStatus sendStatus;
      late final String statusMessage;
      String? serverId;
      EmergencyEventMilestones? parsedMilestones;
      List<EmergencyRecipientProgress> parsedRecipients = const [];
      String eventStatus = 'ACTIVE';
      bool? locationSharingActive;
      bool offlineObserved = false;

      if (isSandbox) {
        if (actionType == 'sos' && syncToServer) {
          final networkResult = await _networkClient.createEmergencyEvent(
            latitude: latitude ?? 0.0,
            longitude: longitude ?? 0.0,
            message: 'Sandbox SOS: $targetLabel',
            isSandbox: true,
            isAuthenticated: _isAuthenticated,
            clientRequestId: clientRequestId,
          );
          if (!mounted || epoch != _sessionEpoch) return null;

          serverId = networkResult.serverId;
          offlineObserved = networkResult.isOfflineError;
          locationSharingActive = false;
          if (networkResult.rawData != null &&
              networkResult.rawData!['milestones'] is Map) {
            parsedMilestones = EmergencyEventMilestones.fromJson(
              Map<String, dynamic>.from(
                networkResult.rawData!['milestones'] as Map,
              ),
            );
          }

          if (networkResult.status == SafetyNetworkSendStatus.sentOnline) {
            sendStatus = SafetyNetworkSendStatus.sandboxSimulated;
            statusMessage =
                'Chế độ kiểm thử (Sandbox): Đã mô phỏng $targetLabel và ghi nhận kiểm thử lên máy chủ — không gọi số thật.';
          } else if (networkResult.status ==
              SafetyNetworkSendStatus.notSentOffline) {
            sendStatus = SafetyNetworkSendStatus.notSentOffline;
            statusMessage =
                'Chế độ kiểm thử (Sandbox): Chưa gửi được lên máy chủ do mất mạng — đã lưu mô phỏng cục bộ (không gọi số thật).';
          } else {
            sendStatus = SafetyNetworkSendStatus.sandboxSimulated;
            statusMessage =
                'Chế độ kiểm thử (Sandbox): Đã mô phỏng $targetLabel và lưu cục bộ — không gọi số thật.';
          }
        } else {
          sendStatus = SafetyNetworkSendStatus.sandboxSimulated;
          statusMessage =
              'Chế độ kiểm thử (Sandbox): Đã mô phỏng gọi $targetLabel ($targetNumber) — không mở trình gọi điện thật.';
        }
      } else if (actionType == 'dial') {
        final opener = _ref.read(externalUriOpenerProvider);
        final dialNumber = targetNumber.replaceAll(RegExp(r'\s+'), '');
        final opened = dialNumber.isEmpty
            ? false
            : await openExternalUrlString(
                'tel:$dialNumber',
                opener: opener,
              );
        if (!mounted || epoch != _sessionEpoch) return null;

        if (opened) {
          sendStatus = SafetyNetworkSendStatus.dialerOpened;
          statusMessage =
              'Đã mở trình quay số tới $targetLabel ($targetNumber).';
        } else {
          sendStatus = SafetyNetworkSendStatus.dialerFailed;
          statusMessage =
              'Không thể mở trình gọi điện tới số $targetNumber.';
        }
      } else {
        final networkResult = await _networkClient.createEmergencyEvent(
          latitude: latitude ?? 0.0,
          longitude: longitude ?? 0.0,
          message: 'SOS: $targetLabel',
          isSandbox: false,
          isAuthenticated: _isAuthenticated,
          clientRequestId: clientRequestId,
        );
        if (!mounted || epoch != _sessionEpoch) return null;

        sendStatus = networkResult.status;
        statusMessage = networkResult.message;
        serverId = networkResult.serverId;
        offlineObserved = networkResult.isOfflineError;
        locationSharingActive =
            networkResult.status == SafetyNetworkSendStatus.sentOnline
                ? true
                : null;

        final raw = networkResult.rawData;
        if (raw != null) {
          if (raw['status'] is String && (raw['status'] as String).isNotEmpty) {
            eventStatus = (raw['status'] as String).trim().toUpperCase();
          }
          if (raw['locationSharingActive'] is bool) {
            locationSharingActive = raw['locationSharingActive'] as bool;
          }
          if (raw['milestones'] is Map) {
            parsedMilestones = EmergencyEventMilestones.fromJson(
              Map<String, dynamic>.from(raw['milestones'] as Map),
            );
          }
          if (raw['recipients'] is List) {
            parsedRecipients = (raw['recipients'] as List)
                .whereType<Map>()
                .map(
                  (r) => EmergencyRecipientProgress.fromJson(
                    Map<String, dynamic>.from(r),
                  ),
                )
                .toList();
          }
        }
      }

      final entry = SafetyEventLogEntry(
        id: _nextId('event'),
        serverId: serverId,
        actionType: actionType,
        targetNumber: targetNumber,
        targetLabel: targetLabel,
        isSandbox: isSandbox,
        latitude: latitude,
        longitude: longitude,
        sendStatus: sendStatus,
        statusMessage: statusMessage,
        createdAt: DateTime.now(),
        milestones: parsedMilestones,
        recipients: parsedRecipients,
        clientRequestId: clientRequestId,
        eventStatus: eventStatus,
        locationSharingActive: locationSharingActive,
      );

      final updatedEvents = [entry, ...state.events];
      final updatedSnapshot =
          _currentSnapshot().copyWith(events: updatedEvents);
      await _repo.saveUserStore(scopeKey, updatedSnapshot);

      if (!mounted || epoch != _sessionEpoch) return null;
      state = state.copyWith(
        scopeKey: scopeKey,
        events: updatedEvents,
        isOffline: offlineObserved ? true : state.isOffline,
        lastActionStatus: sendStatus,
        lastActionBannerMessage: statusMessage,
      );
      return entry;
    } finally {
      if (epoch == _sessionEpoch) {
        _inFlightLock = false;
        if (mounted) {
          state = state.copyWith(isTriggerInFlight: false);
        }
      }
    }
  }

  /// Clears in-memory safety state immediately on auth transitions without
  /// deleting the previous user's persisted `SharedPreferences` bucket so
  /// offline restart (Case 3) works while User A <-> User B stay isolated.
  Future<void> resetForAuthTransition() async {
    _sessionEpoch++;
    _loadSeq++;
    _inFlightLock = false;
    _isMutationInFlight = false;
    _liveSyncInFlight = false;
    _reportedDisplayedEventIds.clear();
    state = SafetyState.initial(
      directoryBundle: state.directoryBundle,
      isSandboxMode: _defaultSandboxMode,
    );
    await _repo.clearLastUserId();
  }

  @override
  void dispose() {
    _sessionEpoch++;
    super.dispose();
  }

  Future<String> _ensureActiveScope() async {
    final resolved = await _repo.resolveScope(
      isAuthenticated: _isAuthenticated,
      loadedProfileUserId: _loadedProfileUserId,
      overrideScope: _scopeOverride,
    );
    return resolved;
  }
}

final safetyProvider =
    StateNotifierProvider<SafetyNotifier, SafetyState>((ref) {
  final repo = ref.watch(safetyRepositoryProvider);
  final networkClient = ref.watch(safetyNetworkClientProvider);
  final trustedAlertClient = ref.watch(safetyTrustedAlertClientProvider);
  final defaultSandbox = ref.watch(safetyInitialSandboxModeProvider);
  final scopeOverride = ref.watch(safetyScopeOverrideProvider);
  return SafetyNotifier(
    ref,
    repo,
    networkClient,
    trustedAlertClient: trustedAlertClient,
    defaultSandboxMode: defaultSandbox,
    scopeOverride: scopeOverride,
  );
});
