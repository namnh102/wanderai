import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/chat_models.dart';
import '../data/chat_repository.dart';
import '../../../core/network/api_client.dart';
import '../../auth/providers/auth_provider.dart';
import '../../map/providers/map_provider.dart';

enum ChatStatus { initial, loading, success, error }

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
  final String? sessionId;
  final String? lastFailedMessage;
  final String? selectedTripId;
  final String? selectedTripTitle;
  final String? activePlaceId;
  final String? activePlaceName;

  const ChatState({
    this.messages = const [],
    this.status = ChatStatus.initial,
    this.errorMessage,
    this.sessionId,
    this.lastFailedMessage,
    this.selectedTripId,
    this.selectedTripTitle,
    this.activePlaceId,
    this.activePlaceName,
  });

  bool get isLoading => status == ChatStatus.loading;
  bool get hasError => status == ChatStatus.error;

  ChatState copyWith({
    List<ChatMessage>? messages,
    ChatStatus? status,
    String? errorMessage,
    String? sessionId,
    String? lastFailedMessage,
    String? selectedTripId,
    String? selectedTripTitle,
    String? activePlaceId,
    String? activePlaceName,
    bool clearError = false,
    bool clearSessionId = false,
    bool clearSelectedTrip = false,
    bool clearActivePlace = false,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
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
    );
  }
}

class ChatNotifier extends StateNotifier<ChatState> {
  final ChatRepository _repository;
  final Ref _ref;
  int _authEpoch = 0;
  int _placeContextEpoch = 0;
  int _inFlightCount = 0;
  int _msgSeq = 0;

  ChatNotifier(this._repository, this._ref) : super(const ChatState());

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
    required int authEpoch,
    required String? serverPhotoStatus,
  }) async {
    try {
      final place =
          await _ref.read(placeRepositoryProvider).getPlaceById(placeId);
      if (!mounted || authEpoch != _authEpoch) return;

      final extracted = WandyPhotoItem.fromPlaceModel(place, maxPhotos: 3);
      _updateMessageById(assistantMessageId, (existing) {
        if (existing.photoPlaceId != placeId) return existing;
        if (extracted.isNotEmpty) {
          return existing.copyWith(
            photos: extracted,
            photoStatus: 'ok',
            photoPlaceId: place.id,
            photoPlaceName: place.name,
            isLoadingPhotos: false,
          );
        }
        return existing.copyWith(
          photoStatus: serverPhotoStatus ?? 'empty',
          photoPlaceId: place.id,
          photoPlaceName: place.name,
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
          isLoadingPhotos: false,
        );
      });
    }
  }

  /// Send message to Wandy with immediate UI update, optimistic user bubble,
  /// per-message POI binding (so late responses from POI A attach strictly to message A
  /// even after switching to POI B), and fail-closed error handling.
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final int requestAuthEpoch = _authEpoch;
    final int requestPlaceEpoch = _placeContextEpoch;
    final String? boundPlaceId = state.activePlaceId;
    final String? boundPlaceName = state.activePlaceName;
    final String? requestSessionId = state.sessionId;
    final bool wantsPhotos = isLocalPoiPhotoQuery(trimmed);

    final userMessageId =
        'user_${++_msgSeq}_${DateTime.now().millisecondsSinceEpoch}';
    final userMessage = ChatMessage(
      id: userMessageId,
      role: MessageRole.user,
      content: trimmed,
      timestamp: DateTime.now(),
      photoPlaceId: boundPlaceId,
      photoPlaceName: boundPlaceName,
    );

    _inFlightCount++;
    state = state.copyWith(
      messages: [...state.messages, userMessage],
      status: ChatStatus.loading,
      clearError: true,
    );

    try {
      final request = ChatRequest(
        message: trimmed,
        sessionId: requestSessionId,
        placeId: boundPlaceId,
        placeName: boundPlaceName,
      );

      final response = await _repository.sendMessage(request);

      if (!mounted || requestAuthEpoch != _authEpoch) {
        return;
      }

      _inFlightCount = (_inFlightCount - 1).clamp(0, 999);
      final bool isCurrentPlaceContext =
          requestPlaceEpoch == _placeContextEpoch;

      final safeSources = response.retrievalStatus == RetrievalStatus.ok
          ? response.sources
          : const <String>[];

      final resolvedPlanCtx = response.planningContext ??
          WandyPlanningContext.extractFromPrompt(
            trimmed,
            assistantReply: response.reply,
          );
      final canPlan = response.canPlanTrip || resolvedPlanCtx != null;

      final effectivePlaceId =
          (response.photoPlaceId != null && response.photoPlaceId!.isNotEmpty)
              ? response.photoPlaceId
              : boundPlaceId;
      final effectivePlaceName = (response.photoPlaceName != null &&
              response.photoPlaceName!.isNotEmpty)
          ? response.photoPlaceName
          : boundPlaceName;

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
        sourceUserPrompt: trimmed,
        planningContext: resolvedPlanCtx,
        videos: response.videos.take(3).toList(),
        videoTrace: response.videoTrace,
        photos: response.photos.take(3).toList(),
        photoStatus: initialPhotoStatus,
        photoPlaceId: effectivePlaceId,
        photoPlaceName: effectivePlaceName,
        placeCandidates: response.placeCandidates,
        isLoadingPhotos: shouldHydrateFromPlaceDetail,
      );

      final nextMessages = _insertAssistantAfterUser(
        state.messages,
        userMessageId,
        assistantMessage,
      );

      state = state.copyWith(
        messages: nextMessages,
        status: _inFlightCount > 0 ? ChatStatus.loading : ChatStatus.success,
        sessionId: isCurrentPlaceContext
            ? (response.sessionId.isNotEmpty
                ? response.sessionId
                : state.sessionId)
            : state.sessionId,
        clearError: isCurrentPlaceContext,
      );

      if (shouldHydrateFromPlaceDetail) {
        unawaited(
          _hydratePhotosFromPlaceDetail(
            assistantMessageId: assistantId,
            placeId: effectivePlaceId,
            fallbackPlaceName: effectivePlaceName,
            authEpoch: requestAuthEpoch,
            serverPhotoStatus: response.photoStatus,
          ),
        );
      }
    } on DioException catch (e) {
      if (!mounted || requestAuthEpoch != _authEpoch) {
        return;
      }

      _inFlightCount = (_inFlightCount - 1).clamp(0, 999);
      final status = e.response?.statusCode;
      final errorMsg = _mapError(e);

      // Handle 401 Unauthorized -> log out, clear sessionId, and surface auth expiry
      if (status == 401) {
        _authEpoch++;
        _inFlightCount = 0;
        await _ref.read(authProvider.notifier).logout();
        if (!mounted) {
          return;
        }
        state = state.copyWith(
          status: ChatStatus.error,
          errorMessage: 'Phiên đăng nhập hết hạn. Vui lòng đăng nhập lại.',
          lastFailedMessage: trimmed,
          clearSessionId: true,
        );
        return;
      }

      if (requestPlaceEpoch != _placeContextEpoch) {
        if (_inFlightCount == 0 && state.status == ChatStatus.loading) {
          state = state.copyWith(status: ChatStatus.success);
        }
        return;
      }

      // Handle 403 Forbidden (session ownership mismatch) -> clear sessionId so retry starts fresh
      if (status == 403) {
        state = state.copyWith(
          status: _inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error,
          errorMessage: errorMsg,
          lastFailedMessage: trimmed,
          clearSessionId: true,
        );
        return;
      }

      state = state.copyWith(
        status: _inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error,
        errorMessage: errorMsg,
        lastFailedMessage: trimmed,
      );
    } catch (_) {
      if (!mounted || requestAuthEpoch != _authEpoch) {
        return;
      }

      _inFlightCount = (_inFlightCount - 1).clamp(0, 999);
      if (requestPlaceEpoch != _placeContextEpoch) {
        if (_inFlightCount == 0 && state.status == ChatStatus.loading) {
          state = state.copyWith(status: ChatStatus.success);
        }
        return;
      }

      state = state.copyWith(
        status: _inFlightCount > 0 ? ChatStatus.loading : ChatStatus.error,
        errorMessage:
            'Có lỗi xảy ra khi trò chuyện với Wandy. Vui lòng thử lại.',
        lastFailedMessage: trimmed,
      );
    }
  }

  /// Retry the last failed message.
  Future<void> retryLastMessage() async {
    final failedMsg = state.lastFailedMessage;
    if (failedMsg != null && failedMsg.isNotEmpty) {
      await sendMessage(failedMsg);
    }
  }

  void selectTripForChat(String? tripId, {String? tripTitle}) {
    if (tripId == null || tripId.trim().isEmpty) {
      state = state.copyWith(clearSelectedTrip: true);
      return;
    }
    state = state.copyWith(
      selectedTripId: tripId.trim(),
      selectedTripTitle: tripTitle?.trim(),
    );
  }

  void selectPlaceForChat(String? placeId, {String? placeName}) {
    if (placeId == null || placeId.trim().isEmpty) {
      _placeContextEpoch++;
      state = state.copyWith(
        clearActivePlace: true,
        clearSessionId: true,
      );
      return;
    }
    final normalizedId = placeId.trim();
    final normalizedName = placeName?.trim();
    final isSwitchingDifferentPlace =
        state.activePlaceId != null && state.activePlaceId != normalizedId;
    if (isSwitchingDifferentPlace) {
      _placeContextEpoch++;
    }
    state = state.copyWith(
      activePlaceId: normalizedId,
      activePlaceName: normalizedName,
      clearSessionId: isSwitchingDifferentPlace,
      clearError: true,
    );
  }

  /// Clear in-memory conversation and best-effort clear server session.
  /// Preserves active POI/trip context by default so tapping "Xóa cuộc trò chuyện"
  /// starts a fresh thread about the currently anchored place without dropping it.
  void clearConversation({
    bool syncRemote = true,
    bool preserveActivePlace = true,
  }) {
    final previousSessionId = state.sessionId;
    final keptPlaceId = preserveActivePlace ? state.activePlaceId : null;
    final keptPlaceName = preserveActivePlace ? state.activePlaceName : null;
    final keptTripId = preserveActivePlace ? state.selectedTripId : null;
    final keptTripTitle = preserveActivePlace ? state.selectedTripTitle : null;
    _authEpoch++;
    _placeContextEpoch++;
    _inFlightCount = 0;
    state = ChatState(
      activePlaceId: keptPlaceId,
      activePlaceName: keptPlaceName,
      selectedTripId: keptTripId,
      selectedTripTitle: keptTripTitle,
    );
    if (syncRemote &&
        previousSessionId != null &&
        previousSessionId.isNotEmpty) {
      _repository.clearSession(previousSessionId).catchError((_) {});
    }
  }

  /// Immediately invalidate any in-flight responses and wipe chat state on logout/user switch.
  void resetForAuthTransition() {
    _authEpoch++;
    _placeContextEpoch++;
    _inFlightCount = 0;
    if (mounted) {
      state = const ChatState();
    }
  }

  @override
  void dispose() {
    _authEpoch++;
    _placeContextEpoch++;
    _inFlightCount = 0;
    super.dispose();
  }

  /// Map API errors to user-friendly messages without exposing system internals.
  String _mapError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return 'AI phản hồi quá lâu. Vui lòng thử lại.';
    }
    if (e.type == DioExceptionType.connectionError) {
      return 'Không thể kết nối máy chủ. Vui lòng kiểm tra mạng.';
    }
    final status = e.response?.statusCode;
    if (status == 401) {
      return 'Phiên đăng nhập hết hạn. Vui lòng đăng nhập lại.';
    }
    if (status == 403) {
      return 'Phiên trò chuyện không hợp lệ hoặc đã hết quyền truy cập. Vui lòng thử lại.';
    }
    if (status == 400) {
      return 'Tin nhắn không hợp lệ.';
    }
    if (status == 429) {
      return 'Hệ thống AI đang quá tải yêu cầu (429). Vui lòng đợi một lát rồi thử lại.';
    }
    if (status == 504) {
      return 'AI phản hồi quá lâu. Vui lòng thử lại.';
    }
    if (status == 503 || status == 502) {
      return 'Dịch vụ AI đang bận hoặc quá tải. Vui lòng thử lại sau.';
    }
    return 'Có lỗi xảy ra khi trò chuyện với Wandy. Vui lòng thử lại.';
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
