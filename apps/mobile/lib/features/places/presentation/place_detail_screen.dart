import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/rating_view.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../ai_chat/providers/chat_provider.dart';
import '../../auth/providers/auth_provider.dart';
import '../../location/domain/geo_distance.dart';
import '../../location/providers/user_location_provider.dart';
import '../../map/data/place_model.dart';
import '../../map/providers/map_provider.dart';
import '../data/navigation_service.dart';
import '../data/review_repository.dart';
import '../providers/place_detail_provider.dart';
import 'widgets/directions_action_sheet.dart';
import 'widgets/place_mini_map.dart';
import 'widgets/save_place_to_trip_sheet.dart';
import 'widgets/youtube_freshness_section.dart';

/// Vietnamese label for a stored category key.
String placeCategoryLabel(String category) {
  switch (category.toLowerCase()) {
    case 'attraction':
      return 'Tham quan';
    case 'restaurant':
      return 'Nhà hàng';
    case 'hotel':
      return 'Khách sạn';
    case 'temple':
    case 'pagoda':
      return 'Đền/Chùa';
    case 'beach':
      return 'Biển';
    case 'museum':
      return 'Bảo tàng';
    case 'park':
      return 'Công viên';
    case 'market':
      return 'Chợ';
    case 'cafe':
      return 'Cà phê';
    case 'entertainment':
      return 'Giải trí';
    case 'nightlife':
    case 'nightlife_entertainment':
      return 'Giải trí về đêm';
    case 'culture':
      return 'Văn hóa';
    case 'nature':
      return 'Thiên nhiên';
    default:
      return category;
  }
}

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
        final dest = place.destinationName;
        final prompt = dest != null && dest.isNotEmpty
            ? 'Gợi ý thông tin và lịch trình ghé thăm ${place.name} tại $dest.'
            : 'Gợi ý thông tin và lịch trình ghé thăm ${place.name}.';
        ref
            .read(chatProvider.notifier)
            .selectPlaceForChat(place.id, placeName: place.name);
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
        final authStatus = ref.read(authProvider).status;
        if (authStatus != AuthStatus.authenticated) {
          final targetPath = '/places/${place.id}';
          ref.read(postLoginRedirectProvider.notifier).state = targetPath;
          context.go('/login?redirect=${Uri.encodeComponent(targetPath)}');
          return;
        }
        _openReviewSheet(context, place);
      },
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

  Future<void> _openReviewSheet(
    BuildContext context,
    PlaceModel place,
  ) async {
    _cancelPollTimer();
    final submitted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ReviewSheet(
        place: place,
        onSubmitted: () {
          if (mounted && widget.placeId == place.id) {
            unawaited(_refreshCurrentPlace(isManual: true));
          }
        },
      ),
    );
    if (!mounted) return;
    if (_pollTimer == null && _inFlightRefresh == null) {
      _scheduleNextPollIfEligible();
    }
    if (submitted == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã ghi nhận đánh giá thực tế của bạn!'),
        ),
      );
    }
  }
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
  final TextEditingController _controller = TextEditingController();
  double _selectedRating = 5.0;
  bool _isSubmitting = false;
  String? _submitError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    if (_controller.text.trim().length < 4) {
      setState(() => _submitError = 'Vui lòng nhập nhận xét tối thiểu 4 ký tự.');
      return;
    }
    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });
    final repo = ref.read(reviewRepositoryProvider);
    try {
      await repo.createReview(
        placeId: widget.place.id,
        rating: _selectedRating,
        content: _controller.text,
      );
      widget.onSubmitted?.call();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = e.response?.statusCode == 401
            ? 'Vui lòng đăng nhập lại để gửi đánh giá.'
            : 'Không thể gửi đánh giá lúc này.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Không thể gửi đánh giá lúc này.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenHorizontal,
        AppSpacing.md,
        AppSpacing.screenHorizontal,
        MediaQuery.of(context).viewInsets.bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Đánh giá ${widget.place.name}', style: AppTypography.h3),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: List.generate(5, (i) {
                final star = i + 1.0;
                return IconButton(
                  key: Key('review_star_${i + 1}'),
                  icon: Icon(
                    star <= _selectedRating ? Icons.star : Icons.star_border,
                    color: AppColors.warning,
                    size: 30,
                  ),
                  onPressed: _isSubmitting
                      ? null
                      : () => setState(() => _selectedRating = star),
                );
              }),
            ),
            const SizedBox(height: AppSpacing.xs),
            AppTextField(
              key: const Key('review_content_input'),
              controller: _controller,
              maxLines: 3,
              enabled: !_isSubmitting,
              hintText: 'Chia sẻ trải nghiệm thực tế của bạn...',
            ),
            if (_submitError != null) ...[
              const SizedBox(height: AppSpacing.sm),
              AppStateBanner(
                message: _submitError!,
                tone: AppStateBannerTone.error,
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: AppButton(
                key: const Key('review_submit_button'),
                text: _isSubmitting ? 'Đang gửi...' : 'Gửi đánh giá',
                onPressed: _isSubmitting ? null : _handleSubmit,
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
    this.onSaveToTrip,
    this.youtubeFreshnessSection,
  });

  @override
  Widget build(BuildContext context) {
    final catColor = AppColors.forCategory(place.categoryName);
    final hasHours = place.openingHours != null;
    final hasContact = place.website != null || place.phone != null;
    final uniqueReviews = _deduplicateReviews(place.reviews);
    final galleryUrls = <String>{
      if (place.coverImage != null) place.coverImage!,
      ...place.images,
    }.where((u) => u.startsWith('http')).toList();

    final scrollContent = SingleChildScrollView(
      key: const Key('place_detail_scroll_view'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.screenHorizontal),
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
                      border:
                          Border.all(color: catColor.withValues(alpha: 0.25)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          decoration: BoxDecoration(
                            color: catColor.withValues(alpha: 0.18),
                            borderRadius: AppRadius.smRadius,
                          ),
                          child: Icon(placeCategoryIcon(place.categoryName),
                              color: catColor, size: 28),
                        ),
                        const SizedBox(height: AppSpacing.mdSmall),
                        Text(place.name, style: AppTypography.h2),
                        if (place.nameEn != null &&
                            place.nameEn!.isNotEmpty &&
                            place.nameEn != place.name) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Text(place.nameEn!,
                              style: AppTypography.bodyM
                                  .copyWith(color: AppColors.textSecondary)),
                        ],
                        const SizedBox(height: AppSpacing.mdSmall),
                        Wrap(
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
                                    fontWeight: FontWeight.w700),
                              ),
                            // Badge only for genuine provenance.
                            if (place.isVerified) AppBadge.verified(),
                            if (place.destinationName != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.location_city,
                                      size: 14, color: AppColors.textSecondary),
                                  const SizedBox(width: AppSpacing.xs),
                                  Text(place.destinationName!,
                                      style: AppTypography.bodyS),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Curated Gallery (Wikimedia Commons / OSM verified URLs) ──
                  if (galleryUrls.isNotEmpty) ...[
                    SizedBox(
                      key: const Key('place_detail_gallery'),
                      height: 172,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: galleryUrls.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(width: AppSpacing.sm),
                        itemBuilder: (_, idx) => ClipRRect(
                          borderRadius: AppRadius.cardRadius,
                          child: Container(
                            width: 256,
                            color: AppColors.surfaceContainer,
                            child: CachedNetworkImage(
                              imageUrl: galleryUrls[idx],
                              fit: BoxFit.cover,
                              memCacheWidth: 512,
                              memCacheHeight: 344,
                              placeholder: (_, __) => Center(
                                child: Icon(
                                  placeCategoryIcon(place.categoryName),
                                  size: 36,
                                  color: catColor.withValues(alpha: 0.4),
                                ),
                              ),
                              errorWidget: (_, __, ___) => Center(
                                child: Icon(
                                  placeCategoryIcon(place.categoryName),
                                  size: 36,
                                  color: catColor.withValues(alpha: 0.6),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (place.enrichmentMeta?.firstImageLicense != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Ảnh nguồn Wikimedia Commons (${place.enrichmentMeta!.firstImageLicense!})',
                        style: AppTypography.bodyS
                            .copyWith(color: AppColors.textTertiary),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                  ],

                  // ── Rating & Traveler Reviews ──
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
                              rating: place.rating,
                              reviewCount: place.reviewCount,
                              iconSize: 18,
                            ),
                            if (onWriteReview != null)
                              TextButton.icon(
                                key: const Key('place_detail_write_review'),
                                onPressed: onWriteReview,
                                icon: const Icon(Icons.rate_review_outlined,
                                    size: 16),
                                label: const Text('Viết đánh giá'),
                              ),
                          ],
                        ),
                        if (uniqueReviews.isEmpty && place.reviewCount == 0) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Hiện chưa có đánh giá của khách trong dữ liệu.',
                            key: const Key('place_detail_no_reviews_notice'),
                            style: AppTypography.bodyS.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                        if (uniqueReviews.isNotEmpty) ...[
                          const Divider(height: AppSpacing.md),
                          for (final rev in uniqueReviews.take(5))
                            Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.sm),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        rev.authorName,
                                        style: AppTypography.label.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.xs),
                                      const Icon(Icons.star,
                                          size: 14, color: AppColors.warning),
                                      const SizedBox(width: 2),
                                      Text(
                                        rev.rating.toStringAsFixed(1),
                                        style: AppTypography.bodyS,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(rev.content, style: AppTypography.bodyS),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),

                  // ── Address ──
                  _Section(
                    icon: Icons.location_on_outlined,
                    title: 'Địa chỉ',
                    child: place.hasAddress
                        ? Text(place.addressDisplay, style: AppTypography.bodyM)
                        : const _Unavailable(PlaceModel.addressUnavailableText),
                  ),

                  // ── Opening hours ──
                  _Section(
                    icon: Icons.schedule,
                    title: 'Giờ mở cửa',
                    child: hasHours
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                place.openingHours!,
                                style: AppTypography.bodyM,
                              ),
                              if (place.operationalProvenance != null) ...[
                                if (place.operationalProvenance!
                                        .openingHoursNote !=
                                    null) ...[
                                  const SizedBox(height: AppSpacing.xs),
                                  Text(
                                    place.operationalProvenance!
                                        .openingHoursNote!,
                                    style: AppTypography.bodyS.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  'Nguồn: ${place.operationalProvenance!.primarySourceName} · Ngày kiểm tra: ${place.operationalProvenance!.checkedDateDisplay}',
                                  key: const Key(
                                      'place_detail_opening_hours_provenance'),
                                  style: AppTypography.bodyS.copyWith(
                                    color: AppColors.textTertiary,
                                  ),
                                ),
                              ],
                            ],
                          )
                        : const _Unavailable('Chưa có thông tin giờ mở cửa.'),
                  ),

                  // ── Ticket price & Operational provenance (Lô 16 curated evidence) ──
                  if (place.operationalProvenance != null) ...[
                    _Section(
                      icon: Icons.confirmation_number_outlined,
                      title: 'Giá vé & Chi phí',
                      child: place.operationalProvenance!.ticketPriceSummary !=
                              null
                          ? Column(
                              key: const Key('place_detail_pricing_section'),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  place.operationalProvenance!
                                      .ticketPriceSummary!,
                                  style: AppTypography.bodyM.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (place.operationalProvenance!.ticketTiers !=
                                    null) ...[
                                  const SizedBox(height: AppSpacing.xs),
                                  Text(
                                    place.operationalProvenance!.ticketTiers!,
                                    style: AppTypography.bodyS.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  'Nguồn: ${place.operationalProvenance!.primarySourceName} · Ngày kiểm tra: ${place.operationalProvenance!.checkedDateDisplay}',
                                  key: const Key(
                                      'place_detail_pricing_provenance'),
                                  style: AppTypography.bodyS.copyWith(
                                    color: AppColors.textTertiary,
                                  ),
                                ),
                              ],
                            )
                          : const _Unavailable(
                              'Chưa xác minh: Chưa có thông tin giá vé chính thức trong dữ liệu.',
                            ),
                    ),
                    if (place.operationalProvenance!.missingOrUnverifiedFields
                        .isNotEmpty)
                      _Section(
                        icon: Icons.info_outline,
                        title: 'Khoản còn thiếu / Chưa xác minh',
                        child: Column(
                          key: const Key('place_detail_missing_fields_section'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0;
                                i <
                                    place.operationalProvenance!
                                        .missingOrUnverifiedFields.length;
                                i++) ...[
                              if (i > 0) const Divider(height: AppSpacing.md),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.warning
                                          .withValues(alpha: 0.14),
                                      borderRadius: AppRadius.smRadius,
                                      border: Border.all(
                                        color: AppColors.warning
                                            .withValues(alpha: 0.4),
                                      ),
                                    ),
                                    child: Text(
                                      place
                                          .operationalProvenance!
                                          .missingOrUnverifiedFields[i]
                                          .status,
                                      style: AppTypography.bodyS.copyWith(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          place
                                              .operationalProvenance!
                                              .missingOrUnverifiedFields[i]
                                              .label,
                                          style: AppTypography.bodyM.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          place
                                              .operationalProvenance!
                                              .missingOrUnverifiedFields[i]
                                              .reason,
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
                      ),
                  ],

                  // ── Contact (only what exists) ──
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
                              onTap: () => onOpenUrl(
                                  'tel:${place.phone!.replaceAll(' ', '')}'),
                            ),
                        ],
                      ),
                    ),

                  // ── Description (only if stored for a verified place) ──
                  if (place.description != null &&
                      place.description!.trim().isNotEmpty)
                    _Section(
                      icon: Icons.notes,
                      title: 'Mô tả',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(place.description!, style: AppTypography.bodyM),
                          if (place.enrichmentMeta?.descriptionSourceUrl !=
                              null) ...[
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

                  // ── Coordinates / mini map ──
                  if (place.hasCoordinates)
                    _Section(
                      icon: Icons.map_outlined,
                      title: 'Vị trí',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${place.latitude!.toStringAsFixed(5)}, '
                            '${place.longitude!.toStringAsFixed(5)}',
                            key: const Key('place_detail_coordinates'),
                            style: AppTypography.bodyS.copyWith(
                                color: AppColors.textSecondary,
                                fontFamily: 'monospace'),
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
                                  Icon(Icons.near_me,
                                      size: 14,
                                      color: distanceKm == null
                                          ? AppColors.textTertiary
                                          : AppColors.primary),
                                  const SizedBox(width: AppSpacing.xs),
                                  Flexible(
                                    child: Text(
                                      distanceLabel(distanceKm),
                                      key: const Key('place_detail_distance'),
                                      style: AppTypography.bodyS.copyWith(
                                          color: distanceKm == null
                                              ? AppColors.textTertiary
                                              : AppColors.primary,
                                          fontWeight: FontWeight.w600),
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
                                      'place_detail_location_resolved_label'),
                                  style: AppTypography.bodyS.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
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
                                    key: const Key(
                                        'place_detail_enable_location'),
                                    onTap: onEnableLocation,
                                    borderRadius: AppRadius.smRadius,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 4),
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
                              userLocationState!.status !=
                                  UserLocationStatus.unknown &&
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

                  // ── OSM provenance ──
                  _Section(
                    icon: Icons.verified_outlined,
                    title: 'Nguồn dữ liệu',
                    child: place.source != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Nguồn: ${place.source!.name}',
                                  key: const Key('place_detail_source_label'),
                                  style: AppTypography.bodyM
                                      .copyWith(fontWeight: FontWeight.w600)),
                              _LinkRow(
                                key: const Key('place_detail_source_url'),
                                icon: Icons.open_in_new,
                                text: place.source!.canonicalUrl,
                                onTap: () =>
                                    onOpenUrl(place.source!.canonicalUrl),
                              ),
                              if (place.source!.license != null ||
                                  place.source!.attribution != null)
                                Text(
                                  [
                                    place.source!.attribution,
                                    if (place.source!.license != null)
                                      'Giấy phép ${place.source!.license}'
                                  ].whereType<String>().join(' · '),
                                  style: AppTypography.bodyS
                                      .copyWith(color: AppColors.textTertiary),
                                ),
                              if (place.operationalProvenance != null) ...[
                                const Divider(height: AppSpacing.md),
                                Text(
                                  'Nguồn vận hành chính thức: ${place.operationalProvenance!.primarySourceName}',
                                  key: const Key(
                                      'place_detail_official_source_label'),
                                  style: AppTypography.bodyM.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                _LinkRow(
                                  key: const Key(
                                      'place_detail_official_source_url'),
                                  icon: Icons.open_in_new,
                                  text: place.operationalProvenance!
                                      .primarySourceUrl,
                                  onTap: () => onOpenUrl(
                                    place.operationalProvenance!
                                        .primarySourceUrl,
                                  ),
                                ),
                                Text(
                                  'Ngày kiểm tra: ${place.operationalProvenance!.checkedDateDisplay} (${place.operationalProvenance!.checkedDate})',
                                  key: const Key('place_detail_checked_date'),
                                  style: AppTypography.bodyS.copyWith(
                                    color: AppColors.textTertiary,
                                  ),
                                ),
                              ],
                            ],
                          )
                        : const _Unavailable(
                            'Địa điểm này chưa được xác minh nguồn dữ liệu.'),
                  ),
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

          // ── Primary CTA ──
          if (place.hasCoordinates ||
              onAskWandy != null ||
              onSaveToTrip != null)
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.sm + MediaQuery.of(context).padding.bottom,
              ),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.softBorder)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (place.hasCoordinates) ...[
                    Text(
                      navigationHintText,
                      key: const Key('place_detail_nav_hint'),
                      style: AppTypography.bodyS
                          .copyWith(color: AppColors.textTertiary),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                  if (onSaveToTrip != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: AppButton(
                        key: const Key('place_detail_save_to_trip'),
                        text: 'Lưu vào chuyến đi',
                        icon: Icons.bookmark_add_outlined,
                        onPressed: onSaveToTrip,
                      ),
                    ),
                    if (place.hasCoordinates || onAskWandy != null)
                      const SizedBox(height: AppSpacing.xs),
                  ],
                  if (place.hasCoordinates || onAskWandy != null)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(1);
                        final stackActions = place.hasCoordinates &&
                            onAskWandy != null &&
                            (constraints.maxWidth < 380 || textScale > 1.15);
                        final wandyButton = onAskWandy == null
                            ? null
                            : AppButton(
                                key: const Key('place_detail_ask_wandy'),
                                text: 'Hỏi Wandy',
                                icon: Icons.auto_awesome_outlined,
                                variant: AppButtonVariant.secondary,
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
                              Expanded(child: wandyButton),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(flex: 2, child: directionsButton),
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
        style: AppTypography.bodyM.copyWith(color: AppColors.textTertiary),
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
