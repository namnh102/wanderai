import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/vietnamese_labels.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/rating_view.dart';
import '../../../location/domain/geo_distance.dart';
import '../../../map/data/place_model.dart';
import '../../../places/presentation/place_detail_screen.dart';

/// Compact factual place card for Home / Discover.
/// Enforces DUX-02 rating honesty and factual address/distance visibility.
class HomeVerifiedPlaceTile extends StatelessWidget {
  final PlaceModel place;
  final LatLng? userPosition;
  final VoidCallback onTap;

  const HomeVerifiedPlaceTile({
    super.key,
    required this.place,
    required this.userPosition,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final catColor = AppColors.forCategory(place.categoryName);
    final catLabel = humanizeCategoryVi(place.categoryName);
    final computedDist =
        place.distanceKm ?? distanceFromUserKm(userPosition, place.latitude, place.longitude);
    final hasPhoto =
        place.coverImage != null && place.coverImage!.startsWith('http');

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.mdSmall),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: AppRadius.mdRadius,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    catColor.withValues(alpha: 0.18),
                    catColor.withValues(alpha: 0.08),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: hasPhoto
                  ? CachedNetworkImage(
                      imageUrl: place.coverImage!,
                      fit: BoxFit.cover,
                      memCacheWidth: 192,
                      memCacheHeight: 192,
                      placeholder: (_, __) => Center(
                        child: Icon(
                          placeCategoryIcon(place.categoryName),
                          color: catColor,
                          size: 26,
                        ),
                      ),
                      errorWidget: (_, __, ___) => Center(
                        child: Icon(
                          placeCategoryIcon(place.categoryName),
                          color: catColor,
                          size: 26,
                        ),
                      ),
                    )
                  : Center(
                      child: Icon(
                        placeCategoryIcon(place.categoryName),
                        color: catColor,
                        size: 26,
                      ),
                    ),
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
                    Expanded(
                      child: Text(
                        place.name,
                        style: AppTypography.h3.copyWith(
                          fontSize: 15,
                          height: 1.34,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (computedDist != null) ...[
                      const SizedBox(width: AppSpacing.xs),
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
                          formatDistanceKm(computedDist),
                          style: AppTypography.label.copyWith(
                            color: AppColors.onPrimaryContainer,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      place.destinationName != null &&
                              place.destinationName!.isNotEmpty
                          ? '${place.destinationName} · $catLabel'
                          : catLabel,
                      style: AppTypography.caption.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (place.isVerified)
                      AppBadge(
                        key: Key('place_tile_verified_scope_${place.id}'),
                        label: place.listVerificationBadgeLabel,
                        icon: place.hasVerifiedPrice
                            ? Icons.verified_rounded
                            : Icons.where_to_vote_outlined,
                        color: AppColors.primary,
                        backgroundColor: AppColors.primaryContainer,
                      ),
                    if (!hasPhoto && !place.hasVerifiedPrice)
                      AppBadge(
                        key: Key('place_tile_missing_media_price_${place.id}'),
                        label: 'Thiếu ảnh & giá',
                        icon: Icons.info_outline_rounded,
                        color: AppColors.textSecondary,
                        backgroundColor: AppColors.surfaceContainer,
                      ),
                  ],
                ),
                if (place.dualHoursDecisionNotice != null) ...[
                  const SizedBox(height: 5),
                  Container(
                    key: Key('place_tile_hours_conflict_${place.id}'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color:
                          AppColors.warningContainer.withValues(alpha: 0.72),
                      borderRadius: AppRadius.smRadius,
                      border: Border.all(
                        color: AppColors.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.schedule_rounded,
                            size: 13,
                            color: AppColors.warning,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            place.dualHoursDecisionNotice!,
                            style: AppTypography.caption.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.warning,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 5),
                Text(
                  place.addressDisplay,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 5),
                RatingView(
                  rating: place.rating,
                  reviewCount: place.reviewCount,
                  iconSize: 13,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
