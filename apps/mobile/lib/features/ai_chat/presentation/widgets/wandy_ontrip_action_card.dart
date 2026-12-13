import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../trips/data/trip_models.dart';
import '../../../trips/data/wandy_ontrip_action_models.dart';
import '../../../trips/presentation/on_trip_screen.dart';
import '../../../trips/providers/on_trip_companion_provider.dart';
import '../../../trips/providers/trip_provider.dart';
import '../../providers/chat_provider.dart';

/// Synchronous in-flight mutex keyed by `proposalId` so rapid double-taps on
/// "Xác nhận đặt nhắc" NEVER create or schedule more than one reminder.
final Set<String> _inFlightReminderConfirmProposalIds = <String>{};

class WandyOnTripActionCard extends ConsumerStatefulWidget {
  final String messageId;
  final WandyOnTripActionProposal proposal;

  const WandyOnTripActionCard({
    super.key,
    required this.messageId,
    required this.proposal,
  });

  @override
  ConsumerState<WandyOnTripActionCard> createState() =>
      _WandyOnTripActionCardState();
}

class _WandyOnTripActionCardState extends ConsumerState<WandyOnTripActionCard> {
  late final TextEditingController _noteEditController;
  bool _isSavingNote = false;
  bool _confirmedReminderLocally = false;

  @override
  void initState() {
    super.initState();
    _noteEditController =
        TextEditingController(text: widget.proposal.proposedContent);
  }

  @override
  void didUpdateWidget(covariant WandyOnTripActionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.proposal.proposalId != widget.proposal.proposalId) {
      _noteEditController.text = widget.proposal.proposedContent;
      _confirmedReminderLocally = false;
    }
  }

  @override
  void dispose() {
    _noteEditController.dispose();
    super.dispose();
  }

  ({TripModel trip, ItineraryModel day, ItineraryItemModel item})?
      _findStopInTrip(TripModel? trip, String itemId) {
    if (trip == null) return null;
    for (final day in trip.itineraries) {
      for (final item in day.items) {
        if (item.id == itemId) {
          return (trip: trip, day: day, item: item);
        }
      }
    }
    return null;
  }

  Future<void> _handleConfirmReminder() async {
    final prop = widget.proposal;
    final alreadyConfirmedInProvider = ref.read(chatProvider).messages.any(
          (m) =>
              m.id == widget.messageId &&
              (m.onTripProposal?.isConfirmed ?? false),
        );
    if (prop.isConfirmed ||
        _confirmedReminderLocally ||
        alreadyConfirmedInProvider ||
        _inFlightReminderConfirmProposalIds.contains(prop.proposalId)) {
      return;
    }
    _inFlightReminderConfirmProposalIds.add(prop.proposalId);

    try {
      final chatNotifier = ref.read(chatProvider.notifier);
      final trip =
          await chatNotifier.resolveTripForOnTripContext(prop.tripId);
      final found = _findStopInTrip(trip, prop.itemId);
      if (found == null) return;

      final companion = ref.read(onTripCompanionProvider.notifier);
      await companion.ensureHydrated();

      // Best-effort server schedule-drift confirmation (`POST /ai/chat/stop-proposals/confirm`)
      try {
        final confirmResult = await ref
            .read(chatRepositoryProvider)
            .confirmStopReminderProposal(
              tripId: prop.tripId,
              itemId: prop.itemId,
              leadMinutes: prop.leadMinutes,
              snapshotApprovedStartTime:
                  prop.effectiveStartTimeHm ?? found.item.startTime,
              snapshotApprovedEndTime: found.item.endTime,
            );
        if (confirmResult != null &&
            confirmResult['status'] == 'SCHEDULE_CHANGED_RECONFIRM_REQUIRED') {
          final msg = (confirmResult['displayMessageVi'] as String?)?.trim() ??
              'Giờ chặng đã thay đổi khi thẻ đang mở. Vui lòng kiểm tra lại giờ mới.';
          unawaited(
            ref.read(tripDetailProvider.notifier).loadTrip(prop.tripId),
          );
          if (mounted) {
            ScaffoldMessenger.of(context)
              ..removeCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  content: Text(msg),
                ),
              );
          }
          return;
        }
      } catch (_) {
        // Offline / stub mode: proceed with local scheduleOrUpdateReminder.
      }

      final reminderText = prop.proposedContent.trim();
      final defaultReminderText = 'Chuẩn bị xuất phát đi ${prop.stopName}';
      final noteIfEmpty = reminderText.isNotEmpty &&
              !reminderText.startsWith(defaultReminderText)
          ? reminderText
          : null;
      final scheduled = await companion.scheduleOrUpdateReminder(
        trip: found.trip,
        day: found.day,
        item: found.item,
        leadMinutes: prop.leadMinutes,
        requireFutureTrigger: true,
        noteIfEmpty: noteIfEmpty,
      );
      if (scheduled == null) {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..removeCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                key: Key('wandy_ontrip_reminder_expired_snackbar'),
                behavior: SnackBarBehavior.floating,
                content: Text(
                  'Giờ nhắc đã qua hoặc chưa hợp lệ. '
                  'Hãy chọn giờ nhắc mới trong màn Đang đi.',
                ),
              ),
            );
        }
        return;
      }

      _confirmedReminderLocally = true;
      final summary =
          'Đã đặt lời nhắc lúc ${scheduled.reminderHmLabel} cho "${prop.stopName}"';
      chatNotifier.markOnTripProposalConfirmed(
        messageId: widget.messageId,
        summaryVi: summary,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('wandy_ontrip_reminder_confirmed_snackbar'),
            behavior: SnackBarBehavior.floating,
            content: Text(summary),
          ),
        );
    } finally {
      _inFlightReminderConfirmProposalIds.remove(prop.proposalId);
    }
  }

  Future<void> _handleSaveEditedNote() async {
    if (_isSavingNote) return;
    final editedText = _noteEditController.text.trim();
    if (editedText.isEmpty) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Vui lòng nhập nội dung ghi chú trước khi lưu.'),
          ),
        );
      return;
    }

    setState(() => _isSavingNote = true);
    try {
      final prop = widget.proposal;
      final chatNotifier = ref.read(chatProvider.notifier);
      final trip =
          await chatNotifier.resolveTripForOnTripContext(prop.tripId);
      final found = _findStopInTrip(trip, prop.itemId);
      if (found == null) return;

      final companion = ref.read(onTripCompanionProvider.notifier);
      await companion.ensureHydrated();
      await companion.saveStopNote(
        trip: found.trip,
        day: found.day,
        item: found.item,
        note: editedText,
      );

      // Best-effort server PATCH sync (`PATCH /trips/:id/itinerary/:itemId`)
      try {
        await ref.read(tripRepositoryProvider).updateItineraryItem(
              found.trip.id,
              found.item.id,
              notes: editedText,
            );
        if (ref.read(tripDetailProvider).trip?.id == found.trip.id) {
          unawaited(
            ref.read(tripDetailProvider.notifier).loadTrip(found.trip.id),
          );
        }
      } catch (_) {
        // Offline-safe: local OnTripCompanion persistence already succeeded.
      }

      final summary = 'Đã lưu ghi chú cho "${prop.stopName}"';
      chatNotifier.markOnTripProposalConfirmed(
        messageId: widget.messageId,
        summaryVi: summary,
        updatedContent: editedText,
      );

      if (!mounted) return;
      FocusScope.of(context).unfocus();
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            key: const Key('wandy_ontrip_note_saved_snackbar'),
            behavior: SnackBarBehavior.floating,
            content: Text(summary),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isSavingNote = false);
      }
    }
  }

  Future<void> _handleOpenDirections() async {
    final prop = widget.proposal;
    final chatNotifier = ref.read(chatProvider.notifier);
    final trip = await chatNotifier.resolveTripForOnTripContext(prop.tripId);
    final found = _findStopInTrip(trip, prop.itemId);
    if (!mounted || found == null) return;

    await openOnTripStopDirectionsMap(
      context,
      ref,
      trip: found.trip,
      item: found.item,
    );
  }

  @override
  Widget build(BuildContext context) {
    final prop = widget.proposal;
    switch (prop.kind) {
      case WandyOnTripProposalKind.reminder:
        return _buildReminderCard(context, prop);
      case WandyOnTripProposalKind.note:
        return _buildNoteCard(context, prop);
      case WandyOnTripProposalKind.directions:
        return _buildDirectionsCard(context, prop);
      case WandyOnTripProposalKind.disambiguation:
        return _buildDisambiguationCard(context, prop);
    }
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
    Key? valueKey,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 15, color: AppColors.primary),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: AppTypography.bodyS.copyWith(
                  color: AppColors.textPrimary,
                  height: 1.38,
                ),
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  TextSpan(
                    text: value,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              key: valueKey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReminderCard(
    BuildContext context,
    WandyOnTripActionProposal prop,
  ) {
    final rawStart = (prop.effectiveStartTimeHm?.trim().isNotEmpty == true)
        ? prop.effectiveStartTimeHm!.trim()
        : prop.stopTimeRangeLabel.split(' ').first.trim();
    final timeDisplay = prop.reminderHmLabel != null
        ? (rawStart.isNotEmpty && !rawStart.startsWith('Chưa')
            ? 'Chặng lúc $rawStart · Nhắc lúc ${prop.reminderHmLabel} (trước ${prop.leadMinutes} phút)'
            : 'Nhắc lúc ${prop.reminderHmLabel} (trước ${prop.leadMinutes} phút · giờ chặng ${prop.stopTimeRangeLabel})')
        : prop.stopTimeRangeLabel;

    return Container(
      key: Key('wandy_ontrip_reminder_card_${widget.messageId}'),
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: AppColors.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active_outlined,
                size: 17,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Đề xuất lời nhắc chặng đi',
                  style: AppTypography.label.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 14, thickness: 0.8),
          _buildInfoRow(
            icon: Icons.place_outlined,
            label: 'Chặng',
            value: prop.stopName,
            valueKey: Key('wandy_ontrip_reminder_stop_${widget.messageId}'),
          ),
          _buildInfoRow(
            icon: Icons.calendar_today_outlined,
            label: 'Ngày',
            value: prop.dateLabel,
            valueKey: Key('wandy_ontrip_reminder_date_${widget.messageId}'),
          ),
          _buildInfoRow(
            icon: Icons.access_time_rounded,
            label: 'Giờ',
            value: timeDisplay,
            valueKey: Key('wandy_ontrip_reminder_time_${widget.messageId}'),
          ),
          _buildInfoRow(
            icon: Icons.notes_rounded,
            label: 'Nội dung',
            value: prop.proposedContent,
            valueKey: Key('wandy_ontrip_reminder_content_${widget.messageId}'),
          ),
          const SizedBox(height: 6),
          if (prop.isConfirmed)
            Container(
              key: Key('wandy_ontrip_reminder_confirmed_badge_${widget.messageId}'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.shade300),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    size: 17,
                    color: Colors.green.shade700,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      prop.confirmedSummaryVi ??
                          'Đã đặt lời nhắc lúc ${prop.reminderHmLabel}',
                      style: AppTypography.bodyS.copyWith(
                        color: Colors.green.shade800,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: Semantics(
                button: true,
                excludeSemantics: true,
                label: 'Xác nhận đặt lời nhắc cho ${prop.stopName}',
                child: FilledButton.icon(
                  key: Key(
                    'wandy_ontrip_confirm_reminder_button_${widget.messageId}',
                  ),
                  onPressed: _handleConfirmReminder,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text(
                    'Xác nhận đặt nhắc',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNoteCard(
    BuildContext context,
    WandyOnTripActionProposal prop,
  ) {
    return Container(
      key: Key('wandy_ontrip_note_card_${widget.messageId}'),
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.edit_note_rounded,
                size: 18,
                color: AppColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Xem & sửa ghi chú trước khi lưu',
                  style: AppTypography.label.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 14, thickness: 0.8),
          _buildInfoRow(
            icon: Icons.place_outlined,
            label: 'Chặng',
            value: prop.stopName,
          ),
          _buildInfoRow(
            icon: Icons.schedule_rounded,
            label: 'Thời gian',
            value: '${prop.dateLabel} · ${prop.stopTimeRangeLabel}',
          ),
          const SizedBox(height: 4),
          TextField(
            key: Key('wandy_ontrip_note_input_${widget.messageId}'),
            controller: _noteEditController,
            minLines: 2,
            maxLines: 4,
            style: AppTypography.bodyS.copyWith(
              color: AppColors.textPrimary,
              fontSize: 13.5,
            ),
            decoration: InputDecoration(
              labelText: 'Nội dung ghi chú cho ${prop.stopName}',
              filled: true,
              fillColor: AppColors.background,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (prop.isConfirmed && prop.confirmedSummaryVi != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                key: Key('wandy_ontrip_note_saved_badge_${widget.messageId}'),
                children: [
                  Icon(
                    Icons.check_circle,
                    size: 16,
                    color: Colors.green.shade700,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      prop.confirmedSummaryVi!,
                      style: AppTypography.bodyS.copyWith(
                        color: Colors.green.shade800,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: Semantics(
              button: true,
              excludeSemantics: true,
              label: 'Lưu ghi chú cho ${prop.stopName}',
              child: FilledButton.icon(
                key: Key('wandy_ontrip_save_note_button_${widget.messageId}'),
                onPressed: _isSavingNote ? null : _handleSaveEditedNote,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(
                  prop.isConfirmed ? 'Cập nhật lại ghi chú' : 'Lưu ghi chú',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectionsCard(
    BuildContext context,
    WandyOnTripActionProposal prop,
  ) {
    return Container(
      key: Key('wandy_ontrip_directions_card_${widget.messageId}'),
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: AppColors.primaryContainer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildInfoRow(
            icon: Icons.place_outlined,
            label: 'Điểm đến',
            value: prop.stopName,
          ),
          _buildInfoRow(
            icon: Icons.schedule_rounded,
            label: 'Khung giờ',
            value: '${prop.dateLabel} · ${prop.stopTimeRangeLabel}',
          ),
          if (prop.verifiedAddress != null &&
              prop.verifiedAddress!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.location_on_outlined,
              label: 'Địa chỉ',
              value: prop.verifiedAddress!.trim(),
            ),
          const SizedBox(height: 6),
          if (prop.hasCoordinates)
            SizedBox(
              width: double.infinity,
              child: Semantics(
                button: true,
                excludeSemantics: true,
                label: 'Chỉ đường đến ${prop.stopName}',
                child: FilledButton.icon(
                  key: Key('wandy_ontrip_open_map_button_${widget.messageId}'),
                  onPressed: _handleOpenDirections,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    minimumSize: const Size(0, 42),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.directions_rounded, size: 18),
                  label: Text(
                    'Chỉ đường đến ${prop.stopName}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Text(
                prop.missingCoordinatesReason ??
                    'Chưa thể chỉ đường vì chặng này chưa có tọa độ bản đồ xác minh.',
                style: AppTypography.bodyS.copyWith(
                  color: Colors.amber.shade900,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDisambiguationCard(
    BuildContext context,
    WandyOnTripActionProposal prop,
  ) {
    final isKbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Container(
      key: Key('wandy_ontrip_disambiguation_card_${widget.messageId}'),
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: AppColors.primaryContainer.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Chọn đúng địa điểm trong chuyến:',
            style: AppTypography.label.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < prop.disambiguationOptions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Builder(
              builder: (_) {
                final opt = prop.disambiguationOptions[i];
                return SizedBox(
                  width: double.infinity,
                  child: Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: 'Chọn ${opt.stopName}',
                    child: OutlinedButton(
                      key: Key(
                        'wandy_ontrip_pick_stop_${widget.messageId}_$i',
                      ),
                      onPressed: () {
                        ref
                            .read(chatProvider.notifier)
                            .selectOnTripDisambiguatedStop(
                              disambiguationMessageId: widget.messageId,
                              chosenStop: opt,
                              isKeyboardOpen: isKbOpen,
                            );
                      },
                      style: OutlinedButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        side: BorderSide(
                          color: AppColors.primary.withValues(alpha: 0.5),
                        ),
                        backgroundColor: AppColors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.place_outlined,
                            size: 17,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  opt.stopName,
                                  style: AppTypography.bodyS.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                    fontSize: 13.5,
                                  ),
                                ),
                                Text(
                                  '${opt.dateLabel} · ${opt.timeRangeLabel}',
                                  style: AppTypography.caption.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
