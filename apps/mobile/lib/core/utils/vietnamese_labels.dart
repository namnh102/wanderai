/// Shared Vietnamese display labels for internal category, interest, and travel-style slugs.
/// Prevents raw English enum/slug tokens (e.g. `museum`, `attraction`, `culture_history`, `COMFORT`)
/// from leaking onto customer-facing screens.
library;

String humanizeCategoryVi(String? raw) {
  final cleaned = raw?.trim() ?? '';
  if (cleaned.isEmpty) return 'Địa điểm';
  switch (cleaned.toLowerCase()) {
    case 'attraction':
    case 'sightseeing':
    case 'landmark':
      return 'Tham quan';
    case 'museum':
      return 'Bảo tàng';
    case 'restaurant':
    case 'food':
    case 'dining':
      return 'Nhà hàng';
    case 'cafe':
    case 'coffee':
      return 'Cà phê';
    case 'hotel':
    case 'accommodation':
    case 'lodging':
      return 'Khách sạn';
    case 'temple':
    case 'pagoda':
    case 'shrine':
      return 'Đền/Chùa';
    case 'beach':
    case 'island':
      return 'Biển';
    case 'park':
      return 'Công viên';
    case 'market':
    case 'shopping':
      return 'Chợ';
    case 'entertainment':
      return 'Giải trí';
    case 'nightlife':
    case 'nightlife_entertainment':
      return 'Giải trí về đêm';
    case 'culture':
    case 'culture_history':
    case 'heritage':
      return 'Văn hóa';
    case 'nature':
    case 'nature_outdoor':
      return 'Thiên nhiên';
    default:
      return cleaned;
  }
}

String humanizeInterestVi(String raw) {
  final cleaned = raw.trim();
  if (cleaned.isEmpty) return '';
  switch (cleaned.toLowerCase()) {
    case 'museum':
      return 'Bảo tàng';
    case 'culture':
    case 'culture_history':
    case 'history':
      return 'Văn hóa & Lịch sử';
    case 'food':
    case 'food_cuisine':
    case 'cuisine':
    case 'culinary':
    case 'restaurant':
      return 'Ẩm thực';
    case 'nature':
    case 'nature_outdoor':
    case 'outdoor':
      return 'Thiên nhiên';
    case 'beach':
    case 'beach_island':
      return 'Biển đảo';
    case 'photography':
    case 'photo':
      return 'Chụp ảnh';
    case 'shopping':
    case 'market':
      return 'Mua sắm';
    case 'nightlife':
    case 'nightlife_entertainment':
    case 'entertainment':
      return 'Giải trí về đêm';
    case 'spiritual':
    case 'temple':
    case 'pagoda':
      return 'Tâm linh';
    case 'adventure':
      return 'Khám phá';
    case 'relaxation':
    case 'wellness':
      return 'Nghỉ dưỡng';
    case 'attraction':
      return 'Tham quan';
    case 'cafe':
      return 'Cà phê';
    default:
      return cleaned;
  }
}

String humanizeTravelStyleVi(String? raw) {
  final cleaned = raw?.trim() ?? '';
  if (cleaned.isEmpty) return 'Tự do';
  switch (cleaned.toLowerCase()) {
    case 'comfort':
    case 'balanced':
      return 'Thoải mái';
    case 'budget':
    case 'economy':
      return 'Tiết kiệm';
    case 'backpacker':
      return 'Tự túc';
    case 'luxury':
    case 'premium':
      return 'Cao cấp';
    case 'family':
      return 'Gia đình';
    case 'adventure':
      return 'Trải nghiệm';
    case 'solo':
      return 'Đi một mình';
    case 'couple':
      return 'Cặp đôi';
    default:
      return cleaned;
  }
}

/// Replaces parenthetical or standalone English category slugs sometimes emitted by LLM replies
/// (e.g. `(museum)` -> `(Bảo tàng)`, `[attraction]` -> `[Tham quan]`).
String humanizeEmbeddedCategoryTokensVi(String text) {
  if (text.isEmpty) return text;
  const slugMap = <String, String>{
    'museum': 'Bảo tàng',
    'attraction': 'Tham quan',
    'restaurant': 'Nhà hàng',
    'cafe': 'Cà phê',
    'market': 'Chợ',
    'hotel': 'Khách sạn',
    'temple': 'Đền/Chùa',
    'pagoda': 'Đền/Chùa',
    'beach': 'Biển',
    'park': 'Công viên',
    'nightlife_entertainment': 'Giải trí về đêm',
    'culture_history': 'Văn hóa & Lịch sử',
    'food_cuisine': 'Ẩm thực',
    'nature_outdoor': 'Thiên nhiên',
    'beach_island': 'Biển đảo',
  };
  var out = text;
  slugMap.forEach((slug, viLabel) {
    out = out.replaceAllMapped(
      RegExp(
        r'(\(|\[\s*|danh\s*mục\s*:\s*|loại\s*hình\s*:\s*|category\s*:\s*)' +
            RegExp.escape(slug) +
            r'(\)|\s*\])?',
        caseSensitive: false,
      ),
      (m) {
        final prefix = m.group(1) ?? '';
        final suffix = m.group(2) ?? '';
        final normalizedPrefix = prefix.toLowerCase().startsWith('category')
            ? 'Loại hình: '
            : prefix;
        return '$normalizedPrefix$viLabel$suffix';
      },
    );
  });
  return out;
}
