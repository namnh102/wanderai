import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/providers/auth_provider.dart';

class ReviewDraftEntry {
  final double rating;
  final String content;
  final DateTime? pendingAttemptStartedAtUtc;

  const ReviewDraftEntry({
    this.rating = 5.0,
    this.content = '',
    this.pendingAttemptStartedAtUtc,
  });

  bool get hasMeaningfulInput => content.trim().isNotEmpty || rating != 5.0;

  ReviewDraftEntry copyWith({
    double? rating,
    String? content,
    DateTime? pendingAttemptStartedAtUtc,
    bool clearPendingAttempt = false,
  }) {
    return ReviewDraftEntry(
      rating: rating ?? this.rating,
      content: content ?? this.content,
      pendingAttemptStartedAtUtc: clearPendingAttempt
          ? null
          : (pendingAttemptStartedAtUtc ?? this.pendingAttemptStartedAtUtc),
    );
  }
}

/// Computes an account-isolated scope token from [AuthState].
/// Returns `null` when unauthenticated so drafts are never shared across guests
/// or leaked between Account A and Account B on the same device.
String? resolveReviewDraftUserScope(AuthState authState) {
  if (authState.status != AuthStatus.authenticated) return null;
  final uid = authState.userId?.trim();
  if (uid != null && uid.isNotEmpty) {
    return 'uid:$uid';
  }
  return 'epoch:${authState.sessionEpoch}';
}

class ReviewDraftStoreNotifier
    extends StateNotifier<Map<String, ReviewDraftEntry>> {
  ReviewDraftStoreNotifier() : super(const {});

  static String _composeKey(String userScope, String placeId) =>
      '$userScope::$placeId';

  ReviewDraftEntry? readDraft({
    required String? userScope,
    required String placeId,
  }) {
    if (userScope == null || placeId.isEmpty) return null;
    return state[_composeKey(userScope, placeId)];
  }

  void saveDraft({
    required String? userScope,
    required String placeId,
    required double rating,
    required String content,
    DateTime? pendingAttemptStartedAtUtc,
    bool preserveExistingAttemptIfSamePayload = true,
  }) {
    if (userScope == null || placeId.isEmpty) return;
    final key = _composeKey(userScope, placeId);
    final prev = state[key];
    DateTime? effectiveAttempt = pendingAttemptStartedAtUtc;
    if (effectiveAttempt == null &&
        preserveExistingAttemptIfSamePayload &&
        prev != null &&
        (prev.rating - rating).abs() < 0.01 &&
        prev.content.trim() == content.trim()) {
      effectiveAttempt = prev.pendingAttemptStartedAtUtc;
    }
    state = {
      ...state,
      key: ReviewDraftEntry(
        rating: rating,
        content: content,
        pendingAttemptStartedAtUtc: effectiveAttempt,
      ),
    };
  }

  void markAttemptStarted({
    required String? userScope,
    required String placeId,
    required double rating,
    required String content,
    required DateTime startedAtUtc,
  }) {
    if (userScope == null || placeId.isEmpty) return;
    final key = _composeKey(userScope, placeId);
    final prev = state[key];
    final effectiveStart = (prev != null &&
            prev.pendingAttemptStartedAtUtc != null &&
            (prev.rating - rating).abs() < 0.01 &&
            prev.content.trim() == content.trim())
        ? prev.pendingAttemptStartedAtUtc!
        : startedAtUtc.toUtc();
    state = {
      ...state,
      key: ReviewDraftEntry(
        rating: rating,
        content: content,
        pendingAttemptStartedAtUtc: effectiveStart,
      ),
    };
  }

  void clearDraft({
    required String? userScope,
    required String placeId,
  }) {
    if (userScope == null || placeId.isEmpty) return;
    final key = _composeKey(userScope, placeId);
    if (!state.containsKey(key)) return;
    final next = Map<String, ReviewDraftEntry>.from(state)..remove(key);
    state = next;
  }

  /// Clears all in-memory drafts on logout or account transition.
  void clearAll() {
    if (state.isEmpty) return;
    state = const {};
  }
}

final reviewDraftStoreProvider = StateNotifierProvider<ReviewDraftStoreNotifier,
    Map<String, ReviewDraftEntry>>((ref) {
  return ReviewDraftStoreNotifier();
});

/// Monotonic counter incremented whenever a review is submitted so outer list
/// sheets (`HomeSearchSheet`, `DestinationPlacesSheet`) and `PlaceDetailScreen`
/// stay in sync.
final reviewMutationEpochProvider = StateProvider<int>((ref) => 0);
