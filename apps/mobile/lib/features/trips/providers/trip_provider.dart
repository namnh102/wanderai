import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/trip_models.dart';
import '../data/trip_repository.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';

class TripListState {
  final List<TripModel> trips;
  final bool isLoading;
  final String? errorMessage;
  final bool isOfflineError;

  const TripListState({
    this.trips = const [],
    this.isLoading = false,
    this.errorMessage,
    this.isOfflineError = false,
  });

  bool get isEmpty => !isLoading && trips.isEmpty && errorMessage == null;

  TripListState copyWith({
    List<TripModel>? trips,
    bool? isLoading,
    String? errorMessage,
    bool? isOfflineError,
    bool clearError = false,
  }) {
    return TripListState(
      trips: trips ?? this.trips,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isOfflineError:
          clearError ? false : (isOfflineError ?? this.isOfflineError),
    );
  }
}

class TripListNotifier extends StateNotifier<TripListState> {
  final TripRepository _repo;
  int _loadSeq = 0;

  TripListNotifier(this._repo) : super(const TripListState()) {
    loadTrips();
  }

  /// Reset session-scoped trip list on logout without triggering `/trips`.
  void resetForLogout() {
    _loadSeq++;
    state = const TripListState();
  }

  Future<void> loadTrips() async {
    final seq = ++_loadSeq;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final list = await _repo.getMyTrips();
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(trips: list, isLoading: false, clearError: true);
    } on DioException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        isLoading: false,
        errorMessage: _mapError(e),
        isOfflineError: details.isOfflineOrTransient,
      );
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải danh sách chuyến đi',
        isOfflineError: false,
      );
    }
  }

  Future<TripModel?> createTrip(CreateTripRequest request) async {
    try {
      final created = await _repo.createTrip(request);
      if (!mounted) return null;
      state = state.copyWith(
        trips: [created, ...state.trips],
        clearError: true,
      );
      return created;
    } on DioException catch (e) {
      if (!mounted) return null;
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        errorMessage: _mapError(e),
        isOfflineError: details.isOfflineOrTransient,
      );
      return null;
    }
  }

  Future<bool> deleteTrip(String id) async {
    try {
      await _repo.deleteTrip(id);
      if (!mounted) return false;
      state = state.copyWith(
        trips: state.trips.where((t) => t.id != id).toList(),
        clearError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      final details = ApiErrorDetails.fromDioException(e);
      state = state.copyWith(
        errorMessage: _mapError(e),
        isOfflineError: details.isOfflineOrTransient,
      );
      return false;
    }
  }

  String _mapError(DioException e) {
    final details = ApiErrorDetails.fromDioException(e);
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Máy chủ phản hồi quá lâu. Vui lòng thử lại.';
    }
    if (details.isNetworkError) {
      if (ApiErrorDetails.isExplicitServerEndpointFailure(e)) {
        return 'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.';
      }
      return 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.';
    }
    if (details.statusCode == 401) {
      return 'Phiên đăng nhập hết hạn. Vui lòng đăng nhập lại.';
    }
    if (details.message != null) {
      return details.message!;
    }
    return 'Lỗi kết nối đến máy chủ. Vui lòng thử lại.';
  }
}

class TripDetailState {
  final TripModel? trip;
  final bool isLoading;
  final bool isSavingOrder;
  final bool isApplyingPlan;
  final String? errorMessage;
  final String? applyErrorMessage;
  final bool isGeneratingPlan;
  final AiPlanPreviewModel? generatedPlan;
  final String? generatedPlanApplyKey;
  final String? planErrorMessage;
  final String? lastPlanPrompt;
  final AiPlanRequestOptions? lastPlanOptions;

  const TripDetailState({
    this.trip,
    this.isLoading = false,
    this.isSavingOrder = false,
    this.isApplyingPlan = false,
    this.errorMessage,
    this.applyErrorMessage,
    this.isGeneratingPlan = false,
    this.generatedPlan,
    this.generatedPlanApplyKey,
    this.planErrorMessage,
    this.lastPlanPrompt,
    this.lastPlanOptions,
  });

  bool get hasRetryablePlanRequest =>
      (lastPlanPrompt != null && lastPlanPrompt!.trim().isNotEmpty) ||
      lastPlanOptions != null;

  TripDetailState copyWith({
    TripModel? trip,
    bool? isLoading,
    bool? isSavingOrder,
    bool? isApplyingPlan,
    String? errorMessage,
    bool clearError = false,
    String? applyErrorMessage,
    bool clearApplyError = false,
    bool? isGeneratingPlan,
    AiPlanPreviewModel? generatedPlan,
    String? generatedPlanApplyKey,
    bool clearPlan = false,
    String? planErrorMessage,
    bool clearPlanError = false,
    String? lastPlanPrompt,
    AiPlanRequestOptions? lastPlanOptions,
    bool updateLastPlanRequest = false,
    bool clearLastPlanRequest = false,
  }) {
    return TripDetailState(
      trip: trip ?? this.trip,
      isLoading: isLoading ?? this.isLoading,
      isSavingOrder: isSavingOrder ?? this.isSavingOrder,
      isApplyingPlan: isApplyingPlan ?? this.isApplyingPlan,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      applyErrorMessage: clearApplyError
          ? null
          : (applyErrorMessage ?? this.applyErrorMessage),
      isGeneratingPlan: isGeneratingPlan ?? this.isGeneratingPlan,
      generatedPlan: clearPlan ? null : (generatedPlan ?? this.generatedPlan),
      generatedPlanApplyKey: clearPlan
          ? null
          : (generatedPlanApplyKey ?? this.generatedPlanApplyKey),
      planErrorMessage:
          clearPlanError ? null : (planErrorMessage ?? this.planErrorMessage),
      lastPlanPrompt: clearLastPlanRequest
          ? null
          : (updateLastPlanRequest ? lastPlanPrompt : (lastPlanPrompt ?? this.lastPlanPrompt)),
      lastPlanOptions: clearLastPlanRequest
          ? null
          : (updateLastPlanRequest ? lastPlanOptions : (lastPlanOptions ?? this.lastPlanOptions)),
    );
  }
}

class TripDetailNotifier extends StateNotifier<TripDetailState> {
  final TripRepository _repo;
  int _loadSeq = 0;
  bool _isSavingAiPlan = false;

  TripDetailNotifier(this._repo) : super(const TripDetailState());

  /// Reset session-scoped trip detail on logout.
  void resetForLogout() {
    _loadSeq++;
    state = const TripDetailState();
  }

  Future<void> loadTrip(String id) async {
    final seq = ++_loadSeq;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final detail = await _repo.getTripDetail(id);
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(trip: detail, isLoading: false, clearError: true);
    } on DioException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: _mapError(e),
      );
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải chi tiết chuyến đi',
      );
    }
  }

  Future<bool> updateTrip(String id, UpdateTripRequest request) async {
    try {
      final updated = await _repo.updateTrip(id, request);
      if (!mounted) return false;
      state = state.copyWith(trip: updated);
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(errorMessage: _mapError(e));
      return false;
    }
  }

  Future<bool> addItineraryItem(
    String tripId,
    AddItineraryItemRequest request,
  ) async {
    try {
      await _repo.addItineraryItem(tripId, request);
      if (!mounted) return false;
      // Reload trip detail to update all itineraries
      await loadTrip(tripId);
      if (!mounted) return false;
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(errorMessage: _mapError(e));
      return false;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        errorMessage: 'Không thể thêm hoạt động vào lịch trình',
      );
      return false;
    }
  }

  Future<bool> deleteItineraryItem(String tripId, String itemId) async {
    try {
      await _repo.deleteItineraryItem(tripId, itemId);
      if (!mounted) return false;
      await loadTrip(tripId);
      if (!mounted) return false;
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(errorMessage: _mapError(e));
      return false;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        errorMessage: 'Không thể xóa hoạt động khỏi lịch trình',
      );
      return false;
    }
  }

  Future<bool> reorderItineraryItems(
    String tripId,
    ReorderItineraryRequest request,
  ) async {
    state = state.copyWith(isSavingOrder: true, clearError: true);
    try {
      final updated = await _repo.reorderItineraryItems(tripId, request);
      if (!mounted) return false;
      state = state.copyWith(
        trip: updated,
        isSavingOrder: false,
        clearError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(
        isSavingOrder: false,
        errorMessage: _mapError(e),
      );
      return false;
    } catch (_) {
      if (!mounted) return false;
      state = state.copyWith(
        isSavingOrder: false,
        errorMessage: 'Không thể lưu thứ tự lịch trình',
      );
      return false;
    }
  }

  Future<AiPlanPreviewModel?> generateAiPlan(
    String tripId, {
    String? prompt,
    AiPlanRequestOptions? options,
  }) async {
    state = state.copyWith(
      isGeneratingPlan: true,
      clearPlanError: true,
      lastPlanPrompt: prompt,
      lastPlanOptions: options,
      updateLastPlanRequest: true,
    );
    try {
      final plan = await _repo.generateAiPlan(
        tripId,
        prompt: prompt,
        options: options,
      );
      if (!mounted) return null;
      final stableApplyKey =
          'c4_apply_${tripId}_${(plan.requestId != null && plan.requestId!.isNotEmpty) ? plan.requestId! : DateTime.now().microsecondsSinceEpoch}';
      state = state.copyWith(
        isGeneratingPlan: false,
        generatedPlan: plan,
        generatedPlanApplyKey: stableApplyKey,
        clearPlanError: true,
        clearApplyError: true,
      );
      return plan;
    } on DioException catch (e) {
      if (!mounted) return null;
      state = state.copyWith(
        isGeneratingPlan: false,
        planErrorMessage: _mapError(e),
      );
      return null;
    } catch (_) {
      if (!mounted) return null;
      state = state.copyWith(
        isGeneratingPlan: false,
        planErrorMessage: 'Không thể tạo lịch trình từ AI. Vui lòng thử lại.',
      );
      return null;
    }
  }

  Future<AiPlanPreviewModel?> retryLastAiPlan(String tripId) {
    return generateAiPlan(
      tripId,
      prompt: state.lastPlanPrompt,
      options: state.lastPlanOptions,
    );
  }

  Future<bool> saveAiPlan(
    String tripId,
    AiPlanPreviewModel plan, {
    bool replaceExisting = true,
    String? idempotencyKey,
  }) async {
    if (_isSavingAiPlan) {
      return false;
    }
    _isSavingAiPlan = true;
    final effectiveApplyKey =
        (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
            ? idempotencyKey.trim()
            : (state.generatedPlanApplyKey ??
                'c4_apply_${tripId}_${plan.requestId ?? DateTime.now().microsecondsSinceEpoch}');
    state = state.copyWith(
      isApplyingPlan: true,
      generatedPlan: plan,
      generatedPlanApplyKey: effectiveApplyKey,
      clearApplyError: true,
      clearError: true,
    );
    try {
      final updated = await _repo.bulkSaveItinerary(
        tripId,
        plan.toBulkSaveRequest(
          replaceExisting: replaceExisting,
          clientRequestId: effectiveApplyKey,
        ),
        idempotencyKey: effectiveApplyKey,
      );
      if (!mounted) return false;
      state = state.copyWith(
        trip: updated,
        isApplyingPlan: false,
        clearPlan: true,
        clearApplyError: true,
        clearError: true,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      final mapped = _mapError(e);
      state = state.copyWith(
        isApplyingPlan: false,
        applyErrorMessage: mapped,
        errorMessage: mapped,
      );
      return false;
    } catch (_) {
      if (!mounted) return false;
      const fallback = 'Lỗi khi lưu lịch trình vào chuyến đi. Vui lòng thử lại.';
      state = state.copyWith(
        isApplyingPlan: false,
        applyErrorMessage: fallback,
        errorMessage: fallback,
      );
      return false;
    } finally {
      _isSavingAiPlan = false;
    }
  }

  void clearGeneratedPlan() {
    state = state.copyWith(
      clearPlan: true,
      clearPlanError: true,
      clearApplyError: true,
    );
  }

  String _mapError(DioException e) {
    final details = ApiErrorDetails.fromDioException(e);
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Máy chủ phản hồi quá lâu. Vui lòng thử lại.';
    }
    if (details.isNetworkError) {
      if (ApiErrorDetails.isExplicitServerEndpointFailure(e)) {
        return 'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.';
      }
      return 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.';
    }
    if (details.statusCode == 403) {
      return 'Bạn không có quyền truy cập chuyến đi này.';
    }
    if (details.statusCode == 404) {
      return 'Chuyến đi không tồn tại hoặc đã bị xóa.';
    }
    if (details.message != null) {
      return details.message!;
    }
    return 'Lỗi kết nối. Vui lòng thử lại.';
  }
}

final tripRepositoryProvider = Provider<TripRepository>((ref) {
  final dio = ref.read(apiClientProvider);
  return TripRepository(dio);
});

final tripListProvider =
    StateNotifierProvider<TripListNotifier, TripListState>((ref) {
  final repo = ref.read(tripRepositoryProvider);
  return TripListNotifier(repo);
});

final tripDetailProvider =
    StateNotifierProvider<TripDetailNotifier, TripDetailState>((ref) {
  final repo = ref.read(tripRepositoryProvider);
  return TripDetailNotifier(repo);
});

/// Resolves the authenticated viewer's `userId` synchronously from the active
/// session token without firing background `/users/me` or `SharedPreferences`
/// platform channel calls in isolated widget tests.
final currentTripViewerIdProvider = Provider<String?>((ref) {
  if (ref.exists(authProvider)) {
    ref.watch(authProvider);
  }
  return ref.read(authRepositoryProvider).currentUserId;
});
