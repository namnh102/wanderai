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
  final int? tapToUsefulMs;
  final String outcome;
  final DateTime recordedAt;

  const WandyTurnTimingRecord({
    required this.turnId,
    required this.scopeKey,
    required this.mode,
    required this.keyboardOpen,
    required this.tapToAckMs,
    this.tapToUsefulMs,
    required this.outcome,
    required this.recordedAt,
  });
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
  final String? placeName;
  final String? placeCity;
  final String? areaName;
  final String scopeKey;

  const _FailedChatTurn({
    required this.userMessageId,
    required this.message,
    required this.outboundMessage,
    required this.sessionId,
    required this.placeId,
    required this.placeName,
    required this.placeCity,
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
      placeName: placeName,
      placeCity: placeCity,
      areaName: areaName,
      scopeKey: scopeKey,
    );
  }
}

class _ScopeRuntimeState {
  int epoch = 0;
  int inFlightCount = 0;
  ChatStatus status = ChatStatus.initial;
  String? sessionId;
  String? errorMessage;
  WandyErrorKind? errorKind;
  int? retryAfterSeconds;
  _FailedChatTurn? lastFailedTurn;
  String draftText = '';
  bool isDraftAutoPrefilled = false;
  String? boundPlaceId;
  String? boundPlaceName;
  String? boundPlaceCity;
  String? boundAreaName;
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
  final int? retryAfterSeconds;
  final String? sessionId;
  final String? lastFailedMessage;
  final String? selectedTripId;
  final String? selectedTripTitle;
  final String? activePlaceId;
  final String? activePlaceName;
  final String? activePlaceCity;
  final String? activeAreaName;
  final String threadScopeKey;
  final String currentDraft;
  final bool isCurrentDraftAutoPrefilled;
  final int? lastTapToAckMs;
  final int? lastTapToUsefulMs;

  const ChatState({
    this.messages = const [],
    this.status = ChatStatus.initial,
    this.errorMessage,
    this.errorKind,
    this.retryAfterSeconds,
    this.sessionId,
    this.lastFailedMessage,
    this.selectedTripId,
    this.selectedTripTitle,
    this.activePlaceId,
    this.activePlaceName,
    this.activePlaceCity,
    this.activeAreaName,
    this.threadScopeKey = '',
    this.currentDraft = '',
    this.isCurrentDraftAutoPrefilled = false,
    this.lastTapToAckMs,
    this.lastTapToUsefulMs,
  });

  bool get isLoading => status == ChatStatus.loading;
  bool get hasError => status == ChatStatus.error;

  String get activeScopeKey => threadScopeKey.isNotEmpty
      ? threadScopeKey
      : ChatNotifier.scopeKeyForPlace(activePlaceId);

  String? get activePlaceDisplayLabel {
    if (activePlaceName != null && activePlaceName!.trim().isNotEmpty) {
      return formatPlaceWithBranch(activePlaceName, activePlaceCity);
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
    int? retryAfterSeconds,
    String? sessionId,
    String? lastFailedMessage,
    String? selectedTripId,
    String? selectedTripTitle,
    String? activePlaceId,
    String? activePlaceName,
    String? activePlaceCity,
    String? activeAreaName,
    String? threadScopeKey,
    String? currentDraft,
    bool? isCurrentDraftAutoPrefilled,
    int? lastTapToAckMs,
    int? lastTapToUsefulMs,
    bool clearError = false,
    bool clearSessionId = false,
    bool clearSelectedTrip = false,
    bool clearActivePlace = false,
    bool clearActiveArea = false,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorKind: clearError ? null : (errorKind ?? this.errorKind),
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
      activeAreaName:
          clearActiveArea ? null : (activeAreaName ?? this.activeAreaName),
      threadScopeKey: threadScopeKey ?? this.threadScopeKey,
      currentDraft: currentDraft ?? this.currentDraft,
      isCurrentDraftAutoPrefilled:
          isCurrentDraftAutoPrefilled ?? this.isCurrentDraftAutoPrefilled,
      lastTapToAckMs: lastTapToAckMs ?? this.lastTapToAckMs,
      lastTapToUsefulMs: lastTapToUsefulMs ?? this.lastTapToUsefulMs,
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

  ChatNotifier(this._repository, this._ref) : super(const ChatState());

  List<WandySupportLogEntry> get recentSupportLogs =>
      List<WandySupportLogEntry>.unmodifiable(_supportLogs);

  List<WandyTurnTimingRecord> get recentTimingRecords =>
      List<WandyTurnTimingRecord>.unmodifiable(_timingRecords);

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
    int? tapToUsefulMs,
    required String outcome,
  }) {
    final rec = WandyTurnTimingRecord(
      turnId: turnId,
      scopeKey: scopeKey,
      mode: mode,
      keyboardOpen: keyboardOpen,
      tapToAckMs: tapToAckMs,
      tapToUsefulMs: tapToUsefulMs,
      outcome: outcome,
      recordedAt: DateTime.now(),
    );
    _timingRecords.add(rec);
    if (_timingRecords.length > 40) {
      _timingRecords.removeAt(0);
    }
    // ignore: avoid_print
    print(
      '[GoMate][WandyTiming] milestone=$outcome turn=$turnId '
      'mode=$mode keyboard=$keyboardOpen '
      'tap_to_ack_ms=$tapToAckMs '
      'tap_to_useful_ms=${tapToUsefulMs ?? "-"} '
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
    int? lastTapToUsefulMs,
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
      status: activeScope.inFlightCount > 0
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
      activeAreaName: activeScope.boundAreaName,
      threadScopeKey: resolvedScopeKey,
      currentDraft: activeScope.draftText,
      isCurrentDraftAutoPrefilled: activeScope.isDraftAutoPrefilled,
      lastTapToAckMs: lastTapToAckMs ?? state.lastTapToAckMs,
      lastTapToUsefulMs: lastTapToUsefulMs ?? state.lastTapToUsefulMs,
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

  /// Send message to Wandy with single-flight protection per scope,
  /// optimistic user bubble, strict scope isolation, proactive city-switch
  /// context alignment, and on-device timing telemetry.
  Future<void> sendMessage(
    String text, {
    bool isKeyboardOpen = false,
  }) async {
    final turnSw = Stopwatch()..start();
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final String originScopeKey = state.activeScopeKey;
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);

    if (scope.inFlightCount > 0) {
      _recordSupportLog(
        event: 'ignored_duplicate_send',
        scopeKey: originScopeKey,
        sessionId: scope.sessionId,
        placeId: scope.boundPlaceId,
      );
      return;
    }

    // Check if the customer proactively switched city/region inside the conversation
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

    final String? switchedCity = hadPriorContextInScope
        ? detectProactiveCitySwitch(
            trimmed,
            currentCity: priorImpliedCity,
            currentPlaceName: scope.boundPlaceName,
          )
        : null;

    if (switchedCity != null &&
        (scope.boundPlaceId != null ||
            scope.boundAreaName != null ||
            priorImpliedCity != null)) {
      scope.boundPlaceId = null;
      scope.boundPlaceName = null;
      scope.boundPlaceCity = null;
      scope.boundAreaName = switchedCity;
      scope.sessionId = null;
    }

    final String? boundPlaceId = scope.boundPlaceId;
    final String? boundPlaceName = scope.boundPlaceName;
    final String? boundPlaceCity = scope.boundPlaceCity;
    final String? boundAreaName = scope.boundAreaName;

    // Ensure next turns after a proactive city switch (e.g. "Huế") carry that
    // active region to the backend even when the user writes "ở đây" / "vé bao nhiêu?".
    String outboundMessage = trimmed;
    if (boundPlaceId == null &&
        boundAreaName != null &&
        boundAreaName.isNotEmpty) {
      final mentionsCurrentArea = detectProactiveCitySwitch(trimmed) == boundAreaName ||
          trimmed.toLowerCase().contains(boundAreaName.toLowerCase());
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

    await _executeChatTurn(
      originScopeKey: originScopeKey,
      userMessageId: userMessageId,
      trimmedMessage: trimmed,
      outboundMessage: outboundMessage,
      requestSessionId: requestSessionId,
      boundPlaceId: boundPlaceId,
      boundPlaceName: boundPlaceName,
      boundPlaceCity: boundPlaceCity,
      boundAreaName: boundAreaName,
      optimisticMessages: nextMessages,
      turnStopwatch: turnSw,
      turnMode: isKeyboardOpen ? 'send_keyboard_open' : 'send',
      isKeyboardOpen: isKeyboardOpen,
    );
  }

  /// Retry the last failed message in the active scope without duplicating
  /// the user bubble and while preserving the exact message, session, and place.
  Future<void> retryLastMessage({bool isKeyboardOpen = false}) async {
    final turnSw = Stopwatch()..start();
    final String originScopeKey = state.activeScopeKey;
    final _ScopeRuntimeState scope = _scopeFor(originScopeKey);

    if (scope.inFlightCount > 0) {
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
      requestSessionId: failed.sessionId,
      boundPlaceId: failed.placeId,
      boundPlaceName: failed.placeName,
      boundPlaceCity: failed.placeCity,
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
    required String? boundPlaceName,
    required String? boundPlaceCity,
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
        '[GoMate][WandyTiming] milestone=ack turn=$userMessageId '
        'mode=$turnMode keyboard=$isKeyboardOpen '
        'tap_to_ack_ms=$paintedAckMs scope=$originScopeKey',
      );
    });

    _recordSupportLog(
      event: 'send_start',
      scopeKey: originScopeKey,
      sessionId: requestSessionId,
      placeId: boundPlaceId,
    );

    try {
      final request = ChatRequest(
        message: outboundMessage,
        sessionId: requestSessionId,
        placeId: boundPlaceId,
        placeName: boundPlaceName,
      );

      final response = await _repository.sendMessage(request);

      if (!mounted ||
          requestAuthEpoch != _authEpoch ||
          requestScopeEpoch != scope.epoch) {
        return;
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

      final safeSources = response.retrievalStatus == RetrievalStatus.ok
          ? response.sources
          : const <String>[];

      final resolvedPlanCtx = response.planningContext ??
          WandyPlanningContext.extractFromPrompt(
            trimmedMessage,
            assistantReply: response.reply,
          );
      final canPlan = response.canPlanTrip || resolvedPlanCtx != null;

      final replyResolvedCity = detectResolvedCityInReply(response.reply);
      final effectivePlaceId =
          (response.photoPlaceId != null && response.photoPlaceId!.isNotEmpty)
              ? response.photoPlaceId
              : boundPlaceId;
      final effectivePlaceName = (response.photoPlaceName != null &&
              response.photoPlaceName!.isNotEmpty)
          ? response.photoPlaceName
          : boundPlaceName;
      final effectivePlaceCity = (response.photoPlaceCity != null &&
              response.photoPlaceCity!.isNotEmpty)
          ? response.photoPlaceCity
          : (replyResolvedCity ?? boundPlaceCity ?? boundAreaName);

      // If backend resolved a different city in its verified dossier (e.g. Huế instead of Đà Nẵng),
      // align the active scope context so the UI banner & next turn never stay stale on the old city.
      if (replyResolvedCity != null &&
          scope.boundPlaceCity != null &&
          replyResolvedCity != scope.boundPlaceCity) {
        scope.boundPlaceId = null;
        scope.boundPlaceName = null;
        scope.boundPlaceCity = null;
        scope.boundAreaName = replyResolvedCity;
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
        photoPlaceId: effectivePlaceId,
        photoPlaceName: effectivePlaceName,
        photoPlaceCity: effectivePlaceCity,
        contextPlaceId: boundPlaceId,
        contextPlaceName: boundPlaceName,
        contextPlaceCity: boundPlaceCity,
        contextAreaName: boundAreaName,
        scopeKey: originScopeKey,
        placeCandidates: response.placeCandidates,
        isLoadingPhotos: shouldHydrateFromPlaceDetail,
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
        placeId: boundPlaceId,
      );

      final immediateUsefulMs = turnStopwatch.elapsedMilliseconds < ackMs
          ? ackMs
          : turnStopwatch.elapsedMilliseconds;
      _syncActiveState(
        messages: nextMessages,
        lastTapToAckMs: ackMs,
        lastTapToUsefulMs: immediateUsefulMs,
      );

      _scheduleFrameCallback(() {
        final paintedUsefulMs = turnStopwatch.elapsedMilliseconds < ackMs
            ? ackMs
            : turnStopwatch.elapsedMilliseconds;
        if (mounted) {
          state = state.copyWith(
            lastTapToAckMs: ackMs,
            lastTapToUsefulMs: paintedUsefulMs,
          );
        }
        _recordTurnTiming(
          turnId: userMessageId,
          scopeKey: originScopeKey,
          mode: turnMode,
          keyboardOpen: isKeyboardOpen,
          tapToAckMs: ackMs,
          tapToUsefulMs: paintedUsefulMs,
          outcome: 'useful_answer',
        );
      });

      if (shouldHydrateFromPlaceDetail) {
        unawaited(
          _hydratePhotosFromPlaceDetail(
            assistantMessageId: assistantId,
            placeId: effectivePlaceId,
            fallbackPlaceName: effectivePlaceName,
            fallbackPlaceCity: effectivePlaceCity,
            authEpoch: requestAuthEpoch,
            serverPhotoStatus: response.photoStatus,
          ),
        );
      }
    } on DioException catch (e) {
      if (!mounted ||
          requestAuthEpoch != _authEpoch ||
          requestScopeEpoch != scope.epoch) {
        return;
      }

      scope.inFlightCount = (scope.inFlightCount - 1).clamp(0, 999);
      final mapped = _classifyAndMapError(e);
      final status = mapped.details.statusCode;

      _recordSupportLog(
        event: 'send_error',
        scopeKey: originScopeKey,
        statusCode: status,
        errorCode: mapped.details.errorCode,
        dioType: e.type.name,
        retryAfterSeconds: mapped.retryAfterSeconds,
        requestId: mapped.details.requestId,
        sessionId: requestSessionId,
        placeId: boundPlaceId,
      );

      _scheduleFrameCallback(() {
        final paintedErrMs = turnStopwatch.elapsedMilliseconds < ackMs
            ? ackMs
            : turnStopwatch.elapsedMilliseconds;
        _recordTurnTiming(
          turnId: userMessageId,
          scopeKey: originScopeKey,
          mode: turnMode,
          keyboardOpen: isKeyboardOpen,
          tapToAckMs: ackMs,
          tapToUsefulMs: paintedErrMs,
          outcome: 'error_${mapped.kind.name}',
        );
      });

      // Handle 401 Unauthorized -> log out, clear sessionIds across scopes, surface auth expiry
      if (status == 401) {
        _authEpoch++;
        for (final entry in _scopes.values) {
          entry.inFlightCount = 0;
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
          placeName: boundPlaceName,
          placeCity: boundPlaceCity,
          areaName: boundAreaName,
          scopeKey: originScopeKey,
        );
        if (activeScope != scope) {
          activeScope.status = ChatStatus.error;
          activeScope.errorMessage = mapped.userMessage;
          activeScope.errorKind = WandyErrorKind.sessionExpired;
          activeScope.retryAfterSeconds = null;
        }
        _syncActiveState();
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
          placeName: boundPlaceName,
          placeCity: boundPlaceCity,
          areaName: boundAreaName,
          scopeKey: originScopeKey,
        );
        _syncActiveState();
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
        placeName: boundPlaceName,
        placeCity: boundPlaceCity,
        areaName: boundAreaName,
        scopeKey: originScopeKey,
      );
      _syncActiveState();
    } catch (e) {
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
        placeId: boundPlaceId,
      );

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
        placeName: boundPlaceName,
        placeCity: boundPlaceCity,
        areaName: boundAreaName,
        scopeKey: originScopeKey,
      );
      _syncActiveState();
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
    String? suggestedPrompt,
  }) {
    if (placeId == null || placeId.trim().isEmpty) {
      final generalScope = _scopeFor(generalScopeKey);
      generalScope.boundPlaceId = null;
      generalScope.boundPlaceName = null;
      generalScope.boundPlaceCity = null;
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
    final targetKey = scopeKeyForPlace(normalizedId);
    final targetScope = _scopeFor(targetKey);
    final hasExistingMessagesInScope =
        state.messages.any((m) => scopeKeyForMessage(m) == targetKey);
    targetScope.boundPlaceId = normalizedId;
    targetScope.boundPlaceName = normalizedName;
    targetScope.boundPlaceCity = normalizedCity;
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
    targetScope.status = ChatStatus.initial;
    targetScope.sessionId = null;
    targetScope.errorMessage = null;
    targetScope.errorKind = null;
    targetScope.retryAfterSeconds = null;
    targetScope.lastFailedTurn = null;
    targetScope.draftText = '';
    targetScope.isDraftAutoPrefilled = false;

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

final chatProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  final repo = ref.read(chatRepositoryProvider);
  return ChatNotifier(repo, ref);
});
