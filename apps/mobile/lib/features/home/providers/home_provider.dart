import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import '../../../core/network/api_client.dart';
import '../../../core/router/app_router.dart';
import '../../auth/providers/auth_provider.dart';
import '../../location/domain/geo_distance.dart';
import '../../map/data/place_model.dart';
import '../../map/data/place_repository.dart';
import '../../map/providers/map_provider.dart';
import '../data/home_models.dart';

/// Strict spatial ceiling (km) for the "Địa điểm gần bạn" section on Home.
/// Any place beyond this radius may only appear in a separate suggestion section.
const double kHomeNearbyRadiusKm = 10.0;

class HomeState {
  final bool isLoading;
  final List<HomeDestinationItem> destinations;
  final List<PlaceModel> featuredPlaces;
  final List<PlaceModel> trendingPlaces;
  final List<PlaceModel> nearbyPlaces;
  final List<PlaceModel> outOfRegionSuggestedPlaces;
  final LatLng? nearbyAnchor;
  final String? selectedExploreCategory;
  final bool isNearbyLoading;
  final bool hasNearbyLoaded;
  final String? userDisplayName;
  final List<String> userInterests;
  final HomeRegionFilter selectedRegion;
  final bool showAllDestinations;
  final String? errorMessage;
  final bool isOfflineError;
  final String? partialBannerMessage;

  const HomeState({
    this.isLoading = true,
    this.destinations = const [],
    this.featuredPlaces = const [],
    this.trendingPlaces = const [],
    this.nearbyPlaces = const [],
    this.outOfRegionSuggestedPlaces = const [],
    this.nearbyAnchor,
    this.selectedExploreCategory,
    this.isNearbyLoading = false,
    this.hasNearbyLoaded = false,
    this.userDisplayName,
    this.userInterests = const [],
    this.selectedRegion = HomeRegionFilter.all,
    this.showAllDestinations = false,
    this.errorMessage,
    this.isOfflineError = false,
    this.partialBannerMessage,
  });

  List<HomeDestinationItem> get filteredDestinations {
    final regionKey = selectedRegion.apiValue;
    if (regionKey == null) return destinations;
    return destinations
        .where((d) => d.region?.toLowerCase() == regionKey)
        .toList();
  }

  /// Resolves the explicit fallback destination when GPS is unavailable/denied
  /// (prefers Đà Nẵng when available in the active region, else first destination).
  HomeDestinationItem? get fallbackExploreDestination {
    final pool = filteredDestinations.isNotEmpty
        ? filteredDestinations
        : destinations;
    if (pool.isEmpty) return null;
    for (final d in pool) {
      if (d.slug == 'da-nang') return d;
    }
    return pool.first;
  }

  /// Returns `nearbyPlaces` strictly verified against [currentPos] (`<= 10 km`)
  /// and sorted ascending so stale cache or cross-city outliers (e.g. `557,1 km`)
  /// can never appear inside "Địa điểm gần bạn".
  List<PlaceModel> verifiedNearbyFor(LatLng? currentPos) {
    if (currentPos == null) return const [];
    if (nearbyAnchor != null &&
        haversineKm(nearbyAnchor!, currentPos) > 1.0) {
      return const [];
    }
    final filtered = <PlaceModel>[];
    for (final p in nearbyPlaces) {
      final d = distanceFromUserKm(currentPos, p.latitude, p.longitude) ??
          p.distanceKm;
      if (d == null || d > kHomeNearbyRadiusKm) continue;
      if (selectedExploreCategory != null &&
          !matchesExploreCategory(p.categoryName, selectedExploreCategory!)) {
        continue;
      }
      filtered.add(p.copyWith(distanceKm: d));
    }
    filtered.sort((a, b) {
      final cmp = (a.distanceKm ?? double.infinity)
          .compareTo(b.distanceKm ?? double.infinity);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });
    return filtered;
  }

  List<PlaceModel> filteredFallbackPlaces() {
    if (selectedExploreCategory == null) return featuredPlaces;
    return featuredPlaces
        .where(
          (p) => matchesExploreCategory(p.categoryName, selectedExploreCategory!),
        )
        .toList();
  }

  static bool matchesExploreCategory(String? placeCat, String selected) {
    final raw = placeCat?.trim().toLowerCase();
    if (raw == null || raw.isEmpty) return false;
    final target = selected.trim().toLowerCase();
    if (raw == target) return true;
    if (target == 'restaurant') {
      return const {'restaurant', 'nhà hàng', 'food', 'market'}.contains(raw);
    }
    if (target == 'culture') {
      return const {'culture', 'museum', 'temple', 'pagoda', 'văn hóa', 'bảo tàng'}
          .contains(raw);
    }
    if (target == 'nature') {
      return const {'nature', 'park', 'thiên nhiên', 'công viên'}.contains(raw);
    }
    return false;
  }

  HomeState copyWith({
    bool? isLoading,
    List<HomeDestinationItem>? destinations,
    List<PlaceModel>? featuredPlaces,
    List<PlaceModel>? trendingPlaces,
    List<PlaceModel>? nearbyPlaces,
    List<PlaceModel>? outOfRegionSuggestedPlaces,
    LatLng? nearbyAnchor,
    String? selectedExploreCategory,
    bool? isNearbyLoading,
    bool? hasNearbyLoaded,
    String? userDisplayName,
    List<String>? userInterests,
    HomeRegionFilter? selectedRegion,
    bool? showAllDestinations,
    String? errorMessage,
    bool? isOfflineError,
    String? partialBannerMessage,
    bool clearError = false,
    bool clearPartialBanner = false,
    bool clearNearbyAnchor = false,
    bool clearExploreCategory = false,
  }) {
    return HomeState(
      isLoading: isLoading ?? this.isLoading,
      destinations: destinations ?? this.destinations,
      featuredPlaces: featuredPlaces ?? this.featuredPlaces,
      trendingPlaces: trendingPlaces ?? this.trendingPlaces,
      nearbyPlaces: nearbyPlaces ?? this.nearbyPlaces,
      outOfRegionSuggestedPlaces:
          outOfRegionSuggestedPlaces ?? this.outOfRegionSuggestedPlaces,
      nearbyAnchor:
          clearNearbyAnchor ? null : (nearbyAnchor ?? this.nearbyAnchor),
      selectedExploreCategory: clearExploreCategory
          ? null
          : (selectedExploreCategory ?? this.selectedExploreCategory),
      isNearbyLoading: isNearbyLoading ?? this.isNearbyLoading,
      hasNearbyLoaded: hasNearbyLoaded ?? this.hasNearbyLoaded,
      userDisplayName: userDisplayName ?? this.userDisplayName,
      userInterests: userInterests ?? this.userInterests,
      selectedRegion: selectedRegion ?? this.selectedRegion,
      showAllDestinations: showAllDestinations ?? this.showAllDestinations,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isOfflineError: isOfflineError ?? this.isOfflineError,
      partialBannerMessage: clearPartialBanner
          ? null
          : (partialBannerMessage ?? this.partialBannerMessage),
    );
  }
}

class HomeNotifier extends StateNotifier<HomeState> {
  final Dio _dio;
  final PlaceRepository _placeRepo;
  final bool _skipProfile;
  int _loadSeq = 0;
  int _nearbySeq = 0;

  HomeNotifier(
    this._dio,
    this._placeRepo, {
    bool autoLoad = true,
    bool skipProfile = false,
  })  : _skipProfile = skipProfile,
        super(const HomeState()) {
    if (autoLoad) {
      load();
    }
  }

  bool _isConnectionFailure(DioException e) {
    return e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout;
  }

  String _formatDioError(DioException e) {
    if (_isConnectionFailure(e)) {
      return 'Không có kết nối mạng hoặc không thể chạm tới máy chủ. Vui lòng kiểm tra kết nối và thử lại.';
    }
    final status = e.response?.statusCode;
    if (status == 401) {
      return 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.';
    }
    return 'Không thể tải dữ liệu khám phá lúc này. Vui lòng thử lại.';
  }

  Future<void> load({LatLng? userPosition}) async {
    final seq = ++_loadSeq;
    state = state.copyWith(
      isLoading: state.destinations.isEmpty,
      clearError: true,
      clearPartialBanner: true,
      isOfflineError: false,
    );

    try {
      final destFuture =
          _dio.get('/destinations', queryParameters: {'limit': 50});
      final placesFuture = _loadFeaturedPlacesSoft();
      final trendingFuture = _loadTrendingSoft();
      final profileFuture = _loadProfileSoft();

      final destResp = await destFuture;
      if (!mounted || seq != _loadSeq) return;

      final rawData = destResp.data;
      final rawItems = rawData is Map
          ? (rawData['data']?['items'] as List? ?? [])
          : const [];
      final parsedDestinations = rawItems
          .whereType<Map<String, dynamic>>()
          .map(HomeDestinationItem.fromJson)
          .toList()
        ..sort((a, b) {
          if (a.isPopular != b.isPopular) return a.isPopular ? -1 : 1;
          return b.placeCount.compareTo(a.placeCount);
        });

      final placesResult = await placesFuture;
      final trendingResult = await trendingFuture;
      final profileResult = await profileFuture;
      if (!mounted || seq != _loadSeq) return;

      state = state.copyWith(
        isLoading: false,
        destinations: parsedDestinations,
        featuredPlaces: placesResult.$1,
        trendingPlaces: trendingResult,
        partialBannerMessage: placesResult.$2,
        userDisplayName: profileResult.$1,
        userInterests: profileResult.$2,
        clearError: true,
        isOfflineError: false,
      );

      if (userPosition != null) {
        await loadNearby(userPosition);
      } else {
        HomeDestinationItem? preferredFallback;
        for (final d in parsedDestinations) {
          if (d.slug == 'da-nang') {
            preferredFallback = d;
            break;
          }
        }
        if (preferredFallback != null &&
            placesResult.$1.any(
              (p) =>
                  p.destinationName != null &&
                  p.destinationName != preferredFallback!.name,
            )) {
          // Keep mixed featuredPlaces when few items (e.g. unit test fixtures),
          // and prioritize Đà Nẵng items first when available.
          final dnFirst = [
            ...placesResult.$1
                .where((p) => p.destinationName == preferredFallback!.name),
            ...placesResult.$1
                .where((p) => p.destinationName != preferredFallback!.name),
          ];
          state = state.copyWith(featuredPlaces: dnFirst);
        }
      }
    } on DioException catch (e) {
      if (!mounted || seq != _loadSeq) return;
      final offline = _isConnectionFailure(e);
      final msg = _formatDioError(e);
      if (state.destinations.isNotEmpty) {
        state = state.copyWith(
          isLoading: false,
          isOfflineError: offline,
          partialBannerMessage: msg,
        );
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: msg,
          isOfflineError: offline,
        );
      }
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      const msg = 'Đã xảy ra lỗi không mong muốn khi tải dữ liệu khám phá.';
      if (state.destinations.isNotEmpty) {
        state = state.copyWith(
          isLoading: false,
          partialBannerMessage: msg,
        );
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: msg,
        );
      }
    }
  }

  Future<List<PlaceModel>> _loadTrendingSoft() async {
    try {
      final resp =
          await _dio.get('/places/trending', queryParameters: {'limit': 6});
      final raw = resp.data;
      final inner = raw is Map ? (raw['data'] ?? raw) : raw;
      final items =
          inner is Map ? (inner['items'] as List? ?? const []) : const [];
      return items
          .whereType<Map<String, dynamic>>()
          .map(PlaceModel.fromJson)
          .toList();
    } catch (_) {
      return const <PlaceModel>[];
    }
  }

  Future<(List<PlaceModel>, String?)> _loadFeaturedPlacesSoft() async {
    try {
      final places = await _placeRepo.getPlaces(
        page: 1,
        limit: 8,
        verifiedOnly: true,
      );
      return (places, null);
    } on DioException catch (e) {
      if (_isConnectionFailure(e)) {
        return (
          <PlaceModel>[],
          'Kết nối không ổn định, chưa tải được địa điểm xác minh.'
        );
      }
      return (<PlaceModel>[], null);
    } catch (_) {
      return (<PlaceModel>[], null);
    }
  }

  Future<(String?, List<String>)> _loadProfileSoft() async {
    if (_skipProfile) {
      return (null, const <String>[]);
    }
    try {
      final resp = await _dio.get('/users/me');
      final data = resp.data;
      if (data is! Map || data['data'] is! Map) {
        return (null, const <String>[]);
      }
      final userMap = data['data'] as Map<String, dynamic>;
      final profile = userMap['profile'];
      final rawName =
          profile is Map ? (profile['displayName'] as String?) : null;
      final trimmedName = rawName?.trim();
      final prefs = userMap['preferences'];
      final rawInterests = prefs is Map && prefs['interests'] is List
          ? List<String>.from(
              (prefs['interests'] as List).map((e) => e.toString()))
          : const <String>[];
      return (
        (trimmedName != null && trimmedName.isNotEmpty) ? trimmedName : null,
        rawInterests,
      );
    } catch (_) {
      return (null, const <String>[]);
    }
  }

  void clearNearbyForUnavailableLocation() {
    _nearbySeq++;
    if (state.nearbyPlaces.isEmpty &&
        state.outOfRegionSuggestedPlaces.isEmpty &&
        state.nearbyAnchor == null &&
        !state.isNearbyLoading) {
      return;
    }
    state = state.copyWith(
      nearbyPlaces: const [],
      outOfRegionSuggestedPlaces: const [],
      clearNearbyAnchor: true,
      isNearbyLoading: false,
      hasNearbyLoaded: false,
    );
  }

  void setExploreCategory(String? category) {
    final normalized =
        (category == null || category == 'all' || category.trim().isEmpty)
            ? null
            : category.trim();
    if (state.selectedExploreCategory == normalized) return;
    state = state.copyWith(
      selectedExploreCategory: normalized,
      clearExploreCategory: normalized == null,
    );
  }

  Future<void> loadNearby(LatLng position) async {
    final seq = ++_nearbySeq;
    final movedFar = state.nearbyAnchor != null &&
        haversineKm(state.nearbyAnchor!, position) > 0.5;
    state = state.copyWith(
      isNearbyLoading: true,
      nearbyPlaces: movedFar ? const [] : state.nearbyPlaces,
      outOfRegionSuggestedPlaces:
          movedFar ? const [] : state.outOfRegionSuggestedPlaces,
    );
    try {
      final rawNearby = await _placeRepo.getNearby(
        lat: position.latitude,
        lng: position.longitude,
        radiusKm: kHomeNearbyRadiusKm,
        limit: 16,
        verifiedOnly: true,
      );
      if (!mounted || seq != _nearbySeq) return;

      final withinRadius = <PlaceModel>[];
      final outOfRegionPool = <PlaceModel>[];
      final seenNearbyIds = <String>{};

      for (final p in rawNearby) {
        if (!seenNearbyIds.add(p.id)) continue;
        final distKm =
            distanceFromUserKm(position, p.latitude, p.longitude) ??
                p.distanceKm;
        if (distKm != null && distKm <= kHomeNearbyRadiusKm) {
          withinRadius.add(p.copyWith(distanceKm: distKm));
        } else {
          outOfRegionPool.add(
            distKm != null
                ? p.copyWith(distanceKm: distKm)
                : p.copyWith(clearDistanceKm: true),
          );
        }
      }

      withinRadius.sort((a, b) {
        final cmp = (a.distanceKm ?? double.infinity)
            .compareTo(b.distanceKm ?? double.infinity);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });

      // When the strict 10 km nearby list is sparse (< 3 places), collect
      // out-of-region suggestions separately — sorted ascending by distance so
      // closer places always appear before distant cities.
      final suggestions = <PlaceModel>[];
      if (withinRadius.length < 3) {
        final withinIds = withinRadius.map((e) => e.id).toSet();
        final seenSugIds = <String>{};
        final rawCandidates = <PlaceModel>[];
        for (final cand in [
          ...outOfRegionPool,
          ...state.trendingPlaces,
          ...state.featuredPlaces,
        ]) {
          if (withinIds.contains(cand.id) || !seenSugIds.add(cand.id)) continue;
          final distKm =
              distanceFromUserKm(position, cand.latitude, cand.longitude) ??
                  cand.distanceKm;
          if (distKm != null && distKm <= kHomeNearbyRadiusKm) {
            continue;
          }
          rawCandidates.add(
            distKm != null
                ? cand.copyWith(distanceKm: distKm)
                : cand.copyWith(clearDistanceKm: true),
          );
        }
        rawCandidates.sort((a, b) {
          final cmp = (a.distanceKm ?? double.infinity)
              .compareTo(b.distanceKm ?? double.infinity);
          return cmp != 0 ? cmp : a.id.compareTo(b.id);
        });
        suggestions.addAll(rawCandidates.take(4));
      }

      state = state.copyWith(
        nearbyPlaces: withinRadius.take(8).toList(),
        outOfRegionSuggestedPlaces: suggestions,
        nearbyAnchor: position,
        isNearbyLoading: false,
        hasNearbyLoaded: true,
      );
    } catch (_) {
      if (!mounted || seq != _nearbySeq) return;
      state = state.copyWith(
        nearbyPlaces: movedFar ? const [] : state.nearbyPlaces,
        outOfRegionSuggestedPlaces:
            movedFar ? const [] : state.outOfRegionSuggestedPlaces,
        clearNearbyAnchor: movedFar,
        isNearbyLoading: false,
        hasNearbyLoaded: true,
        partialBannerMessage:
            'Không thể cập nhật danh sách địa điểm gần bạn lúc này.',
      );
    }
  }

  /// Reset session-scoped home state on logout without triggering unauthenticated fetches.
  void resetForLogout() {
    _loadSeq++;
    _nearbySeq++;
    state = const HomeState(isLoading: false);
  }

  void setRegion(HomeRegionFilter region) {
    if (state.selectedRegion == region) return;
    state = state.copyWith(selectedRegion: region);
  }

  void toggleShowAllDestinations() {
    state = state.copyWith(showAllDestinations: !state.showAllDestinations);
  }
}

final homeProvider =
    StateNotifierProvider.autoDispose<HomeNotifier, HomeState>((ref) {
  final dio = ref.watch(apiClientProvider);
  final placeRepo = ref.watch(placeRepositoryProvider);
  final isGuest = ref.watch(guestBrowseModeProvider);
  final authIdentity = ref.watch(
    authProvider.select((s) => (s.status, s.sessionEpoch, s.userId)),
  );
  return HomeNotifier(
    dio,
    placeRepo,
    skipProfile: isGuest && authIdentity.$1 != AuthStatus.authenticated,
  );
});
