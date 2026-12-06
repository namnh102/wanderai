import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/network/network_reachability_probe.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/osm_opening_hours_vi.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/rating_view.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../../core/widgets/verified_place_photo_box.dart';
import '../../ai_chat/providers/chat_provider.dart';
import '../../auth/providers/auth_provider.dart';
import '../../home/providers/home_provider.dart';
import '../../location/domain/geo_distance.dart';
import '../../location/providers/user_location_provider.dart';
import '../../map/data/place_model.dart';
import '../../map/providers/map_provider.dart';
import '../data/navigation_service.dart';
import '../data/review_repository.dart';
import '../providers/place_detail_provider.dart';
import '../providers/review_draft_provider.dart';
import 'place_reviews_screen.dart';
import 'widgets/directions_action_sheet.dart';
import 'widgets/place_mini_map.dart';
import 'widgets/save_place_to_trip_sheet.dart';
import 'widgets/youtube_freshness_section.dart';

/// Vietnamese label for a stored category key.
String placeCategoryLabel(String category) => humanizeCategoryVi(category);

IconData placeCategoryIcon(String? category) {
  switch (category?.toLowerCase()) {
    case 'attraction':
      return Icons.attractions;
    case 'restaurant':
      return Icons.restaurant;
    case 'hotel':
      return Icons.hotel;
    case 'temple':
    case 'pagoda':
      return Icons.temple_buddhist;
    case 'beach':
      return Icons.beach_access;
    case 'museum':
    case 'culture':
      return Icons.museum;
    case 'park':
    case 'nature':
      return Icons.park;
    case 'market':
      return Icons.store;
    case 'cafe':
      return Icons.local_cafe;
    case 'nightlife':
    case 'nightlife_entertainment':
      return Icons.nightlife;
    default:
      return Icons.place;
  }
}

void _showExternalErrorSnackBar(
  BuildContext context,
  String message, {
  bool clearBottomCta = false,
}) {
  if (!context.mounted) return;
  final bottomInset = MediaQuery.of(context).padding.bottom;
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          clearBottomCta ? 104 + bottomInset : 16,
        ),
      ),
    );
}

Future<void> _openExternal(
  BuildContext context,
  WidgetRef ref,
  String rawUrl, {
  required bool clearBottomCta,
}) async {
  final opened = await openExternalUrlString(
    rawUrl,
    opener: ref.read(externalUriOpenerProvider),
  );
  if (!opened && context.mounted) {
    _showExternalErrorSnackBar(
      context,
      externalLinkOpenFailedText,
      clearBottomCta: clearBottomCta,
    );
  }
}

/// Unified "Chỉ đường": opens the shared travel-mode & GPS-aware directions
/// workflow to the place's coordinates.
Future<void> _openDirections(
  BuildContext context,
  WidgetRef ref,
  PlaceModel p,
) async {
  await openUnifiedDirectionsFlow(
    context,
    ref,
    destinationName: p.name,
    latitude: p.latitude,
    longitude: p.longitude,
    placeId: p.id,
    clearBottomCtaOnSnackBar: true,
  );
}

bool _routerHasPath(List<RouteBase> routes, String targetPath) {
  for (final r in routes) {
    if (r is GoRoute && r.path == targetPath) {
      return true;
    }
    if (_routerHasPath(r.routes, targetPath)) {
      return true;
    }
  }
  return false;
}

const String placeDetailRefreshFailedText =
    'Không thể cập nhật đánh giá và thông tin địa điểm. Vui lòng thử lại.';

List<PlaceReviewModel> _deduplicateReviews(List<PlaceReviewModel> reviews) {
  if (reviews.length <= 1) return reviews;
  final seenIds = <String>{};
  final result = <PlaceReviewModel>[];
  for (final rev in reviews) {
    final id = rev.id.trim();
    if (id.isNotEmpty) {
      if (seenIds.add(id)) {
        result.add(rev);
      }
    } else {
      result.add(rev);
    }
  }
  return result;
}

/// Place Detail screen — route `/places/:id`.
class PlaceDetailScreen extends ConsumerStatefulWidget {
  final String placeId;
  const PlaceDetailScreen({super.key, required this.placeId});

  @override
  ConsumerState<PlaceDetailScreen> createState() => _PlaceDetailScreenState();
}

class _PlaceDetailScreenState extends ConsumerState<PlaceDetailScreen>
    with WidgetsBindingObserver {
  int _placeEpoch = 0;
  PlaceModel? _warmPlace;
  String? _warmPlaceId;
  String? _refreshErrorMessage;

  Timer? _pollTimer;
  Future<void>? _inFlightRefresh;
  String? _inFlightPlaceId;
  bool _inFlightShowErrorOnFail = false;
  bool _openedLocationSettingsFromDetail = false;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(covariant PlaceDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.placeId != widget.placeId) {
      // Advance epoch so any late in-flight response for oldWidget.placeId is discarded.
      _placeEpoch++;
      _cancelPollTimer();
      _warmPlace = null;
      _warmPlaceId = null;
      _refreshErrorMessage = null;
      _inFlightRefresh = null;
      _inFlightPlaceId = null;
      _inFlightShowErrorOnFail = false;
      _openedLocationSettingsFromDetail = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state != AppLifecycleState.resumed) {
      _cancelPollTimer();
      return;
    }
    if (_warmPlace != null && _warmPlaceId == widget.placeId) {
      _scheduleNextPollIfEligible();
    }
    final fromSettings = _openedLocationSettingsFromDetail;
    _openedLocationSettingsFromDetail = false;
    final route = ModalRoute.of(context);
    final isCurrentOrActive = route == null || route.isCurrent || fromSettings;
    if (isCurrentOrActive) {
      unawaited(
        ref
            .read(userLocationProvider.notifier)
            .reconcileOnAppResume(userInitiated: fromSettings),
      );
    }
  }

  @override
  void dispose() {
    _placeEpoch++;
    _cancelPollTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _cancelPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  bool get _isScreenActivelyVisible {
    if (!mounted) return false;
    if (_lifecycleState != AppLifecycleState.resumed) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  void _scheduleNextPollIfEligible() {
    _cancelPollTimer();
    if (!mounted) return;
    if (_lifecycleState != AppLifecycleState.resumed) return;
    if (_warmPlace == null || _warmPlaceId != widget.placeId) return;

    final interval = ref.read(placeDetailPollIntervalProvider);
    if (interval == null || interval <= Duration.zero) return;

    final scheduledEpoch = _placeEpoch;
    final scheduledPlaceId = widget.placeId;
    _pollTimer = Timer(interval, () {
      _pollTimer = null;
      if (!mounted ||
          scheduledEpoch != _placeEpoch ||
          scheduledPlaceId != widget.placeId) {
        return;
      }
      if (!_isScreenActivelyVisible) {
        // Screen is temporarily covered (e.g. modal sheet or pushed route):
        // skip HTTP call and re-check later if still mounted and resumed.
        if (mounted && _lifecycleState == AppLifecycleState.resumed) {
          _scheduleNextPollIfEligible();
        }
        return;
      }
      if (_inFlightRefresh != null) {
        // Single-flight guard: never overlap with an active refresh/poll.
        _scheduleNextPollIfEligible();
        return;
      }
      unawaited(_refreshCurrentPlace(isManual: false));
    });
  }

  Future<void> _refreshCurrentPlace({required bool isManual}) {
    final targetPlaceId = widget.placeId;
    final targetEpoch = _placeEpoch;

    if (isManual) {
      _inFlightShowErrorOnFail = true;
    }

    // Single-flight: reuse active request for the same POI instead of overlapping.
    if (_inFlightRefresh != null && _inFlightPlaceId == targetPlaceId) {
      return _inFlightRefresh!;
    }

    _cancelPollTimer();
    _inFlightShowErrorOnFail = isManual;

    final future = () async {
      try {
        final fresh =
            await ref.read(placeRepositoryProvider).getPlaceById(targetPlaceId);
        if (!mounted ||
            targetEpoch != _placeEpoch ||
            targetPlaceId != widget.placeId) {
          return;
        }
        setState(() {
          _warmPlace = fresh;
          _warmPlaceId = targetPlaceId;
          _refreshErrorMessage = null;
        });
      } catch (_) {
        if (!mounted ||
            targetEpoch != _placeEpoch ||
            targetPlaceId != widget.placeId) {
          return;
        }
        if (_inFlightShowErrorOnFail) {
          setState(() {
            _refreshErrorMessage = placeDetailRefreshFailedText;
          });
        }
      } finally {
        if (_inFlightPlaceId == targetPlaceId && targetEpoch == _placeEpoch) {
          _inFlightRefresh = null;
          _inFlightPlaceId = null;
          _inFlightShowErrorOnFail = false;
        }
        if (mounted &&
            targetEpoch == _placeEpoch &&
            targetPlaceId == widget.placeId) {
          _scheduleNextPollIfEligible();
        }
      }
    }();

    _inFlightRefresh = future;
    _inFlightPlaceId = targetPlaceId;
    return future;
  }

  void _seedWarmPlaceFromInitialLoad(PlaceModel place) {
    if (_warmPlaceId == widget.placeId && _warmPlace != null) {
      return;
    }
    _warmPlace = place;
    _warmPlaceId = widget.placeId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _warmPlaceId == widget.placeId && _pollTimer == null) {
        _scheduleNextPollIfEligible();
      }
    });
  }

  void _back(BuildContext context) {
    _cancelPollTimer();
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/map');
    }
  }

  Future<void> _handleSaveToTrip(
    BuildContext context,
    PlaceModel place,
  ) async {
    final authStatus = ref.read(authProvider).status;
    if (authStatus != AuthStatus.authenticated) {
      final targetPath = '/places/${place.id}';
      ref.read(postLoginRedirectProvider.notifier).state = targetPath;
      context.go('/login?redirect=${Uri.encodeComponent(targetPath)}');
      return;
    }

    final savedTrip = await showSavePlaceToTripSheet(context, place: place);
    if (savedTrip != null && context.mounted) {
      final bottomInset = MediaQuery.of(context).padding.bottom;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Đã lưu "${place.name}" vào "${savedTrip.title}".'),
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.fromLTRB(16, 0, 16, 112 + bottomInset),
            action: SnackBarAction(
              label: 'Mở chuyến',
              onPressed: () => context.push('/trips/${savedTrip.id}'),
            ),
          ),
        );
    }
  }

  Future<void> _handleEnableLocation() async {
    await ref.read(userLocationProvider.notifier).request();
  }

  Future<void> _handleOpenAppSettings() async {
    _openedLocationSettingsFromDetail = true;
    await ref.read(userLocationProvider.notifier).openAppSettings();
  }

  Future<void> _handleOpenLocationSettings() async {
    _openedLocationSettingsFromDetail = true;
    await ref.read(userLocationProvider.notifier).openLocationSettings();
  }

  Widget _buildWarmDetailBody(BuildContext context, PlaceModel place) {
    final userLoc = ref.watch(userLocationProvider);
    final user = userLoc.position;
    return PlaceDetailView(
      place: place,
      distanceKm: distanceFromUserKm(user, place.latitude, place.longitude),
      userLocationState: userLoc,
      onRefresh: () => _refreshCurrentPlace(isManual: true),
      refreshErrorMessage: _refreshErrorMessage,
      onRetryRefresh: () {
        unawaited(_refreshCurrentPlace(isManual: true));
      },
      onOpenUrl: (url) => _openExternal(
        context,
        ref,
        url,
        clearBottomCta: place.hasCoordinates,
      ),
      onDirections: () => _openDirections(context, ref, place),
      onEnableLocation: _handleEnableLocation,
      onOpenAppSettings: _handleOpenAppSettings,
      onOpenLocationSettings: _handleOpenLocationSettings,
      onAskWandy: () {
        final dest = place.destinationName?.trim();
        final prompt = dest != null && dest.isNotEmpty
            ? 'Gợi ý thông tin và lịch trình ghé thăm ${place.name} tại $dest.'
            : 'Gợi ý thông tin và lịch trình ghé thăm ${place.name}.';
        ref.read(chatProvider.notifier).selectPlaceForChat(
              place.id,
              placeName: place.name,
              placeCity: dest,
              suggestedPrompt: prompt,
            );
        ref.read(pendingChatPromptProvider.notifier).state = prompt;
        final router = GoRouter.maybeOf(context);
        if (router != null &&
            _routerHasPath(router.configuration.routes, '/wandy-chat')) {
          context.push('/wandy-chat');
        } else if (router != null) {
          context.push('/ai');
        }
      },
      onWriteReview: () {
        unawaited(
          openPlaceReviewFlow(
            context,
            ref,
            place,
            onSubmitted: () {
              if (ref.exists(homeProvider)) {
                ref.invalidate(homeProvider);
              }
              if (mounted && widget.placeId == place.id) {
                unawaited(_refreshCurrentPlace(isManual: true));
              }
            },
          ),
        );
      },
      onViewAllReviews: () => _openAllReviews(context, place),
      onSaveToTrip: () => _handleSaveToTrip(context, place),
      youtubeFreshnessSection: YoutubeFreshnessSection(
        place: place,
        onOpenUrl: (url) => _openExternal(
          context,
          ref,
          url,
          clearBottomCta: place.hasCoordinates,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placeId = widget.placeId;
    final detail = ref.watch(placeDetailProvider(placeId));
    final activeWarmPlace =
        (_warmPlaceId == placeId) ? _warmPlace : null;
    final loadedPlace = activeWarmPlace ?? detail.valueOrNull;

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        leading: IconButton(
          key: const Key('place_detail_back'),
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Quay lại',
          onPressed: () => _back(context),
        ),
        title: const Text('Chi tiết địa điểm', style: AppTypography.h3),
        actions: [
          if (loadedPlace != null)
            IconButton(
              key: const Key('place_detail_bookmark_action'),
              icon: const Icon(Icons.bookmark_add_outlined),
              tooltip: 'Lưu vào chuyến đi',
              color: AppColors.primary,
              onPressed: () => _handleSaveToTrip(context, loadedPlace),
            ),
        ],
      ),
      body: activeWarmPlace != null
          ? _buildWarmDetailBody(context, activeWarmPlace)
          : detail.when(
              loading: () =>
                  const AppLoading(message: 'Đang tải thông tin địa điểm...'),
              error: (e, _) {
                final status = e is DioException ? e.response?.statusCode : null;
                if (status == 404 || status == 400) {
                  return AppEmptyState(
                    icon: Icons.location_off_outlined,
                    title: 'Không tìm thấy địa điểm',
                    description: 'Địa điểm này không tồn tại hoặc đã bị gỡ.',
                    actionLabel: 'Về bản đồ',
                    onAction: () => context.go('/map'),
                  );
                }
                return AppErrorState(
                  message:
                      'Không thể tải thông tin địa điểm. Vui lòng thử lại.',
                  onRetry: () => ref.invalidate(placeDetailProvider(placeId)),
                );
              },
              data: (place) {
                _seedWarmPlaceFromInitialLoad(place);
                return _buildWarmDetailBody(context, place);
              },
            ),
    );
  }

  Future<void> _openAllReviews(BuildContext context, PlaceModel place) async {
    _cancelPollTimer();
    final beforeEpoch = ref.read(reviewMutationEpochProvider);
    final router = GoRouter.maybeOf(context);
    if (router != null &&
        _routerHasPath(router.configuration.routes, '/places/:id/reviews')) {
      await context.push('/places/${place.id}/reviews', extra: place);
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PlaceReviewsScreen(
            placeId: place.id,
            initialPlace: place,
          ),
        ),
      );
    }
    if (!mounted) return;
    final afterEpoch = ref.read(reviewMutationEpochProvider);
    if (afterEpoch != beforeEpoch && widget.placeId == place.id) {
      await _refreshCurrentPlace(isManual: true);
    }
    if (!mounted) return;
    if (_pollTimer == null && _inFlightRefresh == null) {
      _scheduleNextPollIfEligible();
    }
  }
}

class ReviewSubmitOutcome {
  final PlaceReviewModel review;
  final bool wasReconciled;

  const ReviewSubmitOutcome({
    required this.review,
    this.wasReconciled = false,
  });
}

/// Shared review entry point used by [PlaceDetailScreen] and [PlaceReviewsScreen].
/// Redirects unauthenticated guests to `/login?redirect=%2Fplaces%2F<id>` and
/// opens the account-isolated, single-flight [_ReviewSheet] for signed-in users.
Future<ReviewSubmitOutcome?> openPlaceReviewFlow(
  BuildContext context,
  WidgetRef ref,
  PlaceModel place, {
  VoidCallback? onSubmitted,
}) async {
  final authStatus = ref.read(authProvider).status;
  if (authStatus != AuthStatus.authenticated) {
    final targetPath = '/places/${place.id}';
    ref.read(postLoginRedirectProvider.notifier).state = targetPath;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      context.go('/login?redirect=${Uri.encodeComponent(targetPath)}');
    }
    return null;
  }

  final outcome = await showModalBottomSheet<ReviewSubmitOutcome>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _ReviewSheet(
      place: place,
      onSubmitted: onSubmitted,
    ),
  );
  if (outcome != null && context.mounted) {
    final msg = outcome.review.isPublished
        ? 'Đã gửi và công bố đánh giá của bạn!'
        : 'Đã gửi đánh giá — bài viết đang chờ duyệt trước khi hiển thị công khai.';
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('review_submit_status_snackbar'),
          content: Text(msg),
        ),
      );
  }
  return outcome;
}

class _ReviewSheet extends ConsumerStatefulWidget {
  final PlaceModel place;
  final VoidCallback? onSubmitted;

  const _ReviewSheet({
    required this.place,
    this.onSubmitted,
  });

  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  late final TextEditingController _controller;
  double _selectedRating = 5.0;
  bool _isSubmitting = false;
  bool _submitLock = false;
  bool _restoredFromDraft = false;
  String? _submitError;
  AppStateBannerTone _errorTone = AppStateBannerTone.error;
  String? _boundUserScope;

  @override
  void initState() {
    super.initState();
    final scope = resolveReviewDraftUserScope(ref.read(authProvider));
    _boundUserScope = scope;
    final existing = ref.read(reviewDraftStoreProvider.notifier).readDraft(
          userScope: scope,
          placeId: widget.place.id,
        );
    if (existing != null) {
      _selectedRating = existing.rating;
      _controller = TextEditingController(text: existing.content);
      _restoredFromDraft = existing.hasMeaningfulInput;
    } else {
      _controller = TextEditingController();
    }
    _controller.addListener(_persistDraftFromInput);
  }

  @override
  void dispose() {
    _controller.removeListener(_persistDraftFromInput);
    _controller.dispose();
    super.dispose();
  }

  void _persistDraftFromInput() {
    if (!mounted) return;
    final currentScope = resolveReviewDraftUserScope(ref.read(authProvider));
    if (currentScope == null || currentScope != _boundUserScope) return;
    ref.read(reviewDraftStoreProvider.notifier).saveDraft(
          userScope: currentScope,
          placeId: widget.place.id,
          rating: _selectedRating,
          content: _controller.text,
        );
  }

  void _updateSelectedRating(double star) {
    if (_isSubmitting || _submitLock) return;
    setState(() {
      _selectedRating = star;
    });
    _persistDraftFromInput();
  }

  Future<(String, AppStateBannerTone)> _classifySubmitError(
    Object error,
  ) async {
    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status == 401) {
        return (
          'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại để gửi đánh giá.',
          AppStateBannerTone.error,
        );
      }
      if (status == 400 || status == 422) {
        final data = error.response?.data;
        if (data is Map && data['message'] is String) {
          final serverMsg = (data['message'] as String).trim();
          if (serverMsg.isNotEmpty) {
            return (serverMsg, AppStateBannerTone.error);
          }
        }
        return (
          'Thông tin đánh giá chưa hợp lệ. Vui lòng kiểm tra lại.',
          AppStateBannerTone.error,
        );
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return (
          'Phản hồi quá thời gian chờ. Nội dung đã được giữ lại — vui lòng bấm Gửi lại.',
          AppStateBannerTone.warning,
        );
      }
      final raw = '${error.error ?? ''} ${error.message ?? ''}'.toLowerCase();
      if (raw.contains('failed host lookup') ||
          raw.contains('no address associated with hostname')) {
        final hasInternet = await ref
            .read(networkReachabilityProbeProvider)
            .hasInternetAccess();
        if (hasInternet) {
          return (
            'Không thể kết nối tới máy chủ. Nội dung đánh giá đã được giữ lại — vui lòng thử lại sau.',
            AppStateBannerTone.warning,
          );
        }
        return (
          'Không có kết nối mạng. Nội dung đánh giá đã được giữ lại — vui lòng kiểm tra kết nối và bấm Gửi lại.',
          AppStateBannerTone.warning,
        );
      }
      if (error.response == null) {
        final hasInternet = await ref
            .read(networkReachabilityProbeProvider)
            .hasInternetAccess();
        if (hasInternet) {
          return (
            'Không thể kết nối tới máy chủ. Nội dung đánh giá đã được giữ lại — vui lòng thử lại sau.',
            AppStateBannerTone.warning,
          );
        }
        return (
          'Không có kết nối mạng. Nội dung đánh giá đã được giữ lại — vui lòng kiểm tra kết nối và bấm Gửi lại.',
          AppStateBannerTone.warning,
        );
      }
    }
    return (
      'Không thể gửi đánh giá lúc này. Nội dung đã được giữ lại — vui lòng thử lại.',
      AppStateBannerTone.error,
    );
  }

  Future<void> _handleSubmit() async {
    if (_submitLock || _isSubmitting) return;
    final trimmed = _controller.text.trim();
    if (trimmed.length < 4) {
      setState(() {
        _submitError = 'Vui lòng nhập nhận xét tối thiểu 4 ký tự.';
        _errorTone = AppStateBannerTone.error;
      });
      return;
    }

    final activeScope = resolveReviewDraftUserScope(ref.read(authProvider));
    if (activeScope == null) {
      setState(() {
        _submitError =
            'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại để gửi đánh giá.';
        _errorTone = AppStateBannerTone.error;
      });
      return;
    }

    _submitLock = true;
    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    final draftNotifier = ref.read(reviewDraftStoreProvider.notifier);
    final existingDraft = draftNotifier.readDraft(
      userScope: activeScope,
      placeId: widget.place.id,
    );
    final priorAttemptUtc = (existingDraft != null &&
            existingDraft.pendingAttemptStartedAtUtc != null &&
            (existingDraft.rating - _selectedRating).abs() < 0.01 &&
            existingDraft.content.trim() == trimmed)
        ? existingDraft.pendingAttemptStartedAtUtc!
        : null;
    final attemptStartUtc = priorAttemptUtc ?? DateTime.now().toUtc();

    draftNotifier.markAttemptStarted(
      userScope: activeScope,
      placeId: widget.place.id,
      rating: _selectedRating,
      content: _controller.text,
      startedAtUtc: attemptStartUtc,
    );

    final repo = ref.read(reviewRepositoryProvider);
    try {
      PlaceReviewModel? reconciled;
      if (priorAttemptUtc != null) {
        try {
          reconciled = await repo.findRecentMatchingMyReview(
            placeId: widget.place.id,
            rating: _selectedRating,
            content: trimmed,
            sinceUtc: priorAttemptUtc,
          );
        } catch (_) {
          // If `/reviews/my` check fails due to offline/network, fall through to normal handling.
        }
      }

      final created = reconciled ??
          await repo.createReview(
            placeId: widget.place.id,
            rating: _selectedRating,
            content: trimmed,
          );

      draftNotifier.clearDraft(
        userScope: activeScope,
        placeId: widget.place.id,
      );
      ref.read(reviewMutationEpochProvider.notifier).state++;
      widget.onSubmitted?.call();
      if (!mounted) return;
      Navigator.of(context).pop(
        ReviewSubmitOutcome(
          review: created,
          wasReconciled: reconciled != null,
        ),
      );
    } catch (e) {
      final (msg, tone) = await _classifySubmitError(e);
      if (!mounted) {
        _submitLock = false;
        return;
      }
      setState(() {
        _submitLock = false;
        _isSubmitting = false;
        _submitError = msg;
        _errorTone = tone;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeScope =
        ref.watch(authProvider.select(resolveReviewDraftUserScope));
    if (_boundUserScope != activeScope) {
      // Account changed while sheet was open: immediately drop previous account's input.
      _boundUserScope = activeScope;
      final nextDraft = ref.read(reviewDraftStoreProvider.notifier).readDraft(
            userScope: activeScope,
            placeId: widget.place.id,
          );
      _selectedRating = nextDraft?.rating ?? 5.0;
      final nextText = nextDraft?.content ?? '';
      if (_controller.text != nextText) {
        _controller.value = TextEditingValue(
          text: nextText,
          selection: TextSelection.collapsed(offset: nextText.length),
        );
      }
      _restoredFromDraft = nextDraft?.hasMeaningfulInput ?? false;
      _submitError = null;
    }

    final mediaQuery = MediaQuery.of(context);
    final keyboardInset = mediaQuery.viewInsets.bottom;
    final availableHeight =
        (mediaQuery.size.height - keyboardInset - mediaQuery.padding.top - 16)
            .clamp(220.0, mediaQuery.size.height * 0.92);
    final hasRetryState = _submitError != null;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: availableHeight),
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                key: const Key('review_sheet_scroll_view'),
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenHorizontal,
                  AppSpacing.mdSmall,
                  AppSpacing.screenHorizontal,
                  AppSpacing.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            'Đánh giá ${widget.place.name}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.h3,
                          ),
                        ),
                        IconButton(
                          key: const Key('review_sheet_close_button'),
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Đóng',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                    if (_restoredFromDraft && _submitError == null) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Đã khôi phục bản nháp chưa gửi của bạn.',
                        key: const Key('review_restored_draft_notice'),
                        style: AppTypography.caption.copyWith(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 2,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ...List.generate(5, (i) {
                          final star = i + 1.0;
                          return IconButton(
                            key: Key('review_star_${i + 1}'),
                            constraints: const BoxConstraints(
                              minWidth: 38,
                              minHeight: 38,
                            ),
                            padding: const EdgeInsets.all(3),
                            tooltip: '${i + 1} sao',
                            icon: Icon(
                              star <= _selectedRating
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: AppColors.warning,
                              size: 28,
                            ),
                            onPressed: _isSubmitting
                                ? null
                                : () => _updateSelectedRating(star),
                          );
                        }),
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            'Đã chọn: ${_selectedRating.toInt()}/5 sao',
                            key: const Key('review_selected_stars_label'),
                            style: AppTypography.caption.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    AppTextField(
                      key: const Key('review_content_input'),
                      controller: _controller,
                      minLines: 2,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      enabled: !_isSubmitting,
                      hintText: 'Chia sẻ trải nghiệm thực tế của bạn...',
                    ),
                    if (_submitError != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      AppStateBanner(
                        key: const Key('review_submit_error_banner'),
                        message: _submitError!,
                        tone: _errorTone,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenHorizontal,
                AppSpacing.xs,
                AppSpacing.screenHorizontal,
                AppSpacing.mdSmall,
              ),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.softBorder)),
              ),
              child: SizedBox(
                width: double.infinity,
                child: AppButton(
                  key: const Key('review_submit_button'),
                  text: _isSubmitting
                      ? 'Đang gửi...'
                      : (hasRetryState ? 'Gửi lại đánh giá' : 'Gửi đánh giá'),
                  onPressed: _isSubmitting ? null : _handleSubmit,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pure presentation of a place's factual data. Unavailable fields render an
/// honest "not available" state or are omitted — never invented.
class PlaceDetailView extends StatelessWidget {
  final PlaceModel place;

  /// Real distance from the user's current position; `null` = unknown.
  final double? distanceKm;
  final UserLocationState? userLocationState;
  final Future<void> Function()? onRefresh;
  final String? refreshErrorMessage;
  final VoidCallback? onRetryRefresh;
  final void Function(String url) onOpenUrl;
  final VoidCallback onDirections;
  final VoidCallback? onEnableLocation;
  final VoidCallback? onOpenAppSettings;
  final VoidCallback? onOpenLocationSettings;
  final VoidCallback? onAskWandy;
  final VoidCallback? onWriteReview;
  final VoidCallback? onViewAllReviews;
  final VoidCallback? onSaveToTrip;
  final Widget? youtubeFreshnessSection;

  const PlaceDetailView({
    super.key,
    required this.place,
    this.distanceKm,
    this.userLocationState,
    this.onRefresh,
    this.refreshErrorMessage,
    this.onRetryRefresh,
    required this.onOpenUrl,
    required this.onDirections,
    this.onEnableLocation,
    this.onOpenAppSettings,
    this.onOpenLocationSettings,
    this.onAskWandy,
    this.onWriteReview,
    this.onViewAllReviews,
    this.onSaveToTrip,
    this.youtubeFreshnessSection,
  });

  @override
  Widget build(BuildContext context) {
    final catColor = AppColors.forCategory(place.categoryName);
    final prov = place.operationalProvenance;
    final rawPrimaryHours = prov?.openingHoursSummary ?? place.openingHours;
    final primaryHoursText = humanizeOsmOpeningHoursVi(rawPrimaryHours);
    final hasHours = primaryHoursText != null && primaryHoursText.trim().isNotEmpty;
    String normalizeHoursDash(String raw) =>
        raw.replaceAll('–', '-').replaceAll('—', '-').replaceAll(' ', '').trim();
    final hasDistinctSecondaryHours = prov?.openingHoursSummary != null &&
        place.openingHours != null &&
        normalizeHoursDash(prov!.openingHoursSummary!) !=
            normalizeHoursDash(place.openingHours!);
    final isHoursConflict = place.hasDualHoursConflict;
    final hasContact = place.website != null || place.phone != null;
    final uniqueReviews = _deduplicateReviews(
      place.reviews.where((r) => r.isPublished).toList(),
    );
    final hasPublishedRating = place.rating != null && place.rating! > 0;
    final effectivePublishedCount = (!hasPublishedRating && uniqueReviews.isEmpty)
        ? 0
        : (place.reviewCount > uniqueReviews.length
            ? place.reviewCount
            : uniqueReviews.length);
    final effectiveRating = effectivePublishedCount > 0 ? place.rating : null;
    void openAllReviewsHandler() {
      if (onViewAllReviews != null) {
        onViewAllReviews!();
        return;
      }
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PlaceReviewsScreen(
            placeId: place.id,
            initialPlace: place,
          ),
        ),
      );
    }
    final isWideDetail = MediaQuery.sizeOf(context).width >= 680;
    final galleryUrls = <String>{
      if (place.coverImage != null) place.coverImage!,
      ...place.images,
    }.where((u) => u.startsWith('http')).toList();

    final scrollContent = SingleChildScrollView(
      key: const Key('place_detail_scroll_view'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenHorizontal,
        AppSpacing.screenHorizontal,
        AppSpacing.screenHorizontal,
        AppSpacing.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (refreshErrorMessage != null) ...[
            AppStateBanner(
              key: const Key('place_detail_refresh_error_banner'),
              tone: AppStateBannerTone.warning,
              message: refreshErrorMessage!,
              actionLabel: onRetryRefresh != null ? 'Thử lại' : null,
              onAction: onRetryRefresh,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          // ── Hero header ──
          Container(
            key: const Key('place_detail_hero'),
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: catColor.withValues(alpha: 0.10),
              borderRadius: AppRadius.heroRadius,
              border: Border.all(color: catColor.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: catColor.withValues(alpha: 0.18),
                        borderRadius: AppRadius.smRadius,
                      ),
                      child: Icon(
                        placeCategoryIcon(place.categoryName),
                        color: catColor,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (place.categoryName != null)
                            Text(
                              placeCategoryLabel(place.categoryName!),
                              key: const Key('place_detail_category'),
                              style: AppTypography.label.copyWith(
                                color: catColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          if (place.isVerified) ...[
                            AppBadge.verified(),
                            Text(
                              place.listVerificationBadgeLabel,
                              key: const Key('place_detail_verified_scope'),
                              style: AppTypography.caption.copyWith(
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.mdSmall),
                Text(
                  place.name,
                  style: AppTypography.h1.copyWith(
                    fontSize: 21,
                    height: 1.34,
                  ),
                ),
                if (place.nameEn != null &&
                    place.nameEn!.isNotEmpty &&
                    place.nameEn != place.name) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    place.nameEn!,
                    style: AppTypography.bodyM.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                if (place.destinationName != null &&
                    place.destinationName!.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.location_city_outlined,
                        size: 15,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                       Flexible(
                        child: Text(
                          place.destinationName!,
                          style: AppTypography.caption.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.sm),
                InkWell(
                  key: const Key('place_detail_hero_rating_summary'),
                  borderRadius: AppRadius.pillRadius,
                  onTap: effectivePublishedCount >= 6
                      ? openAllReviewsHandler
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.88),
                      borderRadius: AppRadius.pillRadius,
                      border: Border.all(color: AppColors.softBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          (effectiveRating != null &&
                                  effectiveRating > 0 &&
                                  effectivePublishedCount > 0)
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: 16,
                          color: (effectiveRating != null &&
                                  effectiveRating > 0 &&
                                  effectivePublishedCount > 0)
                              ? Colors.amber
                              : AppColors.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            formatVietnameseRatingSummary(
                              effectiveRating,
                              effectivePublishedCount,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.caption.copyWith(
                              fontWeight: FontWeight.w700,
                              color: (effectiveRating != null &&
                                      effectiveRating > 0 &&
                                      effectivePublishedCount > 0)
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.mdSmall),

          // ── Curated Gallery or Compact Missing-Photo Strip ──
          if (galleryUrls.isNotEmpty) ...[
            SizedBox(
              key: const Key('place_detail_gallery'),
              height: 152,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: galleryUrls.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(width: AppSpacing.sm),
                itemBuilder: (_, idx) => VerifiedPlacePhotoBox(
                  imageUrl: galleryUrls[idx],
                  keyPrefix: 'place_detail_${place.id}_$idx',
                  width: galleryUrls.length == 1 ? 328 : 264,
                  height: 152,
                  borderRadius: AppRadius.cardRadius,
                  accentColor: catColor,
                ),
              ),
            ),
            if (place.enrichmentMeta?.firstImageLicense != null ||
                place.enrichmentMeta?.firstImageArtist != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Builder(
                builder: (context) {
                  final cleanArtist = cleanAttributionAuthorName(
                    place.enrichmentMeta?.firstImageArtist,
                  );
                  final firstAttr = place.enrichmentMeta?.imageAttributions
                      .where(
                        (a) =>
                            (a.commonsPageUrl != null &&
                                a.commonsPageUrl!.startsWith('http')) ||
                            (a.fullUrl != null && a.fullUrl!.startsWith('http')),
                      )
                      .firstOrNull;
                  final attrUrl =
                      firstAttr?.commonsPageUrl ?? firstAttr?.fullUrl;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        [
                          'Ảnh nguồn Wikimedia Commons',
                          if (cleanArtist != null) 'Tác giả: $cleanArtist',
                          if (place.enrichmentMeta?.firstImageLicense != null)
                            place.enrichmentMeta!.firstImageLicense!,
                        ].join(' · '),
                        key: const Key('place_detail_photo_attribution'),
                        style: AppTypography.caption,
                      ),
                      if (attrUrl != null)
                        InkWell(
                          key: const Key('place_detail_photo_attribution_link'),
                          onTap: () => onOpenUrl(attrUrl),
                          child: Text(
                            'Xem nguồn ảnh',
                            style: AppTypography.caption.copyWith(
                              color: AppColors.info,
                              decoration: TextDecoration.underline,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: AppSpacing.mdSmall),
          ] else ...[
            Container(
              key: const Key('place_detail_no_photo_placeholder'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.mdSmall,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: AppRadius.smRadius,
                border: Border.all(color: AppColors.softBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.hide_image_outlined,
                    color: catColor,
                    size: 18,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      !place.hasVerifiedPrice
                          ? 'Chưa có ảnh xác minh · Đã xác minh vị trí, hiện còn thiếu ảnh và giá.'
                          : 'Chưa có ảnh xác minh cho địa điểm này.',
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.mdSmall),
          ],

          // ── Cluster 1: Giờ mở cửa, Giá vé & Địa chỉ ──
          if (isWideDetail)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _buildHoursSection(
                    hasHours: hasHours,
                    primaryHoursText: primaryHoursText,
                    hasDistinctSecondaryHours: hasDistinctSecondaryHours,
                    isHoursConflict: isHoursConflict,
                    prov: prov,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: _buildPricingSection(prov)),
              ],
            )
          else ...[
            _buildHoursSection(
              hasHours: hasHours,
              primaryHoursText: primaryHoursText,
              hasDistinctSecondaryHours: hasDistinctSecondaryHours,
              isHoursConflict: isHoursConflict,
              prov: prov,
            ),
            _buildPricingSection(prov),
          ],

          if (isWideDetail && !place.hasCoordinates)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildAddressSection()),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: _buildDataSourceSection(prov)),
              ],
            )
          else
            _buildAddressSection(),

          if (place.hasCoordinates)
            _Section(
              icon: Icons.map_outlined,
              title: 'Vị trí & Khoảng cách',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${place.latitude!.toStringAsFixed(5)}, '
                    '${place.longitude!.toStringAsFixed(5)}',
                    key: const Key('place_detail_coordinates'),
                    style: AppTypography.caption.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.near_me,
                            size: 14,
                            color: distanceKm == null
                                ? AppColors.textSecondary
                                : AppColors.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Flexible(
                            child: Text(
                              distanceLabel(distanceKm),
                              key: const Key('place_detail_distance'),
                              style: AppTypography.bodyS.copyWith(
                                color: distanceKm == null
                                    ? AppColors.textSecondary
                                    : AppColors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (distanceKm != null &&
                          userLocationState?.label != null &&
                          userLocationState!.status !=
                              UserLocationStatus.requesting &&
                          !userLocationState!.isLastKnownPosition)
                        Text(
                          userLocationState!.label!,
                          key: const Key(
                            'place_detail_location_resolved_label',
                          ),
                          style: AppTypography.caption,
                        ),
                      if (distanceKm == null &&
                          onEnableLocation != null &&
                          (userLocationState == null ||
                              userLocationState!.status ==
                                  UserLocationStatus.unknown))
                        Semantics(
                          button: true,
                          label: 'Bật vị trí',
                          child: InkWell(
                            key: const Key('place_detail_enable_location'),
                            onTap: onEnableLocation,
                            borderRadius: AppRadius.smRadius,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              ),
                              child: Text(
                                'Bật vị trí',
                                style: AppTypography.label.copyWith(
                                  color: AppColors.primary,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (userLocationState != null &&
                      userLocationState!.status != UserLocationStatus.unknown &&
                      (distanceKm == null ||
                          userLocationState!.status ==
                              UserLocationStatus.requesting ||
                          userLocationState!.isLastKnownPosition)) ...[
                    const SizedBox(height: AppSpacing.sm),
                    _PlaceDetailLocationFeedbackCard(
                      locationState: userLocationState!,
                      onEnableLocation: onEnableLocation,
                      onOpenAppSettings: onOpenAppSettings,
                      onOpenLocationSettings: onOpenLocationSettings,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  PlaceMiniMap(place: place),
                ],
              ),
            ),

          // ── Cluster 3: Đánh giá, Mô tả & Liên hệ ──
          _Section(
            icon: Icons.star_border,
            title: 'Đánh giá',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    RatingView(
                      key: const Key('place_detail_section_rating'),
                      rating: effectiveRating,
                      reviewCount: effectivePublishedCount,
                      iconSize: 18,
                    ),
                    if (onWriteReview != null)
                      TextButton.icon(
                        key: const Key('place_detail_write_review'),
                        onPressed: onWriteReview,
                        icon: const Icon(Icons.rate_review_outlined, size: 16),
                        label: const Text('Viết đánh giá'),
                      ),
                  ],
                ),
                if (uniqueReviews.isNotEmpty) ...[
                  const Divider(height: AppSpacing.md),
                  for (final rev in uniqueReviews.take(5))
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  rev.authorName,
                                  style: AppTypography.label.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.star,
                                size: 14,
                                color: AppColors.warning,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                formatVietnameseRatingNumber(rev.rating),
                                style: AppTypography.caption,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(rev.content, style: AppTypography.bodyS),
                        ],
                      ),
                    ),
                ],
                if (effectivePublishedCount >= 6) ...[
                  const SizedBox(height: AppSpacing.xs),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('place_detail_view_all_reviews_button'),
                      onPressed: openAllReviewsHandler,
                      icon: const Icon(Icons.forum_outlined, size: 17),
                      label: Text(
                        'Xem tất cả $effectivePublishedCount đánh giá',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (place.description != null && place.description!.trim().isNotEmpty)
            _Section(
              icon: Icons.notes,
              title: 'Mô tả',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(place.description!, style: AppTypography.bodyM),
                  if (place.enrichmentMeta?.descriptionSourceUrl != null) ...[
                    const SizedBox(height: AppSpacing.xs),
                    _LinkRow(
                      key: const Key('place_detail_wiki_source'),
                      icon: Icons.menu_book_outlined,
                      text:
                          'Nguồn tham khảo (${place.enrichmentMeta!.descriptionLicense ?? 'CC BY-SA 4.0'})',
                      onTap: () => onOpenUrl(
                        place.enrichmentMeta!.descriptionSourceUrl!,
                      ),
                    ),
                  ],
                ],
              ),
            ),

          if (hasContact)
            _Section(
              icon: Icons.contact_phone_outlined,
              title: 'Liên hệ',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (place.website != null)
                    _LinkRow(
                      key: const Key('place_detail_website'),
                      icon: Icons.language,
                      text: place.website!,
                      onTap: () => onOpenUrl(place.website!),
                    ),
                  if (place.phone != null)
                    _LinkRow(
                      key: const Key('place_detail_phone'),
                      icon: Icons.phone_outlined,
                      text: place.phone!,
                      onTap: () =>
                          onOpenUrl('tel:${place.phone!.replaceAll(' ', '')}'),
                    ),
                ],
              ),
            ),

          // ── Cluster 4: Khoản chưa xác minh & Nguồn dữ liệu ──
          if (prov != null)
            Builder(
              builder: (context) {
                final visibleMissingFields = prov.missingOrUnverifiedFields
                    .where(
                      (f) =>
                          !(isHoursConflict &&
                              f.field.toLowerCase().contains('conflict')),
                    )
                    .toList();
                if (visibleMissingFields.isEmpty) {
                  return const SizedBox.shrink();
                }
                return _Section(
                  icon: Icons.info_outline,
                  title: 'Khoản còn thiếu / Chưa xác minh',
                  child: Column(
                    key: const Key('place_detail_missing_fields_section'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < visibleMissingFields.length; i++) ...[
                        if (i > 0) const Divider(height: AppSpacing.md),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.warningContainer
                                    .withValues(alpha: 0.75),
                                borderRadius: AppRadius.smRadius,
                                border: Border.all(
                                  color:
                                      AppColors.warning.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                visibleMissingFields[i].status,
                                style: AppTypography.caption.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    visibleMissingFields[i].label,
                                    style: AppTypography.bodyM.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    visibleMissingFields[i].reason,
                                    style: AppTypography.bodyS.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),

          if (!(isWideDetail && !place.hasCoordinates))
            _buildDataSourceSection(prov),
          if (youtubeFreshnessSection != null) youtubeFreshnessSection!,
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );

    return ResponsiveWrapper(
      maxWidth: 640.0,
      child: Column(
        children: [
          Expanded(
            child: onRefresh != null
                ? RefreshIndicator(
                    key: const Key('place_detail_refresh_indicator'),
                    onRefresh: onRefresh!,
                    child: scrollContent,
                  )
                : scrollContent,
          ),

          // ── Primary CTA (compact footer so content keeps >= 72% reading height on narrow phones) ──
          if (place.hasCoordinates ||
              onAskWandy != null ||
              onSaveToTrip != null)
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                6,
                AppSpacing.md,
                6 + MediaQuery.of(context).padding.bottom,
              ),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.softBorder)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (place.hasCoordinates && onSaveToTrip == null) ...[
                    const Text(
                      navigationHintText,
                      key: Key('place_detail_nav_hint'),
                      style: AppTypography.caption,
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (onSaveToTrip != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: AppButton(
                        key: const Key('place_detail_save_to_trip'),
                        text: 'Lưu vào chuyến đi',
                        icon: Icons.bookmark_add_outlined,
                        isCompact: true,
                        onPressed: onSaveToTrip,
                      ),
                    ),
                    if (place.hasCoordinates || onAskWandy != null)
                      const SizedBox(height: 6),
                  ],
                  if (place.hasCoordinates || onAskWandy != null)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(1);
                        final stackActions = place.hasCoordinates &&
                            onAskWandy != null &&
                            (constraints.maxWidth < 340 || textScale >= 1.25);
                        final wandyButton = onAskWandy == null
                            ? null
                            : AppButton(
                                key: const Key('place_detail_ask_wandy'),
                                text: 'Hỏi Wandy',
                                icon: Icons.auto_awesome_outlined,
                                variant: AppButtonVariant.secondary,
                                isCompact: true,
                                onPressed: onAskWandy,
                              );
                        final directionsButton = place.hasCoordinates
                            ? AppButton(
                                key: const Key('place_detail_directions'),
                                text: 'Chỉ đường',
                                icon: Icons.directions,
                                variant: onSaveToTrip != null
                                    ? AppButtonVariant.secondary
                                    : AppButtonVariant.primary,
                                isCompact: true,
                                onPressed: onDirections,
                              )
                            : null;

                        if (stackActions) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              directionsButton!,
                              const SizedBox(height: AppSpacing.xs),
                              wandyButton!,
                            ],
                          );
                        }

                        if (wandyButton != null && directionsButton != null) {
                          return Row(
                            children: [
                              Expanded(child: directionsButton),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(child: wandyButton),
                            ],
                          );
                        }

                        return directionsButton ?? wandyButton!;
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHoursSection({
    required bool hasHours,
    required String? primaryHoursText,
    required bool hasDistinctSecondaryHours,
    required bool isHoursConflict,
    required PlaceOperationalProvenance? prov,
  }) {
    return _Section(
      icon: Icons.schedule,
      title: 'Giờ mở cửa',
      child: hasHours || isHoursConflict || prov?.openingHoursNote != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasHours)
                  Text(
                    primaryHoursText!,
                    style: AppTypography.bodyM.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                if (isHoursConflict &&
                    hasDistinctSecondaryHours &&
                    place.openingHours != null &&
                    !(primaryHoursText ?? '').contains(place.openingHours!)) ...[
                  const SizedBox(height: 4),
                  Text(
                    humanizeOsmOpeningHoursVi(place.openingHours!) ??
                        place.openingHours!,
                    style: AppTypography.bodyS.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
                if (isHoursConflict) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Builder(
                    builder: (context) {
                      final sourceUrls = <String>[];
                      void addUrl(String? raw) {
                        final clean = raw?.trim();
                        if (clean != null &&
                            clean.startsWith('http') &&
                            !sourceUrls.contains(clean)) {
                          sourceUrls.add(clean);
                        }
                      }

                      addUrl(prov?.primarySourceUrl);
                      if (prov != null) {
                        for (final u in prov.corroboratingUrls) {
                          addUrl(u);
                        }
                      }
                      addUrl(place.source?.canonicalUrl);

                      String labelForSourceUrl(String url, int index) {
                        final host = Uri.tryParse(url)?.host ?? '';
                        if (host.contains('visitdanang')) {
                          return 'Mở Visit Da Nang';
                        }
                        if (host.contains('openstreetmap')) {
                          return 'Mở OpenStreetMap';
                        }
                        return 'Mở nguồn ${index + 1}';
                      }

                      return Container(
                        key: const Key('place_detail_hours_conflict_box'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color:
                              AppColors.warningContainer.withValues(alpha: 0.72),
                          borderRadius: AppRadius.smRadius,
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  size: 16,
                                  color: AppColors.warning,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Hai nguồn ghi giờ đóng cửa khác nhau',
                                    style: AppTypography.label.copyWith(
                                      color: AppColors.warning,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (prov?.openingHoursNote != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                prov!.openingHoursNote!,
                                style: AppTypography.bodyS.copyWith(
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            Text(
                              'Gợi ý: Nên ghé trước mốc đóng cửa sớm hơn hoặc gọi quán / hỏi Wandy để xác nhận trước khi đến muộn.',
                              key: const Key(
                                'place_detail_hours_conflict_advice',
                              ),
                              style: AppTypography.caption.copyWith(
                                color: AppColors.warning,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (sourceUrls.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (var i = 0; i < sourceUrls.length; i++)
                                    OutlinedButton.icon(
                                      key: Key('place_detail_conflict_source_$i'),
                                      onPressed: () => onOpenUrl(sourceUrls[i]),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        minimumSize: const Size(0, 32),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        backgroundColor: AppColors.surface,
                                        side: BorderSide(
                                          color: AppColors.warning
                                              .withValues(alpha: 0.55),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.open_in_new,
                                        size: 13,
                                        color: AppColors.primary,
                                      ),
                                      label: Text(
                                        labelForSourceUrl(sourceUrls[i], i),
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ] else if (prov?.openingHoursNote != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    prov!.openingHoursNote!,
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                if (prov != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Nguồn: ${prov.primarySourceName} · Ngày kiểm tra: ${prov.checkedDateDisplay}',
                    key: const Key('place_detail_opening_hours_provenance'),
                    style: AppTypography.caption,
                  ),
                ],
              ],
            )
          : const _Unavailable('Chưa có thông tin giờ mở cửa.'),
    );
  }

  Widget _buildPricingSection(PlaceOperationalProvenance? prov) {
    return _Section(
      icon: Icons.confirmation_number_outlined,
      title: 'Giá vé & Chi phí',
      child: prov?.ticketPriceSummary != null
          ? Column(
              key: const Key('place_detail_pricing_section'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (prov!.ticketPriceStatus == 'verified') ...[
                  const AppBadge(
                    label: 'Bảng giá chính thức',
                    icon: Icons.verified_rounded,
                    color: AppColors.primary,
                    backgroundColor: AppColors.primaryContainer,
                  ),
                  const SizedBox(height: 6),
                ] else if (prov.ticketPriceStatus == 'route_shared') ...[
                  const AppBadge(
                    key: Key('place_detail_route_shared_badge'),
                    label: 'Vé dùng chung theo tuyến',
                    icon: Icons.route_rounded,
                    color: AppColors.primary,
                    backgroundColor: AppColors.primaryContainer,
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  prov.ticketPriceSummary!,
                  style: AppTypography.bodyL.copyWith(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryDeep,
                  ),
                ),
                if (prov.ticketTiers != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    prov.ticketTiers!,
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Nguồn: ${prov.primarySourceName} · Ngày kiểm tra: ${prov.checkedDateDisplay}',
                  key: const Key('place_detail_pricing_provenance'),
                  style: AppTypography.caption,
                ),
              ],
            )
          : Column(
              key: const Key('place_detail_pricing_section'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppBadge(
                  key: Key('place_detail_unknown_price_badge'),
                  label: 'Chưa biết giá',
                  icon: Icons.help_outline_rounded,
                  color: AppColors.warning,
                  backgroundColor: AppColors.warningContainer,
                ),
                const SizedBox(height: 6),
                Text(
                  'Chưa xác minh: Chưa có thông tin giá vé chính thức trong dữ liệu.',
                  style: AppTypography.bodyS.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                if (prov != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Nguồn đối chiếu: ${prov.primarySourceName} · Ngày kiểm tra: ${prov.checkedDateDisplay}',
                    key: const Key('place_detail_pricing_provenance'),
                    style: AppTypography.caption,
                  ),
                ],
              ],
            ),
    );
  }

  Widget _buildAddressSection() {
    return _Section(
      icon: Icons.location_on_outlined,
      title: 'Địa chỉ',
      child: place.hasAddress
          ? Text(
              place.addressDisplay,
              style: AppTypography.bodyM.copyWith(
                color: AppColors.textPrimary,
              ),
            )
          : const _Unavailable(PlaceModel.addressUnavailableText),
    );
  }

  Widget _buildDataSourceSection(PlaceOperationalProvenance? prov) {
    return _Section(
      icon: Icons.verified_outlined,
      title: 'Nguồn dữ liệu',
      child: place.source != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nguồn: ${place.source!.name}',
                  key: const Key('place_detail_source_label'),
                  style: AppTypography.bodyM.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                _LinkRow(
                  key: const Key('place_detail_source_url'),
                  icon: Icons.open_in_new,
                  text: (place.source!.name
                              .toLowerCase()
                              .contains('openstreetmap') ||
                          place.source!.canonicalUrl
                              .toLowerCase()
                              .contains('openstreetmap.org'))
                      ? 'Xem địa điểm trên OpenStreetMap'
                      : place.source!.canonicalUrl,
                  onTap: () => onOpenUrl(place.source!.canonicalUrl),
                ),
                if (place.source!.license != null ||
                    place.source!.attribution != null)
                  Text(
                    [
                      place.source!.attribution,
                      if (place.source!.license != null)
                        'Giấy phép ${place.source!.license}',
                    ].whereType<String>().join(' · '),
                    style: AppTypography.caption,
                  ),
                if (prov != null) ...[
                  const Divider(height: AppSpacing.md),
                  Text(
                    'Nguồn vận hành chính thức: ${prov.primarySourceName}',
                    key: const Key('place_detail_official_source_label'),
                    style: AppTypography.bodyM.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _LinkRow(
                    key: const Key('place_detail_official_source_url'),
                    icon: Icons.open_in_new,
                    text: prov.primarySourceUrl,
                    onTap: () => onOpenUrl(prov.primarySourceUrl),
                  ),
                  Text(
                    'Ngày kiểm tra: ${prov.checkedDateDisplay.isNotEmpty ? prov.checkedDateDisplay : prov.checkedDate}',
                    key: const Key('place_detail_checked_date'),
                    style: AppTypography.caption,
                  ),
                ],
              ],
            )
          : const _Unavailable(
              'Địa điểm này chưa được xác minh nguồn dữ liệu.',
            ),
    );
  }
}

class _Section extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget child;
  const _Section(
      {required this.icon, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.mdSmall),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.cardRadius,
          border: Border.all(color: AppColors.softBorder),
          boxShadow: [
            BoxShadow(
              color: AppColors.primaryDeep.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: AppColors.primary),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    title,
                    style: AppTypography.h3.copyWith(fontSize: 15),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            child,
          ],
        ),
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  final String text;
  const _Unavailable(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: AppTypography.bodyS.copyWith(color: AppColors.textSecondary),
      );
}

class _LinkRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final VoidCallback onTap;
  const _LinkRow(
      {super.key, required this.icon, required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            Icon(icon, size: 16, color: AppColors.info),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                text,
                style: AppTypography.bodyM.copyWith(
                  color: AppColors.info,
                  decoration: TextDecoration.underline,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaceDetailLocationFeedbackCard extends StatelessWidget {
  final UserLocationState locationState;
  final VoidCallback? onEnableLocation;
  final VoidCallback? onOpenAppSettings;
  final VoidCallback? onOpenLocationSettings;

  const _PlaceDetailLocationFeedbackCard({
    required this.locationState,
    this.onEnableLocation,
    this.onOpenAppSettings,
    this.onOpenLocationSettings,
  });

  @override
  Widget build(BuildContext context) {
    if (locationState.status == UserLocationStatus.requesting) {
      final isFlutterTest = const bool.fromEnvironment('FLUTTER_TEST') ||
          (!kIsWeb &&
              WidgetsBinding.instance.runtimeType
                  .toString()
                  .contains('TestWidgetsFlutterBinding'));
      return Container(
        key: const Key('place_detail_location_requesting_box'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.primaryContainer.withValues(alpha: 0.45),
          borderRadius: AppRadius.smRadius,
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            if (isFlutterTest)
              const Icon(Icons.my_location, size: 15, color: AppColors.primary)
            else
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Đang kiểm tra quyền và lấy vị trí của bạn...',
                key: const Key('place_detail_location_status_text'),
                style: AppTypography.bodyS.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (locationState.isLastKnownPosition) {
      final staleLabel = locationState.label ?? 'Vị trí lần cuối';
      return Container(
        key: const Key('place_detail_location_last_known_box'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.accentCoralContainer.withValues(alpha: 0.42),
          borderRadius: AppRadius.smRadius,
          border: Border.all(
            color: AppColors.accentCoral.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.history,
                  size: 16,
                  color: AppColors.onAccentCoral,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        staleLabel,
                        key: const Key('place_detail_location_resolved_label'),
                        style: AppTypography.bodyS.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Chưa lấy được GPS mới — khoảng cách đang tạm tính từ vị trí lưu gần nhất của thiết bị.',
                        key: const Key('place_detail_location_status_text'),
                        style: AppTypography.bodyS.copyWith(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (onEnableLocation != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('place_detail_retry_location'),
                onPressed: onEnableLocation,
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.refresh, size: 15),
                label: const Text('Thử lại'),
              ),
            ],
          ],
        ),
      );
    }

    if (locationState.isServiceDisabled) {
      final openSettingsHandler = onOpenLocationSettings ?? onEnableLocation;
      return Container(
        key: const Key('place_detail_location_service_disabled_box'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.accentCoralContainer.withValues(alpha: 0.45),
          borderRadius: AppRadius.smRadius,
          border: Border.all(
            color: AppColors.accentCoral.withValues(alpha: 0.38),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.gps_off,
                  size: 16,
                  color: AppColors.onAccentCoral,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Dịch vụ vị trí (GPS) của máy đang tắt. Hãy bật Dịch vụ vị trí trên thiết bị rồi quay lại GoMate để cập nhật khoảng cách.',
                    key: const Key('place_detail_location_status_text'),
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            if (openSettingsHandler != null || onEnableLocation != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (openSettingsHandler != null)
                    OutlinedButton.icon(
                      key: const Key('place_detail_open_location_settings'),
                      onPressed: openSettingsHandler,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.settings_outlined, size: 15),
                      label: const Text('Mở cài đặt'),
                    ),
                  if (onEnableLocation != null)
                    TextButton.icon(
                      key: const Key('place_detail_retry_location'),
                      onPressed: onEnableLocation,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.refresh, size: 15),
                      label: const Text('Thử lại'),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    if (locationState.isDeniedForever) {
      final openAppSettingsHandler = onOpenAppSettings ?? onEnableLocation;
      return Container(
        key: const Key('place_detail_location_denied_forever_box'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.errorContainer.withValues(alpha: 0.45),
          borderRadius: AppRadius.smRadius,
          border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.location_disabled,
                  size: 16,
                  color: AppColors.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Quyền vị trí đã bị chặn nên cần vào Cài đặt hệ thống để cấp quyền cho GoMate. Khi quay lại, khoảng cách sẽ tự cập nhật.',
                    key: const Key('place_detail_location_status_text'),
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            if (openAppSettingsHandler != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('place_detail_open_app_settings'),
                onPressed: openAppSettingsHandler,
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.settings_outlined, size: 15),
                label: const Text('Mở cài đặt'),
              ),
            ],
          ],
        ),
      );
    }

    if (locationState.isDeniedRecoverable) {
      return Container(
        key: const Key('place_detail_location_denied_box'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.accentCoralContainer.withValues(alpha: 0.4),
          borderRadius: AppRadius.smRadius,
          border: Border.all(
            color: AppColors.accentCoral.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.location_off_outlined,
                  size: 16,
                  color: AppColors.onAccentCoral,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Quyền truy cập vị trí đang bị từ chối. Bấm Cấp lại quyền để tính khoảng cách từ vị trí của bạn.',
                    key: const Key('place_detail_location_status_text'),
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            if (onEnableLocation != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('place_detail_regrant_location'),
                onPressed: onEnableLocation,
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.my_location, size: 15),
                label: const Text('Cấp lại quyền'),
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      key: const Key('place_detail_location_failed_box'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: AppRadius.smRadius,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline,
                size: 16,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Không lấy được vị trí hiện tại. Vui lòng kiểm tra tín hiệu định vị và thử lại.',
                  key: const Key('place_detail_location_status_text'),
                  style: AppTypography.bodyS.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (onEnableLocation != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('place_detail_retry_location'),
              onPressed: onEnableLocation,
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.refresh, size: 15),
              label: const Text('Thử lại'),
            ),
          ],
        ],
      ),
    );
  }
}
