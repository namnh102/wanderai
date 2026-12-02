import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

const kGoMateMediaHttpHeaders = <String, String>{
  'User-Agent': 'GoMateTravelApp/1.0 (https://github.com/namnh102/wanderai)',
};

/// Injectable builder for place photos so production uses standard network
/// caching with Wikimedia-compliant User-Agent while tests can deterministically
/// exercise loading, error, and valid image states.
final placePhotoProviderBuilderProvider =
    Provider<ImageProvider<Object> Function(String url)>((ref) {
  return (url) => NetworkImage(url, headers: kGoMateMediaHttpHeaders);
});

/// Renders a verified place photo while explicitly distinguishing:
/// 1. Loading in flight (`Đang tải ảnh...`)
/// 2. Load failure (`Lỗi tải ảnh` + `Thử lại`)
/// (Callers handle genuinely missing photos separately with a compact frame.)
class VerifiedPlacePhotoBox extends ConsumerStatefulWidget {
  final String imageUrl;
  final String keyPrefix;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Color accentColor;
  final bool compactStatusText;

  const VerifiedPlacePhotoBox({
    super.key,
    required this.imageUrl,
    required this.keyPrefix,
    this.width,
    this.height,
    this.borderRadius,
    this.accentColor = AppColors.primary,
    this.compactStatusText = false,
  });

  @override
  ConsumerState<VerifiedPlacePhotoBox> createState() =>
      _VerifiedPlacePhotoBoxState();
}

class _VerifiedPlacePhotoBoxState extends ConsumerState<VerifiedPlacePhotoBox> {
  int _retryAttempt = 0;

  void _retryLoad(ImageProvider<Object> provider) {
    PaintingBinding.instance.imageCache.evict(provider);
    setState(() {
      _retryAttempt++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final providerBuilder = ref.watch(placePhotoProviderBuilderProvider);
    final provider = providerBuilder(widget.imageUrl);

    Widget content = SizedBox(
      width: widget.width,
      height: widget.height,
      child: DecoratedBox(
        decoration: const BoxDecoration(color: AppColors.surfaceContainer),
        child: Image(
          key: ValueKey('${widget.keyPrefix}_img_$_retryAttempt'),
          image: provider,
          fit: BoxFit.cover,
          width: widget.width,
          height: widget.height,
          frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) {
              return child;
            }
            return Container(
              key: Key('${widget.keyPrefix}_photo_loading'),
              color: AppColors.surfaceContainer,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: widget.compactStatusText ? 14 : 18,
                    height: widget.compactStatusText ? 14 : 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor:
                          AlwaysStoppedAnimation<Color>(widget.accentColor),
                    ),
                  ),
                  if (!widget.compactStatusText) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Đang tải ảnh...',
                      textAlign: TextAlign.center,
                      style: AppTypography.caption.copyWith(
                        fontSize: 10.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
          errorBuilder: (ctx, error, stackTrace) {
            return Container(
              key: Key('${widget.keyPrefix}_photo_error'),
              color: AppColors.surfaceContainer,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    size: widget.compactStatusText ? 18 : 22,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.compactStatusText ? 'Lỗi ảnh' : 'Không tải được ảnh',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      fontSize: widget.compactStatusText ? 10 : 11,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  InkWell(
                    key: Key('${widget.keyPrefix}_photo_retry'),
                    onTap: () => _retryLoad(provider),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        'Thử lại',
                        style: AppTypography.caption.copyWith(
                          fontSize: widget.compactStatusText ? 10 : 11,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    if (widget.borderRadius != null) {
      content = ClipRRect(
        borderRadius: widget.borderRadius!,
        child: content,
      );
    }
    return content;
  }
}
