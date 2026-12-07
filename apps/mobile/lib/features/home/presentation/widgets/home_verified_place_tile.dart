import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/osm_opening_hours_vi.dart';
import '../../../../core/utils/vietnamese_labels.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/rating_view.dart';
import '../../../../core/widgets/verified_place_photo_box.dart';
import '../../../location/domain/geo_distance.dart';
import '../../../map/data/place_model.dart';
import '../../../places/presentation/place_detail_screen.dart';

/// Extracts a concise area label (district/ward + city) for Explore cards.
String formatPlaceAreaLabel(PlaceModel place) {
  final city = place.destinationName?.trim();
  if (place.hasAddress) {
    final parts = place.address!
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      final subArea = parts.length >= 3 ? parts[parts.length - 2] : parts.first;
      if (city != null &&
          city.isNotEmpty &&
          subArea.toLowerCase() != city.toLowerCase()) {
        return '$subArea, $city';
      }
      return parts.sublist(parts.length - 2).join(', ');
    }
  }
  if (city != null && city.isNotEmpty) return city;
  return 'Khu vực xác minh OSM';
}

/// Compact factual place card for Home / Discover.
/// Prioritizes: 1) Tên, 2) Khu vực, 3) Lý do gợi ý ngắn gọn, and
/// 4) Thông tin giúp quyết định (khoảng cách hoặc giờ mở cửa tiếng Việt).
class HomeVerifiedPlaceTile extends StatelessWidget {
  final PlaceModel place;
  final LatLng? userPosition;
  final VoidCallback onTap;
  final String? selectionReason;

  const HomeVerifiedPlaceTile({
    super.key,
    required this.place,
    required this.userPosition,
    required this.onTap,
    this.selectionReason,
  });

  @override
  Widget build(BuildContext context) {
    final catColor = AppColors.forCategory(place.categoryName);
    final catLabel = humanizeCategoryVi(place.categoryName);
    final computedDist = userPosition != null
        ? distanceFromUserKm(userPosition, place.latitude, place.longitude)
        : null;
    final photoUrl = place.primaryVerifiedPhotoUrl;
    final hasPhoto = photoUrl != null;
    final attribution = place.imageAttributionLine;
    final areaLabel = formatPlaceAreaLabel(place);
    final hoursCue = conciseOpeningHoursCardLabelVi(
      openingHours: place.openingHours,
      provenanceSummary: place.operationalProvenance?.openingHoursSummary,
      hasConflict: place.hasDualHoursConflict,
    );
    final String? conciseReason = selectionReason;

    return Semantics(
      button: true,
      label: '${place.name}, $areaLabel, $catLabel',
      child: AppCard(
        onTap: onTap,
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.mdSmall,
          vertical: hasPhoto ? AppSpacing.mdSmall : AppSpacing.sm + 2,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasPhoto)
              VerifiedPlacePhotoBox(
                key: Key('place_tile_photo_${place.id}'),
                imageUrl: photoUrl,
                keyPrefix: 'place_tile_${place.id}',
                width: 72,
                height: 72,
                borderRadius: AppRadius.mdRadius,
                accentColor: catColor,
                compactStatusText: true,
              )
            else
              Container(
                key: Key('place_tile_compact_no_photo_${place.id}'),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: catColor.withValues(alpha: 0.12),
                  borderRadius: AppRadius.smRadius,
                ),
                alignment: Alignment.center,
                child: Icon(
                  placeCategoryIcon(place.categoryName),
                  color: catColor,
                  size: 22,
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
                            height: 1.32,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (computedDist != null) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Container(
                          key: Key('place_tile_distance_${place.id}'),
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
                  const SizedBox(height: 3),
                  Text(
                    '$areaLabel · $catLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (conciseReason != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      conciseReason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.primaryDeep,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (hoursCue != null) ...[
                    const SizedBox(height: 3),
                    Row(
                      key: Key('place_tile_opening_hours_${place.id}'),
                      children: [
                        const Icon(
                          Icons.schedule_rounded,
                          size: 13,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            hoursCue,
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
                  const SizedBox(height: 4),
                  Text(
                    place.addressDisplay,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      RatingView(
                        rating: place.rating,
                        reviewCount: place.reviewCount,
                        iconSize: 13,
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
                        )
                      else if (!hasPhoto)
                        AppBadge(
                          key: Key('place_tile_missing_photo_${place.id}'),
                          label: 'Chưa có ảnh',
                          icon: Icons.hide_image_outlined,
                          color: AppColors.textSecondary,
                          backgroundColor: AppColors.surfaceContainer,
                        ),
                    ],
                  ),
                  if (attribution != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      attribution,
                      key: Key('place_tile_photo_attribution_${place.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption.copyWith(
                        fontSize: 10.5,
                        color: AppColors.textTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
