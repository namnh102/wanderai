import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_error_state.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../ai_chat/data/chat_models.dart';
import '../../ai_chat/providers/chat_provider.dart';
import '../../places/data/navigation_service.dart';
import '../../places/presentation/widgets/directions_action_sheet.dart';
import '../data/trip_models.dart';
import '../providers/on_trip_companion_provider.dart';
import '../providers/trip_provider.dart';
import 'trip_form_screen.dart';
import 'widgets/trip_members_and_invites_card.dart';

sealed class _SliverItineraryEntry {
  const _SliverItineraryEntry();
}

class _DayHeaderEntry extends _SliverItineraryEntry {
  final ItineraryModel day;
  const _DayHeaderEntry(this.day);
}

class _EmptyDayEntry extends _SliverItineraryEntry {
  final ItineraryModel day;
  const _EmptyDayEntry(this.day);
}

class _DayItemEntry extends _SliverItineraryEntry {
  final ItineraryItemModel item;
  final bool isLastInDay;
  const _DayItemEntry(this.item, {required this.isLastInDay});
}

class TripDetailScreen extends ConsumerStatefulWidget {
  final String tripId;

  const TripDetailScreen({super.key, required this.tripId});

  @override
  ConsumerState<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends ConsumerState<TripDetailScreen> {
  bool _isReordering = false;
  List<ItineraryModel> _draftItineraries = const [];
  PendingWandyPlanHandoff? _activeWandyHandoff;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      await ref.read(tripDetailProvider.notifier).loadTrip(widget.tripId);
      if (!mounted) return;
      final loaded = ref.read(tripDetailProvider).trip;
      if (kDebugMode && loaded != null) {
        final orderedItems = loaded.itineraries
            .expand((d) => d.items)
            .map((i) => '${i.orderIndex}:${i.placeName ?? i.activity}')
            .toList();
        final placeIds = loaded.itineraries
            .expand((d) => d.items)
            .map((i) => i.placeId)
            .whereType<String>()
            .toList();
        debugPrint(
          '[GoMate][TripDetail] opened trip_id=${loaded.id} '
          'title="${loaded.title}" place_ids=$placeIds '
          'ordered_items=$orderedItems',
        );
      }
      if (loaded != null) {
        unawaited(
          ref
              .read(onTripCompanionProvider.notifier)
              .reconcileWithSavedTrip(loaded),
        );
      }

      // Consume pending Wandy Chat -> C4 Preview handoff automatically without asking user to re-type
      final handoff = ref.read(pendingWandyPlanHandoffProvider);
      if (handoff != null && handoff.tripId == widget.tripId) {
        ref.read(pendingWandyPlanHandoffProvider.notifier).state = null;
        if (mounted) {
          setState(() {
            _activeWandyHandoff = handoff;
          });
        }
        await _runWandyHandoffPreview(handoff);
      }
    });
  }

  String? _describePreservedPlanRequest(TripDetailState state) {
    final opts = state.lastPlanOptions;
    if (opts != null) {
      final sessionFromPrompt =
          WandyPlanningContext.extractSessionLabelVi(opts.additionalPrompt);
      final parts = <String>[
        if (opts.contextPlaceName != null &&
            opts.contextPlaceName!.trim().isNotEmpty)
          opts.contextPlaceName!.trim(),
        if (opts.partyDescription != null &&
            opts.partyDescription!.trim().isNotEmpty)
          opts.partyDescription!.trim(),
        if (opts.timeWindowStart != null && opts.timeWindowEnd != null)
          '${opts.timeWindowStart} - ${opts.timeWindowEnd}'
        else if (sessionFromPrompt != null)
          sessionFromPrompt,
        if (opts.budgetOverride != null)
          'Ngân sách ${formatDotVndAmount(opts.budgetOverride!)}đ',
        if (opts.interestsOverride != null &&
            opts.interestsOverride!.isNotEmpty)
          opts.interestsOverride!.map(humanizeInterestVi).join(', '),
      ];
      if (parts.isNotEmpty) {
        return parts.join(' • ');
      }
      if (opts.additionalPrompt != null &&
          opts.additionalPrompt!.trim().isNotEmpty) {
        return opts.additionalPrompt!.trim();
      }
    }
    final prompt = state.lastPlanPrompt?.trim();
    if (prompt != null && prompt.isNotEmpty) {
      final extracted = WandyPlanningContext.extractFromPrompt(prompt);
      if (extracted != null) {
        final extractedParts = <String>[
          if (extracted.partyDescription != null &&
              extracted.partyDescription!.trim().isNotEmpty)
            extracted.partyDescription!.trim(),
          if (extracted.timeWindowStart != null &&
              extracted.timeWindowEnd != null)
            '${extracted.timeWindowStart} - ${extracted.timeWindowEnd}',
          if (extracted.totalBudget != null)
            'Ngân sách ${formatDotVndAmount(extracted.totalBudget!)}đ',
          if (extracted.interests.isNotEmpty)
            extracted.interests.map(humanizeInterestVi).join(', '),
        ];
        if (extractedParts.isNotEmpty) {
          return extractedParts.join(' • ');
        }
      }
      return prompt;
    }
    return null;
  }

  Future<void> _handleRetryAiPlan() async {
    if (!mounted) return;
    final plan = await ref
        .read(tripDetailProvider.notifier)
        .retryLastAiPlan(widget.tripId);
    if (!mounted) return;
    if (plan != null) {
      _showAiPlanPreviewModal(plan, wandyHandoff: _activeWandyHandoff);
    } else {
      final err = ref.read(tripDetailProvider).planErrorMessage ??
          'Không thể tạo lịch trình xem trước từ Wandy AI';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          action: SnackBarAction(
            label: 'Thử lại',
            onPressed: _handleRetryAiPlan,
          ),
        ),
      );
    }
  }

  Future<void> _runWandyHandoffPreview(PendingWandyPlanHandoff handoff) async {
    if (!mounted) return;
    final ctx = handoff.planningContext;
    final options = AiPlanRequestOptions(
      additionalPrompt: handoff.rawPrompt,
      partySize: ctx?.partySize,
      partyDescription: ctx?.partyDescription,
      timeWindowStart: ctx?.timeWindowStart,
      timeWindowEnd: ctx?.timeWindowEnd,
      budgetOverride: ctx?.totalBudget,
      interestsOverride: ctx?.interests,
      contextPlaceId: ctx?.placeId,
      contextPlaceName: ctx?.placeName,
    );
    final plan = await ref.read(tripDetailProvider.notifier).generateAiPlan(
          widget.tripId,
          prompt: handoff.rawPrompt,
          options: options,
        );
    if (!mounted) return;
    if (plan != null) {
      _showAiPlanPreviewModal(plan, wandyHandoff: handoff);
    } else {
      final err = ref.read(tripDetailProvider).planErrorMessage ??
          'Không thể tạo lịch trình xem trước từ Wandy AI';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          action: SnackBarAction(
            label: 'Thử lại',
            onPressed: _handleRetryAiPlan,
          ),
        ),
      );
    }
  }

  void _enterReorderMode(TripModel trip) {
    setState(() {
      _isReordering = true;
      _draftItineraries = trip.itineraries
          .map(
            (day) => day.copyWith(
              items: List<ItineraryItemModel>.from(day.items),
            ),
          )
          .toList();
    });
  }

  void _cancelReorderMode() {
    setState(() {
      _isReordering = false;
      _draftItineraries = const [];
    });
  }

  void _handleDraftDayReorder(int dayNumber, int oldIndex, int newIndex) {
    setState(() {
      _draftItineraries = _draftItineraries.map((day) {
        if (day.dayNumber != dayNumber) return day;
        final mutable = List<ItineraryItemModel>.from(day.items);
        if (oldIndex < 0 ||
            oldIndex >= mutable.length ||
            newIndex < 0 ||
            newIndex >= mutable.length) {
          return day;
        }
        final moved = mutable.removeAt(oldIndex);
        mutable.insert(newIndex, moved);
        final reindexed = [
          for (var i = 0; i < mutable.length; i++)
            mutable[i].copyWith(orderIndex: i + 1),
        ];
        if (kDebugMode) {
          final draftSummary = reindexed
              .map((i) => '${i.orderIndex}:${i.placeName ?? i.activity}')
              .toList();
          debugPrint(
            '[GoMate][TripDetail] draft_reorder trip_id=${widget.tripId} '
            'day=$dayNumber order=$draftSummary',
          );
        }
        return day.copyWith(items: reindexed);
      }).toList();
    });
  }

  Future<void> _saveReorderedItinerary() async {
    final entries = <ReorderItineraryItemEntry>[];
    for (final day in _draftItineraries) {
      for (var i = 0; i < day.items.length; i++) {
        entries.add(
          ReorderItineraryItemEntry(
            itemId: day.items[i].id,
            orderIndex: i + 1,
          ),
        );
      }
    }
    if (entries.isEmpty) {
      _cancelReorderMode();
      return;
    }

    final ok =
        await ref.read(tripDetailProvider.notifier).reorderItineraryItems(
              widget.tripId,
              ReorderItineraryRequest(items: entries),
            );
    if (!mounted) return;

    if (ok) {
      final updated = ref.read(tripDetailProvider).trip;
      if (kDebugMode && updated != null) {
        final orderedItems = updated.itineraries
            .expand((d) => d.items)
            .map((i) => '${i.orderIndex}:${i.placeName ?? i.activity}')
            .toList();
        final placeIds = updated.itineraries
            .expand((d) => d.items)
            .map((i) => i.placeId)
            .whereType<String>()
            .toList();
        debugPrint(
          '[GoMate][TripDetail] saved_reorder trip_id=${updated.id} '
          'place_ids=$placeIds ordered_items=$orderedItems',
        );
      }
      setState(() {
        _isReordering = false;
        _draftItineraries = const [];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          key: Key('trip_itinerary_reorder_saved_snackbar'),
          content: Text('Đã lưu thứ tự lịch trình'),
        ),
      );
    } else {
      final err = ref.read(tripDetailProvider).errorMessage ??
          'Không thể lưu thứ tự lịch trình';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          key: const Key('trip_itinerary_error_snackbar'),
          content: Text(err),
        ),
      );
    }
  }

  Future<void> _handleDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận xóa'),
        content: const Text('Bạn có chắc chắn muốn xóa chuyến đi này không?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          AppButton(
            text: 'Xóa',
            variant: AppButtonVariant.danger,
            isFullWidth: false,
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final success =
          await ref.read(tripListProvider.notifier).deleteTrip(widget.tripId);
      if (success && mounted) {
        unawaited(
          ref
              .read(onTripCompanionProvider.notifier)
              .onTripDeleted(widget.tripId),
        );
      }
      if (mounted) {
        if (success) {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/trips');
          }
        } else {
          final err =
              ref.read(tripListProvider).errorMessage ?? 'Lỗi xóa chuyến đi';
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(err)));
        }
      }
    }
  }

  Future<void> _handleGenerateAiPlan() async {
    final prompt = await showDialog<String>(
      context: context,
      builder: (_) => const _AiPlanPromptDialog(),
    );

    if (prompt == null || !mounted) return;

    setState(() {
      _activeWandyHandoff = null;
    });
    final parsedCtx = prompt.trim().isNotEmpty
        ? WandyPlanningContext.extractFromPrompt(prompt)
        : null;
    final hasStructuredOpts = parsedCtx != null &&
        (parsedCtx.partySize != null ||
            parsedCtx.timeWindowStart != null ||
            parsedCtx.totalBudget != null ||
            parsedCtx.interests.isNotEmpty);
    final options = hasStructuredOpts
        ? AiPlanRequestOptions(
            additionalPrompt: prompt.trim(),
            partySize: parsedCtx.partySize,
            partyDescription: parsedCtx.partyDescription,
            timeWindowStart: parsedCtx.timeWindowStart,
            timeWindowEnd: parsedCtx.timeWindowEnd,
            budgetOverride: parsedCtx.totalBudget,
            interestsOverride:
                parsedCtx.interests.isEmpty ? null : parsedCtx.interests,
          )
        : null;
    final plan = await ref.read(tripDetailProvider.notifier).generateAiPlan(
          widget.tripId,
          prompt: prompt.isNotEmpty ? prompt : null,
          options: options,
        );

    if (!mounted) return;
    if (plan != null) {
      _showAiPlanPreviewModal(plan);
    } else {
      final err = ref.read(tripDetailProvider).planErrorMessage ??
          'Không thể tạo lịch trình từ AI';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          action: SnackBarAction(
            label: 'Thử lại',
            onPressed: _handleRetryAiPlan,
          ),
        ),
      );
    }
  }

  List<WandySuggestedStopSlot> _resolveBaselineStopsForPreview(
    AiPlanPreviewModel plan,
    PendingWandyPlanHandoff? wandyHandoff,
  ) {
    if (wandyHandoff == null) return const [];
    final serverPreserved = plan.preservedContext;
    return extractReliableSuggestedStopsFromChat(
      initialChatReply: wandyHandoff.initialChatReply,
      rawPrompt: wandyHandoff.rawPrompt,
      planningContext: wandyHandoff.planningContext,
      preservedPlaceId: serverPreserved?.contextPlaceId,
      preservedPlaceName: serverPreserved?.contextPlaceName,
      preservedTimeStart: serverPreserved?.timeWindowStart,
      preservedTimeEnd: serverPreserved?.timeWindowEnd,
    );
  }

  String? _describeStopTimeShift(
    AiPlanItemModel item,
    List<WandySuggestedStopSlot> baselineStops, {
    required int totalPlanItems,
  }) {
    return describePreviewStopScheduleShift(
      itemPlaceId: item.placeId,
      itemPlaceName: item.placeName,
      itemActivity: item.activity,
      itemStartTime: item.startTime,
      itemEndTime: item.endTime,
      baselineStops: baselineStops,
      totalPlanItems: totalPlanItems,
    );
  }

  bool _doesPlanTimeShiftFromChat(
    AiPlanPreviewModel plan,
    List<WandySuggestedStopSlot> baselineStops,
  ) {
    if (baselineStops.isEmpty) return false;
    final items = plan.days.expand((d) => d.items).toList();
    for (final item in items) {
      if (_describeStopTimeShift(
            item,
            baselineStops,
            totalPlanItems: items.length,
          ) !=
          null) {
        return true;
      }
    }
    return false;
  }

  bool _doesPlanDifferFromInitialAdvice(
    AiPlanPreviewModel plan,
    String initialChatReply,
    List<WandySuggestedStopSlot> baselineStops,
  ) {
    final normalizedChat = initialChatReply.toLowerCase();
    if (normalizedChat.trim().isEmpty) return false;
    final items = plan.days.expand((d) => d.items).toList();
    if (items.isEmpty) return false;
    if (_doesPlanTimeShiftFromChat(plan, baselineStops)) {
      return true;
    }
    for (final item in items) {
      final candidate = (item.placeName ?? item.activity).trim().toLowerCase();
      if (candidate.isNotEmpty && !normalizedChat.contains(candidate)) {
        return true;
      }
    }
    return false;
  }

  void _showAiPlanPreviewModal(
    AiPlanPreviewModel plan, {
    PendingWandyPlanHandoff? wandyHandoff,
  }) {
    final cs = Theme.of(context).colorScheme;
    final trip = ref.read(tripDetailProvider).trip;
    final hasExistingItinerary = trip != null && trip.itineraries.isNotEmpty;

    final unknownCostCount = plan.budgetAnalysis.unknownCostItemCount > 0
        ? plan.budgetAnalysis.unknownCostItemCount
        : plan.days.fold<int>(
            0,
            (acc, d) => acc + d.effectiveUnknownCostCount,
          );
    final totalPlanItems =
        plan.days.fold<int>(0, (acc, d) => acc + d.items.length);
    final isAllUnknownCosts = plan.budgetAnalysis.costStatus == 'ALL_UNKNOWN' ||
        (totalPlanItems > 0 &&
            unknownCostCount >= totalPlanItems &&
            plan.budgetAnalysis.knownCostTotal == 0);
    final hasUnknownCosts = unknownCostCount > 0;
    final previewCurrency = plan.budgetAnalysis.currency;
    final canShowSurplus = !hasUnknownCosts &&
        plan.budgetAnalysis.hasSufficientBudgetBasis &&
        plan.budgetAnalysis.variance != null &&
        !plan.budgetAnalysis.isOverBudget;
    final overBudgetAmount = plan.budgetAnalysis.variance != null
        ? -plan.budgetAnalysis.variance!
        : ((plan.budgetAnalysis.totalBudget ?? 0) -
                plan.budgetAnalysis.knownCostTotal)
            .abs();
    final c4ProvenanceSummary = plan.budgetAnalysis.resolveSummaryLine(
      unknownCostCount: unknownCostCount,
    );

    final summaryViolations = plan.scheduleViolations.isNotEmpty
        ? plan.scheduleViolations
        : plan.days
            .expand((d) => d.items.expand((item) => item.violations))
            .toList();

    final baselineStops = _resolveBaselineStopsForPreview(plan, wandyHandoff);
    final timeShiftedFromChat = wandyHandoff != null &&
        _doesPlanTimeShiftFromChat(plan, baselineStops);
    final differsFromChat = wandyHandoff != null &&
        _doesPlanDifferFromInitialAdvice(
          plan,
          wandyHandoff.initialChatReply,
          baselineStops,
        );
    final wandyCtx = wandyHandoff?.planningContext;
    final serverPreserved = plan.preservedContext;
    final fallbackPromptCtx = (serverPreserved == null && wandyCtx == null)
        ? WandyPlanningContext.extractFromPrompt(
            ref.read(tripDetailProvider).lastPlanPrompt ?? '',
          )
        : null;
    final effectivePlaceName =
        (serverPreserved?.contextPlaceName != null &&
                serverPreserved!.contextPlaceName!.trim().isNotEmpty)
            ? serverPreserved.contextPlaceName!.trim()
            : ((wandyCtx?.placeName != null &&
                    wandyCtx!.placeName!.trim().isNotEmpty)
                ? wandyCtx.placeName!.trim()
                : null);
    final effectivePartyDesc = (serverPreserved?.partyDescription != null &&
            serverPreserved!.partyDescription!.isNotEmpty)
        ? serverPreserved.partyDescription
        : ((wandyCtx?.partyDescription != null &&
                wandyCtx!.partyDescription!.isNotEmpty)
            ? wandyCtx.partyDescription
            : fallbackPromptCtx?.partyDescription);
    final effectivePartySize = serverPreserved?.partySize ??
        wandyCtx?.partySize ??
        fallbackPromptCtx?.partySize ??
        WandyPlanningContext.extractFromPrompt(effectivePartyDesc ?? '')
            ?.partySize;
    final effectiveTimeStart = (serverPreserved?.timeWindowStart != null &&
            serverPreserved!.timeWindowStart!.isNotEmpty)
        ? serverPreserved.timeWindowStart
        : ((wandyCtx?.timeWindowStart != null &&
                wandyCtx!.timeWindowStart!.isNotEmpty)
            ? wandyCtx.timeWindowStart
            : fallbackPromptCtx?.timeWindowStart);
    final effectiveTimeEnd = (serverPreserved?.timeWindowEnd != null &&
            serverPreserved!.timeWindowEnd!.isNotEmpty)
        ? serverPreserved.timeWindowEnd
        : ((wandyCtx?.timeWindowEnd != null &&
                wandyCtx!.timeWindowEnd!.isNotEmpty)
            ? wandyCtx.timeWindowEnd
            : fallbackPromptCtx?.timeWindowEnd);
    final effectiveSessionLabel = wandyCtx?.sessionLabelVi ??
        WandyPlanningContext.extractSessionLabelVi(wandyHandoff?.rawPrompt) ??
        WandyPlanningContext.extractSessionLabelVi(plan.dayCountNoticeVi) ??
        fallbackPromptCtx?.sessionLabelVi ??
        WandyPlanningContext.extractSessionLabelVi(
          ref.read(tripDetailProvider).lastPlanPrompt,
        );
    final bool hasSystemProposedHours =
        wandyCtx?.timeWindowStatus == 'PROPOSED_PENDING_PREVIEW' ||
            (plan.dayCountNoticeVi ?? '')
                .toLowerCase()
                .contains('giờ đề xuất') ||
            (effectiveTimeStart == null &&
                (effectiveSessionLabel != null || timeShiftedFromChat));
    final effectiveBudget = serverPreserved?.totalBudget ??
        wandyCtx?.totalBudget ??
        fallbackPromptCtx?.totalBudget;
    final effectiveInterests = (serverPreserved != null &&
            serverPreserved.interests.isNotEmpty)
        ? serverPreserved.interests
        : ((wandyCtx != null && wandyCtx.interests.isNotEmpty)
            ? wandyCtx.interests
            : (fallbackPromptCtx?.interests ?? const <String>[]));
    final humanizedInterests = effectiveInterests
        .map(humanizeInterestVi)
        .where((label) =>
            effectivePlaceName == null ||
            !effectivePlaceName.toLowerCase().contains(label.toLowerCase()))
        .toList();
    final preservedParts = <String>[
      if (effectivePlaceName != null && effectivePlaceName.isNotEmpty)
        effectivePlaceName,
      if (effectivePartyDesc != null && effectivePartyDesc.isNotEmpty)
        effectivePartyDesc,
      if (effectiveTimeStart != null && effectiveTimeEnd != null)
        '$effectiveTimeStart - $effectiveTimeEnd'
      else if (effectiveSessionLabel != null && effectiveSessionLabel.isNotEmpty)
        effectiveSessionLabel,
      if (effectiveBudget != null)
        'Ngân sách ${formatDotVndAmount(effectiveBudget)}đ',
      if (humanizedInterests.isNotEmpty) humanizedInterests.join(', '),
    ];
    final clusterBudgetAmount =
        effectiveBudget ?? plan.budgetAnalysis.totalBudget;
    final singlePassHeaderParts = <String>[
      (effectiveTimeStart != null && effectiveTimeEnd != null)
          ? 'Khung giờ $effectiveTimeStart – $effectiveTimeEnd'
          : (plan.totalDays == 1 &&
                  effectiveSessionLabel != null &&
                  effectiveSessionLabel.isNotEmpty)
              ? effectiveSessionLabel
              : '${plan.totalDays} ngày',
      if (effectivePartyDesc != null && effectivePartyDesc.isNotEmpty)
        effectivePartyDesc,
      if (clusterBudgetAmount != null)
        'Ngân sách ${formatVndCurrencyAmount(clusterBudgetAmount, previewCurrency)}',
    ];

    final previewEntries = <Widget>[
      if (wandyHandoff != null)
        Container(
          key: const Key('ai_plan_wandy_handoff_banner'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: cs.secondaryContainer.withValues(alpha: 0.38),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.secondary.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                preservedParts.isNotEmpty
                    ? 'Giữ nguyên điều kiện: ${preservedParts.join(' • ')}'
                    : singlePassHeaderParts.join(' • '),
                key: const Key('ai_plan_preserved_constraints_text'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                timeShiftedFromChat
                    ? 'Khung giờ bên dưới là bản chốt để lưu (đã sắp xếp lại trong giờ mở cửa so với gợi ý ban đầu ở Chat). Chỉ khi bấm Áp dụng thì lịch mới lưu vào chuyến đi.'
                    : (differsFromChat
                        ? 'Lịch trình bên dưới đã được sắp xếp lại theo khung giờ và dữ liệu thực tế để bạn duyệt. Chỉ khi bấm Áp dụng thì lịch mới lưu vào chuyến đi.'
                        : 'Xem chặng đầu, thời gian và chi phí bên dưới; lịch chỉ lưu vào chuyến đi khi bạn bấm Áp dụng.'),
                key: const Key('ai_plan_final_proposal_notice'),
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        )
      else if (preservedParts.isNotEmpty)
        Container(
          key: const Key('ai_plan_dialog_preserved_banner'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: cs.secondaryContainer.withValues(alpha: 0.38),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.secondary.withValues(alpha: 0.45)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.tune_rounded, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Giữ nguyên điều kiện: ${preservedParts.join(' • ')}',
                  key: const Key('ai_plan_preserved_constraints_text'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                ),
              ),
            ],
          ),
        )
      else
        Container(
          key: const Key('ai_plan_constraints_cluster'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: AppColors.warmSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.softBorder),
          ),
          child: Text(
            singlePassHeaderParts.join(' • '),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
        ),
      Container(
        key: const Key('ai_plan_day_count_banner'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: plan.isDefaultDayCount
              ? Colors.amber.shade50
              : cs.primaryContainer.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: plan.isDefaultDayCount
                ? Colors.amber.shade700
                : cs.primary.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              plan.isDefaultDayCount
                  ? Icons.calendar_view_day_rounded
                  : Icons.event_available_rounded,
              size: 15,
              color: plan.isDefaultDayCount
                  ? Colors.amber.shade900
                  : cs.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                plan.dayCountNoticeVi ??
                    'Số ngày lập lịch: ${plan.totalDays} ngày.',
                key: const Key('ai_plan_day_count_notice_text'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: plan.isDefaultDayCount
                      ? Colors.amber.shade900
                      : cs.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
      if (plan.overview.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            plan.overview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      Container(
        key: const Key('ai_plan_budget_summary_card'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: plan.budgetAnalysis.isOverBudget
              ? cs.errorContainer.withValues(alpha: 0.3)
              : cs.primaryContainer.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: plan.budgetAnalysis.isOverBudget ? cs.error : cs.primary,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        hasUnknownCosts
                            ? 'Chi phí đã biết:'
                            : 'Chi phí ước tính:',
                        style:
                            TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                      Text(
                        isAllUnknownCosts
                            ? 'Chưa biết giá'
                            : formatVndCurrencyAmount(
                                hasUnknownCosts
                                    ? plan.budgetAnalysis.knownCostTotal
                                    : plan.budgetAnalysis.estimatedCost,
                                previewCurrency,
                              ),
                        key: const Key('ai_plan_known_or_estimated_cost_text'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: plan.budgetAnalysis.isOverBudget
                              ? cs.error
                              : (isAllUnknownCosts
                                  ? Colors.orange.shade900
                                  : cs.primary),
                        ),
                      ),
                      if (hasUnknownCosts)
                        Text(
                          'Thiếu giá: $unknownCostCount mục (chưa biết)',
                          key: const Key('ai_plan_unknown_cost_count_text'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.orange.shade900,
                          ),
                        ),
                    ],
                  ),
                ),
                if (plan.budgetAnalysis.totalBudget != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Ngân sách chuyến: ${formatVndCurrencyAmount(plan.budgetAnalysis.totalBudget!, previewCurrency)}',
                          key: const Key('ai_plan_total_budget_text'),
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          plan.budgetAnalysis.isOverBudget
                              ? (hasUnknownCosts
                                  ? 'Vượt ít nhất ${formatVndCurrencyAmount(overBudgetAmount, previewCurrency)}'
                                  : 'Vượt ${formatVndCurrencyAmount(overBudgetAmount, previewCurrency)}')
                              : (canShowSurplus
                                  ? 'Còn dư ${formatVndCurrencyAmount(plan.budgetAnalysis.variance!, previewCurrency)}'
                                  : 'Chưa đủ căn cứ tính tiền dư'),
                          key: const Key('ai_plan_budget_status_text'),
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: plan.budgetAnalysis.isOverBudget
                                ? cs.error
                                : (canShowSurplus
                                    ? cs.primary
                                    : cs.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            if (!isAllUnknownCosts &&
                !hasUnknownCosts &&
                effectivePartySize != null &&
                effectivePartySize > 0) ...[
              const SizedBox(height: 5),
              Text(
                'Tổng tiền: $effectivePartySize người – ${formatVndCurrencyAmount(plan.budgetAnalysis.estimatedCost, previewCurrency)}${(effectivePartyDesc != null && effectivePartyDesc.isNotEmpty && effectivePartyDesc != '$effectivePartySize người') ? ' ($effectivePartyDesc)' : ''}',
                key: const Key('ai_plan_party_total_summary_text'),
                style: AppTypography.label.copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryDeep,
                ),
              ),
            ],
            if (c4ProvenanceSummary != null &&
                c4ProvenanceSummary.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: plan.budgetAnalysis.isOverBudget
                        ? cs.error.withValues(alpha: 0.35)
                        : (hasUnknownCosts
                            ? AppColors.warning.withValues(alpha: 0.35)
                            : cs.primary.withValues(alpha: 0.3)),
                  ),
                ),
                child: Text(
                  c4ProvenanceSummary,
                  key: const Key('ai_plan_c4_budget_summary_line'),
                  style: AppTypography.label.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: plan.budgetAnalysis.isOverBudget
                        ? cs.error
                        : (hasUnknownCosts ? AppColors.warning : cs.primary),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      if (summaryViolations.isNotEmpty)
        Container(
          key: const Key('ai_plan_schedule_violations_banner'),
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: cs.errorContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.error),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.error_outline, color: cs.error, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Phát hiện ${summaryViolations.length} vi phạm thời gian / giờ mở cửa',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ...summaryViolations.map(
                (v) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• ${v.message}',
                    style: TextStyle(fontSize: 12, color: cs.onSurface),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Yêu cầu áp dụng sẽ bị từ chối theo quy tắc bảo vệ lịch trình và giữ nguyên lịch cũ.',
                style: TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: cs.error,
                ),
              ),
            ],
          ),
        ),
      if (hasExistingItinerary)
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amber.shade700),
          ),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: Colors.amber.shade900, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Chuyến đi đã có ${trip.itineraries.length} ngày. Áp dụng sẽ thay thế toàn bộ lịch trình hiện tại!',
                  style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                ),
              ),
            ],
          ),
        ),
    ];

    final applyIdempotencyKey =
        ref.read(tripDetailProvider).generatedPlanApplyKey ??
            'c4_apply_${widget.tripId}_${plan.requestId ?? DateTime.now().microsecondsSinceEpoch}';
    var isSubmittingApply = false;
    String? inlineApplyError;
    var selectedDayLimit = plan.days.isEmpty ? 1 : plan.days.length;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final visibleDays = plan.days.take(selectedDayLimit).toList();
          final dynamicTotalCount = previewEntries.length + visibleDays.length;
          return DraggableScrollableSheet(
          initialChildSize: 0.92,
          minChildSize: 0.5,
          maxChildSize: 0.96,
          expand: false,
          builder: (ctx, scrollCtrl) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.auto_awesome,
                                  color: cs.primary, size: 18),
                              const SizedBox(width: 6),
                              const Expanded(
                                child: Text(
                                  'Lịch trình từ Wandy AI',
                                  style: TextStyle(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${plan.destination} • ${(visibleDays.length == 1 && effectiveSessionLabel != null && effectiveSessionLabel.isNotEmpty) ? effectiveSessionLabel : "${visibleDays.length} ngày"}',
                            style: TextStyle(
                                fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: isSubmittingApply
                          ? null
                          : () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                if (plan.isDefaultDayCount && plan.days.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      key: const Key('ai_plan_day_scope_selector'),
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Chọn số ngày áp dụng:',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.amber.shade900,
                          ),
                        ),
                        for (final opt in {1, if (plan.days.length >= 2) 2, if (plan.days.length >= 3) plan.days.length})
                          ChoiceChip(
                            key: Key('ai_plan_day_scope_chip_$opt'),
                            label: Text(
                              opt == 1 ? 'Chỉ 1 ngày' : '$opt ngày',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            selected: selectedDayLimit == opt,
                            visualDensity: VisualDensity.compact,
                            onSelected: isSubmittingApply
                                ? null
                                : (_) {
                                    setModalState(() {
                                      selectedDayLimit = opt;
                                    });
                                  },
                          ),
                      ],
                    ),
                  ),
                const Divider(height: 12),
                Expanded(
                  child: ListView.builder(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.only(bottom: 20),
                    itemCount: dynamicTotalCount,
                    itemBuilder: (_, index) {
                      if (index < previewEntries.length) {
                        return previewEntries[index];
                      }
                      final day = visibleDays[index - previewEntries.length];
                      return _buildAiPreviewDayCard(
                        day,
                        cs,
                        previewCurrency,
                        hasSystemProposedHours: hasSystemProposedHours,
                        baselineStops: baselineStops,
                        totalPlanItems: totalPlanItems,
                      );
                    },
                  ),
                ),
                if (inlineApplyError != null && inlineApplyError!.isNotEmpty)
                  Container(
                    key: const Key('ai_plan_preview_apply_error_banner'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.error.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.wifi_off_rounded,
                            size: 16,
                            color: AppColors.error,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            inlineApplyError!,
                            style: AppTypography.bodyS.copyWith(
                              color: AppColors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Container(
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: AppColors.softBorder)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 10, 0, 14),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 1,
                            child: AppButton(
                              text: 'Hủy',
                              variant: AppButtonVariant.secondary,
                              isCompact: true,
                              onPressed: isSubmittingApply
                                  ? null
                                  : () => Navigator.pop(ctx),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 3,
                            child: AppButton(
                              key: const Key('ai_plan_apply_button'),
                              text: 'Áp dụng vào chuyến đi',
                              icon: Icons.check,
                              isLoading: isSubmittingApply,
                              onPressed: isSubmittingApply
                                  ? null
                                  : () async {
                                      if (isSubmittingApply) return;
                                      setModalState(() {
                                        isSubmittingApply = true;
                                        inlineApplyError = null;
                                      });
                                      final success = await ref
                                          .read(tripDetailProvider.notifier)
                                          .saveAiPlan(
                                            widget.tripId,
                                            plan.withDayLimit(selectedDayLimit),
                                            replaceExisting: true,
                                            idempotencyKey: applyIdempotencyKey,
                                          );
                                      if (!success) {
                                        final err = ref
                                                .read(tripDetailProvider)
                                                .applyErrorMessage ??
                                            ref
                                                .read(tripDetailProvider)
                                                .errorMessage ??
                                            'Không thể lưu lịch trình. Vui lòng kiểm tra kết nối và thử lại.';
                                        if (ctx.mounted) {
                                          setModalState(() {
                                            isSubmittingApply = false;
                                            inlineApplyError = err;
                                          });
                                        }
                                        return;
                                      }
                                      final updatedAfterApply =
                                          ref.read(tripDetailProvider).trip;
                                      if (updatedAfterApply != null) {
                                        unawaited(
                                          ref
                                              .read(onTripCompanionProvider
                                                  .notifier)
                                              .reconcileWithSavedTrip(
                                                updatedAfterApply,
                                              ),
                                        );
                                      }
                                      if (ctx.mounted) {
                                        Navigator.pop(ctx);
                                      }
                                      if (mounted) {
                                        final safeBottom =
                                            MediaQuery.paddingOf(context)
                                                .bottom;
                                        ScaffoldMessenger.of(context)
                                          ..removeCurrentSnackBar()
                                          ..showSnackBar(
                                            SnackBar(
                                              behavior:
                                                  SnackBarBehavior.floating,
                                              margin: EdgeInsets.fromLTRB(
                                                16,
                                                0,
                                                16,
                                                16 + safeBottom,
                                              ),
                                              content: const Text(
                                                'Đã áp dụng lịch trình AI thành công!',
                                              ),
                                            ),
                                          );
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        },
      ),
    );
  }

  String _formatConsistentDayTitle(int dayNumber, String? rawTitle) {
    final trimmed = rawTitle?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'Ngày $dayNumber';
    }
    if (trimmed.startsWith('Ngày') || trimmed.startsWith('Ngay')) {
      return trimmed;
    }
    return 'Ngày $dayNumber: $trimmed';
  }

  String? _formatConsistentDayDateVi(DateTime? date) {
    if (date == null) return null;
    final dd = date.day.toString().padLeft(2, '0');
    final mm = date.month.toString().padLeft(2, '0');
    return '$dd/$mm/${date.year}';
  }

  Widget _buildAiPreviewDayCard(
    AiPlanDayModel day,
    ColorScheme cs,
    String currency, {
    bool hasSystemProposedHours = false,
    List<WandySuggestedStopSlot> baselineStops = const [],
    int totalPlanItems = 0,
  }) {
    final dayUnknownCount = day.effectiveUnknownCostCount;
    final allDayItemsUnknown = day.items.isNotEmpty &&
        dayUnknownCount >= day.items.length &&
        day.dayCost == 0;
    final parsedIso = day.normalizedIsoDate != null
        ? DateTime.tryParse(day.normalizedIsoDate!)
        : null;
    final formattedDate = _formatConsistentDayDateVi(parsedIso);
    final formattedTitle = _formatConsistentDayTitle(day.dayNumber, day.title);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formattedTitle,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    if (formattedDate != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        formattedDate,
                        key: Key('preview_day_date_${day.dayNumber}'),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  allDayItemsUnknown
                      ? 'Chưa biết giá'
                      : (dayUnknownCount > 0
                          ? 'Đã biết: ${formatVndCurrencyAmount(day.dayCost, currency)} • $dayUnknownCount mục chưa biết'
                          : formatVndCurrencyAmount(day.dayCost, currency)),
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      fontSize: 12,
                      color: allDayItemsUnknown
                          ? Colors.orange.shade900
                          : cs.primary,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const Divider(height: 16),
          ...day.items.map((item) {
            final hasViolation = item.violations.isNotEmpty;
            final timeRange =
                formatItineraryTimeRange(item.startTime, item.endTime);
            final String costLabel;
            if (item.estimatedCost == null) {
              costLabel = 'Chưa biết giá';
            } else if (item.effectiveCostStatus == 'VERIFIED') {
              if (item.estimatedCost == 0) {
                final badge = item.costBadgeVi?.trim();
                costLabel = (badge != null &&
                        badge.isNotEmpty &&
                        !badge.startsWith('Miễn phí'))
                    ? '0đ · $badge'
                    : '0đ · Miễn phí (Đã xác minh)';
              } else {
                costLabel =
                    '${formatVndCurrencyAmount(item.estimatedCost!, currency)} · Đã xác minh';
              }
            } else if (item.effectiveCostStatus == 'ESTIMATED') {
              costLabel =
                  '${formatVndCurrencyAmount(item.estimatedCost!, currency)} · Tạm tính';
            } else {
              costLabel = formatVndCurrencyAmount(item.estimatedCost!, currency);
            }
            final metaLabel =
                timeRange != null ? '$timeRange • $costLabel' : costLabel;
            final verifiedNoteMatch =
                (item.effectiveCostStatus != 'VERIFIED' || item.notes == null)
                    ? null
                    : RegExp(r'\[Nguồn giá đã xác minh:\s*([^\]]+)\]',
                            caseSensitive: false)
                        .firstMatch(item.notes!);
            final verifiedPriceBasis = verifiedNoteMatch?.group(1)?.trim();
            final unverifiedBasisMatch =
                (item.effectiveCostStatus == 'VERIFIED' || item.notes == null)
                    ? null
                    : RegExp(
                            r'\[(?:Chưa đủ căn cứ xác minh giá vé|Chưa xác minh điều kiện tái vào cửa):\s*([^\]]+)\]',
                            caseSensitive: false)
                        .firstMatch(item.notes!);
            final unverifiedPriceBasis = unverifiedBasisMatch?.group(1)?.trim();

            return Container(
              key: hasViolation
                  ? Key(
                      'ai_preview_item_violation_${day.dayNumber}_${item.orderIndex}')
                  : null,
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: hasViolation
                  ? const EdgeInsets.all(8)
                  : const EdgeInsets.symmetric(vertical: 2),
              decoration: hasViolation
                  ? BoxDecoration(
                      color: cs.errorContainer.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: cs.error),
                    )
                  : null,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.orderIndex}. ',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: hasViolation ? cs.error : cs.primary,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (hasViolation) ...[
                              Icon(Icons.warning_amber_rounded,
                                  size: 15, color: cs.error),
                              const SizedBox(width: 4),
                            ],
                            Expanded(
                              child: Text(
                                item.activity,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: hasViolation ? cs.error : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (hasSystemProposedHours && timeRange != null)
                              Container(
                                key: Key(
                                  'ai_preview_proposed_hours_badge_${day.dayNumber}_${item.orderIndex}',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.amber.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: Colors.amber.shade700.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  'Giờ đề xuất',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.amber.shade900,
                                  ),
                                ),
                              ),
                            Text(
                              metaLabel,
                              style: TextStyle(
                                fontSize: 11,
                                color: item.estimatedCost == null
                                    ? Colors.orange.shade900
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        if (_describeStopTimeShift(
                              item,
                              baselineStops,
                              totalPlanItems: totalPlanItems,
                            ) !=
                            null) ...[
                          const SizedBox(height: 2),
                          Text(
                            _describeStopTimeShift(
                              item,
                              baselineStops,
                              totalPlanItems: totalPlanItems,
                            )!,
                            key: Key(
                              'ai_preview_item_time_change_${day.dayNumber}_${item.orderIndex}',
                            ),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ],
                        if (verifiedPriceBasis != null &&
                            verifiedPriceBasis.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Nguồn giá: $verifiedPriceBasis',
                            key: Key(
                                'ai_preview_item_price_basis_${day.dayNumber}_${item.orderIndex}'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: cs.primary,
                            ),
                          ),
                          if (_formatVerifiedPriceOriginVi(
                                  item.verifiedSourceUrl, item.placeName) !=
                              null) ...[
                            const SizedBox(height: 1.5),
                            Text(
                              'Đơn vị công bố giá: ${_formatVerifiedPriceOriginVi(item.verifiedSourceUrl, item.placeName)!}',
                              key: Key(
                                  'ai_preview_item_source_origin_${day.dayNumber}_${item.orderIndex}'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                        if (unverifiedPriceBasis != null &&
                            unverifiedPriceBasis.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Lưu ý giá: $unverifiedPriceBasis',
                            key: Key(
                                'ai_preview_item_unverified_basis_${day.dayNumber}_${item.orderIndex}'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Colors.orange.shade900,
                            ),
                          ),
                        ],
                        if (hasViolation) ...[
                          const SizedBox(height: 4),
                          ...item.violations.map(
                            (v) => Text(
                              v.message,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: cs.error,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  void _showAddItineraryDialog(int defaultDay) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _AddItinerarySheet(
        defaultDay: defaultDay,
        onSubmit: (request) async {
          final ok = await ref
              .read(tripDetailProvider.notifier)
              .addItineraryItem(widget.tripId, request);
          if (!ok && mounted) {
            final err = ref.read(tripDetailProvider).errorMessage ??
                'Không thể thêm hoạt động vào lịch trình';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                key: const Key('trip_itinerary_error_snackbar'),
                content: Text(err),
              ),
            );
          }
        },
      ),
    );
  }

  List<_SliverItineraryEntry> _flattenItineraries(List<ItineraryModel> days) {
    final entries = <_SliverItineraryEntry>[];
    for (final day in days) {
      entries.add(_DayHeaderEntry(day));
      if (day.items.isEmpty) {
        entries.add(_EmptyDayEntry(day));
      } else {
        for (var i = 0; i < day.items.length; i++) {
          entries.add(
            _DayItemEntry(
              day.items[i],
              isLastInDay: i == day.items.length - 1,
            ),
          );
        }
      }
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(tripDetailProvider);
    final cs = Theme.of(context).colorScheme;

    if (state.trip == null) {
      if (state.errorMessage != null) {
        return Scaffold(
          appBar: AppBar(),
          body: AppErrorState(
            message: state.errorMessage!,
            onRetry: () =>
                ref.read(tripDetailProvider.notifier).loadTrip(widget.tripId),
          ),
        );
      }
      return const Scaffold(
        body: AppLoading(message: 'Đang tải chi tiết chuyến đi...'),
      );
    }

    final trip = state.trip!;
    final viewerUserId = ref.watch(currentTripViewerIdProvider);
    final isOwner = viewerUserId == null || viewerUserId.isEmpty
        ? true
        : trip.userId == viewerUserId;
    final canMutateItineraryItems = trip.status != 'CANCELLED';
    final entries = _flattenItineraries(trip.itineraries);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Text(
          trip.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.h3.copyWith(
            fontSize: 15,
            height: 1.22,
          ),
        ),
        actions: [
          if (trip.status != 'CANCELLED' &&
              trip.itineraries.any((d) => d.items.isNotEmpty))
            IconButton(
              key: const Key('trip_open_on_trip_button'),
              icon: Icon(
                Icons.navigation_outlined,
                size: 20,
                color: cs.primary,
              ),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              tooltip: 'Bắt đầu Đang đi',
              onPressed: () => context.push('/trips/${trip.id}/on-trip'),
            ),
          IconButton(
            key: const Key('trip_detail_open_groups_button'),
            icon: const Icon(Icons.groups_outlined, size: 21),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            tooltip: 'Nhóm đồng hành',
            onPressed: () => context.push(
              isOwner ? '/groups?tripId=${trip.id}' : '/groups',
            ),
          ),
          if (isOwner) ...[
            IconButton(
              key: const Key('trip_detail_edit_button'),
              icon: const Icon(Icons.edit_outlined, size: 20),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
              tooltip: 'Chỉnh sửa',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => TripFormScreen(existingTrip: trip),
                  ),
                );
              },
            ),
            IconButton(
              key: const Key('trip_detail_delete_button'),
              icon: const Icon(Icons.delete_outline, size: 20),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
              tooltip: 'Xóa chuyến đi',
              onPressed: _handleDelete,
            ),
          ],
        ],
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Overview Card
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            trip.title,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (trip.description != null &&
                              trip.description!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              trip.description!,
                              style: TextStyle(
                                  fontSize: 14, color: cs.onSurfaceVariant),
                            ),
                          ],
                          const Divider(height: 24),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _buildInfoColumn(
                                  'Ngân sách',
                                  trip.totalBudget != null
                                      ? formatVndCurrencyAmount(
                                          trip.totalBudget!,
                                          trip.currency,
                                        )
                                      : 'Chưa đặt',
                                  Icons.payments_outlined,
                                  cs,
                                ),
                              ),
                              Expanded(
                                child: _buildInfoColumn(
                                  'Thời gian',
                                  trip.startDate != null
                                      ? '${trip.startDate!.day}/${trip.startDate!.month}'
                                      : 'Chưa chọn',
                                  Icons.calendar_today_outlined,
                                  cs,
                                ),
                              ),
                              Expanded(
                                child: _buildInfoColumn(
                                  'Phong cách',
                                  humanizeTravelStyleVi(trip.travelStyle),
                                  Icons.explore_outlined,
                                  cs,
                                ),
                              ),
                            ],
                          ),
                          if (trip.interests.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: trip.interests
                                  .map(
                                    (tag) => Chip(
                                      label: Text(
                                        humanizeInterestVi(tag),
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // AI Planning Action Card (Owner-only: bulkSaveItinerary requires trip.userId == userId)
                  if (isOwner && trip.status != 'CANCELLED') ...[
                    Card(
                      key: const Key('trip_ai_planner_card'),
                      elevation: 0,
                      color: cs.primaryContainer.withValues(alpha: 0.15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side:
                          BorderSide(color: cs.primary.withValues(alpha: 0.3)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.auto_awesome,
                                  color: cs.primary, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Trợ lý Wandy AI',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: cs.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Wandy sẽ tự động lập lịch trình chi tiết từng ngày dựa trên điểm đến, thời gian, ngân sách và sở thích.',
                            style: TextStyle(
                                fontSize: 13, color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 12),
                          if (state.isGeneratingPlan)
                            Container(
                              key: const Key('ai_plan_generating_preview_status'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cs.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: cs.primary.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: cs.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          'Đang lập bản xem trước',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                            color: cs.primary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_describePreservedPlanRequest(state) !=
                                      null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      'Giữ yêu cầu: ${_describePreservedPlanRequest(state)!}',
                                      key: const Key(
                                        'ai_plan_generating_preserved_request',
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          else if (state.planErrorMessage != null) ...[
                            Container(
                              key: const Key('ai_plan_error_retry_banner'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cs.errorContainer.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: cs.error.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Icons.error_outline,
                                        color: cs.error,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Không thể lập bản xem trước: ${state.planErrorMessage!}',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: cs.error,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_describePreservedPlanRequest(state) !=
                                      null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      'Đã giữ yêu cầu: ${_describePreservedPlanRequest(state)!}',
                                      key: const Key(
                                        'ai_plan_error_preserved_request',
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: AppButton(
                                          key: const Key(
                                            'ai_plan_retry_button',
                                          ),
                                          text: 'Thử lại',
                                          variant: AppButtonVariant.ai,
                                          onPressed: _handleRetryAiPlan,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 48),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                          ),
                                        ),
                                        onPressed: _handleGenerateAiPlan,
                                        child: const Text('Yêu cầu mới'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ] else if (state.generatedPlan != null) ...[
                            Container(
                              key: const Key('trip_unsaved_preview_banner'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: cs.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: cs.primary.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Bạn đang có phương án ${state.generatedPlan!.totalDays} ngày chưa lưu vào chuyến đi.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: AppButton(
                                          key: const Key(
                                            'trip_reopen_unsaved_preview_button',
                                          ),
                                          text: 'Mở lại bản xem trước',
                                          variant: AppButtonVariant.ai,
                                          onPressed: () =>
                                              _showAiPlanPreviewModal(
                                            state.generatedPlan!,
                                            wandyHandoff: _activeWandyHandoff,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(0, 48),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                          ),
                                        ),
                                        onPressed: _handleGenerateAiPlan,
                                        child: const Text('Lập mới'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ] else
                            AppButton(
                              text: 'Lập lịch trình bằng AI',
                              variant: AppButtonVariant.ai,
                              onPressed: _handleGenerateAiPlan,
                            ),
                        ],
                      ),
                    ),
                  ),
                    const SizedBox(height: 16),
                  ],

                  // Itinerary Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Lịch trình chi tiết',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (!_isReordering && canMutateItineraryItems)
                        TextButton.icon(
                          key: const Key('trip_add_activity_header_button'),
                          onPressed: () => _showAddItineraryDialog(1),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Thêm hoạt động'),
                        ),
                    ],
                  ),
                  if (_resolveSavedTripCostSummary(trip) != null)
                    Builder(
                      builder: (context) {
                        final savedSummary = _resolveSavedTripCostSummary(trip)!;
                        final savedKnownTotal = _computeSavedKnownCostTotal(trip);
                        final savedUnknownCount =
                            _computeSavedUnknownCostCount(trip);
                        final hasBudget =
                            trip.totalBudget != null && trip.totalBudget! > 0;
                        final isOver =
                            hasBudget && savedKnownTotal > trip.totalBudget!;
                        final remaining = hasBudget
                            ? (trip.totalBudget! - savedKnownTotal)
                            : null;
                        return Container(
                          key: const Key('saved_trip_cost_summary_card'),
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer
                                .withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (hasBudget) ...[
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        'Ngân sách chuyến: ${formatVndCurrencyAmount(trip.totalBudget!, trip.currency)}',
                                        key: const Key(
                                          'saved_trip_budget_header_text',
                                        ),
                                        style: AppTypography.caption.copyWith(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      isOver
                                          ? 'Vượt ${formatVndCurrencyAmount(savedKnownTotal - trip.totalBudget!, trip.currency)}'
                                          : (savedUnknownCount == 0 &&
                                                  remaining != null
                                              ? 'Còn dư ${formatVndCurrencyAmount(remaining, trip.currency)}'
                                              : 'Chưa đủ căn cứ tính tiền dư'),
                                      key: const Key(
                                        'saved_trip_budget_balance_text',
                                      ),
                                      style: AppTypography.caption.copyWith(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: isOver
                                            ? cs.error
                                            : (savedUnknownCount == 0
                                                ? AppColors.primary
                                                : AppColors.warning),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                              ],
                              if (_extractSavedTripPartySummaryLine(
                                    trip,
                                    savedKnownTotal: savedKnownTotal,
                                    savedUnknownCount: savedUnknownCount,
                                  ) !=
                                  null) ...[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    _extractSavedTripPartySummaryLine(
                                      trip,
                                      savedKnownTotal: savedKnownTotal,
                                      savedUnknownCount: savedUnknownCount,
                                    )!,
                                    key: const Key(
                                      'saved_trip_party_total_summary_text',
                                    ),
                                    style: AppTypography.label.copyWith(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.primaryDeep,
                                    ),
                                  ),
                                ),
                              ],
                              Row(
                                children: [
                                  const Icon(
                                    Icons.receipt_long_outlined,
                                    size: 16,
                                    color: AppColors.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      savedSummary,
                                      key: const Key(
                                        'trip_saved_cost_provenance_summary',
                                      ),
                                      style: AppTypography.label.copyWith(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: savedSummary
                                                .contains('vượt ngân sách')
                                            ? cs.error
                                            : (savedUnknownCount > 0
                                                ? AppColors.warning
                                                : AppColors.primaryDeep),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  if (!_isReordering &&
                      trip.status != 'CANCELLED' &&
                      trip.itineraries.any((d) => d.items.isNotEmpty))
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          FilledButton.tonalIcon(
                            key: const Key('trip_open_on_trip_inline_button'),
                            onPressed: () =>
                                context.push('/trips/${trip.id}/on-trip'),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                            ),
                            icon: const Icon(
                              Icons.navigation_outlined,
                              size: 15,
                            ),
                            label: const Text(
                              'Mở Đang đi',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (isOwner &&
                              trip.itineraries.any((d) => d.items.length >= 2))
                            TextButton.icon(
                              key: const Key('trip_itinerary_reorder_toggle'),
                              onPressed: () => _enterReorderMode(trip),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.swap_vert, size: 18),
                              label: const Text('Đổi thứ tự'),
                            ),
                        ],
                      ),
                    ),
                  if (_isReordering)
                    Container(
                      key: const Key('trip_itinerary_reorder_toolbar'),
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: cs.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.drag_indicator,
                                size: 18,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Kéo giữ biểu tượng ≡ để đổi thứ tự hoạt động, sau đó nhấn Lưu thứ tự.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurface,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                key: const Key('trip_itinerary_reorder_cancel'),
                                onPressed: state.isSavingOrder
                                    ? null
                                    : _cancelReorderMode,
                                child: const Text('Hủy'),
                              ),
                              const SizedBox(width: 8),
                              AppButton(
                                key: const Key('trip_itinerary_reorder_save'),
                                text: 'Lưu thứ tự',
                                icon: Icons.check,
                                isFullWidth: false,
                                isLoading: state.isSavingOrder,
                                onPressed: _saveReorderedItinerary,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (trip.itineraries.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.lg,
              ),
              sliver: SliverToBoxAdapter(
                child: Card(
                  elevation: 0,
                  color: cs.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  child: const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        'Chưa có lịch trình. Hãy nhấn "Thêm hoạt động" để bắt đầu!',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (_isReordering)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.xl,
              ),
              sliver: SliverList.builder(
                itemCount: _draftItineraries.length,
                itemBuilder: (context, dayIdx) {
                  return _buildReorderableDaySection(
                    _draftItineraries[dayIdx],
                    cs,
                    isDisabled: state.isSavingOrder,
                  );
                },
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.xl,
              ),
              sliver: SliverList.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  switch (entry) {
                    case _DayHeaderEntry(:final day):
                      return _buildDayHeader(day, cs, canMutateItineraryItems);
                    case _EmptyDayEntry():
                      return _buildEmptyDayCard(cs);
                    case _DayItemEntry(:final item, :final isLastInDay):
                      return _buildLazyItemCard(
                        item,
                        cs,
                        isLastInDay,
                        canMutateItineraryItems,
                      );
                  }
                },
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.xxl + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: SliverToBoxAdapter(
              child: TripMembersAndInvitesCard(trip: trip, isOwner: isOwner),
            ),
          ),
        ],
      ),
      ),
    );
  }

  int _computeSavedKnownCostTotal(TripModel trip) {
    if (trip.costProvenanceBreakdown != null) {
      final bd = trip.costProvenanceBreakdown!;
      return bd.verifiedPlaceCostTotal + bd.unverifiedAiEstimatedCostTotal;
    }
    var sum = 0;
    for (final d in trip.itineraries) {
      for (final item in d.items) {
        if (item.estimatedCost != null) {
          sum += item.estimatedCost!;
        }
      }
    }
    return sum;
  }

  int _computeSavedUnknownCostCount(TripModel trip) {
    if (trip.costProvenanceBreakdown != null) {
      return trip.costProvenanceBreakdown!.unknownCostItemCount;
    }
    var count = 0;
    for (final d in trip.itineraries) {
      for (final item in d.items) {
        if (item.estimatedCost == null) {
          count++;
        }
      }
    }
    return count;
  }

  String? _resolveSavedTripCostSummary(TripModel trip) {
    final serverText = trip.costSummaryText?.trim();
    if (serverText != null && serverText.isNotEmpty) {
      return serverText;
    }
    if (trip.costProvenanceBreakdown != null) {
      final bd = trip.costProvenanceBreakdown!;
      final knownTotal =
          bd.verifiedPlaceCostTotal + bd.unverifiedAiEstimatedCostTotal;
      final over = trip.totalBudget != null &&
          trip.totalBudget! > 0 &&
          knownTotal > trip.totalBudget!;
      return formatC4ProvenanceSummary(
        breakdown: bd,
        totalBudget: trip.totalBudget,
        isOverBudget: over,
        knownCostTotal: knownTotal,
      );
    }
    final allItems = trip.itineraries.expand((d) => d.items).toList();
    if (allItems.isEmpty) return null;
    var verifiedTotal = 0;
    var verifiedCount = 0;
    var verifiedFreeCount = 0;
    var estimatedTotal = 0;
    var estimatedCount = 0;
    var unknownCount = 0;
    for (final item in allItems) {
      if (item.estimatedCost == null) {
        unknownCount++;
      } else if (item.effectiveCostStatus == 'VERIFIED') {
        verifiedCount++;
        verifiedTotal += item.estimatedCost!;
        if (item.estimatedCost == 0) verifiedFreeCount++;
      } else {
        estimatedCount++;
        estimatedTotal += item.estimatedCost!;
      }
    }
    final knownTotal = verifiedTotal + estimatedTotal;
    final over = trip.totalBudget != null &&
        trip.totalBudget! > 0 &&
        knownTotal > trip.totalBudget!;
    return formatC4ProvenanceSummary(
      breakdown: CostProvenanceBreakdownModel(
        verifiedPlaceCostTotal: verifiedTotal,
        verifiedPlaceCostItemCount: verifiedCount,
        verifiedFreeItemCount: verifiedFreeCount,
        unverifiedAiEstimatedCostTotal: estimatedTotal,
        unverifiedAiEstimatedItemCount: estimatedCount,
        unknownCostItemCount: unknownCount,
      ),
      totalBudget: trip.totalBudget,
      isOverBudget: over,
      knownCostTotal: knownTotal,
    );
  }

  String? _formatVerifiedPriceOriginVi(String? sourceUrl, String? placeName) {
    final trimmedUrl = sourceUrl?.trim() ?? '';
    final trimmedPlace = placeName?.trim() ?? '';
    if (trimmedUrl.isEmpty) {
      return trimmedPlace.isNotEmpty ? 'Bảng giá chính thức · $trimmedPlace' : null;
    }
    final uri = Uri.tryParse(trimmedUrl);
    final host = (uri?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');
    if (host.isNotEmpty && trimmedPlace.isNotEmpty) {
      return '$trimmedPlace ($host)';
    }
    if (host.isNotEmpty) return host;
    return trimmedPlace.isNotEmpty ? trimmedPlace : null;
  }

  String? _extractSavedTripPartySummaryLine(
    TripModel trip, {
    required int savedKnownTotal,
    required int savedUnknownCount,
  }) {
    if (savedUnknownCount > 0) return null;
    final allItems = trip.itineraries.expand((d) => d.items).toList();
    if (allItems.isEmpty) return null;

    int? partySize;
    String? partyDesc;
    for (final item in allItems) {
      final rawNotes = item.notes?.trim();
      if (rawNotes == null || rawNotes.isEmpty) continue;
      final head = rawNotes.split('[').first.split('·').first.trim();
      final parsed = WandyPlanningContext.extractFromPrompt(head) ??
          WandyPlanningContext.extractFromPrompt(rawNotes);
      if (parsed?.partySize != null && parsed!.partySize! > 0) {
        partySize = parsed.partySize;
        partyDesc = parsed.partyDescription;
        break;
      }
    }
    if (partySize == null &&
        trip.description != null &&
        trip.description!.trim().isNotEmpty) {
      final parsed = WandyPlanningContext.extractFromPrompt(trip.description!);
      if (parsed?.partySize != null && parsed!.partySize! > 0) {
        partySize = parsed.partySize;
        partyDesc = parsed.partyDescription;
      }
    }
    if (partySize == null || partySize <= 0) return null;
    final costStr = formatVndCurrencyAmount(savedKnownTotal, trip.currency);
    final roleSuffix = (partyDesc != null &&
            partyDesc.isNotEmpty &&
            partyDesc != '$partySize người')
        ? ' ($partyDesc)'
        : '';
    return 'Tổng tiền: $partySize người – $costStr$roleSuffix';
  }

  String? _extractSavedItemVerifiedBasis(ItineraryItemModel item) {
    final notes = item.notes;
    if (notes == null || notes.trim().isEmpty) return null;
    final m = RegExp(
      r'\[Nguồn giá đã xác minh:\s*([^\]]+)\]',
      caseSensitive: false,
    ).firstMatch(notes);
    final basis = m?.group(1)?.trim();
    if (basis == null || basis.isEmpty) return null;
    final pName = item.placeName?.trim();
    if (pName != null && pName.isNotEmpty) {
      return '$basis · $pName';
    }
    return basis;
  }

  String? _cleanSavedItemNotes(String? notes) {
    if (notes == null || notes.trim().isEmpty) return null;
    var cleaned = notes
        .replaceAll(
          RegExp(r'\[Nguồn giá đã xác minh:\s*[^\]]+\]', caseSensitive: false),
          '',
        )
        .replaceAll(
          'do hệ thống đề xuất để bạn xác nhận',
          'đã xác nhận lưu vào chuyến đi',
        )
        .trim();
    cleaned = cleaned.replaceAll(RegExp(r'\s*·\s*$'), '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  Widget _buildInfoColumn(
    String label,
    String value,
    IconData icon,
    ColorScheme cs,
  ) {
    return Column(
      children: [
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(height: 4),
        Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _buildDayHeader(
    ItineraryModel day,
    ColorScheme cs,
    bool canMutateItineraryItems,
  ) {
    final borderColor = cs.outlineVariant.withValues(alpha: 0.5);
    final formattedTitle = _formatConsistentDayTitle(day.dayNumber, day.title);
    final formattedDate = _formatConsistentDayDateVi(day.date);
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
        border: Border(
          top: BorderSide(color: borderColor),
          left: BorderSide(color: borderColor),
          right: BorderSide(color: borderColor),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formattedTitle,
                  style:
                      const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                if (formattedDate != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    formattedDate,
                    key: Key('saved_day_date_${day.dayNumber}'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (canMutateItineraryItems)
            TextButton(
              onPressed: () => _showAddItineraryDialog(day.dayNumber),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
              child: const Text('+ Hoạt động', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyDayCard(ColorScheme cs) {
    final borderColor = cs.outlineVariant.withValues(alpha: 0.5);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(14)),
        border: Border.all(color: borderColor),
      ),
      child: const Text('Chưa có hoạt động nào trong ngày này.'),
    );
  }

  Widget _buildReorderableDaySection(
    ItineraryModel day,
    ColorScheme cs, {
    required bool isDisabled,
  }) {
    final borderColor = cs.outlineVariant.withValues(alpha: 0.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            border: Border(
              top: BorderSide(color: borderColor),
              left: BorderSide(color: borderColor),
              right: BorderSide(color: borderColor),
            ),
          ),
          child: Text(
            day.title != null && day.title!.isNotEmpty
                ? (day.title!.startsWith('Ngay') ||
                        day.title!.startsWith('Ngày')
                    ? day.title!
                    : 'Ngày ${day.dayNumber}: ${day.title}')
                : 'Ngày ${day.dayNumber}',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          ),
        ),
        if (day.items.isEmpty)
          _buildEmptyDayCard(cs)
        else
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius:
                  const BorderRadius.vertical(bottom: Radius.circular(14)),
              border: Border.all(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: ReorderableListView.builder(
              key: Key('trip_reorder_list_day_${day.dayNumber}'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: day.items.length,
              onReorderItem: (oldIndex, newIndex) {
                if (isDisabled) return;
                _handleDraftDayReorder(day.dayNumber, oldIndex, newIndex);
              },
              itemBuilder: (context, itemIndex) {
                final item = day.items[itemIndex];
                final isLast = itemIndex == day.items.length - 1;
                return Container(
                  key: ValueKey('trip_reorder_tile_${item.id}'),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    border: isLast
                        ? null
                        : Border(bottom: BorderSide(color: borderColor)),
                  ),
                  child: ListTile(
                    leading: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ReorderableDragStartListener(
                          index: itemIndex,
                          enabled: !isDisabled,
                          child: Container(
                            key: Key('trip_reorder_handle_${item.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 8,
                            ),
                            child: Icon(
                              Icons.drag_handle,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          key: Key('trip_reorder_badge_${item.id}'),
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '${item.orderIndex}',
                              style: TextStyle(
                                color: cs.primary,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    title: Text(
                      item.activity,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: item.placeId != null
                        ? Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              item.placeName ?? 'Địa điểm đã lưu',
                              key: Key('trip_reorder_place_${item.placeId}'),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        : null,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildLazyItemCard(
    ItineraryItemModel item,
    ColorScheme cs,
    bool isLastInDay,
    bool canMutateItineraryItems,
  ) {
    final borderColor = cs.outlineVariant.withValues(alpha: 0.5);
    final radius = isLastInDay
        ? const BorderRadius.vertical(bottom: Radius.circular(14))
        : BorderRadius.zero;
    return Container(
      margin: EdgeInsets.only(bottom: isLastInDay ? 12 : 0),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border(
          left: BorderSide(color: borderColor),
          right: BorderSide(color: borderColor),
          bottom: BorderSide(color: borderColor),
        ),
      ),
      child: Material(
        color: cs.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: _buildItineraryItemRow(item, cs, canMutateItineraryItems),
      ),
    );
  }

  Widget _buildItineraryItemRow(
    ItineraryItemModel item,
    ColorScheme cs,
    bool canMutateItineraryItems,
  ) {
    final timeRange = formatItineraryTimeRange(item.startTime, item.endTime);
    return ListTile(
      key: Key('trip_itinerary_item_${item.id}'),
      onTap: item.placeId != null
          ? () => context.push('/places/${item.placeId}')
          : null,
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Center(
          child: Text(
            '${item.orderIndex}',
            style: TextStyle(color: cs.primary, fontWeight: FontWeight.bold),
          ),
        ),
      ),
      title: Text(
        item.activity,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.placeId != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.place_outlined, size: 13, color: cs.primary),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      item.placeName ?? 'Xem chi tiết địa điểm đã lưu',
                      key: Key('trip_item_place_${item.placeId}'),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (timeRange != null)
            Text(
              'Thời gian: $timeRange',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          Text(
            item.estimatedCost == null
                ? 'Chi phí: Chưa biết giá'
                : item.effectiveCostStatus == 'VERIFIED'
                    ? (item.estimatedCost == 0
                        ? ((item.costBadgeVi != null &&
                                item.costBadgeVi!.trim().isNotEmpty &&
                                !item.costBadgeVi!.trim().startsWith('Miễn phí'))
                            ? 'Chi phí: 0đ · ${item.costBadgeVi!.trim()}'
                            : 'Chi phí: 0đ · Miễn phí (Đã xác minh)')
                        : 'Chi phí: ${formatDotVndAmount(item.estimatedCost!)}đ · Đã xác minh')
                    : 'Chi phí: ${formatDotVndAmount(item.estimatedCost!)}đ · Tạm tính',
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: item.estimatedCost == null
                  ? AppColors.warning
                  : (item.effectiveCostStatus == 'VERIFIED'
                      ? AppColors.primary
                      : AppColors.textSecondary),
            ),
          ),
          if (_extractSavedItemVerifiedBasis(item) != null)
            Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: Text(
                'Nguồn giá: ${_extractSavedItemVerifiedBasis(item)!}',
                key: Key('saved_item_price_basis_${item.id}'),
                style: AppTypography.caption.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
            ),
          if (_cleanSavedItemNotes(item.notes) != null)
            Text(
              'Ghi chú: ${_cleanSavedItemNotes(item.notes)!}',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Builder(
                  builder: (_) {
                    final stopTarget = (item.placeName?.trim().isNotEmpty ==
                            true)
                        ? item.placeName!.trim()
                        : item.activity.trim();
                    final directionsLabel = stopTarget.isNotEmpty
                        ? 'Chỉ đường đến $stopTarget'
                        : 'Chỉ đường';
                    return Semantics(
                      button: true,
                      excludeSemantics: true,
                      label: directionsLabel,
                      child: OutlinedButton.icon(
                        key: Key('trip_item_directions_${item.id}'),
                        onPressed: () {
                          openUnifiedDirectionsFlow(
                            context,
                            ref,
                            destinationName: item.placeName ?? item.activity,
                            latitude: item.placeLatitude,
                            longitude: item.placeLongitude,
                            placeId: item.placeId,
                            initialTransportMode: item.transportMode,
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side: BorderSide(
                            color: cs.primary.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: Icon(
                          resolveInitialDirectionsTravelMode(
                                    item.transportMode,
                                  ) ==
                                  DirectionsTravelMode.walking
                              ? Icons.directions_walk
                              : Icons.directions_outlined,
                          size: 14,
                          color: cs.primary,
                        ),
                        label: Text(
                          directionsLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('trip_item_open_on_trip_${item.id}'),
            icon: Icon(Icons.flag_outlined, size: 19, color: cs.primary),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            tooltip: 'Đang đi chặng này',
            onPressed: () {
              context.push(
                '/trips/${widget.tripId}/on-trip?itemId=${Uri.encodeComponent(item.id)}',
              );
            },
          ),
          if (canMutateItineraryItems)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              tooltip: 'Xóa hoạt động',
              onPressed: () async {
                final ok = await ref
                    .read(tripDetailProvider.notifier)
                    .deleteItineraryItem(widget.tripId, item.id);
                if (ok && mounted) {
                  final companion =
                      ref.read(onTripCompanionProvider.notifier);
                  unawaited(
                    companion.onItineraryItemDeleted(
                      tripId: widget.tripId,
                      itemId: item.id,
                    ),
                  );
                  final refreshed = ref.read(tripDetailProvider).trip;
                  if (refreshed != null) {
                    unawaited(companion.cacheTripSnapshot(refreshed));
                  }
                } else if (!ok && mounted) {
                  final err = ref.read(tripDetailProvider).errorMessage ??
                      'Không thể xóa hoạt động khỏi lịch trình';
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      key: const Key('trip_itinerary_error_snackbar'),
                      content: Text(err),
                    ),
                  );
                }
              },
            ),
        ],
      ),
    );
  }
}

class _AddItinerarySheet extends StatefulWidget {
  final int defaultDay;
  final Future<void> Function(AddItineraryItemRequest request) onSubmit;

  const _AddItinerarySheet({
    required this.defaultDay,
    required this.onSubmit,
  });

  @override
  State<_AddItinerarySheet> createState() => _AddItinerarySheetState();
}

class _AddItinerarySheetState extends State<_AddItinerarySheet> {
  final _activityController = TextEditingController();
  final _timeController = TextEditingController();
  final _costController = TextEditingController();
  final _notesController = TextEditingController();
  late int _selectedDay;
  String? _dialogError;

  @override
  void initState() {
    super.initState();
    _selectedDay = widget.defaultDay;
  }

  @override
  void dispose() {
    _activityController.dispose();
    _timeController.dispose();
    _costController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Thêm hoạt động vào lịch trình',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Text('Ngày thứ: '),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _selectedDay,
                  items: List.generate(
                    14,
                    (i) => DropdownMenuItem(
                      value: i + 1,
                      child: Text('Ngày ${i + 1}'),
                    ),
                  ),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedDay = val);
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            AppTextField(
              key: const Key('trip_add_item_activity_input'),
              controller: _activityController,
              labelText: 'Hoạt động / Địa điểm *',
              hintText: 'VD: Tham quan Hồ Gươm',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: AppTextField(
                    key: const Key('trip_add_item_time_input'),
                    controller: _timeController,
                    labelText: 'Thời gian',
                    hintText: '09:00',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AppTextField(
                    key: const Key('trip_add_item_cost_input'),
                    controller: _costController,
                    keyboardType: TextInputType.number,
                    labelText: 'Chi phí (VND)',
                    hintText: '100000',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            AppTextField(
              key: const Key('trip_add_item_notes_input'),
              controller: _notesController,
              labelText: 'Ghi chú',
              hintText: 'Lưu ý, địa chỉ...',
            ),
            if (_dialogError != null) ...[
              const SizedBox(height: 10),
              Text(
                _dialogError!,
                key: const Key('trip_add_item_dialog_error'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 20),
            AppButton(
              key: const Key('trip_add_item_submit_button'),
              text: 'Thêm vào lịch trình',
              onPressed: () async {
                final activity = _activityController.text.trim();
                if (activity.isEmpty) {
                  setState(() => _dialogError = 'Vui lòng nhập tên hoạt động');
                  return;
                }

                final rawCost = _costController.text.trim();
                int? cost;
                if (rawCost.isNotEmpty) {
                  cost = int.tryParse(rawCost);
                  if (cost == null || cost < 0) {
                    setState(
                      () => _dialogError = 'Chi phí phải là số nguyên không âm',
                    );
                    return;
                  }
                }

                final req = AddItineraryItemRequest(
                  dayNumber: _selectedDay,
                  activity: activity,
                  startTime: _timeController.text.trim(),
                  estimatedCost: cost,
                  notes: _notesController.text.trim(),
                );
                Navigator.pop(context);
                await widget.onSubmit(req);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AiPlanPromptDialog extends StatefulWidget {
  const _AiPlanPromptDialog();

  @override
  State<_AiPlanPromptDialog> createState() => _AiPlanPromptDialogState();
}

class _AiPlanPromptDialogState extends State<_AiPlanPromptDialog> {
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Lập lịch trình bằng AI'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Wandy sẽ sử dụng thông tin chuyến đi (điểm đến, ngày, ngân sách, sở thích) để lên lịch trình tối ưu nhất.',
            ),
            const SizedBox(height: 12),
            Text(
              'Yêu cầu thêm (tùy chọn)',
              style: AppTypography.label.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            AppTextField(
              key: const Key('trip_ai_plan_prompt_input'),
              controller: _noteController,
              maxLines: 2,
              hintText: 'VD: Ưu tiên quán ăn ngon, chụp ảnh...',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('trip_ai_plan_cancel_button'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        AppButton(
          key: const Key('trip_ai_plan_confirm_button'),
          text: 'Bắt đầu lập',
          variant: AppButtonVariant.ai,
          isFullWidth: false,
          onPressed: () => Navigator.pop(context, _noteController.text.trim()),
        ),
      ],
    );
  }
}
