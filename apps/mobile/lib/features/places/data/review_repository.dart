import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../map/data/place_model.dart';

class PlaceReviewsPage {
  final List<PlaceReviewModel> items;
  final int total;
  final int page;
  final int limit;
  final int totalPages;

  const PlaceReviewsPage({
    required this.items,
    required this.total,
    required this.page,
    required this.limit,
    required this.totalPages,
  });
}

/// Repository for verified traveler reviews (`GET /reviews`, `GET /reviews/my`, `POST /reviews`, `DELETE /reviews/:id`).
class MyPlaceReviewItem {
  final String id;
  final String placeId;
  final String placeName;
  final String? placeCoverImage;
  final double rating;
  final String content;
  final bool trusted;
  final DateTime? createdAt;

  const MyPlaceReviewItem({
    required this.id,
    required this.placeId,
    required this.placeName,
    this.placeCoverImage,
    required this.rating,
    required this.content,
    this.trusted = true,
    this.createdAt,
  });

  factory MyPlaceReviewItem.fromJson(Map<String, dynamic> json) {
    final place = json['place'] as Map?;
    final rawPlaceId =
        (json['placeId'] as String?) ?? (place?['id'] as String?) ?? '';
    final rawPlaceName = (place?['name'] as String?)?.trim();
    return MyPlaceReviewItem(
      id: json['id'] as String? ?? '',
      placeId: rawPlaceId,
      placeName: (rawPlaceName != null && rawPlaceName.isNotEmpty)
          ? rawPlaceName
          : 'Địa điểm đã đánh giá',
      placeCoverImage: place?['coverImage'] as String?,
      rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      content: (json['content'] as String? ?? '').trim(),
      trusted: json['trusted'] as bool? ?? true,
      createdAt: json['createdAt'] is String
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
    );
  }
}

class ReviewRepository {
  final Dio _dio;

  ReviewRepository(this._dio);

  Future<List<PlaceReviewModel>> getByPlace(String placeId) async {
    final pageResult = await getPlaceReviewsPage(placeId, page: 1, limit: 20);
    return pageResult.items;
  }

  Future<PlaceReviewsPage> getPlaceReviewsPage(
    String placeId, {
    int page = 1,
    int limit = 20,
  }) async {
    final response = await _dio.get('/reviews', queryParameters: {
      'placeId': placeId,
      'page': page,
      'limit': limit,
    });
    final data = response.data;
    final inner = data is Map ? (data['data'] ?? data) : data;
    final rawItems = inner is Map
        ? (inner['items'] as List? ?? const [])
        : (inner is List ? inner : const []);
    final parsed = rawItems
        .whereType<Map>()
        .map((m) => PlaceReviewModel.fromJson(Map<String, dynamic>.from(m)))
        .where((r) => r.isPublished)
        .toList();
    final total = inner is Map
        ? ((inner['total'] as num?)?.toInt() ?? parsed.length)
        : parsed.length;
    final currentPage =
        inner is Map ? ((inner['page'] as num?)?.toInt() ?? page) : page;
    final currentLimit =
        inner is Map ? ((inner['limit'] as num?)?.toInt() ?? limit) : limit;
    final totalPages = inner is Map
        ? ((inner['totalPages'] as num?)?.toInt() ??
            (currentLimit > 0 ? ((total + currentLimit - 1) ~/ currentLimit) : 1))
        : 1;
    return PlaceReviewsPage(
      items: parsed,
      total: total,
      page: currentPage,
      limit: currentLimit,
      totalPages: totalPages < 1 ? 1 : totalPages,
    );
  }

  /// Checks `GET /reviews/my` to reconcile whether a prior submit attempt whose
  /// HTTP response dropped already created the review on the server.
  /// Prevents duplicate reviews on retry without sending non-whitelisted DTO keys.
  Future<PlaceReviewModel?> findRecentMatchingMyReview({
    required String placeId,
    required double rating,
    required String content,
    required DateTime sinceUtc,
  }) async {
    final normalizedContent = content.trim();
    if (normalizedContent.isEmpty) return null;
    final response = await _dio.get('/reviews/my', queryParameters: {
      'page': 1,
      'limit': 20,
    });
    final data = response.data;
    final inner = data is Map ? (data['data'] ?? data) : data;
    final rawItems = inner is Map ? (inner['items'] as List? ?? const []) : const [];
    final thresholdUtc = sinceUtc.toUtc().subtract(const Duration(seconds: 15));

    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final placeMap = map['place'] as Map?;
      final itemPlaceId =
          (map['placeId'] as String?) ?? (placeMap?['id'] as String?);
      if (itemPlaceId != placeId) continue;

      final model = PlaceReviewModel.fromJson(map);
      if ((model.rating - rating).abs() > 0.01) continue;
      if (model.content.trim() != normalizedContent) continue;

      if (model.createdAt != null &&
          model.createdAt!.toUtc().isBefore(thresholdUtc)) {
        continue;
      }
      return model;
    }
    return null;
  }

  Future<List<MyPlaceReviewItem>> getMyReviews({
    int page = 1,
    int limit = 20,
  }) async {
    final response = await _dio.get('/reviews/my', queryParameters: {
      'page': page,
      'limit': limit,
    });
    final data = response.data;
    final inner = data is Map ? (data['data'] ?? data) : data;
    final rawItems = inner is Map
        ? (inner['items'] as List? ?? const [])
        : (inner is List ? inner : const []);
    return rawItems
        .whereType<Map>()
        .map((m) => MyPlaceReviewItem.fromJson(Map<String, dynamic>.from(m)))
        .where((r) => r.id.isNotEmpty)
        .toList();
  }

  Future<PlaceReviewModel> createReview({
    required String placeId,
    required double rating,
    required String content,
  }) async {
    final response = await _dio.post('/reviews', data: {
      'placeId': placeId,
      'rating': rating,
      'content': content.trim(),
    });
    final data = response.data;
    final inner = data is Map ? (data['data'] ?? data) : data;
    return PlaceReviewModel.fromJson(Map<String, dynamic>.from(inner as Map));
  }
}

final reviewRepositoryProvider = Provider<ReviewRepository>((ref) {
  return ReviewRepository(ref.read(apiClientProvider));
});
