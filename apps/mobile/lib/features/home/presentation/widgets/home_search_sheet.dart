import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_error_state.dart';
import '../../../../core/widgets/app_loading.dart';
import '../../../../core/widgets/app_search_bar.dart';
import '../../../../core/widgets/responsive_wrapper.dart';
import '../../../location/domain/geo_distance.dart';
import '../../../location/providers/user_location_provider.dart';
import '../../../map/data/place_model.dart';
import '../../../map/providers/map_provider.dart';
import '../../../places/providers/review_draft_provider.dart';
import '../../providers/home_provider.dart';
import 'home_verified_place_tile.dart';

/// Opens a live Home search sheet backed by `GET /places` & `/places/nearby`,
/// supporting both keyword queries and natural Vietnamese intents such as
/// `"tôi muốn ăn gần đây"`.
Future<void> showHomeSearchSheet(
  BuildContext context, {
  String? initialQuery,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _HomeSearchSheet(initialQuery: initialQuery),
  );
}

class _ParsedSearchIntent {
  final String? inferredCategory;
  final bool wantsNearby;
  final String residualKeyword;

  const _ParsedSearchIntent({
    required this.inferredCategory,
    required this.wantsNearby,
    required this.residualKeyword,
  });
}

_ParsedSearchIntent _parseSearchIntent(String rawQuery) {
  var folded = MapNotifier.foldVietnameseSearch(rawQuery)
      .replaceAll(RegExp(r'[^\w\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  final wantsNearby = RegExp(
    r'\b(gan day|gan ban|quanh day|quanh ban|o gan|gan nhat)\b',
  ).hasMatch(folded);

  String? category;
  if (RegExp(r'\b(an uong|muon an|an gi|quan an|nha hang|am thuc|an trua|an toi|an sang)\b')
          .hasMatch(folded) ||
      (wantsNearby && RegExp(r'\b(an|mon)\b').hasMatch(folded))) {
    category = 'restaurant';
  } else if (RegExp(r'\b(ca phe|cafe|coffee|tra quan|uong nuoc)\b')
          .hasMatch(folded) &&
      wantsNearby) {
    category = 'cafe';
  } else if (RegExp(r'\b(tham quan|di choi|diem den)\b').hasMatch(folded) &&
      wantsNearby) {
    category = 'attraction';
  }

  var residual = folded;
  for (final phrase in const [
    'toi muon an gan day',
    'toi muon tim',
    'toi muon an',
    'toi muon uong',
    'toi muon di',
    'muon an gan day',
    'an uong gan day',
    'quan an gan day',
    'nha hang gan day',
    'ca phe gan day',
    'tham quan gan day',
    'dia diem gan day',
    'tim quan',
    'tim nha hang',
    'gan day',
    'gan ban',
    'quanh day',
    'cho toi',
    'toi muon',
    'an gi',
  ]) {
    residual = residual.replaceAll(phrase, ' ');
  }
  residual = residual.replaceAll(RegExp(r'\s+'), ' ').trim();

  return _ParsedSearchIntent(
    inferredCategory: category,
    wantsNearby: wantsNearby,
    residualKeyword: residual,
  );
}

class _HomeSearchSheet extends ConsumerStatefulWidget {
  final String? initialQuery;

  const _HomeSearchSheet({this.initialQuery});

  @override
  ConsumerState<_HomeSearchSheet> createState() => _HomeSearchSheetState();
}

class _HomeSearchSheetState extends ConsumerState<_HomeSearchSheet> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _debounce;
  bool _loading = false;
  String? _error;
  String _submittedQuery = '';
  String? _inferredCategory;
  bool _usedIntentFallbackWithoutGps = false;
  List<PlaceModel> _results = const [];

  @override
  void initState() {
    super.initState();
    final initQ = widget.initialQuery?.trim() ?? '';
    if (initQ.isNotEmpty) {
      _controller.text = initQ;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _search(initQ);
        }
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _submittedQuery = '';
        _inferredCategory = null;
        _usedIntentFallbackWithoutGps = false;
        _results = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  List<PlaceModel> _sortByDistanceWhenAvailable(
    List<PlaceModel> items,
    LatLng? userPos,
  ) {
    if (userPos == null || items.length < 2) return items;
    final withDist = items.map((p) {
      final d =
          distanceFromUserKm(userPos, p.latitude, p.longitude) ?? p.distanceKm;
      return d != null ? p.copyWith(distanceKm: d) : p;
    }).toList();
    withDist.sort((a, b) {
      final da =
          distanceFromUserKm(userPos, a.latitude, a.longitude) ??
              a.distanceKm ??
              double.infinity;
      final db =
          distanceFromUserKm(userPos, b.latitude, b.longitude) ??
              b.distanceKm ??
              double.infinity;
      final cmp = da.compareTo(db);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });
    return withDist;
  }

  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.isEmpty || !mounted) return;
    final intent = _parseSearchIntent(q);
    setState(() {
      _loading = true;
      _error = null;
      _submittedQuery = q;
      _inferredCategory = intent.inferredCategory;
      _usedIntentFallbackWithoutGps = false;
    });
    try {
      final repo = ref.read(placeRepositoryProvider);
      final userPos = ref.read(userLocationProvider).position;
      List<PlaceModel> items = const [];

      final isPureIntentQuery = intent.residualKeyword.isEmpty &&
          (intent.wantsNearby || intent.inferredCategory != null);

      if (isPureIntentQuery && userPos != null) {
        final nearby = await repo.getNearby(
          lat: userPos.latitude,
          lng: userPos.longitude,
          radiusKm: 15.0,
          limit: 30,
          verifiedOnly: true,
        );
        items = intent.inferredCategory != null
            ? nearby
                .where(
                  (p) => HomeState.matchesExploreCategory(
                    p.categoryName,
                    intent.inferredCategory!,
                  ),
                )
                .toList()
            : nearby;
        if (items.isEmpty && intent.inferredCategory != null) {
          items = await repo.getPlaces(
            category: intent.inferredCategory,
            verifiedOnly: true,
            limit: 20,
          );
        }
      } else if (isPureIntentQuery && userPos == null) {
        _usedIntentFallbackWithoutGps = intent.wantsNearby;
        final fallbackDestId =
            ref.read(homeProvider).fallbackExploreDestination?.id;
        items = await repo.getPlaces(
          category: intent.inferredCategory,
          destinationId: fallbackDestId,
          verifiedOnly: true,
          limit: 20,
        );
        if (items.isEmpty) {
          items = await repo.getPlaces(
            category: intent.inferredCategory,
            verifiedOnly: true,
            limit: 20,
          );
        }
      } else {
        items = await repo.getPlaces(
          search: intent.residualKeyword.isNotEmpty && intent.wantsNearby
              ? intent.residualKeyword
              : q,
          category: intent.inferredCategory,
          verifiedOnly: true,
          limit: 24,
        );
        if (items.isEmpty && intent.inferredCategory != null) {
          items = await repo.getPlaces(
            search: q,
            verifiedOnly: true,
            limit: 24,
          );
        }
      }

      if (!mounted || _submittedQuery != q) return;
      final ordered = _sortByDistanceWhenAvailable(items, userPos);
      setState(() {
        _results = ordered;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _submittedQuery != q) return;
      setState(() {
        _error = 'Không thể tìm kiếm địa điểm lúc này. Vui lòng thử lại.';
        _loading = false;
      });
    }
  }

  Future<void> _enableGpsAndRefresh() async {
    final pos = await ref.read(userLocationProvider.notifier).request();
    if (!mounted) return;
    if (pos != null) {
      unawaited(ref.read(homeProvider.notifier).loadNearby(pos));
      if (_submittedQuery.isNotEmpty) {
        await _search(_submittedQuery);
      }
    }
  }

  void _handoffToMap(String query) {
    final q = query.trim();
    final userPos = ref.read(userLocationProvider).position;
    final notifier = ref.read(mapProvider.notifier);
    Navigator.of(context).pop();
    if (_inferredCategory != null && userPos != null && _results.isNotEmpty) {
      notifier.syncFromExploreNearby(
        center: userPos,
        radiusKm: 15.0,
        category: _inferredCategory,
        preloadedPlaces: _results,
      );
    } else if (q.isNotEmpty) {
      notifier.syncFromExploreSearch(
        query: q,
        category: _inferredCategory,
        preloadedPlaces: _results,
      );
    }
    context.go('/map');
  }

  @override
  Widget build(BuildContext context) {
    final locationState = ref.watch(userLocationProvider);
    final userPos = locationState.position;
    final sheetHeight = MediaQuery.of(context).size.height * 0.85;

    return ResponsiveWrapper(
      maxWidth: 680.0,
      fillHeight: false,
      child: Container(
        height: sheetHeight,
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.sheetRadius,
        ),
        child: Column(
          children: [
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: 40,
              height: 4,
              decoration: const BoxDecoration(
                color: AppColors.border,
                borderRadius: AppRadius.pillRadius,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.mdSmall,
                AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: AppSearchBar(
                      key: const Key('home_search_sheet_input'),
                      controller: _controller,
                      autofocus: _submittedQuery.isEmpty,
                      hintText: 'Tìm quán ăn gần đây, bảo tàng, cà phê...',
                      onChanged: _onChanged,
                      onSubmitted: _search,
                      onClear: () {
                        _controller.clear();
                        _onChanged('');
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  IconButton(
                    key: const Key('home_search_sheet_close_button'),
                    tooltip: 'Đóng',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (_controller.text.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.xs,
                ),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('home_search_handoff_map_button'),
                    onPressed: () => _handoffToMap(_controller.text),
                    icon: const Icon(Icons.map_outlined, size: 16),
                    label: const Text('Mở cùng bộ lọc trên Bản đồ'),
                  ),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _buildBody(userPos, locationState),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(LatLng? userPos, UserLocationState locationState) {
    if (_submittedQuery.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Gợi ý tìm kiếm nhanh', style: AppTypography.h3),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final term in const [
                  'Tôi muốn ăn gần đây',
                  'Cà phê gần đây',
                  'Bảo tàng',
                  'Biển Mỹ Khê',
                  'Bánh xèo',
                ])
                  ActionChip(
                    key: Key('home_search_quick_$term'),
                    label: Text(term),
                    onPressed: () {
                      _controller.text = term;
                      _search(term);
                    },
                  ),
              ],
            ),
          ],
        ),
      );
    }
    if (_loading) {
      return const AppLoading(message: 'Đang tìm địa điểm xác minh...');
    }
    if (_error != null) {
      return AppErrorState(
        message: _error!,
        onRetry: () => _search(_submittedQuery),
      );
    }
    if (_results.isEmpty) {
      return AppEmptyState(
        icon: Icons.search_off_rounded,
        title: 'Không tìm thấy kết quả',
        description:
            'Chưa có địa điểm xác minh phù hợp với "$_submittedQuery". Hãy thử từ khóa ngắn hơn hoặc mở trên Bản đồ.',
        actionLabel: 'Thử tìm trên Bản đồ',
        onAction: () => _handoffToMap(_submittedQuery),
      );
    }
    return ListView.separated(
      key: const PageStorageKey<String>('home_search_results_list'),
      controller: _scrollController,
      padding: const EdgeInsets.all(AppSpacing.md),
      itemCount: _results.length +
          1 +
          (_usedIntentFallbackWithoutGps ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (ctx, rawIdx) {
        if (_usedIntentFallbackWithoutGps && rawIdx == 0) {
          final fallbackCity =
              ref.read(homeProvider).fallbackExploreDestination?.name ??
                  'Đà Nẵng';
          return Container(
            key: const Key('home_search_enable_gps_notice'),
            padding: const EdgeInsets.all(AppSpacing.sm + 2),
            decoration: BoxDecoration(
              color: AppColors.primaryContainer.withValues(alpha: 0.55),
              borderRadius: AppRadius.mdRadius,
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.my_location_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Chưa bật vị trí — đang gợi ý quán tại $fallbackCity. Bật vị trí để xếp quán gần bạn nhất.',
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('home_search_enable_gps_button'),
                  onPressed:
                      locationState.status == UserLocationStatus.requesting
                          ? null
                          : _enableGpsAndRefresh,
                  child: const Text('Bật vị trí'),
                ),
              ],
            ),
          );
        }
        final idx =
            _usedIntentFallbackWithoutGps ? rawIdx - 1 : rawIdx;
        if (idx == _results.length) {
          return AppButton(
            text: 'Mở tất cả trên Bản đồ',
            variant: AppButtonVariant.tonal,
            icon: Icons.map_outlined,
            onPressed: () => _handoffToMap(_submittedQuery),
          );
        }
        final place = _results[idx];
        return HomeVerifiedPlaceTile(
          key: Key('home_search_result_${place.id}'),
          place: place,
          userPosition: userPos,
          selectionReason: _inferredCategory == 'restaurant'
              ? 'Quán ăn đã xác minh'
              : (_inferredCategory == 'cafe' ? 'Quán cà phê đã xác minh' : null),
          onTap: () async {
            FocusScope.of(context).unfocus();
            final beforeEpoch = ref.read(reviewMutationEpochProvider);
            await context.push('/places/${place.id}');
            if (!mounted) return;
            if (ref.read(reviewMutationEpochProvider) != beforeEpoch &&
                _submittedQuery.isNotEmpty) {
              unawaited(_search(_submittedQuery));
            }
          },
        );
      },
    );
  }
}
