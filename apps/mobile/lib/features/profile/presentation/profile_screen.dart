import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_section_header.dart';
import '../../../core/widgets/rating_view.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../auth/providers/auth_provider.dart';
import '../../places/data/review_repository.dart';
import '../../places/providers/review_draft_provider.dart';
import '../../trips/data/trip_models.dart';
import '../../trips/providers/trip_provider.dart';
import '../data/profile_models.dart';
import '../providers/profile_provider.dart';
import 'preferences_screen.dart';

final myReviewsListProvider =
    FutureProvider.autoDispose<List<MyPlaceReviewItem>>((ref) async {
  ref.watch(reviewMutationEpochProvider);
  final authStatus = ref.watch(authProvider.select((s) => s.status));
  if (authStatus != AuthStatus.authenticated) {
    return const [];
  }
  return ref.read(reviewRepositoryProvider).getMyReviews(page: 1, limit: 20);
});

class _SavedPlaceSummary {
  final String placeId;
  final String placeName;
  final String? address;
  final String tripTitle;

  const _SavedPlaceSummary({
    required this.placeId,
    required this.placeName,
    this.address,
    required this.tripTitle,
  });
}

List<_SavedPlaceSummary> _extractSavedPlacesFromTrips(List<TripModel> trips) {
  final seen = <String>{};
  final out = <_SavedPlaceSummary>[];
  for (final trip in trips) {
    for (final day in trip.itineraries) {
      for (final item in day.items) {
        final pid = item.placeId?.trim();
        if (pid == null || pid.isEmpty || !seen.add(pid)) continue;
        final name = (item.placeName != null && item.placeName!.trim().isNotEmpty)
            ? item.placeName!.trim()
            : item.activity.trim();
        if (name.isEmpty) continue;
        out.add(
          _SavedPlaceSummary(
            placeId: pid,
            placeName: name,
            address: item.placeAddress?.trim(),
            tripTitle: trip.title,
          ),
        );
      }
    }
  }
  return out;
}

String _formatShortDateVi(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  final d = local.day.toString().padLeft(2, '0');
  final m = local.month.toString().padLeft(2, '0');
  return '$d/$m/${local.year}';
}

/// Consolidated `Hồ sơ` screen (`/profile`) grouping existing real user data:
/// 1) Thông tin tài khoản
/// 2) Sở thích du lịch (separating Explore ranking vs Trip planning fields)
/// 3) Địa điểm đã lưu (across user trips)
/// 4) Chuyến đi của tôi
/// 5) Đánh giá của tôi
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileState = ref.watch(profileProvider);
    final tripState = ref.watch(tripListProvider);
    final myReviewsAsync = ref.watch(myReviewsListProvider);

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      appBar: AppBar(
        title: const Text('Hồ sơ'),
        actions: [
          IconButton(
            tooltip: 'Làm mới hồ sơ',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.read(profileProvider.notifier).loadProfile();
              ref.read(tripListProvider.notifier).loadTrips();
              ref.invalidate(myReviewsListProvider);
            },
          ),
        ],
      ),
      body: ResponsiveWrapper(
        maxWidth: 760.0,
        child: profileState.isLoading && profileState.user == null
            ? const AppLoading(message: 'Đang tải hồ sơ của bạn...')
            : profileState.status == ProfileEditStatus.networkError &&
                    profileState.user == null
                ? AppErrorState(
                    message: profileState.errorMessage ??
                        'Không thể tải thông tin hồ sơ. Bấm Thử lại để tải lại.',
                    onRetry: () =>
                        ref.read(profileProvider.notifier).loadProfile(),
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      await Future.wait([
                        ref.read(profileProvider.notifier).loadProfile(),
                        ref.read(tripListProvider.notifier).loadTrips(),
                      ]);
                      ref.invalidate(myReviewsListProvider);
                    },
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.md,
                        AppSpacing.md,
                        AppSpacing.xxl,
                      ),
                      children: [
                        _buildAccountCard(context, ref, profileState.user),
                        const SizedBox(height: AppSpacing.lg),
                        _buildPreferencesCard(
                          context,
                          profileState.persistedPreferences ??
                              profileState.formPreferences,
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        _buildSavedPlacesSection(context, tripState),
                        const SizedBox(height: AppSpacing.lg),
                        _buildTripsSection(context, tripState),
                        const SizedBox(height: AppSpacing.lg),
                        _buildMyReviewsSection(context, ref, myReviewsAsync),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildAccountCard(
    BuildContext context,
    WidgetRef ref,
    UserProfile? user,
  ) {
    final displayName =
        (user?.displayName != null && user!.displayName!.trim().isNotEmpty)
            ? user.displayName!.trim()
            : 'Du khách GoMate';
    final email = user?.email ?? '';
    final initial =
        displayName.isNotEmpty ? displayName.characters.first.toUpperCase() : 'G';

    return AppCard(
      key: const Key('profile_account_section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: AppColors.primaryContainer,
                child: Text(
                  initial,
                  style: AppTypography.h2.copyWith(
                    color: AppColors.primaryDeep,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.mdSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      key: const Key('profile_display_name'),
                      style: AppTypography.h2.copyWith(fontSize: 18),
                    ),
                    if (email.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        email,
                        key: const Key('profile_email'),
                        style: AppTypography.bodyS.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const Divider(height: 1, color: AppColors.softBorder),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              key: const Key('profile_logout_button'),
              onPressed: () => ref.read(authProvider.notifier).logout(),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: BorderSide(color: AppColors.error.withValues(alpha: 0.4)),
              ),
              icon: const Icon(Icons.logout_rounded, size: 17),
              label: const Text('Đăng xuất'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreferencesCard(BuildContext context, TravelPreferences prefs) {
    final interests = prefs.interests;
    return AppCard(
      key: const Key('profile_preferences_section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: 'Sở thích du lịch',
            actionLabel: 'Chỉnh sửa →',
            onAction: () => context.push('/profile/preferences'),
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.sm + 2),
            decoration: BoxDecoration(
              color: AppColors.primaryContainer.withValues(alpha: 0.45),
              borderRadius: AppRadius.mdRadius,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Đang dùng trực tiếp để xếp hạng Gợi ý khám phá',
                  style: AppTypography.label.copyWith(
                    color: AppColors.primaryDeep,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (interests.isEmpty)
                  Text(
                    'Chưa chọn sở thích — chạm “Chỉnh sửa” để cá nhân hóa Khám phá.',
                    style: AppTypography.bodyS.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final slug in interests)
                        AppBadge(
                          label: humanizeInterestVi(
                            kCanonicalInterests
                                .where((i) => i.key == slug)
                                .map((i) => i.label)
                                .firstOrNull ??
                                slug,
                          ),
                          color: AppColors.primaryDeep,
                          backgroundColor: AppColors.surface,
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Thông tin lưu cho lập lịch chuyến đi & Wandy AI',
            style: AppTypography.label.copyWith(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Phong cách: ${prefs.travelStyle.label} · Nhóm: ${prefs.preferredGroup.label} · '
            'Dự kiến: ${formatDotThousandsVnd(prefs.budgetMin)}đ – ${formatDotThousandsVnd(prefs.budgetMax)}đ',
            style: AppTypography.caption,
          ),
          if (prefs.dietaryNeeds.isNotEmpty || prefs.avoidances.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              [
                if (prefs.dietaryNeeds.isNotEmpty)
                  'Ăn uống: ${prefs.dietaryNeeds.join(", ")}',
                if (prefs.avoidances.isNotEmpty)
                  'Cần tránh: ${prefs.avoidances.join(", ")}',
              ].join(' · '),
              style: AppTypography.caption,
            ),
          ],
          const SizedBox(height: 4),
          Text(
            'Lưu ý: Mục Gợi ý khám phá chỉ xếp hạng theo Sở thích du lịch (không tự gắn nhãn “phù hợp ngân sách” khi chưa có giá vé xác minh).',
            style: AppTypography.caption.copyWith(
              color: AppColors.textTertiary,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              AppButton(
                key: const Key('profile_edit_preferences_button'),
                text: 'Chỉnh sửa sở thích',
                icon: Icons.tune_rounded,
                variant: AppButtonVariant.tonal,
                isFullWidth: false,
                isCompact: true,
                onPressed: () => context.push('/profile/preferences'),
              ),
              AppButton(
                key: const Key('profile_open_recommendations_button'),
                text: 'Xem Gợi ý cho bạn',
                icon: Icons.recommend_outlined,
                variant: AppButtonVariant.secondary,
                isFullWidth: false,
                isCompact: true,
                onPressed: () => context.push('/recommendations'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSavedPlacesSection(
    BuildContext context,
    TripListState tripState,
  ) {
    final savedPlaces = _extractSavedPlacesFromTrips(tripState.trips);
    return AppCard(
      key: const Key('profile_saved_places_section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: 'Địa điểm đã lưu',
            countLabel: '${savedPlaces.length} địa điểm',
          ),
          const SizedBox(height: AppSpacing.sm),
          if (tripState.isLoading && savedPlaces.isEmpty)
            const AppLoading(
              isCompact: true,
              message: 'Đang tải địa điểm đã lưu...',
            )
          else if (savedPlaces.isEmpty)
            Text(
              'Bạn chưa lưu địa điểm nào vào lịch trình. Mở một địa điểm trên Khám phá hoặc Bản đồ rồi chạm “Lưu vào chuyến đi”.',
              style: AppTypography.bodyS.copyWith(
                color: AppColors.textSecondary,
              ),
            )
          else
            Column(
              children: [
                for (var i = 0;
                    i < (savedPlaces.length > 5 ? 5 : savedPlaces.length);
                    i++) ...[
                  if (i > 0)
                    const Divider(height: 12, color: AppColors.softBorder),
                  InkWell(
                    key: Key('profile_saved_place_${savedPlaces[i].placeId}'),
                    borderRadius: AppRadius.smRadius,
                    onTap: () =>
                        context.push('/places/${savedPlaces[i].placeId}'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.bookmark_added_outlined,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  savedPlaces[i].placeName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.label.copyWith(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  savedPlaces[i].address != null &&
                                          savedPlaces[i].address!.isNotEmpty
                                      ? '${savedPlaces[i].address} · Chuyến: ${savedPlaces[i].tripTitle}'
                                      : 'Trong chuyến: ${savedPlaces[i].tripTitle}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.caption,
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildTripsSection(BuildContext context, TripListState tripState) {
    final trips = tripState.trips;
    return AppCard(
      key: const Key('profile_trips_section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: 'Chuyến đi của tôi',
            countLabel: '${trips.length} chuyến đi',
            actionLabel: 'Mở Chuyến đi →',
            onAction: () => context.go('/trips'),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (tripState.isLoading && trips.isEmpty)
            const AppLoading(
              isCompact: true,
              message: 'Đang tải danh sách chuyến đi...',
            )
          else if (trips.isEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chưa có chuyến đi nào. Tạo chuyến đi mới hoặc nhờ Wandy AI lên lịch.',
                  style: AppTypography.bodyS.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  text: 'Tạo chuyến đi mới',
                  icon: Icons.add_rounded,
                  variant: AppButtonVariant.tonal,
                  isFullWidth: false,
                  isCompact: true,
                  onPressed: () => context.push('/trips/create'),
                ),
              ],
            )
          else
            Column(
              children: [
                for (var i = 0; i < (trips.length > 3 ? 3 : trips.length); i++) ...[
                  if (i > 0)
                    const Divider(height: 12, color: AppColors.softBorder),
                  InkWell(
                    key: Key('profile_trip_${trips[i].id}'),
                    borderRadius: AppRadius.smRadius,
                    onTap: () => context.push('/trips/${trips[i].id}'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.luggage_outlined,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  trips[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.label.copyWith(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  [
                                    if (trips[i].destinationName != null)
                                      trips[i].destinationName!,
                                    if (trips[i].startDate != null)
                                      _formatShortDateVi(trips[i].startDate),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.caption,
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildMyReviewsSection(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<MyPlaceReviewItem>> myReviewsAsync,
  ) {
    return AppCard(
      key: const Key('profile_my_reviews_section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: 'Đánh giá của tôi',
            countLabel: myReviewsAsync.valueOrNull != null
                ? '${myReviewsAsync.valueOrNull!.length} đánh giá'
                : null,
          ),
          const SizedBox(height: AppSpacing.sm),
          myReviewsAsync.when(
            loading: () => const AppLoading(
              isCompact: true,
              message: 'Đang tải đánh giá của bạn...',
            ),
            error: (_, __) => Row(
              children: [
                Expanded(
                  child: Text(
                    'Chưa tải được đánh giá của bạn lúc này.',
                    style: AppTypography.bodyS.copyWith(color: AppColors.error),
                  ),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(myReviewsListProvider),
                  child: const Text('Thử lại'),
                ),
              ],
            ),
            data: (reviews) {
              if (reviews.isEmpty) {
                return Text(
                  'Bạn chưa gửi đánh giá nào. Khi mở chi tiết địa điểm đã ghé thăm, bạn có thể viết đánh giá để chia sẻ trải nghiệm thật.',
                  style: AppTypography.bodyS.copyWith(
                    color: AppColors.textSecondary,
                  ),
                );
              }
              return Column(
                children: [
                  for (var i = 0;
                      i < (reviews.length > 5 ? 5 : reviews.length);
                      i++) ...[
                    if (i > 0)
                      const Divider(height: 14, color: AppColors.softBorder),
                    InkWell(
                      key: Key('profile_review_${reviews[i].id}'),
                      borderRadius: AppRadius.smRadius,
                      onTap: reviews[i].placeId.isNotEmpty
                          ? () => context.push('/places/${reviews[i].placeId}')
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    reviews[i].placeName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.label.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.star_rounded,
                                  size: 15,
                                  color: AppColors.warning,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  formatVietnameseRatingNumber(
                                    reviews[i].rating,
                                  ),
                                  style: AppTypography.label.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Wrap(
                              spacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                AppBadge(
                                  label: reviews[i].trusted
                                      ? 'Đã công bố'
                                      : 'Đang chờ duyệt',
                                  color: reviews[i].trusted
                                      ? AppColors.primary
                                      : AppColors.warning,
                                  backgroundColor: reviews[i].trusted
                                      ? AppColors.primaryContainer
                                      : AppColors.warningContainer,
                                ),
                                if (reviews[i].createdAt != null)
                                  Text(
                                    _formatShortDateVi(reviews[i].createdAt),
                                    style: AppTypography.caption,
                                  ),
                              ],
                            ),
                            if (reviews[i].content.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                reviews[i].content,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.bodyS,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
