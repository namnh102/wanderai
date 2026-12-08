import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../data/place_model.dart';

IconData resolvePlaceCategoryIcon(String? category) {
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
    default:
      return Icons.place;
  }
}

/// Map pin widget that displays the place's real photo ONLY when explicit
/// usage license metadata exists ([PlaceModel.licensedPinPhotoUrl]); otherwise
/// (or when offline / image load fails) falls back cleanly to the place's
/// category icon.
class PlaceMapPin extends StatelessWidget {
  final String placeId;
  final String placeName;
  final String? categoryName;
  final String? licensedPhotoUrl;
  final bool isSelected;
  final VoidCallback? onTap;

  const PlaceMapPin({
    super.key,
    required this.placeId,
    required this.placeName,
    this.categoryName,
    this.licensedPhotoUrl,
    this.isSelected = false,
    this.onTap,
  });

  factory PlaceMapPin.fromPlace({
    Key? key,
    required PlaceModel place,
    bool isSelected = false,
    VoidCallback? onTap,
  }) {
    return PlaceMapPin(
      key: key,
      placeId: place.id,
      placeName: place.name,
      categoryName: place.categoryName,
      licensedPhotoUrl: place.licensedPinPhotoUrl,
      isSelected: isSelected,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forCategory(categoryName);
    final photoUrl = licensedPhotoUrl?.trim();
    final hasLicensedPhoto = photoUrl != null && photoUrl.startsWith('http');
    final iconData = resolvePlaceCategoryIcon(categoryName);

    final fallbackIcon = Icon(
      iconData,
      key: Key('map_pin_category_icon_$placeId'),
      color: Colors.white,
      size: isSelected ? 22 : 16,
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: '$placeName, chạm để xem địa chỉ và chỉ đường',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: isSelected ? color : color.withValues(alpha: 0.92),
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected ? Colors.white : Colors.white70,
              width: isSelected ? 3 : 2,
            ),
            boxShadow: isSelected
                ? [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8)]
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 4,
                    ),
                  ],
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: hasLicensedPhoto
              ? ClipOval(
                  key: Key('map_pin_licensed_photo_$placeId'),
                  child: Image.network(
                    photoUrl,
                    fit: BoxFit.cover,
                    width: isSelected ? 48 : 36,
                    height: isSelected ? 48 : 36,
                    errorBuilder: (_, __, ___) => fallbackIcon,
                  ),
                )
              : fallbackIcon,
        ),
      ),
    );
  }
}
