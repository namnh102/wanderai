import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/chat_models.dart';
import '../data/chat_repository.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../auth/providers/auth_provider.dart';
import '../../map/providers/map_provider.dart';
import '../../trips/data/trip_models.dart';
import '../../trips/data/wandy_ontrip_action_models.dart';
import '../../trips/providers/on_trip_companion_provider.dart';
import '../../trips/providers/trip_provider.dart';

enum ChatStatus { initial, loading, success, error }

enum WandyErrorKind {
  network,
  sessionExpired,
  aiInterrupted,
  rateLimited,
  invalidSession,
  validation,
  unknown,
}

class WandyTurnTimingRecord {
  final String turnId;
  final String scopeKey;
  final String mode;
  final bool keyboardOpen;
  final int tapToAckMs;
  final int? tapToServerResponseMs;
  final int? tapToRenderMs;
  final double? serverRetrievalMs;
  final double? serverLlmWaitMs;
  final int serverRetryCount;
  final double? serverRetryWaitMs;
  final double? serverTotalMs;
  final String? answerMode;
  final bool isErrorTurn;
  final String outcome;
  final DateTime recordedAt;

  const WandyTurnTimingRecord({
    required this.turnId,
    required this.scopeKey,
    required this.mode,
    required this.keyboardOpen,
    required this.tapToAckMs,
    this.tapToServerResponseMs,
    this.tapToRenderMs,
    this.serverRetrievalMs,
    this.serverLlmWaitMs,
    this.serverRetryCount = 0,
    this.serverRetryWaitMs,
    this.serverTotalMs,
    this.answerMode,
    this.isErrorTurn = false,
    required this.outcome,
    required this.recordedAt,
  });

  /// Useful answer render latency (null for error-only turns so error turns
  /// never pollute useful-answer timing statistics).
  int? get tapToUsefulMs => isErrorTurn ? null : tapToRenderMs;
}

class WandySupportLogEntry {
  final String event;
  final String scopeKey;
  final int? statusCode;
  final String? errorCode;
  final String? dioType;
  final int? retryAfterSeconds;
  final String? requestId;
  final String? sessionId;
  final String? placeId;
  final DateTime timestamp;

  const WandySupportLogEntry({
    required this.event,
    required this.scopeKey,
    this.statusCode,
    this.errorCode,
    this.dioType,
    this.retryAfterSeconds,
    this.requestId,
    this.sessionId,
    this.placeId,
    required this.timestamp,
  });
}

class _FailedChatTurn {
  final String userMessageId;
  final String message;
  final String outboundMessage;
  final String? sessionId;
  final String? placeId;
  final String? apiPlaceId;
  final String? placeName;
  final String? placeCity;
  final String? placeAddress;
  final String? areaName;
  final String scopeKey;

  const _FailedChatTurn({
    required this.userMessageId,
    required this.message,
    required this.outboundMessage,
    required this.sessionId,
    required this.placeId,
    this.apiPlaceId,
    required this.placeName,
    required this.placeCity,
    this.placeAddress,
    required this.areaName,
    required this.scopeKey,
  });

  _FailedChatTurn copyWith({
    String? sessionId,
    bool clearSessionId = false,
  }) {
    return _FailedChatTurn(
      userMessageId: userMessageId,
      message: message,
      outboundMessage: outboundMessage,
      sessionId: clearSessionId ? null : (sessionId ?? this.sessionId),
      placeId: placeId,
      apiPlaceId: apiPlaceId,
      placeName: placeName,
      placeCity: placeCity,
      placeAddress: placeAddress,
      areaName: areaName,
      scopeKey: scopeKey,
    );
  }
}

class _ScopeRuntimeState {
  int epoch = 0;
  int inFlightCount = 0;
  bool isPreparingSend = false;
  ChatStatus status = ChatStatus.initial;
  String? sessionId;
  String? errorMessage;
  WandyErrorKind? errorKind;
  int? retryAfterSeconds;
  _FailedChatTurn? lastFailedTurn;
  String draftText = '';
  bool isDraftAutoPrefilled = false;
  String? entryPlaceId;
  String? entryPlaceName;
  String? entryPlaceCity;
  String? entryPlaceAddress;
  String? boundPlaceId;
  String? boundPlaceName;
  String? boundPlaceCity;
  String? boundPlaceAddress;
  bool boundDisambiguatedSameCity = false;
  String? previousPlaceId;
  String? previousPlaceName;
  String? previousPlaceCity;
  String? previousPlaceAddress;
  String? boundAreaName;
  String? pendingDisambiguationQuestion;
}

class _MappedWandyError {
  final WandyErrorKind kind;
  final String userMessage;
  final int? retryAfterSeconds;
  final ApiErrorDetails details;

  const _MappedWandyError({
    required this.kind,
    required this.userMessage,
    required this.details,
    this.retryAfterSeconds,
  });
}

class PendingWandyPlanHandoff {
  final String tripId;
  final String rawPrompt;
  final String initialChatReply;
  final WandyPlanningContext? planningContext;

  const PendingWandyPlanHandoff({
    required this.tripId,
    required this.rawPrompt,
    required this.initialChatReply,
    this.planningContext,
  });
}

class ChatState {
  final List<ChatMessage> messages;
  final ChatStatus status;
  final String? errorMessage;
  final WandyErrorKind? errorKind;
  final String? lastErrorRequestId;
  final int? retryAfterSeconds;
  final String? sessionId;
  final String? lastFailedMessage;
  final String? selectedTripId;
  final String? selectedTripTitle;
  final String? activePlaceId;
  final String? activePlaceName;
  final String? activePlaceCity;
  final String? activePlaceAddress;
  final bool activePlaceSameCityDisambiguated;
  final String? activeAreaName;
  final String threadScopeKey;
  final String currentDraft;
  final bool isCurrentDraftAutoPrefilled;
  final int? lastTapToAckMs;
  final int? lastTapToServerMs;
  final int? lastTapToUsefulMs;
  final int? lastTapToErrorRenderMs;
  final WandyOnTripHandoffContext? activeOnTripContext;

  const ChatState({
    this.messages = const [],
    this.status = ChatStatus.initial,
    this.errorMessage,
    this.errorKind,
    this.lastErrorRequestId,
    this.retryAfterSeconds,
    this.sessionId,
    this.lastFailedMessage,
    this.selectedTripId,
    this.selectedTripTitle,
    this.activePlaceId,
    this.activePlaceName,
    this.activePlaceCity,
    this.activePlaceAddress,
    this.activePlaceSameCityDisambiguated = false,
    this.activeAreaName,
    this.threadScopeKey = '',
    this.currentDraft = '',
    this.isCurrentDraftAutoPrefilled = false,
    this.lastTapToAckMs,
    this.lastTapToServerMs,
    this.lastTapToUsefulMs,
    this.lastTapToErrorRenderMs,
    this.activeOnTripContext,
  });

  bool get isLoading => status == ChatStatus.loading;
  bool get hasError => status == ChatStatus.error;

  String get activeScopeKey => threadScopeKey.isNotEmpty
      ? threadScopeKey
      : ChatNotifier.scopeKeyForPlace(activePlaceId);

  String? get activePlaceDisplayLabel {
    if (activePlaceName != null && activePlaceName!.trim().isNotEmpty) {
      return formatPlaceWithBranch(
        activePlaceName,
        activePlaceCity,
        streetDistinguisher:
            activePlaceSameCityDisambiguated ? activePlaceAddress : null,
      );
    }
    return null;
  }

  List<ChatMessage> get visibleMessages {
    final targetScope = activeScopeKey;
    return messages
        .where((m) => ChatNotifier.scopeKeyForMessage(m) == targetScope)
        .toList(growable: false);
  }

  ChatState copyWith({
    List<ChatMessage>? messages,
    ChatStatus? status,
    String? errorMessage,
    WandyErrorKind? errorKind,
    String? lastErrorRequestId,
    int? retryAfterSeconds,
    String? sessionId,
    String? lastFailedMessage,
    String? selectedTripId,
    String? selectedTripTitle,
    String? activePlaceId,
    String? activePlaceName,
    String? activePlaceCity,
    String? activePlaceAddress,
    bool? activePlaceSameCityDisambiguated,
    String? activeAreaName,
    String? threadScopeKey,
    String? currentDraft,
    bool? isCurrentDraftAutoPrefilled,
    int? lastTapToAckMs,
    int? lastTapToServerMs,
    int? lastTapToUsefulMs,
    int? lastTapToErrorRenderMs,
    WandyOnTripHandoffContext? activeOnTripContext,
    bool clearError = false,
    bool clearSessionId = false,
    bool clearSelectedTrip = false,
    bool clearActivePlace = false,
    bool clearActiveArea = false,
    bool clearOnTripContext = false,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorKind: clearError ? null : (errorKind ?? this.errorKind),
      lastErrorRequestId: clearError
          ? null
          : (lastErrorRequestId ?? this.lastErrorRequestId),
      retryAfterSeconds: clearError
          ? null
          : (retryAfterSeconds ?? this.retryAfterSeconds),
      sessionId: clearSessionId ? null : (sessionId ?? this.sessionId),
      lastFailedMessage:
          clearError ? null : (lastFailedMessage ?? this.lastFailedMessage),
      selectedTripId:
          clearSelectedTrip ? null : (selectedTripId ?? this.selectedTripId),
      selectedTripTitle: clearSelectedTrip
          ? null
          : (selectedTripTitle ?? this.selectedTripTitle),
      activePlaceId:
          clearActivePlace ? null : (activePlaceId ?? this.activePlaceId),
      activePlaceName:
          clearActivePlace ? null : (activePlaceName ?? this.activePlaceName),
      activePlaceCity:
          clearActivePlace ? null : (activePlaceCity ?? this.activePlaceCity),
      activePlaceAddress: clearActivePlace
          ? null
          : (activePlaceAddress ?? this.activePlaceAddress),
      activePlaceSameCityDisambiguated: clearActivePlace
          ? false
          : (activePlaceSameCityDisambiguated ??
              this.activePlaceSameCityDisambiguated),
      activeAreaName:
          clearActiveArea ? null : (activeAreaName ?? this.activeAreaName),
      threadScopeKey: threadScopeKey ?? this.threadScopeKey,
      currentDraft: currentDraft ?? this.currentDraft,
      isCurrentDraftAutoPrefilled:
          isCurrentDraftAutoPrefilled ?? this.isCurrentDraftAutoPrefilled,
      lastTapToAckMs: lastTapToAckMs ?? this.lastTapToAckMs,
      lastTapToServerMs: lastTapToServerMs ?? this.lastTapToServerMs,
      lastTapToUsefulMs: lastTapToUsefulMs ?? this.lastTapToUsefulMs,
      lastTapToErrorRenderMs:
          lastTapToErrorRenderMs ?? this.lastTapToErrorRenderMs,
      activeOnTripContext: clearOnTripContext
          ? null
          : (activeOnTripContext ?? this.activeOnTripContext),
    );
  }
}

class ChatNotifier extends StateNotifier<ChatState> {
  static const String generalScopeKey = '__general__';

  final ChatRepository _repository;
  final Ref _ref;
  int _authEpoch = 0;
  int _msgSeq = 0;
  final Map<String, _ScopeRuntimeState> _scopes =
      <String, _ScopeRuntimeState>{};
  final List<WandySupportLogEntry> _supportLogs = <WandySupportLogEntry>[];
  final List<WandyTurnTimingRecord> _timingRecords = <WandyTurnTimingRecord>[];
  WandyOnTripHandoffContext? _activeOnTripContext;

  ChatNotifier(this._repository, this._ref) : super(const ChatState());

  List<WandySupportLogEntry> get recentSupportLogs =>
      List<WandySupportLogEntry>.unmodifiable(_supportLogs);

  List<WandyTurnTimingRecord> get recentTimingRecords =>
      List<WandyTurnTimingRecord>.unmodifiable(_timingRecords);

  List<WandyTurnTimingRecord> get recentAnswerTimingRecords =>
      List<WandyTurnTimingRecord>.unmodifiable(
        _timingRecords.where((r) => !r.isErrorTurn),
      );

  List<WandyTurnTimingRecord> get recentErrorTimingRecords =>
      List<WandyTurnTimingRecord>.unmodifiable(
        _timingRecords.where((r) => r.isErrorTurn),
      );

  static String scopeKeyForPlace(String? placeId) {
    final trimmed = placeId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return generalScopeKey;
    }
    return 'place:$trimmed';
  }

  static String scopeKeyForMessage(ChatMessage message) {
    if (message.scopeKey != null && message.scopeKey!.isNotEmpty) {
      return message.scopeKey!;
    }
    return scopeKeyForPlace(message.contextPlaceId ?? message.photoPlaceId);
  }

  static String formatRetryWaitVi(int seconds) {
    final safe = seconds < 1 ? 1 : seconds;
    if (safe < 60) {
      return '$safe giây';
    }
    final minutes = safe ~/ 60;
    final remSeconds = safe % 60;
    if (remSeconds == 0) {
      return '$minutes phút';
    }
    return '$minutes phút $remSeconds giây';
  }

  _ScopeRuntimeState _scopeFor(String scopeKey) {
    return _scopes.putIfAbsent(scopeKey, _ScopeRuntimeState.new);
  }

  void _recordSupportLog({
    required String event,
    required String scopeKey,
    int? statusCode,
    String? errorCode,
    String? dioType,
    int? retryAfterSeconds,
    String? requestId,
    String? sessionId,
    String? placeId,
  }) {
    final entry = WandySupportLogEntry(
      event: event,
      scopeKey: scopeKey,
      statusCode: statusCode,
      errorCode: errorCode,
      dioType: dioType,
      retryAfterSeconds: retryAfterSeconds,
      requestId: requestId,
      sessionId: sessionId,
      placeId: placeId,
      timestamp: DateTime.now(),
    );
    _supportLogs.add(entry);
    if (_supportLogs.length > 30) {
      _supportLogs.removeAt(0);
    }
    debugPrint(
      '[GoMate][WandyChat] event=$event scope=$scopeKey '
      'status=${statusCode ?? "-"} errorCode=${errorCode ?? "-"} '
      'dioType=${dioType ?? "-"} retryAfterSeconds=${retryAfterSeconds ?? "-"} '
      'requestId=${requestId ?? "-"} sessionId=${sessionId ?? "-"} placeId=${placeId ?? "-"}',
    );
  }

  void _scheduleFrameCallback(VoidCallback callback) {
    try {
      final binding = SchedulerBinding.instance;
      if (binding.schedulerPhase == SchedulerPhase.idle) {
        binding.addPostFrameCallback((_) => callback());
        binding.scheduleFrame();
      } else {
        binding.addPostFrameCallback((_) => callback());
      }
    } catch (_) {
      callback();
    }
  }

  void _recordTurnTiming({
    required String turnId,
    required String scopeKey,
    required String mode,
    required bool keyboardOpen,
    required int tapToAckMs,
    int? tapToServerResponseMs,
    int? tapToRenderMs,
    double? serverRetrievalMs,
    double? serverLlmWaitMs,
    int serverRetryCount = 0,
    double? serverRetryWaitMs,
    double? serverTotalMs,
    String? answerMode,
    bool isErrorTurn = false,
    required String outcome,
  }) {
    final rec = WandyTurnTimingRecord(
      turnId: turnId,
      scopeKey: scopeKey,
      mode: mode,
      keyboardOpen: keyboardOpen,
      tapToAckMs: tapToAckMs,
      tapToServerResponseMs: tapToServerResponseMs,
      tapToRenderMs: tapToRenderMs,
      serverRetrievalMs: serverRetrievalMs,
      serverLlmWaitMs: serverLlmWaitMs,
      serverRetryCount: serverRetryCount,
      serverRetryWaitMs: serverRetryWaitMs,
      serverTotalMs: serverTotalMs,
      answerMode: answerMode,
      isErrorTurn: isErrorTurn,
      outcome: outcome,
      recordedAt: DateTime.now(),
    );
    _timingRecords.add(rec);
    if (_timingRecords.length > 40) {
      _timingRecords.removeAt(0);
    }
    // ignore: avoid_print
    print(
      '[GoMate][WandyTiming] milestone=3_ui_render outcome=$outcome '
      'is_error=$isErrorTurn turn=$turnId mode=$mode keyboard=$keyboardOpen '
      'tap_to_ack_ms=$tapToAckMs '
      'tap_to_server_ms=${tapToServerResponseMs ?? "-"} '
      'tap_to_render_ms=${tapToRenderMs ?? "-"} '
      'server_total_ms=${serverTotalMs ?? "-"} '
      'retrieval_ms=${serverRetrievalMs ?? "-"} '
      'llm_wait_ms=${serverLlmWaitMs ?? "-"} '
      'retry_count=$serverRetryCount '
      'retry_wait_ms=${serverRetryWaitMs ?? "-"} '
      'answer_mode=${answerMode ?? "-"} '
      'scope=$scopeKey',
    );
  }

  void _syncActiveState({
    List<ChatMessage>? messages,
    String? threadScopeKey,
    String? selectedTripId,
    String? selectedTripTitle,
    bool updateSelectedTrip = false,
    int? lastTapToAckMs,
    int? lastTapToServerMs,
    int? lastTapToUsefulMs,
    int? lastTapToErrorRenderMs,
  }) {
    final resolvedScopeKey = (threadScopeKey != null && threadScopeKey.isNotEmpty)
        ? threadScopeKey
        : state.activeScopeKey;
    final activeScope = _scopeFor(resolvedScopeKey);
    final nextTripId =
        updateSelectedTrip ? selectedTripId : state.selectedTripId;
    final nextTripTitle =
        updateSelectedTrip ? selectedTripTitle : state.selectedTripTitle;

    state = ChatState(
      messages: messages ?? state.messages,
      status: (activeScope.inFlightCount > 0 || activeScope.isPreparingSend)
          ? ChatStatus.loading
          : activeScope.status,
      errorMessage: activeScope.errorMessage,
      errorKind: activeScope.errorKind,
      retryAfterSeconds: activeScope.retryAfterSeconds,
      sessionId: activeScope.sessionId,
      lastFailedMessage: activeScope.lastFailedTurn?.message,
      selectedTripId: nextTripId,
      selectedTripTitle: nextTripTitle,
      activePlaceId: activeScope.boundPlaceId,
      activePlaceName: activeScope.boundPlaceName,
      activePlaceCity: activeScope.boundPlaceCity,
      activePlaceAddress: activeScope.boundPlaceAddress,
      activePlaceSameCityDisambiguated:
          activeScope.boundDisambiguatedSameCity,
      activeAreaName: activeScope.boundAreaName,
      threadScopeKey: resolvedScopeKey,
      currentDraft: activeScope.draftText,
      isCurrentDraftAutoPrefilled: activeScope.isDraftAutoPrefilled,
      lastTapToAckMs: lastTapToAckMs ?? state.lastTapToAckMs,
      lastTapToServerMs: lastTapToServerMs ?? state.lastTapToServerMs,
      lastTapToUsefulMs: lastTapToUsefulMs ?? state.lastTapToUsefulMs,
      lastTapToErrorRenderMs:
          lastTapToErrorRenderMs ?? state.lastTapToErrorRenderMs,
      activeOnTripContext: resolvedScopeKey.startsWith('ontrip:')
          ? _activeOnTripContext
          : null,
    );
  }

  /// Binds `tripId` and `itemId` received from `OnTripScreen` so Wandy can
  /// propose stop reminders, editable notes, directions, and disambiguate
  /// multi-stop queries within the traveler's active trip.
  void bindOnTripContext(WandyOnTripHandoffContext context) {
    final cleanTripId = context.tripId.trim();
    final cleanItemId = context.itemId.trim();
    if (cleanTripId.isEmpty || cleanItemId.isEmpty) return;

    final normalized = WandyOnTripHandoffContext(
      tripId: cleanTripId,
      itemId: cleanItemId,
      tripTitle: context.tripTitle?.trim(),
      stopName: context.stopName?.trim(),
      placeId: context.placeId?.trim(),
    );
    _activeOnTripContext = normalized;
    final scopeKey = normalized.scopeKey;
    final scope = _scopeFor(scopeKey);
    if (normalized.placeId != null && normalized.placeId!.isNotEmpty) {
      scope.entryPlaceId = normalized.placeId;
      scope.boundPlaceId ??= normalized.placeId;
    }
    if (normalized.stopName != null && normalized.stopName!.isNotEmpty) {
      scope.entryPlaceName = normalized.stopName;
      scope.boundPlaceName ??= normalized.stopName;
    }
    _syncActiveState(
      threadScopeKey: scopeKey,
      selectedTripId: cleanTripId,
      selectedTripTitle: normalized.tripTitle ?? state.selectedTripTitle,
      updateSelectedTrip: true,
    );
  }

  void clearOnTripContext() {
    _activeOnTripContext = null;
    if (state.activeScopeKey.startsWith('ontrip:')) {
      _syncActiveState(threadScopeKey: generalScopeKey);
    } else {
      _syncActiveState();
    }
  }

  Future<TripModel?> resolveTripForOnTripContext(String tripId) async {
    final cleanId = tripId.trim();
    if (cleanId.isEmpty) return null;
    final currentDetail = _ref.read(tripDetailProvider).trip;
    if (currentDetail != null && currentDetail.id == cleanId) {
      return currentDetail;
    }
    await _ref.read(onTripCompanionProvider.notifier).ensureHydrated();
    final cached =
        _ref.read(onTripCompanionProvider.notifier).getCachedTrip(cleanId);
    if (cached != null) return cached;
    try {
      final fetched =
          await _ref.read(tripRepositoryProvider).getTripDetail(cleanId);
      await _ref
          .read(onTripCompanionProvider.notifier)
          .cacheTripSnapshot(fetched);
      return fetched;
    } catch (_) {
      return null;
    }
  }

  void markOnTripProposalConfirmed({
    required String messageId,
    required String summaryVi,
    String? updatedContent,
  }) {
    _updateMessageById(messageId, (existing) {
      final prop = existing.onTripProposal;
      if (prop == null) return existing;
      return existing.copyWith(
        onTripProposal: prop.copyWith(
          isConfirmed: true,
          confirmedSummaryVi: summaryVi,
          proposedContent: updatedContent ?? prop.proposedContent,
        ),
      );
    });
  }

  Future<void> selectOnTripDisambiguatedStop({
    required String disambiguationMessageId,
    required WandyOnTripStopOption chosenStop,
    bool isKeyboardOpen = false,
  }) async {
    final msgIdx =
        state.messages.indexWhere((m) => m.id == disambiguationMessageId);
    if (msgIdx < 0) return;
    final msg = state.messages[msgIdx];
    final prop = msg.onTripProposal;
    if (prop == null || prop.kind != WandyOnTripProposalKind.disambiguation) {
      return;
    }

    final originScopeKey = scopeKeyForMessage(msg);
    final scope = _scopeFor(originScopeKey);
    if (scope.inFlightCount > 0 || scope.isPreparingSend) return;

    if (_activeOnTripContext != null &&
        _activeOnTripContext!.tripId == chosenStop.tripId) {
      _activeOnTripContext = WandyOnTripHandoffContext(
        tripId: chosenStop.tripId,
        itemId: chosenStop.itemId,
        tripTitle: prop.tripTitle,
        stopName: chosenStop.stopName,
        placeId: chosenStop.placeId,
      );
    }

    final trip = await resolveTripForOnTripContext(prop.tripId);
    if (trip == null) return;

    final resolvedTurn = resolveWandyOnTripTurn(
      proposalId:
          'ontrip_prop_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}',
      trip: trip,
      companionState: _ref.read(onTripCompanionProvider),
      defaultItemId: chosenStop.itemId,
      userPrompt: prop.rawUserPrompt,
      forcedIntentKind: prop.pendingIntentKind,
      forcedItemId: chosenStop.itemId,
    );

    if (resolvedTurn.proposal != null) {
      final userPickId =
          'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
      final assistantId =
          'assistant_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
      final p = resolvedTurn.proposal!;
      final nextMsgs = [
        ...state.messages,
        ChatMessage(
          id: userPickId,
          role: MessageRole.user,
          content: 'Chọn: ${chosenStop.stopName}',
          timestamp: DateTime.now(),
          scopeKey: originScopeKey,
          contextPlaceId: chosenStop.placeId,
          contextPlaceName: chosenStop.stopName,
        ),
        ChatMessage(
          id: assistantId,
          role: MessageRole.assistant,
          content: resolvedTurn.assistantReplyVi,
          timestamp: DateTime.now(),
          scopeKey: originScopeKey,
          retrievalStatus: RetrievalStatus.ok,
          sourceUserPrompt: prop.rawUserPrompt,
          photoPlaceId: p.placeId,
          photoPlaceName: p.stopName,
          contextPlaceId: p.placeId,
          contextPlaceName: p.stopName,
          onTripProposal: p,
        ),
      ];
      scope.status = ChatStatus.success;
      _syncActiveState(messages: nextMsgs, threadScopeKey: originScopeKey);
      return;
    }

    scope.boundPlaceId = chosenStop.placeId;
    scope.boundPlaceName = chosenStop.stopName;
    await sendMessage(
      '${prop.rawUserPrompt} (${chosenStop.stopName})',
      isKeyboardOpen: isKeyboardOpen,
    );
  }

  List<ChatMessage> _insertAssistantAfterUser(
    List<ChatMessage> current,
    String userMessageId,
    ChatMessage assistantMessage,
  ) {
    final idx = current.indexWhere((m) => m.id == userMessageId);
    if (idx < 0 || idx == current.length - 1) {
      return [...current, assistantMessage];
    }
    return [
      ...current.sublist(0, idx + 1),
      assistantMessage,
      ...current.sublist(idx + 1),
    ];
  }

  void _updateMessageById(
    String messageId,
    ChatMessage Function(ChatMessage existing) updater,
  ) {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final updated = List<ChatMessage>.from(state.messages);
    updated[idx] = updater(updated[idx]);
    state = state.copyWith(messages: updated);
  }

  Future<void> _hydratePhotosFromPlaceDetail({
    required String assistantMessageId,
    required String placeId,
    required String? fallbackPlaceName,
    required String? fallbackPlaceCity,
    required int authEpoch,
    required String? serverPhotoStatus,
  }) async {
    try {
      final place =
          await _ref.read(placeRepositoryProvider).getPlaceById(placeId);
      if (!mounted || authEpoch != _authEpoch) return;

      final extracted = WandyPhotoItem.fromPlaceModel(place, maxPhotos: 3);
      final resolvedCity =
          (place.destinationName != null && place.destinationName!.trim().isNotEmpty)
              ? place.destinationName!.trim()
              : fallbackPlaceCity;
      _updateMessageById(assistantMessageId, (existing) {
        if (existing.photoPlaceId != placeId) return existing;
        if (extracted.isNotEmpty) {
          return existing.copyWith(
            photos: extracted,
            photoStatus: 'ok',
            photoPlaceId: place.id,
            photoPlaceName: place.name,
            photoPlaceCity: resolvedCity,
            isLoadingPhotos: false,
          );
        }
        return existing.copyWith(
          photoStatus: serverPhotoStatus ?? 'empty',
          photoPlaceId: place.id,
          photoPlaceName: place.name,
          photoPlaceCity: resolvedCity,
          isLoadingPhotos: false,
        );
      });
    } catch (_) {
      if (!mounted || authEpoch != _authEpoch) return;
      _updateMessageById(assistantMessageId, (existing) {
        if (existing.photoPlaceId != placeId) return existing;
        return existing.copyWith(
          photoStatus: serverPhotoStatus ?? 'empty',
          photoPlaceName: existing.photoPlaceName ?? fallbackPlaceName,
          photoPlaceCity: existing.photoPlaceCity ?? fallbackPlaceCity,
          isLoadingPhotos: false,
        );
      });
    }
  }

  void updateDraftForActiveScope(
    String text, {
    bool isAutoPrefilled = false,
  }) {
    final scope = _scopeFor(state.activeScopeKey);
    if (scope.draftText == text &&
        scope.isDraftAutoPrefilled == isAutoPrefilled) {
      return;
    }
    scope.draftText = text;
    scope.isDraftAutoPrefilled = isAutoPrefilled;
    state = state.copyWith(
      currentDraft: text,
      isCurrentDraftAutoPrefilled: isAutoPrefilled,
    );
  }

  Future<({List<WandyPlaceCandidate> inTargetCity, int totalSameNameCount})>
      _lookupSiblingBranches(
    String basePlaceName, {
    String? targetCity,
  }) async {
    final normalizedBase = foldViText(basePlaceName);
    if (normalizedBase.isEmpty) {
      return (inTargetCity: const <WandyPlaceCandidate>[], totalSameNameCount: 0);
    }
    try {
      final results = await _ref
          .read(placeRepositoryProvider)
          .getPlaces(search: basePlaceName.trim(), limit: 25)
          .timeout(const Duration(seconds: 4));
      final sameName = <WandyPlaceCandidate>[];
      for (final p in results) {
        if (foldViText(p.name) != normalizedBase) continue;
        final cCity = p.destinationName?.trim();
        final cAddr = p.address?.trim();
        sameName.add(
          WandyPlaceCandidate(
            placeId: p.id,
            placeName: p.name,
            city: (cCity != null && cCity.isNotEmpty)
                ? cCity
                : detectProactiveCitySwitch(cAddr ?? ''),
            address: (cAddr != null && cAddr.isNotEmpty) ? cAddr : null,
          ),
        );
      }
      if (targetCity == null || targetCity.trim().isEmpty) {
        return (inTargetCity: sameName, totalSameNameCount: sameName.length);
      }
      final foldedTarget = foldViText(targetCity);
      final filtered = sameName.where((c) {
        final fc = foldViText(c.city);
        if (fc.isNotEmpty &&
            (fc == foldedTarget ||
                fc.contains(foldedTarget) ||
                foldedTarget.contains(fc))) {
          return true;
        }
        final addrCity = detectProactiveCitySwitch(c.address ?? '');
        return addrCity != null && foldViText(addrCity) == foldedTarget;
      }).toList(growable: false);
      return (inTargetCity: filtered, totalSameNameCount: sameName.length);
    } catch (_) {
      return (inTargetCity: const <WandyPlaceCandidate>[], totalSameNameCount: 0);
    }
  }

  Future<List<WandyPlaceCandidate>> _enrichCandidatesWithAddresses(
    List<WandyPlaceCandidate> candidates,
  ) async {
    if (candidates.isEmpty) return candidates;
    try {
      final enriched = await Future.wait(
        candidates.map((cand) async {
          if (cand.placeId.isEmpty) return cand;
          try {
            final place = await _ref
                .read(placeRepositoryProvider)
                .getPlaceById(cand.placeId)
                .timeout(const Duration(seconds: 2));
            final pAddr = place.address?.trim();
            final pCity = place.destinationName?.trim();
            return cand.copyWith(
              placeName: place.name.trim().isNotEmpty
                  ? place.name.trim()
                  : cand.placeName,
              city: (pCity != null && pCity.isNotEmpty) ? pCity : cand.city,
              address: (pAddr != null && pAddr.isNotEmpty)
                  ? pAddr
                  : cand.address,
            );
          } catch (_) {
            return cand;
          }
        }),
      );
      return enriched;
    } catch (_) {
      return candidates;
    }
  }

  /// Bind the active conversation scope to a user-selected branch candidate
  /// (from multi-facility disambiguation or photo picker) WITHOUT breaking
  /// the current threadScopeKey or sessionId, so title, message content,
  /// source card, and Chỉ đường button all point to the exact same `placeId`.
  Future<void> selectDisambiguatedCandidate(
    WandyPlaceCandidate candidate, {
    String? sourceQuestion,
    List<WandyPlaceCandidate> siblingCandidates = const [],
    bool isKeyboardOpen = false,
    bool askPhotos = false,
  }) async {
    final turnSw = Stopwatch()..start();
    final cid = candidate.placeId.trim();
    if (cid.isEmpty) return;

    final String originScopeKey = state.activeScopeKey;
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);
    if (scope.inFlightCount > 0 || scope.isPreparingSend) {
      return;
    }

    final int requestAuthEpoch = _authEpoch;
    final int requestScopeEpoch = scope.epoch;

    if (scope.boundPlaceId != null && scope.boundPlaceId != cid) {
      scope.previousPlaceId = scope.boundPlaceId;
      scope.previousPlaceName = scope.boundPlaceName;
      scope.previousPlaceCity = scope.boundPlaceCity;
      scope.previousPlaceAddress = scope.boundPlaceAddress;
    }

    final sameCityCount = siblingCandidates
        .where(
          (s) =>
              foldViText(s.placeName) == foldViText(candidate.placeName) &&
              foldViText(s.city) == foldViText(candidate.city),
        )
        .length;

    scope.boundPlaceId = cid;
    scope.boundPlaceName = candidate.placeName.trim();
    scope.boundPlaceCity = candidate.city?.trim();
    scope.boundPlaceAddress = candidate.address?.trim();
    scope.boundDisambiguatedSameCity = sameCityCount >= 2;
    scope.boundAreaName = null;

    final pendingQ =
        (sourceQuestion ?? scope.pendingDisambiguationQuestion ?? '').trim();
    scope.pendingDisambiguationQuestion = null;

    final String displayUserText;
    final String outboundQuery;
    if (askPhotos) {
      displayUserText = 'Cho tôi xem ảnh tại ${candidate.displayTitle}';
      outboundQuery = 'Cho tôi xem ảnh ở đây';
    } else {
      final addrSuffix = (candidate.address != null &&
              candidate.address!.trim().isNotEmpty &&
              !candidate.address!.toLowerCase().contains('chưa có địa chỉ'))
          ? ' — ${candidate.address!.trim()}'
          : '';
      displayUserText = 'Chọn cơ sở: ${candidate.displayTitle}$addrSuffix';
      outboundQuery = pendingQ.isNotEmpty
          ? pendingQ
          : 'Cho tôi thông tin giờ mở cửa, giá vé và địa chỉ ở đây';
    }

    if (!mounted ||
        requestAuthEpoch != _authEpoch ||
        requestScopeEpoch != scope.epoch) {
      return;
    }

    final userMessageId =
        'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final userMessage = ChatMessage(
      id: userMessageId,
      role: MessageRole.user,
      content: displayUserText,
      timestamp: DateTime.now(),
      photoPlaceId: scope.boundPlaceId,
      photoPlaceName: scope.boundPlaceName,
      photoPlaceCity: scope.boundPlaceCity,
      contextPlaceId: scope.boundPlaceId,
      contextPlaceName: scope.boundPlaceName,
      contextPlaceCity: scope.boundPlaceCity,
      contextAreaName: null,
      scopeKey: originScopeKey,
    );

    await _executeChatTurn(
      originScopeKey: originScopeKey,
      userMessageId: userMessageId,
      trimmedMessage: outboundQuery,
      outboundMessage: outboundQuery,
      requestSessionId: scope.sessionId,
      boundPlaceId: scope.boundPlaceId,
      apiPlaceId: scope.boundPlaceId,
      boundPlaceName: scope.boundPlaceName,
      boundPlaceCity: scope.boundPlaceCity,
      boundPlaceAddress: scope.boundPlaceAddress,
      boundAreaName: null,
      optimisticMessages: [...state.messages, userMessage],
      turnStopwatch: turnSw,
      turnMode: 'select_candidate',
      isKeyboardOpen: isKeyboardOpen,
    );
  }

  /// Send message to Wandy with single-flight protection per scope,
  /// optimistic user bubble, strict scope isolation, session-preserving
  /// sibling branch resolution ("Còn Huế?", "còn Hue thì sao", "so sánh hai nơi"),
  /// and 3-milestone timing telemetry.
  Future<void> sendMessage(
    String text, {
    bool isKeyboardOpen = false,
  }) async {
    final turnSw = Stopwatch()..start();
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final String originScopeKey = state.activeScopeKey;
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);

    if (scope.inFlightCount > 0 || scope.isPreparingSend) {
      _recordSupportLog(
        event: 'ignored_duplicate_send',
        scopeKey: originScopeKey,
        sessionId: scope.sessionId,
        placeId: scope.boundPlaceId,
      );
      return;
    }

    final int prepareAuthEpoch = _authEpoch;
    final int prepareScopeEpoch = scope.epoch;
    scope.isPreparingSend = true;

    try {
      final activeOnTrip = _activeOnTripContext;
      if (activeOnTrip != null && originScopeKey.startsWith('ontrip:')) {
        final trip = await resolveTripForOnTripContext(activeOnTrip.tripId);
        if (trip != null &&
            prepareAuthEpoch == _authEpoch &&
            prepareScopeEpoch == scope.epoch) {
          final resolvedTurn = resolveWandyOnTripTurn(
            proposalId:
                'ontrip_prop_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}',
            trip: trip,
            companionState: _ref.read(onTripCompanionProvider),
            defaultItemId: activeOnTrip.itemId,
            userPrompt: trimmed,
          );
          if (resolvedTurn.proposal != null) {
            final userMsgId =
                'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
            final assistantMsgId =
                'assistant_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
            final p = resolvedTurn.proposal!;
            if (p.kind != WandyOnTripProposalKind.disambiguation) {
              _activeOnTripContext = WandyOnTripHandoffContext(
                tripId: p.tripId,
                itemId: p.itemId,
                tripTitle: p.tripTitle,
                stopName: p.stopName,
                placeId: p.placeId,
              );
              scope.boundPlaceId = p.placeId;
              scope.boundPlaceName = p.stopName;
            }
            final userMsg = ChatMessage(
              id: userMsgId,
              role: MessageRole.user,
              content: trimmed,
              timestamp: DateTime.now(),
              scopeKey: originScopeKey,
              contextPlaceId: p.placeId,
              contextPlaceName: p.stopName,
            );
            scope.draftText = '';
            scope.isDraftAutoPrefilled = false;
            scope.errorMessage = null;
            scope.errorKind = null;
            final ackMs = turnSw.elapsedMilliseconds < 1
                ? 1
                : turnSw.elapsedMilliseconds;

            var effectiveProposal = p;
            var effectiveReplyVi = resolvedTurn.assistantReplyVi;
            WandyServerTiming? serverTiming;

            if (p.kind == WandyOnTripProposalKind.reminder) {
              scope.status = ChatStatus.loading;
              _syncActiveState(
                messages: [...state.messages, userMsg],
                threadScopeKey: originScopeKey,
                selectedTripId: trip.id,
                selectedTripTitle: trip.title,
                updateSelectedTrip: true,
                lastTapToAckMs: ackMs,
              );
              try {
                final serverResp = await _repository
                    .sendMessage(
                      ChatRequest(
                        message: trimmed,
                        sessionId: scope.sessionId,
                        placeId: p.placeId,
                        placeName: p.stopName,
                        tripId: p.tripId,
                        itemId: p.itemId,
                      ),
                    )
                    .timeout(const Duration(seconds: 8));
                if (!mounted ||
                    prepareAuthEpoch != _authEpoch ||
                    prepareScopeEpoch != scope.epoch) {
                  return;
                }
                if (serverResp.sessionId.trim().isNotEmpty) {
                  scope.sessionId = serverResp.sessionId.trim();
                }
                serverTiming = serverResp.timingMs;
                final srvProp = serverResp.stopReminderProposal;
                if (srvProp != null) {
                  final srvLead = srvProp['leadMinutes'];
                  final srvHm =
                      (srvProp['computedReminderTime'] as String?)?.trim();
                  final srvSnapStart =
                      (srvProp['snapshotApprovedStartTime'] as String?)?.trim();
                  final canAdoptServerClock = p.effectiveStartTimeHm == null ||
                      srvSnapStart == null ||
                      srvSnapStart.isEmpty ||
                      srvSnapStart == p.effectiveStartTimeHm;
                  effectiveProposal = WandyOnTripActionProposal(
                    proposalId: p.proposalId,
                    kind: p.kind,
                    pendingIntentKind: p.pendingIntentKind,
                    rawUserPrompt: p.rawUserPrompt,
                    tripId: p.tripId,
                    tripTitle: p.tripTitle,
                    itemId: p.itemId,
                    stopName: p.stopName,
                    placeId: p.placeId,
                    verifiedAddress: p.verifiedAddress,
                    dayNumber: p.dayNumber,
                    dateLabel: p.dateLabel,
                    stopTimeRangeLabel: p.stopTimeRangeLabel,
                    effectiveStartTimeHm: p.effectiveStartTimeHm,
                    leadMinutes:
                        srvLead is int && srvLead > 0 ? srvLead : p.leadMinutes,
                    reminderHmLabel: (canAdoptServerClock &&
                            srvHm != null &&
                            srvHm.isNotEmpty)
                        ? srvHm
                        : p.reminderHmLabel,
                    proposedContent: p.proposedContent,
                    hasCoordinates: p.hasCoordinates,
                    missingCoordinatesReason: p.missingCoordinatesReason,
                  );
                  if (canAdoptServerClock &&
                      serverResp.reply.trim().isNotEmpty) {
                    effectiveReplyVi = serverResp.reply.trim();
                  }
                }
                // ignore: avoid_print
                print(
                  '[GoMate][WandyOnTrip] reminder_turn tripId=${p.tripId} '
                  'itemId=${p.itemId} sessionId=${scope.sessionId ?? "local"} '
                  'traceId=${serverTiming?.traceId ?? "none"} '
                  'reminderHm=${effectiveProposal.reminderHmLabel}',
                );
              } catch (_) {
                // Offline / stub fallback: keep deterministic local proposal card.
              }
            }

            scope.status = ChatStatus.success;
            final updatedMsgs = [
              ...state.messages.where((m) => m.id != userMsgId),
              userMsg,
              ChatMessage(
                id: assistantMsgId,
                role: MessageRole.assistant,
                content: effectiveReplyVi,
                timestamp: DateTime.now(),
                scopeKey: originScopeKey,
                retrievalStatus: RetrievalStatus.ok,
                sourceUserPrompt: trimmed,
                photoPlaceId: effectiveProposal.placeId,
                photoPlaceName: effectiveProposal.stopName,
                contextPlaceId: effectiveProposal.placeId,
                contextPlaceName: effectiveProposal.stopName,
                serverTiming: serverTiming,
                onTripProposal: effectiveProposal,
              ),
            ];
            scope.isPreparingSend = false;
            _syncActiveState(
              messages: updatedMsgs,
              threadScopeKey: originScopeKey,
              selectedTripId: trip.id,
              selectedTripTitle: trip.title,
              updateSelectedTrip: true,
              lastTapToAckMs: ackMs,
              lastTapToUsefulMs: turnSw.elapsedMilliseconds,
            );
            return;
          }
          if (resolvedTurn.forwardToLiveWandyStop != null) {
            final fwd = resolvedTurn.forwardToLiveWandyStop!;
            if (fwd.placeId != null && fwd.placeId!.trim().isNotEmpty) {
              scope.boundPlaceId = fwd.placeId!.trim();
            }
            if (fwd.stopName.trim().isNotEmpty) {
              scope.boundPlaceName = fwd.stopName.trim();
            }
          }
        }
      }

      final bool isComparison = isComparisonQuery(trimmed);
      final bool hadPriorContextInScope = scope.boundPlaceId != null ||
          scope.boundAreaName != null ||
          state.messages.any((m) => scopeKeyForMessage(m) == originScopeKey);
      String? priorImpliedCity = scope.boundPlaceCity ?? scope.boundAreaName;
      if (priorImpliedCity == null && hadPriorContextInScope) {
        for (final m in state.messages.reversed) {
          if (scopeKeyForMessage(m) != originScopeKey) continue;
          final c = detectProactiveCitySwitch(m.content);
          if (c != null) {
            priorImpliedCity = c;
            break;
          }
        }
      }

      final String? oldPlaceId = scope.boundPlaceId;
      final String? oldPlaceName = scope.boundPlaceName;
      final String? oldPlaceCity = scope.boundPlaceCity;
      final String? oldPlaceAddress = scope.boundPlaceAddress;
      final String? baseMuseumName =
          oldPlaceName ?? scope.previousPlaceName ?? scope.entryPlaceName;

      final String? switchedCity = (!isComparison && hadPriorContextInScope)
          ? detectProactiveCitySwitch(
              trimmed,
              currentCity: priorImpliedCity,
              currentPlaceName: baseMuseumName,
            )
          : null;

      String? apiPlaceIdOverride;

      if (switchedCity != null &&
          (oldPlaceId != null ||
              scope.boundAreaName != null ||
              priorImpliedCity != null ||
              baseMuseumName != null)) {
        final bool explicitGeneralArea = isExplicitGeneralAreaBrowseQuery(
          trimmed,
          currentPlaceName: baseMuseumName,
        );

        if (explicitGeneralArea ||
            baseMuseumName == null ||
            baseMuseumName.trim().isEmpty) {
          if (oldPlaceId != null) {
            scope.previousPlaceId = oldPlaceId;
            scope.previousPlaceName = oldPlaceName;
            scope.previousPlaceCity = oldPlaceCity;
            scope.previousPlaceAddress = oldPlaceAddress;
          }
          scope.boundPlaceId = null;
          scope.boundPlaceName = null;
          scope.boundPlaceCity = null;
          scope.boundPlaceAddress = null;
          scope.boundDisambiguatedSameCity = false;
          scope.boundAreaName = switchedCity;
          // Preserve scope.sessionId across follow-up turns!
        } else {
          // Customer mentioned a new city (e.g. "Còn Huế?", "Còn Huế thì sao?", "còn Hue thì sao")
          // while discussing a museum/POI -> look up sibling branch by the previous turn's POI name!
          final lookup = await _lookupSiblingBranches(
            baseMuseumName,
            targetCity: switchedCity,
          );
          if (!mounted ||
              prepareAuthEpoch != _authEpoch ||
              prepareScopeEpoch != scope.epoch) {
            return;
          }

          if (lookup.inTargetCity.length >= 2) {
            // Multiple same-name facilities in that same target city -> ask user to choose with address!
            scope.pendingDisambiguationQuestion = trimmed;
            final userMsgId =
                'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
            final assistantMsgId =
                'assistant_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
            final userMsg = ChatMessage(
              id: userMsgId,
              role: MessageRole.user,
              content: trimmed,
              timestamp: DateTime.now(),
              contextPlaceId: scope.boundPlaceId,
              contextPlaceName: scope.boundPlaceName,
              contextPlaceCity: scope.boundPlaceCity,
              scopeKey: originScopeKey,
            );
            final lines = <String>[
              'Tại **$switchedCity**, hiện có **${lookup.inTargetCity.length} cơ sở cùng tên $baseMuseumName**:',
              for (var i = 0; i < lookup.inTargetCity.length; i++)
                '${i + 1}. **${lookup.inTargetCity[i].displayTitle}** — Địa chỉ: **${lookup.inTargetCity[i].address ?? 'Chưa có địa chỉ số nhà cụ thể'}**',
              '',
              'Vui lòng chọn đúng cơ sở bên dưới để xem thông tin xác minh:',
            ];
            final disambigMsg = ChatMessage(
              id: assistantMsgId,
              role: MessageRole.assistant,
              content: lines.join('\n'),
              timestamp: DateTime.now(),
              retrievalStatus: RetrievalStatus.empty,
              sourceUserPrompt: trimmed,
              scopeKey: originScopeKey,
              placeCandidates: lookup.inTargetCity,
              answerMode: 'place_disambiguation',
            );
            scope.draftText = '';
            scope.isDraftAutoPrefilled = false;
            scope.status = ChatStatus.success;
            scope.isPreparingSend = false;
            _syncActiveState(
              messages: [...state.messages, userMsg, disambigMsg],
            );
            return;
          } else if (lookup.inTargetCity.length == 1) {
            final matchedBranch = lookup.inTargetCity.first;
            if (oldPlaceId != null && oldPlaceId != matchedBranch.placeId) {
              scope.previousPlaceId = oldPlaceId;
              scope.previousPlaceName = oldPlaceName;
              scope.previousPlaceCity = oldPlaceCity;
              scope.previousPlaceAddress = oldPlaceAddress;
            }
            scope.boundPlaceId = matchedBranch.placeId;
            scope.boundPlaceName = matchedBranch.placeName;
            scope.boundPlaceCity = matchedBranch.city ?? switchedCity;
            scope.boundPlaceAddress = matchedBranch.address;
            scope.boundDisambiguatedSameCity = false;
            scope.boundAreaName = null;
            // Send prior UI-pinned placeId + preserved sessionId so Backend 78303be
            // triggers deterministic `branch_switch` (<150ms) and records previous_place_id!
            apiPlaceIdOverride =
                (oldPlaceId != null && oldPlaceId != matchedBranch.placeId)
                    ? oldPlaceId
                    : matchedBranch.placeId;
          } else if (lookup.totalSameNameCount > 0) {
            // Catalog confirmed this POI has NO sibling branch in switchedCity (e.g. Bảo tàng Quảng Ninh -> Huế)
            if (oldPlaceId != null) {
              scope.previousPlaceId = oldPlaceId;
              scope.previousPlaceName = oldPlaceName;
              scope.previousPlaceCity = oldPlaceCity;
              scope.previousPlaceAddress = oldPlaceAddress;
            }
            scope.boundPlaceId = null;
            scope.boundPlaceName = null;
            scope.boundPlaceCity = null;
            scope.boundPlaceAddress = null;
            scope.boundDisambiguatedSameCity = false;
            scope.boundAreaName = switchedCity;
          } else {
            // Offline / unstubbed catalog fallback: keep session & prior placeId so Backend's
            // entity_trace can resolve the sibling branch if available!
            if (oldPlaceId != null) {
              scope.previousPlaceId = oldPlaceId;
              scope.previousPlaceName = oldPlaceName;
              scope.previousPlaceCity = oldPlaceCity;
              scope.previousPlaceAddress = oldPlaceAddress;
            }
            apiPlaceIdOverride = oldPlaceId;
            scope.boundPlaceCity = switchedCity;
          }
        }
      }

      final String? boundPlaceId = scope.boundPlaceId;
      final String? boundPlaceName = scope.boundPlaceName;
      final String? boundPlaceCity = scope.boundPlaceCity;
      final String? boundPlaceAddress = scope.boundPlaceAddress;
      final String? boundAreaName = scope.boundAreaName;
      final String? apiPlaceId = apiPlaceIdOverride ?? boundPlaceId;

      String outboundMessage = trimmed;
      if (!isComparison &&
          boundPlaceId == null &&
          boundAreaName != null &&
          boundAreaName.isNotEmpty) {
        final mentionsCurrentArea =
            detectProactiveCitySwitch(trimmed) == boundAreaName ||
                foldViText(trimmed).contains(foldViText(boundAreaName));
        if (!mentionsCurrentArea) {
          outboundMessage = '$trimmed (tại $boundAreaName)';
        }
      }

      final existingFailed = scope.lastFailedTurn;
      final bool canReuseFailedBubble = existingFailed != null &&
          existingFailed.message == trimmed &&
          state.messages.any((m) => m.id == existingFailed.userMessageId);

      final String userMessageId;
      final String? requestSessionId;
      List<ChatMessage> nextMessages = state.messages;

      if (canReuseFailedBubble) {
        userMessageId = existingFailed.userMessageId;
        requestSessionId = existingFailed.sessionId ?? scope.sessionId;
      } else {
        userMessageId =
            'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
        requestSessionId = scope.sessionId;
        final userMessage = ChatMessage(
          id: userMessageId,
          role: MessageRole.user,
          content: trimmed,
          timestamp: DateTime.now(),
          photoPlaceId: boundPlaceId,
          photoPlaceName: boundPlaceName,
          photoPlaceCity: boundPlaceCity,
          contextPlaceId: boundPlaceId,
          contextPlaceName: boundPlaceName,
          contextPlaceCity: boundPlaceCity,
          contextAreaName: boundAreaName,
          scopeKey: originScopeKey,
        );
        nextMessages = [...state.messages, userMessage];
      }

      scope.draftText = '';
      scope.isDraftAutoPrefilled = false;
      scope.isPreparingSend = false;

      await _executeChatTurn(
        originScopeKey: originScopeKey,
        userMessageId: userMessageId,
        trimmedMessage: trimmed,
        outboundMessage: outboundMessage,
        requestSessionId: requestSessionId,
        boundPlaceId: boundPlaceId,
        apiPlaceId: apiPlaceId,
        boundPlaceName: boundPlaceName,
        boundPlaceCity: boundPlaceCity,
        boundPlaceAddress: boundPlaceAddress,
        boundAreaName: boundAreaName,
        optimisticMessages: nextMessages,
        turnStopwatch: turnSw,
        turnMode: isKeyboardOpen ? 'send_keyboard_open' : 'send',
        isKeyboardOpen: isKeyboardOpen,
      );
    } finally {
      scope.isPreparingSend = false;
    }
  }

  /// Retry the last failed message in the active scope without duplicating
  /// the user bubble and while preserving the exact message, session, and place.
  Future<void> retryLastMessage({bool isKeyboardOpen = false}) async {
    final turnSw = Stopwatch()..start();
    final String originScopeKey = state.activeScopeKey;
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);

    if (scope.inFlightCount > 0 || scope.isPreparingSend) {
      _recordSupportLog(
        event: 'ignored_duplicate_retry',
        scopeKey: originScopeKey,
        sessionId: scope.sessionId,
        placeId: scope.boundPlaceId,
      );
      return;
    }

    final failed = scope.lastFailedTurn;
    if (failed == null || failed.message.trim().isEmpty) {
      return;
    }

    List<ChatMessage> nextMessages = state.messages;
    if (!nextMessages.any((m) => m.id == failed.userMessageId)) {
      nextMessages = [
        ...nextMessages,
        ChatMessage(
          id: failed.userMessageId,
          role: MessageRole.user,
          content: failed.message,
          timestamp: DateTime.now(),
          photoPlaceId: failed.placeId,
          photoPlaceName: failed.placeName,
          photoPlaceCity: failed.placeCity,
          contextPlaceId: failed.placeId,
          contextPlaceName: failed.placeName,
          contextPlaceCity: failed.placeCity,
          contextAreaName: failed.areaName,
          scopeKey: failed.scopeKey,
        ),
      ];
    }

    await _executeChatTurn(
      originScopeKey: failed.scopeKey,
      userMessageId: failed.userMessageId,
      trimmedMessage: failed.message,
      outboundMessage: failed.outboundMessage,
      requestSessionId: failed.sessionId ?? scope.sessionId,
      boundPlaceId: failed.placeId,
      apiPlaceId: failed.apiPlaceId ?? failed.placeId,
      boundPlaceName: failed.placeName,
      boundPlaceCity: failed.placeCity,
      boundPlaceAddress: failed.placeAddress,
      boundAreaName: failed.areaName,
      optimisticMessages: nextMessages,
      turnStopwatch: turnSw,
      turnMode: 'retry',
      isKeyboardOpen: isKeyboardOpen,
    );
  }

  Future<void> _executeChatTurn({
    required String originScopeKey,
    required String userMessageId,
    required String trimmedMessage,
    required String outboundMessage,
    required String? requestSessionId,
    required String? boundPlaceId,
    String? apiPlaceId,
    required String? boundPlaceName,
    required String? boundPlaceCity,
    String? boundPlaceAddress,
    required String? boundAreaName,
    required List<ChatMessage> optimisticMessages,
    required Stopwatch turnStopwatch,
    required String turnMode,
    required bool isKeyboardOpen,
  }) async {
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);
    final int requestAuthEpoch = _authEpoch;
    final int requestScopeEpoch = scope.epoch;
    final bool wantsPhotos = isLocalPoiPhotoQuery(trimmedMessage);
    final bool isComparison = isComparisonQuery(trimmedMessage);
    final String? effectiveApiPlaceId = apiPlaceId ?? boundPlaceId;

    scope.inFlightCount++;
    scope.status = ChatStatus.loading;
    scope.errorMessage = null;
    scope.errorKind = null;
    scope.retryAfterSeconds = null;

    int ackMs = turnStopwatch.elapsedMilliseconds;
    if (ackMs < 1) ackMs = 1;
    _syncActiveState(
      messages: optimisticMessages,
      lastTapToAckMs: ackMs,
    );
    _scheduleFrameCallback(() {
      final paintedAckMs = turnStopwatch.elapsedMilliseconds < 1
          ? 1
          : turnStopwatch.elapsedMilliseconds;
      ackMs = paintedAckMs;
      if (mounted) {
        state = state.copyWith(lastTapToAckMs: paintedAckMs);
      }
      // ignore: avoid_print
      print(
        '[GoMate][WandyTiming] milestone=1_tap_ack turn=$userMessageId '
        'mode=$turnMode keyboard=$isKeyboardOpen '
        'tap_to_ack_ms=$paintedAckMs scope=$originScopeKey',
      );
    });

    _recordSupportLog(
      event: 'send_start',
      scopeKey: originScopeKey,
      sessionId: requestSessionId,
      placeId: effectiveApiPlaceId,
    );

    try {
      final activeOnTripForRequest =
          (_activeOnTripContext != null && originScopeKey.startsWith('ontrip:'))
              ? _activeOnTripContext
              : null;
      final request = ChatRequest(
        message: outboundMessage,
        sessionId: requestSessionId,
        placeId: effectiveApiPlaceId,
        placeName: boundPlaceName,
        tripId: activeOnTripForRequest?.tripId,
        itemId: activeOnTripForRequest?.itemId,
      );

      final response = await _repository.sendMessage(request);
      final int serverResponseMs = turnStopwatch.elapsedMilliseconds < ackMs
          ? ackMs
          : turnStopwatch.elapsedMilliseconds;
      final serverTiming = response.timingMs;
      final entityTrace = serverTiming?.entityTrace;

      // ignore: avoid_print
      print(
        '[GoMate][WandyTiming] milestone=2_server_response is_error=false '
        'turn=$userMessageId mode=$turnMode '
        'tap_to_server_ms=$serverResponseMs '
        'server_total_ms=${serverTiming?.totalMs ?? "-"} '
        'retrieval_ms=${serverTiming?.retrievalMs ?? "-"} '
        'llm_wait_ms=${serverTiming?.llmWaitMs ?? "-"} '
        'retry_count=${serverTiming?.retryCount ?? 0} '
        'retry_wait_ms=${serverTiming?.retryWaitMs ?? "-"} '
        'answer_mode=${response.answerMode ?? "-"} '
        'scope=$originScopeKey',
      );

      if (!mounted ||
          requestAuthEpoch != _authEpoch ||
          requestScopeEpoch != scope.epoch) {
        return;
      }

      List<WandyPlaceCandidate> enrichedCandidates = response.placeCandidates;
      if (enrichedCandidates.isNotEmpty) {
        enrichedCandidates =
            await _enrichCandidatesWithAddresses(enrichedCandidates);
        if (!mounted ||
            requestAuthEpoch != _authEpoch ||
            requestScopeEpoch != scope.epoch) {
          return;
        }
      }

      scope.inFlightCount = (scope.inFlightCount - 1).clamp(0, 999);
      scope.status =
          scope.inFlightCount > 0 ? ChatStatus.loading : ChatStatus.success;
      scope.errorMessage = null;
      scope.errorKind = null;
      scope.retryAfterSeconds = null;
      scope.lastFailedTurn = null;
      if (response.sessionId.isNotEmpty) {
        scope.sessionId = response.sessionId;
      }

      if (response.answerMode == 'place_disambiguation' ||
          (enrichedCandidates.isNotEmpty &&
              response.photoStatus != 'needs_place_selection')) {
        scope.pendingDisambiguationQuestion = trimmedMessage;
      }

      final safeSources = response.retrievalStatus == RetrievalStatus.ok
          ? response.sources
          : const <String>[];

      final confirmedIds = entityTrace?.confirmedPlaceIds ?? const <String>[];
      final bool isComparisonReply = isComparison || confirmedIds.length >= 2;
      final String? singleConfirmedPlaceId =
          confirmedIds.length == 1 ? confirmedIds.first : null;
      final String? singleConfirmedPlaceName = confirmedIds.length == 1
          ? entityTrace?.confirmedPlaceName
          : null;
      final String? singleConfirmedCity =
          confirmedIds.length == 1 ? entityTrace?.confirmedCity : null;

      final replyResolvedCity = isComparisonReply
          ? null
          : detectResolvedCityInReply(response.reply);

      String? effectivePlaceId =
          (response.photoPlaceId != null && response.photoPlaceId!.isNotEmpty)
              ? response.photoPlaceId
              : (singleConfirmedPlaceId ?? boundPlaceId);
      String? effectivePlaceName = (response.photoPlaceName != null &&
              response.photoPlaceName!.isNotEmpty)
          ? response.photoPlaceName
          : (singleConfirmedPlaceName ?? boundPlaceName);
      String? effectivePlaceCity = (response.photoPlaceCity != null &&
              response.photoPlaceCity!.isNotEmpty)
          ? response.photoPlaceCity
          : (singleConfirmedCity ??
              replyResolvedCity ??
              boundPlaceCity ??
              boundAreaName);

      // Align scope boundPlace when Backend's entityTrace confirmed a single resolved POI
      // (e.g. Huế sibling `049090ca-2127-53be-ad93-8f8e60e9ac34` after "Còn Huế thì sao?").
      if (!isComparisonReply &&
          response.answerMode != 'place_disambiguation' &&
          singleConfirmedPlaceId != null &&
          singleConfirmedPlaceId.isNotEmpty) {
        if (scope.boundPlaceId != null &&
            scope.boundPlaceId != singleConfirmedPlaceId) {
          scope.previousPlaceId = scope.boundPlaceId;
          scope.previousPlaceName = scope.boundPlaceName;
          scope.previousPlaceCity = scope.boundPlaceCity;
          scope.previousPlaceAddress = scope.boundPlaceAddress;
        }
        scope.boundPlaceId = singleConfirmedPlaceId;
        scope.boundPlaceName = effectivePlaceName ?? scope.boundPlaceName;
        scope.boundPlaceCity = effectivePlaceCity ?? scope.boundPlaceCity;
        scope.boundAreaName = null;
      } else if (!isComparisonReply &&
          replyResolvedCity != null &&
          scope.boundPlaceCity != null &&
          replyResolvedCity != scope.boundPlaceCity &&
          singleConfirmedPlaceId == null &&
          boundPlaceId == effectiveApiPlaceId) {
        scope.previousPlaceId = scope.boundPlaceId;
        scope.previousPlaceName = scope.boundPlaceName;
        scope.previousPlaceCity = scope.boundPlaceCity;
        scope.boundPlaceId = null;
        scope.boundPlaceName = null;
        scope.boundPlaceCity = null;
        scope.boundAreaName = replyResolvedCity;
        effectivePlaceId = null;
      } else if (scope.boundPlaceId == null &&
          scope.boundAreaName != null &&
          effectivePlaceId != null &&
          effectivePlaceId.isNotEmpty &&
          effectivePlaceName != null &&
          effectivePlaceName.isNotEmpty) {
        scope.boundPlaceId = effectivePlaceId;
        scope.boundPlaceName = effectivePlaceName;
        scope.boundPlaceCity = effectivePlaceCity ?? scope.boundAreaName;
        scope.boundAreaName = null;
      }

      // Build comparison metadata so Turn 3 ("So sánh hai nơi") distinguishes each branch's source & directions
      List<WandyPlaceCandidate> comparisonPlaces = const [];
      if (isComparisonReply) {
        if (entityTrace != null &&
            entityTrace.searchReturnedPlaces.length >= 2) {
          comparisonPlaces =
              entityTrace.searchReturnedPlaces.take(2).toList(growable: false);
        } else if (scope.previousPlaceId != null &&
            scope.boundPlaceId != null &&
            scope.previousPlaceId != scope.boundPlaceId) {
          comparisonPlaces = [
            WandyPlaceCandidate(
              placeId: scope.previousPlaceId!,
              placeName:
                  scope.previousPlaceName ?? scope.boundPlaceName ?? '',
              city: scope.previousPlaceCity,
              address: scope.previousPlaceAddress,
            ),
            WandyPlaceCandidate(
              placeId: scope.boundPlaceId!,
              placeName: scope.boundPlaceName ?? '',
              city: scope.boundPlaceCity,
              address: scope.boundPlaceAddress,
            ),
          ];
        }
      }
      final sourceCityByUrl = isComparisonReply
          ? extractComparisonSourceCities(
              response.reply,
              entityTrace: entityTrace,
              sources: safeSources,
            )
          : const <String, String>{};

      String? initialPhotoStatus = response.photoStatus;
      if (wantsPhotos && initialPhotoStatus == null) {
        if (effectivePlaceId == null || effectivePlaceId.isEmpty) {
          initialPhotoStatus = 'needs_place_selection';
        } else if (response.photos.isNotEmpty) {
          initialPhotoStatus = 'ok';
        }
      }

      final bool shouldHydrateFromPlaceDetail = wantsPhotos &&
          initialPhotoStatus != 'needs_place_selection' &&
          effectivePlaceId != null &&
          effectivePlaceId.isNotEmpty &&
          response.photos.isEmpty;

      final hydratedPhotos = response.photos
          .take(3)
          .map(
            (p) => (p.placeCity == null || p.placeCity!.isEmpty) &&
                    effectivePlaceCity != null &&
                    effectivePlaceCity.isNotEmpty
                ? WandyPhotoItem(
                    imageUrl: p.imageUrl,
                    caption: p.caption,
                    artist: p.artist,
                    license: p.license,
                    sourceName: p.sourceName,
                    sourceUrl: p.sourceUrl,
                    placeId: p.placeId,
                    placeName: p.placeName,
                    placeCity: effectivePlaceCity,
                  )
                : p,
          )
          .toList();

      final resolvedMsgPlaceId = scope.boundPlaceId ?? effectivePlaceId;
      final resolvedMsgPlaceName = scope.boundPlaceName ?? effectivePlaceName;
      final resolvedMsgPlaceCity = scope.boundPlaceCity ?? effectivePlaceCity;

      // Single source of truth from Backend (`response.canPlanTrip` + `planningContext`):
      // never override `canPlanTrip == false` via duplicate Mobile keyword rules.
      WandyPlanningContext? resolvedPlanCtx;
      bool canPlan = false;
      if (response.canPlanTrip) {
        final fallbackParsed = WandyPlanningContext.extractFromPrompt(trimmedMessage);
        final basePlanCtx = response.planningContext != null
            ? WandyPlanningContext(
                rawPrompt: response.planningContext!.rawPrompt.trim().isNotEmpty
                    ? response.planningContext!.rawPrompt.trim()
                    : trimmedMessage,
                partySize:
                    response.planningContext!.partySize ?? fallbackParsed?.partySize,
                partyDescription: response.planningContext!.partyDescription ??
                    fallbackParsed?.partyDescription,
                timeWindowStart: response.planningContext!.timeWindowStart ??
                    fallbackParsed?.timeWindowStart,
                timeWindowEnd: response.planningContext!.timeWindowEnd ??
                    fallbackParsed?.timeWindowEnd,
                proposedTimeWindowStart:
                    response.planningContext!.proposedTimeWindowStart,
                proposedTimeWindowEnd:
                    response.planningContext!.proposedTimeWindowEnd,
                totalBudget: response.planningContext!.totalBudget ??
                    fallbackParsed?.totalBudget,
                interests: response.planningContext!.interests.isNotEmpty
                    ? response.planningContext!.interests
                    : (fallbackParsed?.interests ?? const []),
                placeId: response.planningContext!.placeId,
                placeName: response.planningContext!.placeName,
                sessionLabelVi: response.planningContext!.sessionLabelVi ??
                    fallbackParsed?.sessionLabelVi,
                timeWindowStatus: response.planningContext!.timeWindowStatus,
                recommendedPlaceIds:
                    response.planningContext!.recommendedPlaceIds,
                suggestedStops: response.planningContext!.suggestedStops,
              )
            : (fallbackParsed ?? WandyPlanningContext(rawPrompt: trimmedMessage));
        final enrichedPlanCtx = (!isComparisonReply &&
                basePlanCtx.recommendedPlaceIds.length < 2 &&
                basePlanCtx.suggestedStops.length < 2 &&
                basePlanCtx.placeId == null &&
                resolvedMsgPlaceId != null &&
                resolvedMsgPlaceId.isNotEmpty)
            ? basePlanCtx.copyWith(
                placeId: resolvedMsgPlaceId,
                placeName: basePlanCtx.placeName ?? resolvedMsgPlaceName,
              )
            : basePlanCtx;
        if (enrichedPlanCtx.hasSufficientContext) {
          resolvedPlanCtx = enrichedPlanCtx;
          canPlan = true;
        }
      }

      final assistantId =
          'assistant_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
      final assistantMessage = ChatMessage(
        id: assistantId,
        role: MessageRole.assistant,
        content: response.reply,
        timestamp: DateTime.now(),
        sources: safeSources,
        retrievalStatus: response.retrievalStatus,
        canPlanTrip: canPlan,
        sourceUserPrompt: trimmedMessage,
        planningContext: resolvedPlanCtx,
        videos: response.videos.take(3).toList(),
        videoTrace: response.videoTrace,
        photos: hydratedPhotos,
        photoStatus: initialPhotoStatus,
        photoPlaceId: resolvedMsgPlaceId,
        photoPlaceName: resolvedMsgPlaceName,
        photoPlaceCity: resolvedMsgPlaceCity,
        contextPlaceId: scope.boundPlaceId,
        contextPlaceName: scope.boundPlaceName,
        contextPlaceCity: scope.boundPlaceCity,
        contextAreaName: scope.boundAreaName,
        scopeKey: originScopeKey,
        placeCandidates: enrichedCandidates,
        isLoadingPhotos: shouldHydrateFromPlaceDetail,
        answerMode: response.answerMode,
        serverTiming: serverTiming,
        sourceCityByUrl: sourceCityByUrl,
        comparisonPlaces: comparisonPlaces,
      );

      final nextMessages = _insertAssistantAfterUser(
        state.messages,
        userMessageId,
        assistantMessage,
      );

      _recordSupportLog(
        event: 'send_ok',
        scopeKey: originScopeKey,
        statusCode: 201,
        sessionId: scope.sessionId,
        placeId: scope.boundPlaceId,
      );

      final immediateUsefulMs = turnStopwatch.elapsedMilliseconds < serverResponseMs
          ? serverResponseMs
          : turnStopwatch.elapsedMilliseconds;
      _syncActiveState(
        messages: nextMessages,
        lastTapToAckMs: ackMs,
        lastTapToServerMs: serverResponseMs,
        lastTapToUsefulMs: immediateUsefulMs,
      );

      _scheduleFrameCallback(() {
        final paintedUsefulMs =
            turnStopwatch.elapsedMilliseconds < serverResponseMs
                ? serverResponseMs
                : turnStopwatch.elapsedMilliseconds;
        if (mounted) {
          state = state.copyWith(
            lastTapToAckMs: ackMs,
            lastTapToServerMs: serverResponseMs,
            lastTapToUsefulMs: paintedUsefulMs,
          );
        }
        _recordTurnTiming(
          turnId: userMessageId,
          scopeKey: originScopeKey,
          mode: turnMode,
          keyboardOpen: isKeyboardOpen,
          tapToAckMs: ackMs,
          tapToServerResponseMs: serverResponseMs,
          tapToRenderMs: paintedUsefulMs,
          serverRetrievalMs: serverTiming?.retrievalMs,
          serverLlmWaitMs: serverTiming?.llmWaitMs,
          serverRetryCount: serverTiming?.retryCount ?? 0,
          serverRetryWaitMs: serverTiming?.retryWaitMs,
          serverTotalMs: serverTiming?.totalMs,
          answerMode: response.answerMode,
          isErrorTurn: false,
          outcome: 'useful_answer',
        );
      });

      if (shouldHydrateFromPlaceDetail) {
        unawaited(
          _hydratePhotosFromPlaceDetail(
            assistantMessageId: assistantId,
            placeId: effectivePlaceId,
            fallbackPlaceName: resolvedMsgPlaceName,
            fallbackPlaceCity: resolvedMsgPlaceCity,
            authEpoch: requestAuthEpoch,
            serverPhotoStatus: response.photoStatus,
          ),
        );
      }
    } on DioException catch (e) {
      final int serverErrorMs = turnStopwatch.elapsedMilliseconds < ackMs
          ? ackMs
          : turnStopwatch.elapsedMilliseconds;
      if (!mounted ||
          requestAuthEpoch != _authEpoch ||
          requestScopeEpoch != scope.epoch) {
        return;
      }

      scope.inFlightCount = (scope.inFlightCount - 1).clamp(0, 999);
      final mapped = _classifyAndMapError(e);
      final status = mapped.details.statusCode;

      // ignore: avoid_print
      print(
        '[GoMate][WandyTiming] milestone=2_server_response is_error=true '
        'turn=$userMessageId mode=$turnMode '
        'tap_to_server_ms=$serverErrorMs '
        'status=${status ?? "-"} error_code=${mapped.details.errorCode ?? "-"} '
        'dio_type=${e.type.name} scope=$originScopeKey',
      );

      _recordSupportLog(
        event: 'send_error',
        scopeKey: originScopeKey,
        statusCode: status,
        errorCode: mapped.details.errorCode,
        dioType: e.type.name,
        retryAfterSeconds: mapped.retryAfterSeconds,
        requestId: mapped.details.requestId,
        sessionId: requestSessionId,
        placeId: effectiveApiPlaceId,
      );

      _scheduleFrameCallback(() {
        final paintedErrMs = turnStopwatch.elapsedMilliseconds < serverErrorMs
            ? serverErrorMs
            : turnStopwatch.elapsedMilliseconds;
        if (mounted) {
          state = state.copyWith(
            lastTapToAckMs: ackMs,
            lastTapToServerMs: serverErrorMs,
            lastTapToErrorRenderMs: paintedErrMs,
            lastErrorRequestId: mapped.details.requestId,
          );
        }
        _recordTurnTiming(
          turnId: userMessageId,
          scopeKey: originScopeKey,
          mode: turnMode,
          keyboardOpen: isKeyboardOpen,
          tapToAckMs: ackMs,
          tapToServerResponseMs: serverErrorMs,
          tapToRenderMs: paintedErrMs,
          isErrorTurn: true,
          outcome: 'error_${mapped.kind.name}',
        );
      });

      // Handle 401 Unauthorized -> log out, clear sessionIds across scopes, surface auth expiry
      if (status == 401) {
        _authEpoch++;
        for (final entry in _scopes.values) {
          entry.inFlightCount = 0;
          entry.isPreparingSend = false;
          entry.sessionId = null;
        }
        await _ref.read(authProvider.notifier).logout();
        if (!mounted) {
          return;
        }
        final activeScope = _scopeFor(state.activeScopeKey);
        scope.status = ChatStatus.error;
        scope.errorMessage = mapped.userMessage;
        scope.errorKind = WandyErrorKind.sessionExpired;
        scope.retryAfterSeconds = null;
        scope.lastFailedTurn = _FailedChatTurn(
          userMessageId: userMessageId,
          message: trimmedMessage,
          outboundMessage: outboundMessage,
          sessionId: null,
          placeId: boundPlaceId,
          apiPlaceId: effectiveApiPlaceId,
          placeName: boundPlaceName,
          placeCity: boundPlaceCity,
          placeAddress: boundPlaceAddress,
          areaName: boundAreaName,
          scopeKey: originScopeKey,
        );
        if (activeScope != scope) {
          activeScope.status = ChatStatus.error;
          activeScope.errorMessage = mapped.userMessage;
          activeScope.errorKind = WandyErrorKind.sessionExpired;
          activeScope.retryAfterSeconds = null;
        }
        _syncActiveState(lastTapToServerMs: serverErrorMs);
        return;
      }

      // Handle 403 Forbidden (session ownership mismatch) -> clear scope sessionId so retry starts fresh
      if (status == 403) {
        scope.sessionId = null;
        scope.status =
            scope.inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error;
        scope.errorMessage = mapped.userMessage;
        scope.errorKind = mapped.kind;
        scope.retryAfterSeconds = mapped.retryAfterSeconds;
        scope.lastFailedTurn = _FailedChatTurn(
          userMessageId: userMessageId,
          message: trimmedMessage,
          outboundMessage: outboundMessage,
          sessionId: null,
          placeId: boundPlaceId,
          apiPlaceId: effectiveApiPlaceId,
          placeName: boundPlaceName,
          placeCity: boundPlaceCity,
          placeAddress: boundPlaceAddress,
          areaName: boundAreaName,
          scopeKey: originScopeKey,
        );
        _syncActiveState(lastTapToServerMs: serverErrorMs);
        return;
      }

      scope.status =
          scope.inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error;
      scope.errorMessage = mapped.userMessage;
      scope.errorKind = mapped.kind;
      scope.retryAfterSeconds = mapped.retryAfterSeconds;
      scope.lastFailedTurn = _FailedChatTurn(
        userMessageId: userMessageId,
        message: trimmedMessage,
        outboundMessage: outboundMessage,
        sessionId: requestSessionId ?? scope.sessionId,
        placeId: boundPlaceId,
        apiPlaceId: effectiveApiPlaceId,
        placeName: boundPlaceName,
        placeCity: boundPlaceCity,
        placeAddress: boundPlaceAddress,
        areaName: boundAreaName,
        scopeKey: originScopeKey,
      );
      _syncActiveState(lastTapToServerMs: serverErrorMs);
    } catch (e) {
      final int unexpectedErrMs = turnStopwatch.elapsedMilliseconds < ackMs
          ? ackMs
          : turnStopwatch.elapsedMilliseconds;
      if (!mounted ||
          requestAuthEpoch != _authEpoch ||
          requestScopeEpoch != scope.epoch) {
        return;
      }

      scope.inFlightCount = (scope.inFlightCount - 1).clamp(0, 999);
      _recordSupportLog(
        event: 'send_unexpected_error',
        scopeKey: originScopeKey,
        errorCode: e.runtimeType.toString(),
        sessionId: requestSessionId,
        placeId: effectiveApiPlaceId,
      );

      _scheduleFrameCallback(() {
        final paintedErrMs =
            turnStopwatch.elapsedMilliseconds < unexpectedErrMs
                ? unexpectedErrMs
                : turnStopwatch.elapsedMilliseconds;
        if (mounted) {
          state = state.copyWith(
            lastTapToAckMs: ackMs,
            lastTapToServerMs: unexpectedErrMs,
            lastTapToErrorRenderMs: paintedErrMs,
          );
        }
        _recordTurnTiming(
          turnId: userMessageId,
          scopeKey: originScopeKey,
          mode: turnMode,
          keyboardOpen: isKeyboardOpen,
          tapToAckMs: ackMs,
          tapToServerResponseMs: unexpectedErrMs,
          tapToRenderMs: paintedErrMs,
          isErrorTurn: true,
          outcome: 'error_unknown',
        );
      });

      scope.status =
          scope.inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error;
      scope.errorMessage =
          'Chưa thể gửi câu hỏi lúc này. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.';
      scope.errorKind = WandyErrorKind.unknown;
      scope.retryAfterSeconds = null;
      scope.lastFailedTurn = _FailedChatTurn(
        userMessageId: userMessageId,
        message: trimmedMessage,
        outboundMessage: outboundMessage,
        sessionId: requestSessionId ?? scope.sessionId,
        placeId: boundPlaceId,
        apiPlaceId: effectiveApiPlaceId,
        placeName: boundPlaceName,
        placeCity: boundPlaceCity,
        placeAddress: boundPlaceAddress,
        areaName: boundAreaName,
        scopeKey: originScopeKey,
      );
      _syncActiveState(lastTapToServerMs: unexpectedErrMs);
    }
  }

  void selectTripForChat(String? tripId, {String? tripTitle}) {
    if (tripId == null || tripId.trim().isEmpty) {
      _syncActiveState(
        selectedTripId: null,
        selectedTripTitle: null,
        updateSelectedTrip: true,
      );
      return;
    }
    _syncActiveState(
      selectedTripId: tripId.trim(),
      selectedTripTitle: tripTitle?.trim(),
      updateSelectedTrip: true,
    );
  }

  void selectPlaceForChat(
    String? placeId, {
    String? placeName,
    String? placeCity,
    String? placeAddress,
    String? suggestedPrompt,
  }) {
    if (placeId == null || placeId.trim().isEmpty) {
      final generalScope = _scopeFor(generalScopeKey);
      generalScope.entryPlaceId = null;
      generalScope.entryPlaceName = null;
      generalScope.entryPlaceCity = null;
      generalScope.entryPlaceAddress = null;
      generalScope.boundPlaceId = null;
      generalScope.boundPlaceName = null;
      generalScope.boundPlaceCity = null;
      generalScope.boundPlaceAddress = null;
      generalScope.boundDisambiguatedSameCity = false;
      generalScope.boundAreaName = null;
      if (suggestedPrompt != null &&
          suggestedPrompt.trim().isNotEmpty &&
          (generalScope.draftText.trim().isEmpty ||
              generalScope.isDraftAutoPrefilled)) {
        generalScope.draftText = suggestedPrompt;
        generalScope.isDraftAutoPrefilled = true;
      }
      _syncActiveState(threadScopeKey: generalScopeKey);
      return;
    }

    final normalizedId = placeId.trim();
    final normalizedName = placeName?.trim();
    final normalizedCity =
        (placeCity != null && placeCity.trim().isNotEmpty)
            ? placeCity.trim()
            : null;
    final normalizedAddr =
        (placeAddress != null && placeAddress.trim().isNotEmpty)
            ? placeAddress.trim()
            : null;
    final targetKey = scopeKeyForPlace(normalizedId);
    final targetScope = _scopeFor(targetKey);
    final hasExistingMessagesInScope =
        state.messages.any((m) => scopeKeyForMessage(m) == targetKey);

    targetScope.entryPlaceId = normalizedId;
    targetScope.entryPlaceName = normalizedName;
    targetScope.entryPlaceCity = normalizedCity;
    targetScope.entryPlaceAddress = normalizedAddr;

    if (targetScope.boundPlaceId != null &&
        targetScope.boundPlaceId != normalizedId) {
      targetScope.previousPlaceId = targetScope.boundPlaceId;
      targetScope.previousPlaceName = targetScope.boundPlaceName;
      targetScope.previousPlaceCity = targetScope.boundPlaceCity;
      targetScope.previousPlaceAddress = targetScope.boundPlaceAddress;
    }

    targetScope.boundPlaceId = normalizedId;
    targetScope.boundPlaceName = normalizedName;
    targetScope.boundPlaceCity = normalizedCity;
    targetScope.boundPlaceAddress = normalizedAddr;
    targetScope.boundDisambiguatedSameCity = false;
    targetScope.boundAreaName = null;
    if (!hasExistingMessagesInScope &&
        suggestedPrompt != null &&
        suggestedPrompt.trim().isNotEmpty &&
        (targetScope.draftText.trim().isEmpty ||
            targetScope.isDraftAutoPrefilled)) {
      targetScope.draftText = suggestedPrompt;
      targetScope.isDraftAutoPrefilled = true;
    }

    _syncActiveState(threadScopeKey: targetKey);
  }

  /// Clear in-memory conversation and best-effort clear server session.
  /// Preserves active POI/trip context by default so tapping "Xóa cuộc trò chuyện"
  /// starts a fresh thread about the currently anchored place without dropping it.
  void clearConversation({
    bool syncRemote = true,
    bool preserveActivePlace = true,
  }) {
    if (!preserveActivePlace) {
      final sessionsToClear = _scopes.values
          .map((s) => s.sessionId)
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      _authEpoch++;
      _scopes.clear();
      state = const ChatState();
      if (syncRemote) {
        for (final sid in sessionsToClear) {
          _repository.clearSession(sid).catchError((_) {});
        }
      }
      return;
    }

    final targetScopeKey = state.activeScopeKey;
    final targetScope = _scopeFor(targetScopeKey);
    final previousSessionId = targetScope.sessionId;
    targetScope.epoch++;
    targetScope.inFlightCount = 0;
    targetScope.isPreparingSend = false;
    targetScope.status = ChatStatus.initial;
    targetScope.sessionId = null;
    targetScope.errorMessage = null;
    targetScope.errorKind = null;
    targetScope.retryAfterSeconds = null;
    targetScope.lastFailedTurn = null;
    targetScope.draftText = '';
    targetScope.isDraftAutoPrefilled = false;
    targetScope.pendingDisambiguationQuestion = null;
    targetScope.previousPlaceId = null;
    targetScope.previousPlaceName = null;
    targetScope.previousPlaceCity = null;
    targetScope.previousPlaceAddress = null;
    targetScope.boundPlaceId = targetScope.entryPlaceId;
    targetScope.boundPlaceName = targetScope.entryPlaceName;
    targetScope.boundPlaceCity = targetScope.entryPlaceCity;
    targetScope.boundPlaceAddress = targetScope.entryPlaceAddress;
    targetScope.boundDisambiguatedSameCity = false;
    targetScope.boundAreaName = null;

    final remainingMessages = state.messages
        .where((m) => scopeKeyForMessage(m) != targetScopeKey)
        .toList(growable: false);

    _syncActiveState(messages: remainingMessages);

    if (syncRemote &&
        previousSessionId != null &&
        previousSessionId.isNotEmpty) {
      _repository.clearSession(previousSessionId).catchError((_) {});
    }
  }

  /// Immediately invalidate any in-flight responses and wipe chat state on logout/user switch.
  void resetForAuthTransition() {
    _authEpoch++;
    _scopes.clear();
    _activeOnTripContext = null;
    if (mounted) {
      state = const ChatState();
    }
  }

  @override
  void dispose() {
    _authEpoch++;
    _scopes.clear();
    super.dispose();
  }

  /// Map API errors to actionable Vietnamese UI messages without exposing
  /// raw HTTP/system error codes in UI. Wait duration is surfaced ONLY when
  /// explicitly provided by the server (`Retry-After` header or `retry_after` body field).
  _MappedWandyError _classifyAndMapError(DioException e) {
    final details = ApiErrorDetails.fromDioException(e);
    final status = details.statusCode;
    final errorCode = details.errorCode;
    final waitSeconds = details.retryAfterSeconds;
    final isJsonMap = e.response?.data is Map;

    if (details.isConnectivityError ||
        (!isJsonMap &&
            (status == 521 ||
                status == 522 ||
                status == 523 ||
                status == 524 ||
                status == 530))) {
      return _MappedWandyError(
        kind: WandyErrorKind.network,
        userMessage:
            'Không có kết nối mạng. Vui lòng kiểm tra kết nối rồi bấm Thử lại.',
        details: details,
      );
    }

    if (status == 401) {
      return _MappedWandyError(
        kind: WandyErrorKind.sessionExpired,
        userMessage:
            'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại để tiếp tục.',
        details: details,
      );
    }

    if (status == 403) {
      return _MappedWandyError(
        kind: WandyErrorKind.invalidSession,
        userMessage:
            'Phiên trò chuyện không hợp lệ hoặc đã hết quyền truy cập. Bấm Thử lại để bắt đầu phiên mới.',
        details: details,
      );
    }

    if (status == 400) {
      return _MappedWandyError(
        kind: WandyErrorKind.validation,
        userMessage: 'Nội dung câu hỏi chưa hợp lệ. Vui lòng kiểm tra và gửi lại.',
        details: details,
      );
    }

    if (status == 429 ||
        errorCode == 'PROVIDER_RATE_LIMITED' ||
        errorCode == 'PROVIDER_QUOTA_EXCEEDED') {
      final msg = waitSeconds != null
          ? 'Trợ lý Wandy đang nhận nhiều yêu cầu. Câu hỏi đã được giữ lại, vui lòng thử lại sau ${formatRetryWaitVi(waitSeconds)}.'
          : 'Trợ lý Wandy đang nhận nhiều yêu cầu. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.';
      return _MappedWandyError(
        kind: WandyErrorKind.rateLimited,
        userMessage: msg,
        details: details,
        retryAfterSeconds: waitSeconds,
      );
    }

    if (errorCode == 'RAG_DATABASE_UNAVAILABLE') {
      final msg = waitSeconds != null
          ? 'Dữ liệu tra cứu địa điểm tạm thời gián đoạn. Câu hỏi đã được giữ lại, vui lòng thử lại sau ${formatRetryWaitVi(waitSeconds)}.'
          : 'Dữ liệu tra cứu địa điểm tạm thời gián đoạn. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.';
      return _MappedWandyError(
        kind: WandyErrorKind.aiInterrupted,
        userMessage: msg,
        details: details,
        retryAfterSeconds: waitSeconds,
      );
    }

    if (errorCode == 'MODEL_CONFIG_INVALID' ||
        errorCode == 'AI_INTERNAL_AUTH_MISCONFIGURED') {
      return _MappedWandyError(
        kind: WandyErrorKind.aiInterrupted,
        userMessage:
            'Trợ lý Wandy tạm thời chưa sẵn sàng phục vụ. Câu hỏi đã được giữ lại, vui lòng thử lại sau.',
        details: details,
      );
    }

    if (status == 504 ||
        errorCode == 'PROVIDER_TIMEOUT' ||
        errorCode == 'AI_PROXY_TIMEOUT' ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      final msg = waitSeconds != null
          ? 'Trợ lý Wandy phản hồi quá thời gian chờ. Câu hỏi đã được giữ lại, vui lòng thử lại sau ${formatRetryWaitVi(waitSeconds)}.'
          : 'Trợ lý Wandy phản hồi quá thời gian chờ. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.';
      return _MappedWandyError(
        kind: WandyErrorKind.aiInterrupted,
        userMessage: msg,
        details: details,
        retryAfterSeconds: waitSeconds,
      );
    }

    if (status == 502 ||
        status == 503 ||
        (status != null && status >= 500)) {
      final msg = waitSeconds != null
          ? 'Trợ lý Wandy tạm thời gián đoạn. Câu hỏi đã được giữ lại, vui lòng thử lại sau ${formatRetryWaitVi(waitSeconds)}.'
          : 'Trợ lý Wandy tạm thời gián đoạn. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.';
      return _MappedWandyError(
        kind: WandyErrorKind.aiInterrupted,
        userMessage: msg,
        details: details,
        retryAfterSeconds: waitSeconds,
      );
    }

    return _MappedWandyError(
      kind: WandyErrorKind.unknown,
      userMessage:
          'Chưa thể gửi câu hỏi lúc này. Câu hỏi đã được giữ lại, vui lòng bấm Thử lại.',
      details: details,
    );
  }
}

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  final dio = ref.read(apiClientProvider);
  return ChatRepository(dio);
});

final pendingChatPromptProvider = StateProvider<String?>((ref) => null);

/// Records the last in-app route before switching to the `/ai` Wandy tab
/// so tapping Back (or system Back) on `/ai` returns to the user's previous screen.
final wandyReturnLocationProvider = StateProvider<String?>((ref) => null);

final pendingWandyPlanHandoffProvider =
    StateProvider<PendingWandyPlanHandoff?>((ref) => null);

/// Ephemeral handoff context populated when opening Wandy from `OnTripScreen`
/// alongside `/wandy-chat?tripId=...&itemId=...`.
final pendingOnTripWandyHandoffProvider =
    StateProvider<WandyOnTripHandoffContext?>((ref) => null);

final chatProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  final repo = ref.read(chatRepositoryProvider);
  return ChatNotifier(repo, ref);
});
