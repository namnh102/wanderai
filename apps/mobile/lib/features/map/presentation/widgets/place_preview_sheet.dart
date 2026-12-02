import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/rating_view.dart';
import '../../../../core/widgets/responsive_wrapper.dart';
import '../../data/place_model.dart';
import '../../../location/domain/geo_distance.dart';

/// Bottom sheet showing place preview when a marker is tapped.
/// Follows GoMate Design Spec Section 6.8 & Rating Integrity DUX-02.
class PlacePreviewSheet extends StatelessWidget {
  final PlaceModel place;
  final VoidCallback onClose;
  /// When provided, a "Xem chi tiết" action navigates to the Place Detail screen.
  final VoidCallback? onViewDetail;
  /// When provided, a "Chỉ đường" action opens the shared route/travel-mode sheet.
  final VoidCallback? onDirections;

  /// Distance from the user's real current position. `null` means unknown and
  /// renders "Khoảng cách chưa xác định" (never a server/default-centre value).
  final double? distanceKm;

  const PlacePreviewSheet({
    super.key,
    required this.place,
    required this.onClose,
    this.onViewDetail,
    this.onDirections,
    this.distanceKm,
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomPadding = mq.padding.bottom;
    final screenHeight = mq.size.height;
    final maxSheetHeight = math.max(
      200.0,
      math.min(screenHeight * 0.51, 304.0 + bottomPadding),
    );
    final catColor = AppColors.forCategory(place.categoryName);

    return ResponsiveWrapper(
      maxWidth: 540.0,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        padding: EdgeInsets.only(
          left: AppSpacing.md,
          right: AppSpacing.md,
          top: AppSpacing.mdSmall,
          bottom: bottomPadding + AppSpacing.mdSmall,
        ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.sheetRadius,
          border: Border.all(color: AppColors.softBorder, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.softBorder,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.mdSmall),

                    // Header row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Category icon
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          decoration: BoxDecoration(
                            color: catColor.withValues(alpha: 0.12),
                            borderRadius: AppRadius.smRadius,
                          ),
                          child: Icon(
                            _categoryIcon(place.categoryName),
                            color: catColor,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.mdSmall),

                        // Name and category
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                place.name,
                                style: AppTypography.h3.copyWith(fontSize: 16),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              if (place.categoryName != null)
                                Text(
                                  _categoryLabel(place.categoryName!),
                                  style: AppTypography.bodyS.copyWith(
                                    color: catColor,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),

                        // Close button
                        IconButton(
                          onPressed: onClose,
                          icon: const Icon(Icons.close, size: 20),
                          color: AppColors.textSecondary,
                          style: IconButton.styleFrom(
                            padding: const EdgeInsets.all(4),
                            minimumSize: const Size(32, 32),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: AppSpacing.mdSmall),

                    // Info chips row
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Honest Rating
                        RatingView(
                          rating: place.rating,
                          reviewCount: place.reviewCount,
                        ),

                        // Distance — only from the user's real position, else honest unavailable
                        _InfoChip(
                          key: const Key('place_preview_distance'),
                          icon: Icons.near_me,
                          label: distanceLabel(distanceKm),
                          color: distanceKm == null
                              ? AppColors.textTertiary
                              : AppColors.primary,
                        ),

                        // Verified badge + explicit scope
                        if (place.isVerified) ...[
                          AppBadge.verified(),
                          _InfoChip(
                            icon: Icons.where_to_vote_outlined,
                            label: place.hasVerifiedPrice
                                ? 'Vị trí & giá vé'
                                : 'Định danh vị trí OSM',
                            color: AppColors.textSecondary,
                          ),
                        ],

                        // Destination
                        if (place.destinationName != null)
                          _InfoChip(
                            icon: Icons.location_city,
                            label: place.destinationName!,
                            color: AppColors.textSecondary,
                          ),
                      ],
                    ),

                    if (place.dualHoursDecisionNotice != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        key: const Key('place_preview_hours_conflict_notice'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: 6,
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
                                size: 14,
                                color: AppColors.warning,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                place.dualHoursDecisionNotice!,
                                style: AppTypography.caption.copyWith(
                                  color: AppColors.warning,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (!place.hasVerifiedPhoto &&
                        !place.hasVerifiedPrice) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Đã định danh vị trí trên OpenStreetMap; hiện còn thiếu ảnh và thông tin giá.',
                        key: const Key(
                          'place_preview_missing_media_price_notice',
                        ),
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],

                    // Address — same factual semantics as Place Detail (never composed from name/city)
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      key: const Key('place_preview_address'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 15,
                          color: AppColors.textTertiary,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            place.addressDisplay,
                            style: place.hasAddress
                                ? AppTypography.bodyS
                                : AppTypography.bodyS
                                    .copyWith(color: AppColors.textTertiary),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: AppSpacing.sm),

                    // Coordinates
                    if (place.hasCoordinates)
                      Text(
                        '${place.latitude!.toStringAsFixed(5)}, ${place.longitude!.toStringAsFixed(5)}',
                        style: AppTypography.bodyS.copyWith(
                          color: AppColors.textTertiary,
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                  ],
                ),
              ),
            ),

            if (onViewDetail != null || onDirections != null) ...[
              const SizedBox(height: AppSpacing.mdSmall),
              if (onViewDetail != null && onDirections != null)
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        key: const Key('place_preview_view_detail'),
                        text: 'Xem chi tiết',
                        icon: Icons.arrow_forward,
                        variant: AppButtonVariant.tonal,
                        isCompact: true,
                        onPressed: onViewDetail,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: AppButton(
                        key: const Key('place_preview_directions'),
                        text: 'Chỉ đường',
                        icon: Icons.directions,
                        variant: AppButtonVariant.primary,
                        isCompact: true,
                        onPressed: onDirections,
                      ),
                    ),
                  ],
                )
              else if (onViewDetail != null)
                AppButton(
                  key: const Key('place_preview_view_detail'),
                  text: 'Xem chi tiết',
                  icon: Icons.arrow_forward,
                  variant: AppButtonVariant.tonal,
                  isCompact: true,
                  onPressed: onViewDetail,
                )
              else
                AppButton(
                  key: const Key('place_preview_directions'),
                  text: 'Chỉ đường',
                  icon: Icons.directions,
                  variant: AppButtonVariant.primary,
                  isCompact: true,
                  onPressed: onDirections,
                ),
            ],
          ],
        ),
      ),
    );
  }

  IconData _categoryIcon(String? category) {
    switch (category?.toLowerCase()) {
      case 'attraction': return Icons.attractions;
      case 'restaurant': return Icons.restaurant;
      case 'hotel': return Icons.hotel;
      case 'temple': case 'pagoda': return Icons.temple_buddhist;
      case 'beach': return Icons.beach_access;
      case 'museum': case 'culture': return Icons.museum;
      case 'park': case 'nature': return Icons.park;
      case 'market': return Icons.store;
      case 'cafe': return Icons.local_cafe;
      case 'nightlife': case 'nightlife_entertainment': return Icons.nightlife;
      default: return Icons.place;
    }
  }

  String _categoryLabel(String category) {
    switch (category.toLowerCase()) {
      case 'attraction': return 'Tham quan';
      case 'restaurant': return 'Nhà hàng';
      case 'hotel': return 'Khách sạn';
      case 'temple': case 'pagoda': return 'Đền/Chùa';
      case 'beach': return 'Biển';
      case 'museum': return 'Bảo tàng';
      case 'park': return 'Công viên';
      case 'market': return 'Chợ';
      case 'cafe': return 'Cà phê';
      case 'entertainment': return 'Giải trí';
      case 'nightlife': case 'nightlife_entertainment': return 'Giải trí về đêm';
      case 'culture': return 'Văn hóa';
      case 'nature': return 'Thiên nhiên';
      default: return category;
    }
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _InfoChip({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: AppRadius.smRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.label.copyWith(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
