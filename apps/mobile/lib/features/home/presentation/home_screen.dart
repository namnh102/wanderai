import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_chip.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_search_bar.dart';
import '../../../core/widgets/app_section_header.dart';
import '../../../core/widgets/app_skeleton.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/rating_view.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../../core/widgets/verified_place_photo_box.dart';
import '../../ai_chat/providers/chat_provider.dart';
import '../../auth/providers/auth_provider.dart';
import '../../location/providers/user_location_provider.dart';
import '../../notifications/presentation/widgets/notification_bell_button.dart';
import '../../map/data/place_model.dart';
import '../../places/presentation/place_detail_screen.dart';
import '../data/home_models.dart';
import '../providers/home_provider.dart';
import 'widgets/destination_places_sheet.dart';
import 'widgets/home_destination_card.dart';
import 'widgets/home_search_sheet.dart';
import 'widgets/home_verified_place_tile.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      if (!mounted) return;
      await ref.read(userLocationProvider.notifier).refreshIfPermitted();
      if (!mounted) return;
      final pos = ref.read(userLocationProvider).position;
      if (pos != null) {
        await ref.read(homeProvider.notifier).loadNearby(pos);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    final authState = ref.read(authProvider);
    if (authState.isOfflineUnverified) {
      final ok = await ref.read(authProvider.notifier).retrySessionRestore();
      if (!mounted) return;
      if (!ok && ref.read(authProvider).status != AuthStatus.authenticated) {
        return;
      }
    }
    final pos = ref.read(userLocationProvider).position;
    await ref.read(homeProvider.notifier).load(userPosition: pos);
  }

  Future<void> _onEnableLocation() async {
    final pos = await ref.read(userLocationProvider.notifier).request();
    if (!mounted) return;
    if (pos != null) {
      await ref.read(homeProvider.notifier).loadNearby(pos);
    }
  }

  void _openWandyWithPrompt(String prompt) {
    ref.read(wandyReturnLocationProvider.notifier).state = '/';
    ref.read(pendingChatPromptProvider.notifier).state = prompt;
    context.go('/ai');
  }

  @override
  Widget build(BuildContext context) {
    final homeState = ref.watch(homeProvider);
    final locationState = ref.watch(userLocationProvider);
    final isGuest = ref.watch(guestBrowseModeProvider);
    final authState = ref.watch(authProvider);
    final authStatus = authState.status;
    final showGuestAuthAction =
        isGuest && authStatus != AuthStatus.authenticated;

    ref.listen<UserLocationState>(userLocationProvider, (prev, next) {
      if (next.position != null &&
          (prev?.position != next.position ||
              prev?.fix?.timestamp != next.fix?.timestamp ||
              prev?.fix?.source != next.fix?.source)) {
        ref.read(homeProvider.notifier).loadNearby(next.position!);
      }
    });

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: AppSpacing.md,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppColors.primary, AppColors.primaryDeep],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: AppRadius.smRadius,
                ),
                child: const Center(
                  child: Icon(
                    Icons.explore_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'GoMate',
                maxLines: 1,
                style: AppTypography.h2.copyWith(
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryDeep,
                ),
              ),
            ],
          ),
        ),
        actions: showGuestAuthAction
            ? [
                TextButton.icon(
                  key: const Key('home_login_button'),
                  onPressed: () => context.go('/login'),
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text('Đăng nhập'),
                ),
              ]
            : [
                const NotificationBellButton(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 136),
                  child: TextButton.icon(
                    key: const Key('home_preferences_button'),
                    onPressed: () => context.push('/profile/preferences'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    icon: const Icon(Icons.tune_outlined, size: 17),
                    label: const Text(
                      'Sở thích du lịch',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('home_logout_button'),
                  icon: const Icon(Icons.logout_rounded),
                  tooltip: 'Đăng xuất',
                  visualDensity: VisualDensity.compact,
                  color: AppColors.textSecondary,
                  onPressed: () => ref.read(authProvider.notifier).logout(),
                ),
              ],
      ),
      body: ResponsiveWrapper(
        maxWidth: 1040.0,
        child: _buildBody(
          context,
          homeState,
          locationState,
          authState,
          showGuestAuthAction: showGuestAuthAction,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    HomeState homeState,
    UserLocationState locationState,
    AuthState authState, {
    required bool showGuestAuthAction,
  }) {
    if (homeState.isLoading && homeState.destinations.isEmpty) {
      return const _HomeLoadingSkeleton();
    }

    if (homeState.errorMessage != null && homeState.destinations.isEmpty) {
      return AppErrorState(
        title: homeState.isOfflineError
            ? 'Không có kết nối mạng'
            : 'Không thể tải dữ liệu',
        message: homeState.errorMessage!,
        onRetry: _onRefresh,
      );
    }

    if (homeState.destinations.isEmpty && homeState.featuredPlaces.isEmpty) {
      return AppEmptyState(
        title: 'Chưa có điểm đến',
        description: 'Chưa có điểm đến nào trong hệ thống.',
        actionLabel: 'Tải lại',
        onAction: _onRefresh,
      );
    }

    final filteredDestinations = homeState.filteredDestinations;
    final scaler = MediaQuery.textScalerOf(context);
    final double cardExtent = 92.0 + scaler.scale(130.0);
    final double carouselHeight = 92.0 + scaler.scale(124.0);
    final double trendingCarouselHeight = 104.0 + scaler.scale(96.0);

    return RefreshIndicator(
      onRefresh: _onRefresh,
      color: AppColors.primary,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 680;
          final gridColumns = constraints.maxWidth >= 960
              ? 4
              : (constraints.maxWidth >= 680 ? 3 : 2);
          final showGrid = isWide || homeState.showAllDestinations;
          final canToggleAll = isWide
              ? filteredDestinations.length > 8
              : filteredDestinations.length > 4;
          final visibleDestinations = (isWide && !homeState.showAllDestinations)
              ? filteredDestinations.take(8).toList()
              : filteredDestinations;

          return CustomScrollView(
            key: const PageStorageKey<String>('home_discover_scroll_view'),
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (authState.isOfflineUnverified) ...[
                        AppStateBanner(
                          key: const Key('home_offline_session_banner'),
                          message: authState.errorMessage ??
                              'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.',
                          tone: AppStateBannerTone.warning,
                          actionLabel: 'Thử lại',
                          onAction: _onRefresh,
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ] else if (homeState.partialBannerMessage != null) ...[
                        AppStateBanner(
                          message: homeState.partialBannerMessage!,
                          tone: homeState.isOfflineError
                              ? AppStateBannerTone.warning
                              : AppStateBannerTone.info,
                          actionLabel: 'Thử lại',
                          onAction: _onRefresh,
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],
                      _GreetingHeader(displayName: homeState.userDisplayName),
                      const SizedBox(height: AppSpacing.md),
                      AppSearchBar(
                        key: const Key('home_search_bar'),
                        readOnly: true,
                        hintText: 'Tìm địa điểm, món ăn, bảo tàng, cà phê...',
                        onTap: () => showHomeSearchSheet(context),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _WandyHeroCard(
                        onTapCard: () {
                          ref.read(wandyReturnLocationProvider.notifier).state =
                              '/';
                          context.go('/ai');
                        },
                        onTapPrompt: _openWandyWithPrompt,
                      ),
                      const SizedBox(height: AppSpacing.mdSmall),
                      _RecommendationEntryCard(
                        interests: homeState.userInterests,
                        onTap: () => context.push('/recommendations'),
                        onOpenPreferences: showGuestAuthAction
                            ? null
                            : () => context.push('/profile/preferences'),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      AppSectionHeader(
                        title: 'Điểm đến nổi bật',
                        countLabel: '${filteredDestinations.length} điểm đến',
                        actionLabel: canToggleAll
                            ? (homeState.showAllDestinations
                                ? 'Thu gọn'
                                : 'Xem tất cả →')
                            : null,
                        onAction: canToggleAll
                            ? () => ref
                                .read(homeProvider.notifier)
                                .toggleShowAllDestinations()
                            : null,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final region in HomeRegionFilter.values)
                            AppChip(
                              key: Key('home_region_${region.name}'),
                              label: region.label,
                              isSelected: homeState.selectedRegion == region,
                              onTap: () => ref
                                  .read(homeProvider.notifier)
                                  .setRegion(region),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.mdSmall),
                    ],
                  ),
                ),
              ),

              if (visibleDestinations.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                    child: AppStateBanner(
                      message: 'Chưa có điểm đến nào trong khu vực đã chọn.',
                      tone: AppStateBannerTone.info,
                    ),
                  ),
                )
              else if (!showGrid)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: carouselHeight,
                    child: ListView.separated(
                      key: const PageStorageKey<String>(
                        'home_destinations_carousel',
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      scrollDirection: Axis.horizontal,
                      itemCount: visibleDestinations.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(width: AppSpacing.mdSmall),
                      itemBuilder: (ctx, index) {
                        final d = visibleDestinations[index];
                        return SizedBox(
                          width: 168,
                          child: HomeDestinationCard(
                            key: Key('home_dest_${d.slug}'),
                            destination: d,
                            onTap: () => showDestinationPlacesSheet(
                              context,
                              destination: d,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridColumns,
                      crossAxisSpacing: AppSpacing.mdSmall,
                      mainAxisSpacing: AppSpacing.mdSmall,
                      mainAxisExtent: cardExtent,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final d = visibleDestinations[index];
                        return HomeDestinationCard(
                          key: Key('home_dest_${d.slug}'),
                          destination: d,
                          onTap: () => showDestinationPlacesSheet(
                            context,
                            destination: d,
                          ),
                        );
                      },
                      childCount: visibleDestinations.length,
                    ),
                  ),
                ),

              // ─── Trending & Enriched Verified Places ───
              if (homeState.trendingPlaces.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                          ),
                          child: AppSectionHeader(
                            title: 'Nổi bật & Đầy đủ dữ liệu',
                            subtitle:
                                'Xếp hạng theo dữ liệu OSM/Wikimedia & đánh giá thật',
                            actionLabel: 'Bản đồ →',
                            onAction: () => context.go('/map'),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        SizedBox(
                          height: trendingCarouselHeight,
                          child: ListView.separated(
                            key: const PageStorageKey<String>(
                              'home_trending_carousel',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                            ),
                            scrollDirection: Axis.horizontal,
                            itemCount: homeState.trendingPlaces.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: AppSpacing.mdSmall),
                            itemBuilder: (_, idx) {
                              final p = homeState.trendingPlaces[idx];
                              final color =
                                  AppColors.forCategory(p.categoryName);
                              final catLabel =
                                  humanizeCategoryVi(p.categoryName);
                              final photoUrl = p.primaryVerifiedPhotoUrl;
                              final hasPhoto = photoUrl != null;
                              final hasRating =
                                  p.rating != null && p.reviewCount > 0;
                              final hasHoursConflict = p.hasDualHoursConflict;
                              final selectionCue = hasHoursConflict
                                  ? 'Lưu ý 2 mốc giờ'
                                  : (hasRating
                                      ? formatVietnameseRatingSummary(
                                          p.rating,
                                          p.reviewCount,
                                        )
                                      : (!hasPhoto && !p.hasVerifiedPrice
                                          ? 'Đã xác minh vị trí · Thiếu ảnh & giá'
                                          : (p.hasVerifiedPrice
                                              ? 'Đã xác minh vị trí & giá'
                                              : (p.isVerified
                                                  ? 'Đã xác minh vị trí'
                                                  : 'Xem chi tiết'))));
                              final IconData? cueIcon = hasHoursConflict
                                  ? Icons.schedule_rounded
                                  : (hasRating
                                      ? Icons.star_rounded
                                      : (p.isVerified
                                          ? (p.hasVerifiedPrice
                                              ? Icons.verified_rounded
                                              : Icons.where_to_vote_outlined)
                                          : null));
                              final Color cueIconColor = hasHoursConflict
                                  ? AppColors.warning
                                  : (hasRating
                                      ? AppColors.warning
                                      : AppColors.primary);
                              return SizedBox(
                                width: hasPhoto ? 236 : 196,
                                child: AppCard(
                                  key: Key('home_trending_${p.id}'),
                                  padding: EdgeInsets.zero,
                                  onTap: () => context.push('/places/${p.id}'),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ClipRRect(
                                        borderRadius:
                                            const BorderRadius.vertical(
                                          top: Radius.circular(16),
                                        ),
                                        child: SizedBox(
                                          height: hasPhoto ? 104 : 68,
                                          width: double.infinity,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              if (hasPhoto)
                                                VerifiedPlacePhotoBox(
                                                  imageUrl: photoUrl,
                                                  keyPrefix:
                                                      'home_trending_${p.id}',
                                                  width: double.infinity,
                                                  height: 104,
                                                  accentColor: color,
                                                  compactStatusText: true,
                                                )
                                              else
                                                DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: [
                                                        color.withValues(
                                                            alpha: 0.16),
                                                        color.withValues(
                                                            alpha: 0.06),
                                                      ],
                                                      begin: Alignment.topLeft,
                                                      end:
                                                          Alignment.bottomRight,
                                                    ),
                                                  ),
                                                  child: Center(
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          placeCategoryIcon(
                                                            p.categoryName,
                                                          ),
                                                          color: color,
                                                          size: 20,
                                                        ),
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Text(
                                                          'Chưa có ảnh',
                                                          style: AppTypography
                                                              .caption
                                                              .copyWith(
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: color,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              Positioned(
                                                top: 8,
                                                left: 8,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 8,
                                                    vertical: 3,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: AppColors.surface
                                                        .withValues(
                                                            alpha: 0.92),
                                                    borderRadius:
                                                        AppRadius.pillRadius,
                                                  ),
                                                  child: Text(
                                                    catLabel,
                                                    style: AppTypography.caption
                                                        .copyWith(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: color,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            AppSpacing.sm + 2,
                                            AppSpacing.sm,
                                            AppSpacing.sm + 2,
                                            AppSpacing.sm,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  p.name,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: AppTypography.label
                                                      .copyWith(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w700,
                                                    height: 1.32,
                                                  ),
                                                ),
                                              ),
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      (p.destinationName !=
                                                                  null &&
                                                              p.destinationName!
                                                                  .isNotEmpty)
                                                          ? p.destinationName!
                                                          : catLabel,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style:
                                                          AppTypography.caption,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  if (cueIcon != null) ...[
                                                    Icon(
                                                      cueIcon,
                                                      size: 13,
                                                      color: cueIconColor,
                                                    ),
                                                    const SizedBox(width: 3),
                                                  ],
                                                  Flexible(
                                                    child: Text(
                                                      selectionCue,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: AppTypography
                                                          .caption
                                                          .copyWith(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color:
                                                            AppColors.primary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // ─── Nearby & Verified Places Section ───
              ..._buildPlacesDiscoverySlivers(
                context,
                homeState,
                locationState,
                isWide,
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildPlacesDiscoverySlivers(
    BuildContext context,
    HomeState homeState,
    UserLocationState locationState,
    bool isWide,
  ) {
    final bool hasGps = locationState.position != null;
    final bool isStaleGps = hasGps && locationState.isLastKnownPosition;
    final List<PlaceModel> placesToShow =
        hasGps ? homeState.nearbyPlaces : homeState.featuredPlaces;
    final visiblePlaces = placesToShow.take(isWide ? 6 : 5).toList();
    final outOfRegionSuggestions = hasGps && visiblePlaces.length < 3
        ? homeState.outOfRegionSuggestedPlaces.take(isWide ? 4 : 3).toList()
        : const <PlaceModel>[];

    final String sectionSubtitle;
    if (!hasGps) {
      sectionSubtitle = 'Nguồn OpenStreetMap đã qua kiểm chứng';
    } else if (isStaleGps) {
      sectionSubtitle = 'Theo vị trí lần cuối';
    } else {
      sectionSubtitle = 'Trong bán kính 10 km quanh vị trí hiện tại';
    }

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSectionHeader(
                title: hasGps ? 'Địa điểm gần bạn' : 'Địa điểm đã xác minh',
                subtitle: sectionSubtitle,
                actionLabel: 'Mở Bản đồ →',
                onAction: () => context.go('/map'),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (!hasGps) ...[
                _LocationPromptCard(
                  locationState: locationState,
                  onEnableLocation: _onEnableLocation,
                ),
                const SizedBox(height: AppSpacing.md),
              ] else if (isStaleGps) ...[
                Container(
                  key: const Key('home_last_known_location_bar'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm + 2,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer.withValues(alpha: 0.65),
                    borderRadius: AppRadius.smRadius,
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            size: 15,
                            color: AppColors.warning,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Theo vị trí lần cuối · ${locationState.lastKnownAgeText ?? 'vừa xong'}',
                              key: const Key('home_last_known_age_text'),
                              style: AppTypography.caption.copyWith(
                                color: AppColors.warning,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      TextButton.icon(
                        key: const Key('home_refresh_location_button'),
                        onPressed:
                            locationState.status == UserLocationStatus.requesting
                                ? null
                                : _onEnableLocation,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: const Size(48, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.my_location_rounded, size: 14),
                        label: const Text(
                          'Cập nhật vị trí',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.mdSmall),
              ] else if (locationState.label != null) ...[
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppBadge(
                      label: locationState.label!,
                      icon: Icons.my_location_rounded,
                      color: AppColors.primary,
                      backgroundColor: AppColors.primaryContainer,
                    ),
                    TextButton.icon(
                      key: const Key('home_refresh_location_button'),
                      onPressed:
                          locationState.status == UserLocationStatus.requesting
                              ? null
                              : _onEnableLocation,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(48, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 14),
                      label: const Text(
                        'Cập nhật',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.mdSmall),
              ],
              if (hasGps && homeState.isNearbyLoading)
                const AppLoading(
                  isCompact: true,
                  message: 'Đang tìm địa điểm quanh bạn...',
                )
              else if (placesToShow.isEmpty)
                AppStateBanner(
                  message: hasGps
                      ? 'Chưa tìm thấy địa điểm xác minh nào trong bán kính 10 km quanh bạn.'
                      : 'Chưa tải được danh sách địa điểm xác minh.',
                  actionLabel: 'Xem bản đồ',
                  onAction: () => context.go('/map'),
                )
              else if (isWide)
                Wrap(
                  spacing: AppSpacing.mdSmall,
                  runSpacing: AppSpacing.mdSmall,
                  children: [
                    for (final p in visiblePlaces)
                      SizedBox(
                        width: 480,
                        child: HomeVerifiedPlaceTile(
                          key: Key('home_place_${p.id}'),
                          place: p,
                          userPosition: locationState.position,
                          onTap: () => context.push('/places/${p.id}'),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      if (!isWide &&
          !(hasGps && homeState.isNearbyLoading) &&
          visiblePlaces.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            outOfRegionSuggestions.isNotEmpty ? AppSpacing.md : AppSpacing.xxl,
          ),
          sliver: SliverList.separated(
            itemCount: visiblePlaces.length,
            separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
            itemBuilder: (context, index) {
              final p = visiblePlaces[index];
              return HomeVerifiedPlaceTile(
                key: Key('home_place_${p.id}'),
                place: p,
                userPosition: locationState.position,
                onTap: () => context.push('/places/${p.id}'),
              );
            },
          ),
        ),
      if (!(hasGps && homeState.isNearbyLoading) &&
          outOfRegionSuggestions.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            key: const Key('home_out_of_region_suggestions_section'),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.xxl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppSectionHeader(
                  title: 'Gợi ý khám phá ở khu vực khác',
                  subtitle:
                      'Địa điểm nổi bật ngoài bán kính 10 km để bạn tham khảo thêm',
                ),
                const SizedBox(height: AppSpacing.sm),
                for (var i = 0; i < outOfRegionSuggestions.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.sm),
                  HomeVerifiedPlaceTile(
                    key: Key('home_suggested_place_${outOfRegionSuggestions[i].id}'),
                    place: outOfRegionSuggestions[i],
                    userPosition: locationState.position,
                    onTap: () =>
                        context.push('/places/${outOfRegionSuggestions[i].id}'),
                  ),
                ],
              ],
            ),
          ),
        )
      else if (isWide ||
          (hasGps && homeState.isNearbyLoading) ||
          visiblePlaces.isEmpty)
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
    ];
  }
}

class _GreetingHeader extends StatelessWidget {
  final String? displayName;

  const _GreetingHeader({required this.displayName});

  @override
  Widget build(BuildContext context) {
    final greeting = (displayName != null && displayName!.isNotEmpty)
        ? 'Xin chào, $displayName'
        : 'Xin chào bạn';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                greeting,
                style: AppTypography.h1.copyWith(
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.waving_hand_rounded,
              color: AppColors.accentCoral,
              size: 21,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Hôm nay bạn muốn khám phá miền nào của Việt Nam?',
          style: AppTypography.bodyM.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _WandyHeroCard extends StatelessWidget {
  final VoidCallback onTapCard;
  final ValueChanged<String> onTapPrompt;

  const _WandyHeroCard({
    required this.onTapCard,
    required this.onTapPrompt,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: AppRadius.heroRadius,
        gradient: const LinearGradient(
          colors: [AppColors.primaryDeep, AppColors.primary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.2),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: AppRadius.heroRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTapCard,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: AppRadius.mdRadius,
                      ),
                      child: const Icon(
                        Icons.auto_awesome,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.mdSmall),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Wandy AI Copilot',
                            style: AppTypography.h3.copyWith(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Hỏi đáp địa điểm OpenStreetMap & gợi ý lịch trình',
                            style: AppTypography.bodyS.copyWith(
                              color: Colors.white.withValues(alpha: 0.88),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Colors.white,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.mdSmall),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    _HeroPromptChip(
                      label: 'Lịch trình Đà Nẵng 3N2Đ',
                      onTap: () => onTapPrompt(
                        'Gợi ý lịch trình khám phá Đà Nẵng 3 ngày 2 đêm',
                      ),
                    ),
                    _HeroPromptChip(
                      label: 'Văn hóa Hà Nội',
                      onTap: () => onTapPrompt(
                        'Gợi ý các địa điểm văn hóa nổi bật tại Hà Nội',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroPromptChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _HeroPromptChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.pillRadius,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.mdSmall,
            vertical: 7,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 13,
                color: Colors.white,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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

/// Entry point to the personalised REC-A recommendations (reachable from Khám phá).
class _RecommendationEntryCard extends StatelessWidget {
  final List<String> interests;
  final VoidCallback onTap;
  final VoidCallback? onOpenPreferences;

  const _RecommendationEntryCard({
    required this.interests,
    required this.onTap,
    this.onOpenPreferences,
  });

  @override
  Widget build(BuildContext context) {
    final String subtitle;
    if (interests.isNotEmpty) {
      final labels = interests
          .take(2)
          .map((slug) => humanizeInterestVi(interestDisplayLabel(slug)))
          .join(', ');
      subtitle = interests.length > 2
          ? 'Theo sở thích của bạn: $labels...'
          : 'Theo sở thích của bạn: $labels';
    } else {
      subtitle = 'Xếp hạng địa điểm gợi ý dựa trên sở thích du lịch bạn chọn';
    }

    return AppCard(
      key: const Key('home_recommendation_entry'),
      backgroundColor: AppColors.warmSurface,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: AppColors.primaryContainer,
                  borderRadius: AppRadius.mdRadius,
                ),
                child: const Icon(
                  Icons.recommend_outlined,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: AppSpacing.mdSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Gợi ý cho bạn',
                      style: AppTypography.h3.copyWith(fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTypography.caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textSecondary,
              ),
            ],
          ),
          if (onOpenPreferences != null) ...[
            const SizedBox(height: AppSpacing.sm),
            const Divider(height: 1, color: AppColors.softBorder),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('home_recommendation_preferences_entry'),
                onPressed: onOpenPreferences,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: BorderSide(
                    color: AppColors.primary.withValues(alpha: 0.4),
                  ),
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.pillRadius,
                  ),
                ),
                icon: const Icon(
                  Icons.tune_rounded,
                  size: 15,
                  color: AppColors.primary,
                ),
                label: Text(
                  interests.isEmpty
                      ? 'Thiết lập Sở thích du lịch'
                      : 'Sở thích du lịch',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LocationPromptCard extends StatelessWidget {
  final UserLocationState locationState;
  final VoidCallback onEnableLocation;

  const _LocationPromptCard({
    required this.locationState,
    required this.onEnableLocation,
  });

  @override
  Widget build(BuildContext context) {
    final isRequesting = locationState.status == UserLocationStatus.requesting;
    final isDenied = locationState.status == UserLocationStatus.denied;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.cardRadius,
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.25),
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: AppColors.surfaceContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isDenied
                  ? Icons.location_off_outlined
                  : Icons.my_location_outlined,
              color: AppColors.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.mdSmall),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isDenied
                      ? 'Quyền vị trí chưa được bật'
                      : 'Khám phá địa điểm gần bạn',
                  style: AppTypography.label.copyWith(fontSize: 13.5),
                ),
                const SizedBox(height: 2),
                Text(
                  isDenied
                      ? 'Bật quyền định vị để xem khoảng cách thực tế quanh bạn.'
                      : 'Chạm “Bật vị trí” để tính khoảng cách thực tế tới các điểm xác minh.',
                  style: AppTypography.caption,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          AppButton(
            text: 'Bật vị trí',
            variant: AppButtonVariant.tonal,
            isFullWidth: false,
            isLoading: isRequesting,
            onPressed: isRequesting ? null : onEnableLocation,
          ),
        ],
      ),
    );
  }
}

class _HomeLoadingSkeleton extends StatelessWidget {
  const _HomeLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return const SingleChildScrollView(
      padding: EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSkeletonBox(width: 210, height: 26),
          SizedBox(height: AppSpacing.sm),
          AppSkeletonBox(width: 280, height: 16),
          SizedBox(height: AppSpacing.md),
          AppSkeletonBox(height: 48, borderRadius: AppRadius.mdRadius),
          SizedBox(height: AppSpacing.md),
          AppSkeletonBox(height: 128, borderRadius: AppRadius.heroRadius),
          SizedBox(height: AppSpacing.mdSmall),
          AppSkeletonBox(height: 68, borderRadius: AppRadius.cardRadius),
          SizedBox(height: AppSpacing.lg),
          AppSkeletonBox(width: 170, height: 22),
          SizedBox(height: AppSpacing.mdSmall),
          SizedBox(
            height: 205,
            child: Row(
              children: [
                Expanded(child: AppSkeletonBox(height: 205)),
                SizedBox(width: AppSpacing.mdSmall),
                Expanded(child: AppSkeletonBox(height: 205)),
              ],
            ),
          ),
          SizedBox(height: AppSpacing.lg),
          AppLoading(
            isCompact: true,
            message: 'Đang tải dữ liệu khám phá...',
          ),
        ],
      ),
    );
  }
}
