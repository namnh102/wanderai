import 'package:flutter/material.dart';
import 'app_colors.dart';

/// GoMate Typography System.
/// Source of truth: docs/design/gomate-design-system-ux-spec-v1.md Section 3.3
class AppTypography {
  AppTypography._();

  static const String primaryFontFamily = 'Roboto';

  static const List<String> fontFallback = [
    'Be Vietnam Pro',
    'Roboto',
    'Noto Sans',
    'Segoe UI',
    'sans-serif',
  ];

  static const TextStyle display = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    letterSpacing: -0.3,
    height: 1.32,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle h1 = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 22,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    letterSpacing: -0.2,
    height: 1.34,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle h2 = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 19,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    letterSpacing: -0.15,
    height: 1.36,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle h3 = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: AppColors.textPrimary,
    height: 1.38,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle bodyL = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w400,
    color: AppColors.textPrimary,
    height: 1.5,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle bodyM = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: AppColors.textPrimary,
    height: 1.48,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle bodyS = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.textSecondary,
    height: 1.44,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle label = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
    letterSpacing: 0.1,
    height: 1.35,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle eyebrow = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: AppColors.primary,
    letterSpacing: 0.5,
    height: 1.35,
    fontFamilyFallback: fontFallback,
  );

  /// Readable provenance/source caption — smaller than 14px body yet high-contrast (`textSecondary`).
  static const TextStyle caption = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
    height: 1.4,
    fontFamilyFallback: fontFallback,
  );

  static const TextStyle button = TextStyle(
    fontFamily: primaryFontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: AppColors.onPrimary,
    letterSpacing: 0.15,
    height: 1.3,
    fontFamilyFallback: fontFallback,
  );
}
