import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

String formatVietnameseRatingNumber(double value) =>
    value.toStringAsFixed(1).replaceAll('.', ',');

String formatVietnameseRatingSummary(double? rating, int? reviewCount) {
  if (rating == null ||
      rating <= 0 ||
      (reviewCount != null && reviewCount <= 0)) {
    return 'Chưa có đánh giá';
  }
  final formatted = formatVietnameseRatingNumber(rating);
  if (reviewCount != null && reviewCount > 0) {
    return '$formatted ($reviewCount)';
  }
  return formatted;
}

/// Rating display component enforcing GoMate Data/UX Integrity Rule DUX-02.
/// Never fabricates rating or defaults to 4.5/0.0.
/// Uses unified Vietnamese format across list cards, detail screen, and all-reviews screen:
/// 0 reviews -> "Chưa có đánh giá", 5 reviews -> "4,2 (5)", 6 reviews -> "4,0 (6)".
class RatingView extends StatelessWidget {
  final double? rating;
  final int? reviewCount;
  final double iconSize;

  const RatingView({
    super.key,
    required this.rating,
    this.reviewCount,
    this.iconSize = 14.0,
  });

  @override
  Widget build(BuildContext context) {
    final hasValidRating = rating != null &&
        rating! > 0 &&
        (reviewCount == null || reviewCount! > 0);
    if (!hasValidRating) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.star_border,
            size: iconSize,
            color: AppColors.textTertiary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              'Chưa có đánh giá',
              style: AppTypography.bodyS.copyWith(
                color: AppColors.textTertiary,
                fontSize: iconSize - 2,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.star_rounded,
          size: iconSize + 2,
          color: Colors.amber,
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            formatVietnameseRatingSummary(rating, reviewCount),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.label.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: iconSize - 1,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
