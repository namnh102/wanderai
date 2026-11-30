import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../trips/data/trip_models.dart';
import '../data/group_itinerary_models.dart';
import '../data/group_repository.dart';

const kGroupItineraryRefreshFailedMessage = 'Không thể cập nhật lịch trình';

class GroupItineraryState {
  final String? activeGroupId;
  final GroupItineraryStateModel? itinerary;
  final Map<String, GroupItineraryStateModel> cachedItinerariesByGroupId;
  final bool isLoading;
  final bool isMutating;
  final String? errorMessage;
  final String? refreshErrorMessage;
  final String? actionErrorMessage;
  final String? lastErrorCode;
  final bool isForbidden;
  final bool isTripAccessForbidden;
  final bool isOfflineError;

  const GroupItineraryState({
    this.activeGroupId,
    this.itinerary,
    this.cachedItinerariesByGroupId = const {},
    this.isLoading = false,
    this.isMutating = false,
    this.errorMessage,
    this.refreshErrorMessage,
    this.actionErrorMessage,
    this.lastErrorCode,
    this.isForbidden = false,
    this.isTripAccessForbidden = false,
    this.isOfflineError = false,
  });

  GroupItineraryStateModel? itineraryFor(String groupId) {
    if (activeGroupId == groupId && itinerary?.groupId == groupId) {
      return itinerary;
    }
    return cachedItinerariesByGroupId[groupId];
  }

  bool hasCachedItineraryFor(String groupId) => itineraryFor(groupId) != null;

  String? refreshErrorFor(String groupId) =>
      activeGroupId == groupId ? refreshErrorMessage : null;

  String? actionErrorFor(String groupId) =>
      activeGroupId == groupId ? actionErrorMessage : null;

  bool get isTripNotLinked =>
      itinerary != null &&
      (activeGroupId == null || itinerary!.groupId == activeGroupId) &&
      !itinerary!.tripLinked &&
      errorMessage == null;

  GroupItineraryState copyWith({
    String? activeGroupId,
    GroupItineraryStateModel? itinerary,
    Map<String, GroupItineraryStateModel>? cachedItinerariesByGroupId,
    bool? isLoading,
    bool? isMutating,
    String? errorMessage,
    String? refreshErrorMessage,
    String? actionErrorMessage,
    String? lastErrorCode,
    bool? isForbidden,
    bool? isTripAccessForbidden,
    bool? isOfflineError,
    bool clearActiveGroupId = false,
    bool clearItinerary = false,
    bool clearError = false,
    bool clearRefreshError = false,
    bool clearActionError = false,
    bool clearErrorCode = false,
  }) {
    return GroupItineraryState(
      activeGroupId: clearActiveGroupId
          ? null
          : (activeGroupId ?? this.activeGroupId),
      itinerary: clearItinerary ? null : (itinerary ?? this.itinerary),
      cachedItinerariesByGroupId:
          cachedItinerariesByGroupId ?? this.cachedItinerariesByGroupId,
      isLoading: isLoading ?? this.isLoading,
      isMutating: isMutating ?? this.isMutating,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      refreshErrorMessage: clearRefreshError
          ? null
          : (refreshErrorMessage ?? this.refreshErrorMessage),
      actionErrorMessage: clearActionError
          ? null
          : (actionErrorMessage ?? this.actionErrorMessage),
      lastErrorCode:
          clearErrorCode ? null : (lastErrorCode ?? this.lastErrorCode),
      isForbidden: isForbidden ?? this.isForbidden,
      isTripAccessForbidden:
          isTripAccessForbidden ?? this.isTripAccessForbidden,
      isOfflineError: isOfflineError ?? this.isOfflineError,
    );
  }
}

class GroupItineraryNotifier extends StateNotifier<GroupItineraryState> {
  final GroupRepository _repo;
  int _sessionSeq = 0;
  int _loadSeq = 0;
  int _mutationSeq = 0;

  GroupItineraryNotifier(this._repo) : super(const GroupItineraryState());

  void resetForLogout() {
    _sessionSeq++;
    _loadSeq++;
    _mutationSeq++;
    state = const GroupItineraryState();
  }

  /// Switches the active group boundary immediately when entering a different
  /// group so any delayed in-flight response from the previous group is dropped.
  void activateGroup(String groupId) {
    if (state.activeGroupId == groupId) return;
    _loadSeq++;
    _mutationSeq++;
    final cached = state.cachedItinerariesByGroupId[groupId];
    state = state.copyWith(
      activeGroupId: groupId,
      itinerary: cached,
      clearItinerary: cached == null,
      isLoading: false,
      isMutating: false,
      clearError: true,
      clearRefreshError: true,
      clearActionError: true,
      clearErrorCode: true,
      isForbidden: false,
      isTripAccessForbidden: false,
      isOfflineError: false,
    );
  }

  void clearActionError() {
    state = state.copyWith(clearActionError: true, clearErrorCode: true);
  }

  Future<void> loadItinerary(String groupId) async {
    final session = _sessionSeq;
    final seq = ++_loadSeq;
    final isSwitchingGroup = state.activeGroupId != groupId;
    final cachedModel = state.itineraryFor(groupId);
    final hasCurrentGroupCache = cachedModel != null;
    if (isSwitchingGroup || !hasCurrentGroupCache) {
      _mutationSeq++;
    }
    state = state.copyWith(
      activeGroupId: groupId,
      itinerary: cachedModel,
      clearItinerary: !hasCurrentGroupCache,
      isLoading: true,
      isMutating: (isSwitchingGroup || !hasCurrentGroupCache)
          ? false
          : state.isMutating,
      clearError: true,
      clearRefreshError: isSwitchingGroup || !hasCurrentGroupCache,
      clearActionError: true,
      clearErrorCode: true,
      isForbidden: false,
      isTripAccessForbidden: false,
      isOfflineError: false,
    );
    try {
      final res = await _repo.getGroupItinerary(groupId);
      if (!mounted ||
          session != _sessionSeq ||
          seq != _loadSeq ||
          state.activeGroupId != groupId) {
        return;
      }
      final nextCache = <String, GroupItineraryStateModel>{
        ...state.cachedItinerariesByGroupId,
        groupId: res,
      };
      state = state.copyWith(
        activeGroupId: groupId,
        itinerary: res,
        cachedItinerariesByGroupId: nextCache,
        isLoading: false,
        clearError: true,
        clearRefreshError: true,
      );
    } on DioException catch (e) {
      if (!mounted ||
          session != _sessionSeq ||
          seq != _loadSeq ||
          state.activeGroupId != groupId) {
        return;
      }
      final details = ApiErrorDetails.fromDioException(e);
      final isRevokedOrMissing =
          details.statusCode == 403 || details.statusCode == 404;
      final isTripForbidden =
          details.statusCode == 403 &&
          details.errorCode == 'TRIP_ACCESS_FORBIDDEN';

      if (!isRevokedOrMissing && state.hasCachedItineraryFor(groupId)) {
        state = state.copyWith(
          isLoading: false,
          clearError: true,
          refreshErrorMessage: kGroupItineraryRefreshFailedMessage,
          lastErrorCode: details.errorCode,
          isForbidden: false,
          isTripAccessForbidden: false,
          isOfflineError: details.isOfflineOrTransient,
        );
        return;
      }

      final nextCache = isRevokedOrMissing
          ? (Map<String, GroupItineraryStateModel>.from(
              state.cachedItinerariesByGroupId,
            )..remove(groupId))
          : state.cachedItinerariesByGroupId;

      state = state.copyWith(
        isLoading: false,
        clearItinerary: isRevokedOrMissing,
        cachedItinerariesByGroupId: nextCache,
        clearRefreshError: true,
        lastErrorCode: details.errorCode,
        isForbidden: details.statusCode == 403,
        isTripAccessForbidden: isTripForbidden,
        isOfflineError: details.isOfflineOrTransient,
        errorMessage: _mapError(
          details,
          fallback: 'Không thể tải lịch trình nhóm.',
        ),
      );
    } catch (_) {
      if (!mounted ||
          session != _sessionSeq ||
          seq != _loadSeq ||
          state.activeGroupId != groupId) {
        return;
      }
      if (state.hasCachedItineraryFor(groupId)) {
        state = state.copyWith(
          isLoading: false,
          clearError: true,
          refreshErrorMessage: kGroupItineraryRefreshFailedMessage,
        );
        return;
      }
      state = state.copyWith(
        isLoading: false,
        clearRefreshError: true,
        errorMessage: 'Đã có lỗi xảy ra khi tải lịch trình nhóm.',
      );
    }
  }

  Future<bool> proposeItem(
    String groupId,
    ProposeGroupItineraryItemRequest request,
  ) async {
    final session = _sessionSeq;
    final mutSeq = ++_mutationSeq;
    final boundGroupId = state.activeGroupId ?? groupId;
    state = state.copyWith(
      activeGroupId: boundGroupId,
      isMutating: true,
      clearActionError: true,
      clearErrorCode: true,
    );
    try {
      await _repo.proposeItineraryItem(groupId, request);
      final refreshed = await _repo.getGroupItinerary(groupId);
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final nextCache = <String, GroupItineraryStateModel>{
        ...state.cachedItinerariesByGroupId,
        groupId: refreshed,
      };
      state = state.copyWith(
        activeGroupId: groupId,
        itinerary: refreshed,
        cachedItinerariesByGroupId: nextCache,
        isMutating: false,
        clearError: true,
        clearRefreshError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        isMutating: false,
        lastErrorCode: details.errorCode,
        actionErrorMessage: _mapError(
          details,
          fallback: 'Không thể đề xuất hoạt động mới.',
        ),
      );
      return false;
    } catch (_) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      state = state.copyWith(
        isMutating: false,
        actionErrorMessage: 'Đã có lỗi xảy ra khi đề xuất hoạt động.',
      );
      return false;
    }
  }

  Future<bool> deleteItem(String groupId, String itemId) async {
    final session = _sessionSeq;
    final mutSeq = ++_mutationSeq;
    final boundGroupId = state.activeGroupId ?? groupId;
    state = state.copyWith(
      activeGroupId: boundGroupId,
      isMutating: true,
      clearActionError: true,
      clearErrorCode: true,
    );
    try {
      await _repo.deleteItineraryItem(groupId, itemId);
      final refreshed = await _repo.getGroupItinerary(groupId);
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final nextCache = <String, GroupItineraryStateModel>{
        ...state.cachedItinerariesByGroupId,
        groupId: refreshed,
      };
      state = state.copyWith(
        activeGroupId: groupId,
        itinerary: refreshed,
        cachedItinerariesByGroupId: nextCache,
        isMutating: false,
        clearError: true,
        clearRefreshError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        isMutating: false,
        lastErrorCode: details.errorCode,
        actionErrorMessage: _mapError(
          details,
          fallback: 'Không thể xóa hoạt động khỏi lịch trình.',
        ),
      );
      return false;
    } catch (_) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      state = state.copyWith(
        isMutating: false,
        actionErrorMessage: 'Đã có lỗi xảy ra khi xóa hoạt động.',
      );
      return false;
    }
  }

  Future<bool> reorderItems(
    String groupId,
    ReorderItineraryRequest request,
  ) async {
    final session = _sessionSeq;
    final mutSeq = ++_mutationSeq;
    final boundGroupId = state.activeGroupId ?? groupId;
    state = state.copyWith(
      activeGroupId: boundGroupId,
      isMutating: true,
      clearActionError: true,
      clearErrorCode: true,
    );
    try {
      final updated = await _repo.reorderGroupItinerary(groupId, request);
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final nextCache = <String, GroupItineraryStateModel>{
        ...state.cachedItinerariesByGroupId,
        groupId: updated,
      };
      state = state.copyWith(
        activeGroupId: groupId,
        itinerary: updated,
        cachedItinerariesByGroupId: nextCache,
        isMutating: false,
        clearError: true,
        clearRefreshError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        isMutating: false,
        lastErrorCode: details.errorCode,
        actionErrorMessage: _mapError(
          details,
          fallback: 'Không thể đổi thứ tự lịch trình.',
        ),
      );
      return false;
    } catch (_) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      state = state.copyWith(
        isMutating: false,
        actionErrorMessage: 'Đã có lỗi xảy ra khi đổi thứ tự lịch trình.',
      );
      return false;
    }
  }

  Future<bool> toggleOrSetVote(
    String groupId,
    GroupItineraryItemModel item,
    bool targetVote,
  ) async {
    final session = _sessionSeq;
    final mutSeq = ++_mutationSeq;
    final boundGroupId = state.activeGroupId ?? groupId;
    state = state.copyWith(
      activeGroupId: boundGroupId,
      isMutating: true,
      clearActionError: true,
      clearErrorCode: true,
    );
    try {
      final GroupVoteResultModel result;
      if (item.myVote == targetVote) {
        result = await _repo.withdrawItineraryVote(groupId, item.id);
      } else {
        result = await _repo.voteItineraryItem(
          groupId,
          item.id,
          vote: targetVote,
        );
      }
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final current = state.itineraryFor(groupId);
      if (current != null) {
        final nextDays = current.days.map((day) {
          return day.copyWith(
            items: day.items.map((it) {
              if (it.id != result.itemId) return it;
              return it.copyWith(
                upvotes: result.upvotes,
                downvotes: result.downvotes,
                score: result.score,
                myVote: result.myVote,
                clearMyVote: result.myVote == null,
              );
            }).toList(),
          );
        }).toList();
        final updated = current.copyWith(days: nextDays);
        final nextCache = <String, GroupItineraryStateModel>{
          ...state.cachedItinerariesByGroupId,
          groupId: updated,
        };
        state = state.copyWith(
          itinerary: updated,
          cachedItinerariesByGroupId: nextCache,
          isMutating: false,
        );
      } else {
        state = state.copyWith(isMutating: false);
      }
      return true;
    } on DioException catch (e) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        isMutating: false,
        lastErrorCode: details.errorCode,
        actionErrorMessage: _mapError(
          details,
          fallback: 'Không thể cập nhật phiếu bầu.',
        ),
      );
      return false;
    } catch (_) {
      if (!mounted ||
          session != _sessionSeq ||
          mutSeq != _mutationSeq ||
          state.activeGroupId != groupId) {
        return false;
      }
      state = state.copyWith(
        isMutating: false,
        actionErrorMessage: 'Đã có lỗi xảy ra khi bình chọn.',
      );
      return false;
    }
  }

  String _mapError(ApiErrorDetails details, {required String fallback}) {
    if (details.isOfflineOrTransient) {
      return 'Kết nối mạng gián đoạn. Vui lòng thử lại.';
    }
    if (details.statusCode == 401) {
      return 'Phiên đăng nhập hết hạn. Vui lòng đăng nhập lại.';
    }
    if (details.errorCode == 'TRIP_ACCESS_FORBIDDEN') {
      return details.message ??
          'Bạn thuộc nhóm đồng hành nhưng chưa được chủ chuyến cấp quyền thành viên chuyến đi.';
    }
    if (details.errorCode == 'GROUP_TRIP_NOT_LINKED') {
      return details.message ??
          'Nhóm chưa gắn chuyến đi hợp lệ để lập và bình chọn lịch trình.';
    }
    return details.message ?? fallback;
  }
}

final groupItineraryProvider =
    StateNotifierProvider<GroupItineraryNotifier, GroupItineraryState>((ref) {
  final notifier = GroupItineraryNotifier(ref.read(groupRepositoryProvider));
  final epochController = ref.read(sessionEpochControllerProvider);
  void handleEpochAdvance() {
    notifier.resetForLogout();
  }

  epochController.addListener(handleEpochAdvance);
  ref.onDispose(() {
    epochController.removeListener(handleEpochAdvance);
  });
  return notifier;
});
