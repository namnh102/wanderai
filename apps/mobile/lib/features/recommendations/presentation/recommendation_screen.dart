import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/osm_opening_hours_vi.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_chip.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../location/domain/geo_distance.dart';
import '../../location/providers/user_location_provider.dart';
import '../../home/providers/home_provider.dart';
import '../../map/data/place_model.dart';
import '../../map/providers/map_provider.dart';
import '../../profile/data/profile_models.dart';
import '../data/recommendation_models.dart';
import '../providers/recommendation_provider.dart';

Map<String, PlaceModel> _collectKnownPlaces(WidgetRef ref) {
  final map = <String, PlaceModel>{};
  if (ref.exists(homeProvider)) {
    final hs = ref.watch(homeProvider);
    for (final p in [
      ...hs.featuredPlaces,
      ...hs.trendingPlaces,
      ...hs.nearbyPlaces,
    ]) {
      map[p.id] = p;
    }
  }
  if (ref.exists(mapProvider)) {
    final ms = ref.watch(mapProvider);
    for (final p in ms.places) {
      map[p.id] = p;
    }
  }
  return map;
}

/// Shortens overly verbose/repetitive recommendation explanation strings while
/// preserving clear, specific 1-sentence explanations.
String conciseRecommendationReasonVi(
  RecommendedPlace item, {
  required bool isColdStart,
}) {
  final raw = humanizeEmbeddedCategoryTokensVi(item.explanation.text).trim();
  if (raw.isEmpty) return '';
  if (isColdStart &&
      (raw.toLowerCase().contains('chưa chọn sở thích') ||
          raw.toLowerCase().contains('gợi ý đa dạng') ||
          raw.length > 72)) {
    final catVi = humanizeCategoryVi(categoryLabel(item.category)).toLowerCase();
    final city = item.destination.trim();
    return city.isNotEmpty
        ? 'Điểm $catVi tiêu biểu tại $city.'
        : 'Điểm $catVi tiêu biểu để bắt đầu khám phá.';
  }
  if (raw.length <= 82) return raw;
  final firstSentence = raw.split(RegExp(r'(?<=[.!?])\s+')).first.trim();
  if (firstSentence.isNotEmpty && firstSentence.length <= 92) {
    return firstSentence;
  }
  return '${raw.substring(0, 84).trimRight()}…';
}

/// Personalised REC-A recommendations screen.
class RecommendationScreen extends ConsumerStatefulWidget {
  const RecommendationScreen({super.key});

  @override
  ConsumerState<RecommendationScreen> createState() => _RecommendationScreenState();
}

class _RecommendationScreenState extends ConsumerState<RecommendationScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      final notifier = ref.read(recommendationProvider.notifier);
      if (ref.read(recommendationProvider).status == RecommendationStatus.initial) {
        notifier.load();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(recommendationProvider);
    final notifier = ref.read(recommendationProvider.notifier);
    final enrichedMap = _collectKnownPlaces(ref);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Gợi ý cho bạn'),
        actions: [
          IconButton(
            tooltip: 'Sở thích du lịch',
            icon: const Icon(Icons.tune),
            onPressed: () async {
              await context.push('/profile/preferences');
              if (mounted) notifier.retry();
            },
          ),
        ],
      ),
      body: ResponsiveWrapper(
        maxWidth: 960.0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DestinationBar(
              selected: state.destination,
              onSelected: notifier.selectDestination,
            ),
            const Divider(height: 1, color: AppColors.softBorder),
            Expanded(child: _buildBody(state, notifier, enrichedMap)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    RecommendationState state,
    RecommendationNotifier notifier,
    Map<String, PlaceModel> enrichedMap,
  ) {
    switch (state.status) {
      case RecommendationStatus.initial:
      case RecommendationStatus.loading:
        return const AppLoading(message: 'Đang tìm gợi ý phù hợp...');
      case RecommendationStatus.error:
        return AppErrorState(
          message: state.errorMessage ?? 'Không thể tải gợi ý lúc này.',
          onRetry: notifier.retry,
        );
      case RecommendationStatus.empty:
        return AppEmptyState(
          icon: Icons.explore_off_outlined,
          title: 'Chưa có gợi ý',
          description:
              'Không tìm thấy địa điểm phù hợp tại ${state.destination.label}. Hãy chọn thêm sở thích hoặc thử điểm đến khác.',
          actionLabel: 'Cập nhật sở thích',
          onAction: () async {
            await context.push('/profile/preferences');
            if (mounted) notifier.retry();
          },
        );
      case RecommendationStatus.success:
        return RefreshIndicator(
          onRefresh: notifier.retry,
          child: _ResultList(
            result: state.result!,
            destination: state.destination,
            enrichedMap: enrichedMap,
          ),
        );
    }
  }
}

class _DestinationBar extends StatelessWidget {
  final RecommendationDestination selected;
  final ValueChanged<RecommendationDestination> onSelected;

  const _DestinationBar({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          for (final d in RecommendationDestination.values)
            AppChip(
              key: Key('reco_destination_${d.slug}'),
              label: d.label,
              icon: Icons.place_outlined,
              isSelected: d == selected,
              onTap: () => onSelected(d),
            ),
        ],
      ),
    );
  }
}

class _ResultList extends ConsumerWidget {
  final RecommendationResult result;
  final RecommendationDestination destination;
  final Map<String, PlaceModel> enrichedMap;

  const _ResultList({
    required this.result,
    required this.destination,
    required this.enrichedMap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = result.recommendations;
    final cold = result.metadata.coldStart;
    final userPos = ref.watch(userLocationProvider).position;

    return LayoutBuilder(
      builder: (context, constraints) {
        final useTwoCols = constraints.maxWidth >= 680;
        if (!useTwoCols) {
          final topFiveCount = items.length < 5 ? items.length : 5;
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.xl,
            ),
            children: [
              if (cold) ...[
                const _ColdStartNotice(),
                const SizedBox(height: AppSpacing.mdSmall),
              ],
              if (topFiveCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
                  child: Text(
                    cold
                        ? 'Top $topFiveCount gợi ý khởi đầu tại ${destination.label}'
                        : 'Top $topFiveCount gợi ý phù hợp nhất cho bạn',
                    key: const Key('reco_top5_section_header'),
                    style: AppTypography.h3.copyWith(fontSize: 15.5),
                  ),
                ),
              for (var i = 0; i < items.length; i++) ...[
                if (i == 5) ...[
                  const SizedBox(height: AppSpacing.md),
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
                    child: Text(
                      'Gợi ý mở rộng thêm',
                      style: AppTypography.label.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ] else if (i > 0)
                  const SizedBox(height: AppSpacing.mdSmall),
                _RecommendationCard(
                  item: items[i],
                  rankIndex: i + 1,
                  isColdStart: cold,
                  placeDetail: enrichedMap[items[i].placeId],
                  userPos: userPos,
                ),
              ],
            ],
          );
        }

        final rowCount = (items.length + 1) ~/ 2;
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.xl,
          ),
          itemCount: rowCount + (cold ? 1 : 0),
          separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.mdSmall),
          itemBuilder: (context, index) {
            if (cold && index == 0) return const _ColdStartNotice();
            final pairIdx = index - (cold ? 1 : 0);
            final firstIdx = pairIdx * 2;
            final secondIdx = firstIdx + 1;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _RecommendationCard(
                    item: items[firstIdx],
                    isColdStart: cold,
                    placeDetail: enrichedMap[items[firstIdx].placeId],
                    userPos: userPos,
                  ),
                ),
                const SizedBox(width: AppSpacing.mdSmall),
                Expanded(
                  child: secondIdx < items.length
                      ? _RecommendationCard(
                          item: items[secondIdx],
                          isColdStart: cold,
                          placeDetail: enrichedMap[items[secondIdx].placeId],
                          userPos: userPos,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Cold start is a valid success: the user simply has no canonical interests yet.
class _ColdStartNotice extends StatelessWidget {
  const _ColdStartNotice();

  @override
  Widget build(BuildContext context) {
    return AppStateBanner(
      key: const Key('reco_cold_start_notice'),
      tone: AppStateBannerTone.info,
      icon: Icons.auto_awesome_outlined,
      message:
          'Bạn chưa chọn sở thích nên đây là gợi ý đa dạng. Chọn sở thích để nhận gợi ý cá nhân hóa.',
      actionLabel: 'Chọn',
      onAction: () => context.push('/profile/preferences'),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  final RecommendedPlace item;
  final int? rankIndex;
  final bool isColdStart;
  final PlaceModel? placeDetail;
  final dynamic userPos;

  const _RecommendationCard({
    required this.item,
    this.rankIndex,
    required this.isColdStart,
    this.placeDetail,
    this.userPos,
  });

  @override
  Widget build(BuildContext context) {
    final interests = item.matchedInterests.isNotEmpty
        ? item.matchedInterests
        : item.explanation.matchedInterests;
    final catColor = AppColors.forCategory(item.category);
    final effectiveRank = rankIndex ?? (item.rank > 0 ? item.rank : null);
    final isTopFive = effectiveRank != null && effectiveRank <= 5;
    final reasonText = conciseRecommendationReasonVi(
      item,
      isColdStart: isColdStart,
    );
    final areaText = placeDetail != null && placeDetail!.hasAddress
        ? placeDetail!.address!
        : (item.destination.trim().isNotEmpty ? item.destination.trim() : null);
    final distKm = (userPos != null && placeDetail != null)
        ? distanceFromUserKm(
            userPos,
            placeDetail!.latitude,
            placeDetail!.longitude,
          )
        : null;
    final localDistText =
        (distKm != null && distKm <= 50.0) ? formatDistanceKm(distKm) : null;
    final hoursText = placeDetail != null
        ? conciseOpeningHoursCardLabelVi(
            openingHours: placeDetail!.openingHours,
            provenanceSummary:
                placeDetail!.operationalProvenance?.openingHoursSummary,
            hasConflict: placeDetail!.hasDualHoursConflict,
          )
        : null;

    return AppCard(
      key: Key('reco_item_${item.placeId}'),
      elevated: true,
      backgroundColor: AppColors.surface,
      border: const BorderSide(color: AppColors.softBorder),
      onTap: () => context.push('/places/${item.placeId}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: catColor.withValues(alpha: 0.12),
                  borderRadius: AppRadius.mdRadius,
                ),
                child: Icon(
                  _categoryIcon(item.category),
                  color: catColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: AppSpacing.mdSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isTopFive) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            margin: const EdgeInsets.only(right: 6, top: 1),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.12),
                              borderRadius: AppRadius.smRadius,
                            ),
                            child: Text(
                              '#$effectiveRank',
                              style: AppTypography.caption.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            item.name,
                            style: AppTypography.h3.copyWith(fontSize: 16),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          humanizeCategoryVi(categoryLabel(item.category)),
                          style: AppTypography.label.copyWith(color: catColor),
                        ),
                        if (areaText != null)
                          Text(
                            '· $areaText',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (localDistText != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: const BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: AppRadius.pillRadius,
                  ),
                  child: Text(
                    localDistText,
                    style: AppTypography.label.copyWith(
                      color: AppColors.onPrimaryContainer,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.chevron_right, color: AppColors.textSecondary),
            ],
          ),
          if (reasonText.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              reasonText,
              style: AppTypography.bodyM,
            ),
          ],
          if (hoursText != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.schedule_rounded,
                  size: 14,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    hoursText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (interests.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final key in interests)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: const BoxDecoration(
                      color: AppColors.primaryContainer,
                      borderRadius: AppRadius.smRadius,
                    ),
                    child: Text(
                      humanizeInterestVi(interestLabel(key)),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onPrimaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

IconData _categoryIcon(String category) {
  switch (category.toLowerCase()) {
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
    case 'entertainment':
      return Icons.celebration;
    case 'nightlife':
    case 'nightlife_entertainment':
      return Icons.nightlife;
    default:
      return Icons.place;
  }
}

/// Display label for a canonical interest key (falls back to the raw key).
String interestLabel(String key) {
  for (final i in kCanonicalInterests) {
    if (i.key == key) return i.label;
  }
  return key;
}

/// Display label for a POI category slug (falls back to the raw value).
String categoryLabel(String category) {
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
