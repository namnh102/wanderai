import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../auth/providers/auth_provider.dart';
import '../data/recommendation_models.dart';
import '../data/recommendation_repository.dart';

/// Incremented whenever the active user successfully saves a newer set of
/// travel preferences so [RecommendationNotifier] cancels stale in-flight
/// recommendation fetches and reloads using the newest choice.
final recommendationPreferenceRevisionProvider = StateProvider<int>((ref) => 0);

enum RecommendationStatus { initial, loading, success, empty, error }

class RecommendationState {
  final RecommendationStatus status;
  final RecommendationDestination destination;

  /// Result for [destination] and [ownerSessionKey] only. Cleared whenever the
  /// destination or authenticated user session changes.
  final RecommendationResult? result;
  final String? errorMessage;
  final String? ownerSessionKey;

  const RecommendationState({
    this.status = RecommendationStatus.initial,
    this.destination = RecommendationDestination.daNang,
    this.result,
    this.errorMessage,
    this.ownerSessionKey,
  });

  bool get isLoading => status == RecommendationStatus.loading;
}

String _buildSessionKey({required int epoch, String? userId}) {
  return 'epoch:$epoch:${userId ?? ''}';
}

/// Holds UI state only. Ranking is performed by REC-A behind the NestJS endpoint.
/// Strictly isolates in-flight and cached results by authenticated session
/// ([SessionEpochController] + userId) and latest preference revision so
/// Account A's late response can never leak into Account B, and rapid
/// preference toggles always settle on the newest choice.
class RecommendationNotifier extends StateNotifier<RecommendationState> {
  final RecommendationRepository _repo;
  final String Function()? _resolveCurrentSessionKey;
  int _requestSeq = 0;
  int _sessionGeneration = 0;
  String _activeSessionKey;
  CancelToken? _activeCancelToken;

  RecommendationNotifier(
    this._repo, {
    String initialSessionKey = 'epoch:0:',
    String Function()? resolveCurrentSessionKey,
  })  : _activeSessionKey = initialSessionKey,
        _resolveCurrentSessionKey = resolveCurrentSessionKey,
        super(const RecommendationState());

  void _cancelActiveRequest([String reason = 'superseded']) {
    final token = _activeCancelToken;
    _activeCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel(reason);
    }
  }

  /// Clears state and invalidates any in-flight fetch on logout without
  /// triggering unauthenticated `/places/recommendations` network calls.
  void resetForLogout() {
    _cancelActiveRequest('logout');
    _sessionGeneration++;
    _requestSeq++;
    _activeSessionKey =
        _resolveCurrentSessionKey?.call() ?? 'logout:$_sessionGeneration';
    state = const RecommendationState();
  }

  /// Invoked when the authenticated user session (`sessionEpoch` or `userId`)
  /// transitions (e.g. A logs out while loading -> B logs in).
  void onSessionTransition(String nextSessionKey) {
    if (nextSessionKey == _activeSessionKey &&
        state.status == RecommendationStatus.initial) {
      return;
    }
    _cancelActiveRequest('session_transition');
    _sessionGeneration++;
    _requestSeq++;
    _activeSessionKey = nextSessionKey;
    state = const RecommendationState();
  }

  /// Invoked when the current user commits a newer travel-preference save.
  /// Cancels any older in-flight fetch; if recommendations had already been
  /// requested or loaded in this session, immediately refetches for the newest
  /// preference choice.
  Future<void> onPreferenceRevisionChanged() {
    _cancelActiveRequest('preference_revision_changed');
    _requestSeq++;
    if (state.status == RecommendationStatus.initial) {
      return Future.value();
    }
    return _fetch(state.destination);
  }

  /// Load recommendations for the currently selected destination.
  Future<void> load() => _fetch(state.destination);

  /// Switch destination: drops the old result immediately and refetches.
  Future<void> selectDestination(RecommendationDestination destination) {
    if (destination == state.destination &&
        state.status != RecommendationStatus.initial) {
      return Future.value();
    }
    return _fetch(destination);
  }

  Future<void> retry() => _fetch(state.destination);

  Future<void> _fetch(RecommendationDestination destination) async {
    final liveKey = _resolveCurrentSessionKey?.call();
    if (liveKey != null && liveKey != _activeSessionKey) {
      _sessionGeneration++;
      _activeSessionKey = liveKey;
    }

    _cancelActiveRequest('new_fetch');
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    final seq = ++_requestSeq;
    final gen = _sessionGeneration;
    final boundSessionKey = _activeSessionKey;

    state = RecommendationState(
      status: RecommendationStatus.loading,
      destination: destination,
      ownerSessionKey: boundSessionKey,
    );
    try {
      bindNextRecommendationCancelToken(_repo, cancelToken);
      final result = await _repo.fetch(
        destination: destination.slug,
      );
      final currentLiveKey =
          _resolveCurrentSessionKey?.call() ?? _activeSessionKey;
      if (!mounted ||
          cancelToken.isCancelled ||
          seq != _requestSeq ||
          gen != _sessionGeneration ||
          boundSessionKey != _activeSessionKey ||
          boundSessionKey != currentLiveKey) {
        return;
      }
      state = RecommendationState(
        status: result.isEmpty
            ? RecommendationStatus.empty
            : RecommendationStatus.success,
        destination: destination,
        result: result,
        ownerSessionKey: boundSessionKey,
      );
    } on DioException catch (e) {
      final currentLiveKey =
          _resolveCurrentSessionKey?.call() ?? _activeSessionKey;
      if (CancelToken.isCancel(e) ||
          !mounted ||
          cancelToken.isCancelled ||
          seq != _requestSeq ||
          gen != _sessionGeneration ||
          boundSessionKey != _activeSessionKey ||
          boundSessionKey != currentLiveKey) {
        return;
      }
      state = RecommendationState(
        status: RecommendationStatus.error,
        destination: destination,
        errorMessage: RecommendationRepository.mapRecommendationError(e),
        ownerSessionKey: boundSessionKey,
      );
    } on RecommendationException catch (e) {
      final currentLiveKey =
          _resolveCurrentSessionKey?.call() ?? _activeSessionKey;
      if (!mounted ||
          cancelToken.isCancelled ||
          seq != _requestSeq ||
          gen != _sessionGeneration ||
          boundSessionKey != _activeSessionKey ||
          boundSessionKey != currentLiveKey) {
        return;
      }
      state = RecommendationState(
        status: RecommendationStatus.error,
        destination: destination,
        errorMessage: e.message,
        ownerSessionKey: boundSessionKey,
      );
    } catch (_) {
      final currentLiveKey =
          _resolveCurrentSessionKey?.call() ?? _activeSessionKey;
      if (!mounted ||
          cancelToken.isCancelled ||
          seq != _requestSeq ||
          gen != _sessionGeneration ||
          boundSessionKey != _activeSessionKey ||
          boundSessionKey != currentLiveKey) {
        return;
      }
      state = RecommendationState(
        status: RecommendationStatus.error,
        destination: destination,
        errorMessage: 'Không thể tải gợi ý. Vui lòng thử lại.',
        ownerSessionKey: boundSessionKey,
      );
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  @override
  void dispose() {
    _cancelActiveRequest('dispose');
    super.dispose();
  }
}

final recommendationProvider =
    StateNotifierProvider<RecommendationNotifier, RecommendationState>((ref) {
  final epochController = ref.read(sessionEpochControllerProvider);
  String readCurrentKey() {
    final uid = ref.exists(authProvider) ? ref.read(authProvider).userId : null;
    return _buildSessionKey(epoch: epochController.current, userId: uid);
  }

  final notifier = RecommendationNotifier(
    ref.read(recommendationRepositoryProvider),
    initialSessionKey: readCurrentKey(),
    resolveCurrentSessionKey: readCurrentKey,
  );

  void handleEpochAdvance() {
    notifier.onSessionTransition(readCurrentKey());
  }

  epochController.addListener(handleEpochAdvance);
  ref.onDispose(() => epochController.removeListener(handleEpochAdvance));

  ref.listen<int>(
    recommendationPreferenceRevisionProvider,
    (prev, next) {
      if (prev != null && prev != next) {
        notifier.onPreferenceRevisionChanged();
      }
    },
  );

  return notifier;
});
