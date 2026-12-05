import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/network_reachability_probe.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/rating_view.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../home/providers/home_provider.dart';
import '../../map/data/place_model.dart';
import '../data/review_repository.dart';
import '../providers/place_detail_provider.dart';
import 'place_detail_screen.dart';

/// Full paginated review reader (`Xem tất cả N đánh giá`) for a verified place.
/// Displays reconciled star rating & count at the top, loads all published
/// reviews (`trusted == true`) across pages so review #6+ is always readable,
/// and preserves the caller's [PlaceDetailScreen] when pressing Back.
class PlaceReviewsScreen extends ConsumerStatefulWidget {
  final String placeId;
  final PlaceModel? initialPlace;

  const PlaceReviewsScreen({
    super.key,
    required this.placeId,
    this.initialPlace,
  });

  @override
  ConsumerState<PlaceReviewsScreen> createState() => _PlaceReviewsScreenState();
}

class _PlaceReviewsScreenState extends ConsumerState<PlaceReviewsScreen> {
  static const int _pageSize = 20;
  final ScrollController _scrollController = ScrollController();

  List<PlaceReviewModel> _reviews = const [];
  int _totalPublished = 0;
  int _currentPage = 1;
  int _totalPages = 1;
  bool _initialLoading = true;
  bool _loadingMore = false;
  String? _errorMessage;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    final seed = widget.initialPlace;
    if (seed != null) {
      final seededPublished = _dedupePublished(seed.reviews);
      if (seededPublished.isNotEmpty) {
        _reviews = seededPublished;
        _totalPublished = seed.reviewCount > seededPublished.length
            ? seed.reviewCount
            : seededPublished.length;
      }
    }
    _loadFirstPage();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  List<PlaceReviewModel> _dedupePublished(List<PlaceReviewModel> input) {
    final seen = <String>{};
    final out = <PlaceReviewModel>[];
    for (final rev in input) {
      if (!rev.isPublished) continue;
      final id = rev.id.trim();
      if (id.isNotEmpty) {
        if (seen.add(id)) out.add(rev);
      } else {
        out.add(rev);
      }
    }
    return out;
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _initialLoading ||
        _loadingMore ||
        _currentPage >= _totalPages) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      _loadNextPage();
    }
  }

  Future<String> _classifyLoadError(Object error) async {
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return 'Phản hồi quá thời gian chờ khi tải danh sách đánh giá. Vui lòng thử lại.';
      }
      final raw = '${error.error ?? ''} ${error.message ?? ''}'.toLowerCase();
      if (raw.contains('failed host lookup') ||
          raw.contains('no address associated with hostname')) {
        final hasInternet = await ref
            .read(networkReachabilityProbeProvider)
            .hasInternetAccess();
        if (hasInternet) {
          return 'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.';
        }
        return 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.';
      }
      if (error.response == null) {
        final hasInternet = await ref
            .read(networkReachabilityProbeProvider)
            .hasInternetAccess();
        return hasInternet
            ? 'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.'
            : 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.';
      }
    }
    return 'Không thể tải danh sách đánh giá lúc này. Vui lòng thử lại.';
  }

  Future<void> _loadFirstPage({bool refreshPlaceDetail = false}) async {
    final seq = ++_loadSeq;
    if (mounted) {
      setState(() {
        _initialLoading = true;
        _errorMessage = null;
      });
    }
    if (refreshPlaceDetail) {
      ref.invalidate(placeDetailProvider(widget.placeId));
    }
    try {
      final pageResult = await ref
          .read(reviewRepositoryProvider)
          .getPlaceReviewsPage(widget.placeId, page: 1, limit: _pageSize);
      if (!mounted || seq != _loadSeq) return;
      final published = _dedupePublished(pageResult.items);
      setState(() {
        _reviews = published;
        _totalPublished = pageResult.total >= published.length
            ? pageResult.total
            : published.length;
        _currentPage = pageResult.page;
        _totalPages = pageResult.totalPages;
        _initialLoading = false;
        _errorMessage = null;
      });
    } catch (e) {
      final msg = await _classifyLoadError(e);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _initialLoading = false;
        _errorMessage = msg;
      });
    }
  }

  Future<void> _loadNextPage() async {
    if (_loadingMore || _initialLoading || _currentPage >= _totalPages) return;
    final nextPage = _currentPage + 1;
    final seq = _loadSeq;
    setState(() {
      _loadingMore = true;
      _errorMessage = null;
    });
    try {
      final pageResult = await ref.read(reviewRepositoryProvider).getPlaceReviewsPage(
            widget.placeId,
            page: nextPage,
            limit: _pageSize,
          );
      if (!mounted || seq != _loadSeq) return;
      final merged = _dedupePublished([..._reviews, ...pageResult.items]);
      setState(() {
        _reviews = merged;
        _totalPublished =
            pageResult.total >= merged.length ? pageResult.total : merged.length;
        _currentPage = pageResult.page;
        _totalPages = pageResult.totalPages;
        _loadingMore = false;
      });
    } catch (e) {
      final msg = await _classifyLoadError(e);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loadingMore = false;
        _errorMessage = msg;
      });
    }
  }

  double? _resolveEffectiveRating(PlaceModel? detailPlace, int effectiveCount) {
    if (effectiveCount <= 0) return null;
    if (detailPlace?.rating != null && detailPlace!.rating! > 0) {
      return detailPlace.rating;
    }
    if (widget.initialPlace?.rating != null &&
        widget.initialPlace!.rating! > 0) {
      return widget.initialPlace!.rating;
    }
    if (_reviews.isNotEmpty) {
      final sum = _reviews.fold<double>(0.0, (acc, r) => acc + r.rating);
      return sum / _reviews.length;
    }
    return null;
  }

  String? _formatReviewDate(DateTime? dt) {
    if (dt == null) return null;
    final local = dt.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    return '$d/$m/${local.year}';
  }

  Future<void> _handleWriteReview(PlaceModel activePlace) async {
    await openPlaceReviewFlow(
      context,
      ref,
      activePlace,
      onSubmitted: () {
        if (ref.exists(homeProvider)) {
          ref.invalidate(homeProvider);
        }
        _loadFirstPage(refreshPlaceDetail: true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(placeDetailProvider(widget.placeId));
    final activePlace = detailAsync.valueOrNull ?? widget.initialPlace;
    final detailCount = activePlace?.reviewCount ?? 0;
    final effectiveCount = _initialLoading && _totalPublished == 0
        ? detailCount
        : (_totalPublished > 0
            ? _totalPublished
            : (_reviews.isNotEmpty ? _reviews.length : detailCount));
    final effectiveRating = _resolveEffectiveRating(activePlace, effectiveCount);

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        leading: IconButton(
          key: const Key('place_reviews_back_button'),
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Quay lại địa điểm',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text(
          'Tất cả đánh giá',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.h3,
        ),
      ),
      body: ResponsiveWrapper(
        maxWidth: 760,
        child: RefreshIndicator(
          onRefresh: () => _loadFirstPage(refreshPlaceDetail: true),
          child: CustomScrollView(
            key: const Key('place_reviews_scroll_view'),
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.screenHorizontal,
                    AppSpacing.md,
                    AppSpacing.screenHorizontal,
                    AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppCard(
                        key: const Key('place_reviews_summary_card'),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (activePlace != null) ...[
                              Text(
                                activePlace.name,
                                key: const Key('place_reviews_place_name'),
                                style: AppTypography.h3.copyWith(fontSize: 17),
                              ),
                              if (activePlace.destinationName != null &&
                                  activePlace.destinationName!.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  activePlace.destinationName!,
                                  style: AppTypography.caption.copyWith(
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              const SizedBox(height: AppSpacing.sm),
                            ],
                            Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.xs,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    RatingView(
                                      key: const Key('place_reviews_rating_view'),
                                      rating: effectiveRating,
                                      reviewCount: effectiveCount,
                                      iconSize: 18,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      effectiveCount > 0
                                          ? '$effectiveCount đánh giá đã công bố'
                                          : 'Chưa có đánh giá nào được công bố',
                                      key: const Key('place_reviews_count_label'),
                                      style: AppTypography.caption.copyWith(
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                if (activePlace != null)
                                  TextButton.icon(
                                    key: const Key('place_reviews_write_button'),
                                    onPressed: () =>
                                        _handleWriteReview(activePlace),
                                    icon: const Icon(
                                      Icons.rate_review_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Viết đánh giá'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (_errorMessage != null && _reviews.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.sm),
                        AppStateBanner(
                          key: const Key('place_reviews_error_banner'),
                          message: _errorMessage!,
                          tone: AppStateBannerTone.warning,
                          actionLabel: 'Thử lại',
                          onAction: () =>
                              _loadFirstPage(refreshPlaceDetail: true),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_initialLoading && _reviews.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppLoading(message: 'Đang tải tất cả đánh giá...'),
                )
              else if (_errorMessage != null && _reviews.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: AppErrorState(
                      message: _errorMessage!,
                      onRetry: () => _loadFirstPage(refreshPlaceDetail: true),
                    ),
                  ),
                )
              else if (_reviews.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: AppEmptyState(
                      icon: Icons.rate_review_outlined,
                      title: 'Chưa có đánh giá',
                      description:
                          'Hãy là người đầu tiên chia sẻ trải nghiệm thực tế tại địa điểm này.',
                      actionLabel:
                          activePlace != null ? 'Viết đánh giá' : null,
                      onAction: activePlace != null
                          ? () => _handleWriteReview(activePlace)
                          : null,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.screenHorizontal,
                    0,
                    AppSpacing.screenHorizontal,
                    AppSpacing.xxl,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        if (index == _reviews.length) {
                          if (_loadingMore) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: AppSpacing.md,
                              ),
                              child: AppLoading(
                                isCompact: true,
                                message: 'Đang tải thêm đánh giá...',
                              ),
                            );
                          }
                          if (_currentPage < _totalPages) {
                            return Padding(
                              padding: const EdgeInsets.only(top: AppSpacing.sm),
                              child: AppButton(
                                key: const Key('place_reviews_load_more_button'),
                                text: 'Xem thêm đánh giá',
                                variant: AppButtonVariant.tonal,
                                onPressed: _loadNextPage,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        }

                        final rev = _reviews[index];
                        final dateStr = _formatReviewDate(rev.createdAt);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                          child: AppCard(
                            key: Key(
                              'place_reviews_item_${rev.id.isNotEmpty ? rev.id : index}',
                            ),
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  runSpacing: 4,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 230),
                                      child: Text(
                                        rev.authorName,
                                        style: AppTypography.label.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.star_rounded,
                                          size: 16,
                                          color: Colors.amber,
                                        ),
                                        const SizedBox(width: 2),
                                        Text(
                                          rev.rating.toStringAsFixed(1),
                                          style: AppTypography.label.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        if (dateStr != null) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            dateStr,
                                            style: AppTypography.caption.copyWith(
                                              color: AppColors.textTertiary,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  rev.content,
                                  style: AppTypography.bodyM,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                      childCount: _reviews.length +
                          ((_loadingMore || _currentPage < _totalPages) ? 1 : 0),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
