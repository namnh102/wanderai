import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_badge.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_state_banner.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../location/providers/user_location_provider.dart';
import '../../data/safety_models.dart';
import '../../data/safety_trusted_alert_client.dart';
import '../../providers/safety_provider.dart';

String _formatShortClock(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  final s = local.second.toString().padLeft(2, '0');
  return '$h:$m:$s';
}

class SafetyConfirmPayload {
  final String title;
  final String description;
  final String? authorityOrRelation;
  final String? coordinationNote;
  final String confirmLabel;
  final bool isSandboxMode;
  final String? gpsSummary;

  const SafetyConfirmPayload({
    required this.title,
    required this.description,
    this.authorityOrRelation,
    this.coordinationNote,
    this.confirmLabel = 'Xác nhận',
    required this.isSandboxMode,
    this.gpsSummary,
  });
}

Future<bool> showSafetyConfirmDialog(
  BuildContext context,
  SafetyConfirmPayload payload,
) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _SafetyConfirmDialog(payload: payload),
  );
  return result == true;
}

class _SafetyConfirmDialog extends StatefulWidget {
  final SafetyConfirmPayload payload;
  const _SafetyConfirmDialog({required this.payload});

  @override
  State<_SafetyConfirmDialog> createState() => _SafetyConfirmDialogState();
}

class _SafetyConfirmDialogState extends State<_SafetyConfirmDialog> {
  bool _submitted = false;

  void _handleProceed() {
    if (_submitted) return;
    setState(() => _submitted = true);
    Navigator.of(context).pop(true);
  }

  void _handleCancel() {
    if (_submitted) return;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.payload;
    return AlertDialog(
      key: const Key('safety_confirm_dialog'),
      title: Text(p.title, style: AppTypography.h3),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.description, style: AppTypography.bodyM),
            if (p.authorityOrRelation != null &&
                p.authorityOrRelation!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                p.authorityOrRelation!,
                style:
                    AppTypography.bodyS.copyWith(color: AppColors.textSecondary),
              ),
            ],
            if (p.coordinationNote != null &&
                p.coordinationNote!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                p.coordinationNote!,
                style: AppTypography.caption
                    .copyWith(color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: const BoxDecoration(
                color: AppColors.surfaceContainer,
                borderRadius: AppRadius.smRadius,
              ),
              child: Text(
                p.gpsSummary ?? 'Chưa có tọa độ GPS hiện tại',
                style: AppTypography.caption.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            if (p.isSandboxMode) ...[
              const SizedBox(height: AppSpacing.sm),
              const AppBadge(
                label: 'Chế độ kiểm thử (Sandbox) — Không gọi số thật',
                icon: Icons.science_outlined,
                color: AppColors.warning,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('safety_confirm_cancel'),
          onPressed: _submitted ? null : _handleCancel,
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          key: const Key('safety_confirm_proceed'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.error,
            foregroundColor: AppColors.onError,
          ),
          onPressed: _submitted ? null : _handleProceed,
          child: Text(p.confirmLabel),
        ),
      ],
    );
  }
}

class SafetyTabView extends ConsumerStatefulWidget {
  const SafetyTabView({super.key});

  @override
  ConsumerState<SafetyTabView> createState() => _SafetyTabViewState();
}

class _SafetyTabViewState extends ConsumerState<SafetyTabView>
    with WidgetsBindingObserver {
  bool _isDialogOpen = false;
  Timer? _livePollTimer;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    _scheduleLivePollIfEligible();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (!_isForeground) {
      _cancelLivePoll();
    } else {
      if (ref.read(safetyTrustedAlertClientProvider).isEnabled) {
        unawaited(
          ref.read(safetyProvider.notifier).syncLiveSafetyState(silent: true),
        );
      }
      _scheduleLivePollIfEligible();
    }
  }

  bool get _isForeground =>
      _lifecycleState == AppLifecycleState.resumed ||
      _lifecycleState == AppLifecycleState.inactive;

  void _cancelLivePoll() {
    _livePollTimer?.cancel();
    _livePollTimer = null;
  }

  void _scheduleLivePollIfEligible() {
    _cancelLivePoll();
    if (!mounted || !_isForeground) return;
    final interval = ref.read(safetyPollIntervalProvider);
    if (interval == null || interval <= Duration.zero) return;
    if (!ref.read(safetyTrustedAlertClientProvider).isEnabled) return;

    _livePollTimer = Timer.periodic(interval, (_) {
      if (!mounted || !_isForeground) return;
      unawaited(
        ref.read(safetyProvider.notifier).syncLiveSafetyState(silent: true),
      );
    });
  }

  @override
  void dispose() {
    _cancelLivePoll();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String? _formatGpsSummary(UserLocationState locState) {
    final fix = locState.fix;
    if (fix == null) return null;
    final lat = fix.latitude.toStringAsFixed(6);
    final lng = fix.longitude.toStringAsFixed(6);
    final acc = fix.accuracyMeters.round();
    return 'Vị trí hiện tại: $lat, $lng (±$acc m)';
  }

  Future<bool> _confirmAction(SafetyConfirmPayload payload) async {
    if (_isDialogOpen) return false;
    _isDialogOpen = true;
    try {
      return await showSafetyConfirmDialog(context, payload);
    } finally {
      _isDialogOpen = false;
    }
  }

  Future<void> _runSafeTrigger(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Không thể thực hiện thao tác khẩn cấp lúc này. Vui lòng thử lại.',
          ),
        ),
      );
    }
  }

  Future<void> _onTriggerDirectoryDial(EmergencyDirectoryEntry entry) async {
    final safetyState = ref.read(safetyProvider);
    if (_isDialogOpen || safetyState.isTriggerInFlight) return;
    final locState = ref.read(userLocationProvider);

    final confirmed = await _confirmAction(
      SafetyConfirmPayload(
        title: safetyState.isSandboxMode
            ? 'Xác nhận kiểm thử ${entry.displayNumber}?'
            : 'Xác nhận gọi ${entry.displayNumber}?',
        description: '${entry.displayNumber} — ${entry.displayName}',
        authorityOrRelation: entry.governingAuthority,
        coordinationNote: entry.coordinationNote,
        confirmLabel: 'Xác nhận',
        isSandboxMode: safetyState.isSandboxMode,
        gpsSummary: _formatGpsSummary(locState),
      ),
    );
    if (!confirmed || !mounted) return;

    await _runSafeTrigger(
      () => ref.read(safetyProvider.notifier).triggerEmergencyAction(
            actionType: 'dial',
            targetNumber: entry.phoneNumber,
            targetLabel: entry.displayName,
            latitude: locState.fix?.latitude,
            longitude: locState.fix?.longitude,
          ),
    );
  }

  Future<void> _onTriggerContactDial(PersonalSafetyContact contact) async {
    final safetyState = ref.read(safetyProvider);
    if (_isDialogOpen || safetyState.isTriggerInFlight) return;
    final locState = ref.read(userLocationProvider);

    final confirmed = await _confirmAction(
      SafetyConfirmPayload(
        title: 'Gọi người liên hệ tin cậy?',
        description: '${contact.name} (${contact.phone})',
        authorityOrRelation:
            'Quan hệ: ${PersonalSafetyContact.relationLabel(contact.relation)}',
        confirmLabel: 'Xác nhận',
        isSandboxMode: safetyState.isSandboxMode,
        gpsSummary: _formatGpsSummary(locState),
      ),
    );
    if (!confirmed || !mounted) return;

    await _runSafeTrigger(
      () => ref.read(safetyProvider.notifier).triggerEmergencyAction(
            actionType: 'dial',
            targetNumber: contact.phone,
            targetLabel: contact.name,
            latitude: locState.fix?.latitude,
            longitude: locState.fix?.longitude,
          ),
    );
  }

  Future<void> _onTriggerSos() async {
    final safetyState = ref.read(safetyProvider);
    if (_isDialogOpen || safetyState.isTriggerInFlight) return;
    final locState = ref.read(userLocationProvider);

    final confirmed = await _confirmAction(
      SafetyConfirmPayload(
        title: safetyState.isSandboxMode
            ? 'Xác nhận SOS (Kiểm thử)?'
            : 'Xác nhận gửi tín hiệu SOS?',
        description: safetyState.isSandboxMode
            ? 'Ghi nhận sự kiện SOS mô phỏng và kiểm tra đồng bộ máy chủ (không gửi cảnh báo thật tới người liên hệ).'
            : 'Gửi sự kiện SOS kèm tọa độ hiện tại lên máy chủ GoMate và thông báo tới người liên hệ tin cậy đã đồng ý.',
        confirmLabel: 'Xác nhận',
        isSandboxMode: safetyState.isSandboxMode,
        gpsSummary: _formatGpsSummary(locState),
      ),
    );
    if (!confirmed || !mounted) return;

    await _runSafeTrigger(
      () => ref.read(safetyProvider.notifier).triggerEmergencyAction(
            actionType: 'sos',
            targetNumber: 'SOS',
            targetLabel: 'Tín hiệu SOS khẩn cấp',
            latitude: locState.fix?.latitude,
            longitude: locState.fix?.longitude,
            syncToServer: true,
          ),
    );
  }

  Future<void> _onDeleteContact(PersonalSafetyContact contact) async {
    final safetyState = ref.read(safetyProvider);
    if (_isDialogOpen || safetyState.isSavingData) return;

    final confirmed = await _confirmAction(
      SafetyConfirmPayload(
        title: 'Xóa người liên hệ tin cậy?',
        description:
            'Xóa "${contact.name}" (${contact.phone}) khỏi danh sách an toàn cá nhân?',
        confirmLabel: 'Xác nhận',
        isSandboxMode: false,
      ),
    );
    if (!confirmed || !mounted) return;

    await ref.read(safetyProvider.notifier).removeContact(contact.id);
  }

  Future<void> _openAddContactDialog() async {
    final result = await showDialog<
        ({
          String name,
          String phone,
          String relation,
          String? linkedEmail,
        })>(
      context: context,
      builder: (_) => const _AddContactDialog(),
    );

    if (result != null && mounted) {
      await ref.read(safetyProvider.notifier).addContact(
            name: result.name,
            phone: result.phone,
            relation: result.relation,
            linkedEmail: result.linkedEmail,
          );
    }
  }

  Future<void> _openLinkContactEmailDialog(
    PersonalSafetyContact contact,
  ) async {
    final email = await showDialog<String>(
      context: context,
      builder: (_) => _LinkContactEmailDialog(contactName: contact.name),
    );
    if (email != null && email.trim().isNotEmpty && mounted) {
      await ref.read(safetyProvider.notifier).linkContactAccount(
            contactId: contact.id,
            email: email,
          );
    }
  }

  Future<void> _openAddNoteDialog() async {
    final result =
        await showDialog<({String title, String note, bool syncOnline})>(
      context: context,
      builder: (_) => const _AddNoteDialog(),
    );

    if (result != null && mounted) {
      final locState = ref.read(userLocationProvider);
      await ref.read(safetyProvider.notifier).addCheckinNote(
            title: result.title,
            note: result.note,
            latitude: locState.fix?.latitude,
            longitude: locState.fix?.longitude,
            locationLabel: _formatGpsSummary(locState),
            syncOnline: result.syncOnline,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(safetyProvider);
    final locState = ref.watch(userLocationProvider);
    final latestTrackedSos = state.events
        .where(
          (e) =>
              e.actionType == 'sos' &&
              (e.milestones != null || e.isUnsentWithoutServerId),
        )
        .firstOrNull;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppStateBanner(
            key: const Key('safety_network_banner'),
            tone: state.isOffline
                ? AppStateBannerTone.warning
                : AppStateBannerTone.info,
            icon: state.isOffline
                ? Icons.wifi_off_rounded
                : Icons.cloud_done_outlined,
            message: state.isOffline
                ? 'Đang ngoại tuyến (mất mạng) — Danh bạ khẩn cấp tích hợp sẵn và dữ liệu an toàn đã lưu trên thiết bị vẫn hoạt động bình thường.'
                : 'Đang trực tuyến — Sẵn sàng đồng bộ check-in và sự kiện an toàn lên máy chủ.',
            actionLabel: 'Kiểm tra mạng',
            onAction: () =>
                ref.read(safetyProvider.notifier).refreshConnectivity(),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (state.incomingLinks.isNotEmpty || state.incomingAlerts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _IncomingTrustedSection(
                incomingLinks: state.incomingLinks,
                incomingAlerts: state.incomingAlerts,
                isForeground: _isForeground,
              ),
            ),
          AppCard(
            key: const Key('safety_sandbox_card'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: SwitchListTile(
              key: const Key('safety_sandbox_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Chế độ kiểm thử (Sandbox)',
                style: AppTypography.h3,
              ),
              subtitle: Text(
                state.isSandboxMode
                    ? 'Chế độ kiểm thử (Sandbox) — Không gọi số khẩn cấp thật, không báo động người liên hệ'
                    : 'Chế độ cảnh báo thật — Gửi tín hiệu SOS tới liên hệ tin cậy đã đồng ý.',
                style: AppTypography.bodyS,
              ),
              value: state.isSandboxMode,
              onChanged: (value) =>
                  ref.read(safetyProvider.notifier).setSandboxMode(value),
            ),
          ),
          if (state.lastActionBannerMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            AppStateBanner(
              key: const Key('safety_last_action_status'),
              tone: _bannerToneForStatus(state.lastActionStatus),
              icon: _bannerIconForStatus(state.lastActionStatus),
              message: state.lastActionBannerMessage!,
            ),
          ],
          if (state.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            AppStateBanner(
              key: const Key('safety_error_banner'),
              tone: AppStateBannerTone.error,
              message: state.errorMessage!,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          AppCard(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Trung tâm SOS & Kiểm tra kết nối',
                        style: AppTypography.h3,
                      ),
                    ),
                    if (ref.watch(safetyTrustedAlertClientProvider).isEnabled)
                      IconButton(
                        key: const Key('safety_sync_live_button'),
                        tooltip: 'Làm mới trạng thái cảnh báo',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: () => ref
                            .read(safetyProvider.notifier)
                            .syncLiveSafetyState(silent: false),
                      ),
                    if (state.isSandboxMode)
                      const AppBadge(
                        label: 'Sandbox',
                        icon: Icons.science_outlined,
                        color: AppColors.warning,
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Luôn yêu cầu xác nhận trước khi thực hiện và bảo vệ chống chạm lặp nhiều lần.',
                  style: AppTypography.bodyS
                      .copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppButton(
                  key: const Key('safety_sos_button'),
                  text: state.isSandboxMode
                      ? 'Kích hoạt SOS (Chế độ kiểm thử)'
                      : 'Gửi tín hiệu SOS khẩn cấp',
                  icon: Icons.sos_rounded,
                  variant: AppButtonVariant.danger,
                  isLoading: state.isTriggerInFlight,
                  onPressed: state.isTriggerInFlight ? null : _onTriggerSos,
                ),
                if (latestTrackedSos != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _SosEventMilestoneCard(
                    key: Key(
                      'safety_active_milestone_card_${latestTrackedSos.serverId ?? latestTrackedSos.id}',
                    ),
                    entry: latestTrackedSos,
                    isCompactTopCard: true,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const Text('Danh bạ khẩn cấp quốc gia', style: AppTypography.h3),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Các đầu số cứu nạn chính thức của Việt Nam (tích hợp sẵn ngoại tuyến).',
            style: AppTypography.bodyS.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in state.nationalEntries) ...[
            _DirectoryEntryCard(
              entry: entry,
              onTap: () => _onTriggerDirectoryDial(entry),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (state.protectionEntries.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Đường dây nóng bảo vệ xã hội',
              style: AppTypography.h3,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final entry in state.protectionEntries) ...[
              _DirectoryEntryCard(
                entry: entry,
                onTap: () => _onTriggerDirectoryDial(entry),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ],
          if (state.touristSupportEntries.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Hỗ trợ du khách địa phương',
              style: AppTypography.h3,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final entry in state.touristSupportEntries) ...[
              _DirectoryEntryCard(
                entry: entry,
                onTap: () => _onTriggerDirectoryDial(entry),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ],
          const SizedBox(height: AppSpacing.md),
          _ForegroundGpsCard(
            locState: locState,
            onRefresh: () => ref.read(userLocationProvider.notifier).request(),
            onCopy: locState.fix == null
                ? null
                : () async {
                    final fix = locState.fix!;
                    final coords =
                        '${fix.latitude.toStringAsFixed(6)}, ${fix.longitude.toStringAsFixed(6)}';
                    await Clipboard.setData(ClipboardData(text: coords));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Đã sao chép tọa độ: $coords'),
                        ),
                      );
                    }
                  },
            onOpenSettings: () =>
                ref.read(userLocationProvider.notifier).openAppSettings(),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Dữ liệu an toàn cá nhân',
                  style: AppTypography.h3,
                ),
              ),
              Text(
                '${state.contacts.length}/$kMaxPersonalSafetyContacts liên hệ',
                style: AppTypography.caption
                    .copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  key: const Key('safety_add_contact_button'),
                  text: 'Thêm liên hệ',
                  icon: Icons.person_add_alt_1_outlined,
                  variant: AppButtonVariant.secondary,
                  onPressed: (state.isSavingData ||
                          state.contacts.length >= kMaxPersonalSafetyContacts)
                      ? null
                      : _openAddContactDialog,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: AppButton(
                  key: const Key('safety_add_note_button'),
                  text: 'Thêm check-in',
                  icon: Icons.edit_note_rounded,
                  variant: AppButtonVariant.tonal,
                  onPressed: state.isSavingData ? null : _openAddNoteDialog,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (!state.hasPersonalData)
            state.isOffline
                ? AppEmptyState(
                    key: const Key('safety_empty_offline_state'),
                    icon: Icons.cloud_off_rounded,
                    title: 'Chưa có dữ liệu an toàn cá nhân trên thiết bị',
                    description:
                        'Thiết bị đang ngoại tuyến (mất mạng) và hiện chưa có người liên hệ tin cậy hay ghi chú check-in nào được lưu. Danh bạ khẩn cấp tích hợp sẵn bên trên vẫn sẵn sàng để dùng.',
                    actionLabel: 'Lưu liên hệ ngoại tuyến',
                    onAction: _openAddContactDialog,
                  )
                : AppEmptyState(
                    key: const Key('safety_empty_online_state'),
                    icon: Icons.shield_outlined,
                    title: 'Chưa có dữ liệu an toàn cá nhân',
                    description:
                        'Thêm tối đa 3 người liên hệ tin cậy hoặc tạo ghi chú check-in an toàn để sử dụng ngay cả khi mất mạng.',
                    actionLabel: 'Thêm người liên hệ',
                    onAction: _openAddContactDialog,
                  )
          else ...[
            if (state.contacts.isNotEmpty) ...[
              const Text('Người liên hệ tin cậy', style: AppTypography.h3),
              const SizedBox(height: AppSpacing.xs),
              for (final contact in state.contacts)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: AppCard(
                    key: Key('safety_contact_card_${contact.id}'),
                    onTap: () => _onTriggerContactDial(contact),
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.contact_phone_outlined,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${contact.name} · ${contact.phone}',
                                    style: AppTypography.h3,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${PersonalSafetyContact.relationLabel(contact.relation)} · ${contact.statusMessage ?? _shortStatusLabel(contact.sendStatus)}',
                                    style: AppTypography.bodyS.copyWith(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  if (contact.linkedUserEmail != null &&
                                      contact.linkedUserEmail!.isNotEmpty)
                                    Text(
                                      'TK liên kết: ${contact.linkedUserEmail}',
                                      style: AppTypography.caption.copyWith(
                                        color: AppColors.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              key: Key('safety_delete_contact_${contact.id}'),
                              tooltip: 'Xóa người liên hệ',
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: AppColors.error,
                              ),
                              onPressed: () => _onDeleteContact(contact),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            AppBadge(
                              key: Key('safety_contact_consent_${contact.id}'),
                              label: contact.consentStatus.labelVi,
                              color:
                                  _consentBadgeColor(contact.consentStatus),
                            ),
                            if (contact.serverId != null &&
                                (contact.consentStatus ==
                                        SafetyContactConsentStatus.unlinked ||
                                    contact.consentStatus ==
                                        SafetyContactConsentStatus.declined ||
                                    contact.consentStatus ==
                                        SafetyContactConsentStatus.revoked))
                              OutlinedButton.icon(
                                key: Key('safety_link_contact_${contact.id}'),
                                onPressed: state.isSavingData
                                    ? null
                                    : () =>
                                        _openLinkContactEmailDialog(contact),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  minimumSize: const Size(0, 36),
                                ),
                                icon: const Icon(Icons.link_rounded, size: 16),
                                label: const Text('Liên kết TK nhận cảnh báo'),
                              ),
                            if (contact.serverId != null &&
                                (contact.consentStatus ==
                                        SafetyContactConsentStatus.pending ||
                                    contact.consentStatus ==
                                        SafetyContactConsentStatus.accepted))
                              OutlinedButton.icon(
                                key: Key('safety_revoke_contact_${contact.id}'),
                                onPressed: state.isSavingData
                                    ? null
                                    : () => ref
                                        .read(safetyProvider.notifier)
                                        .revokeContactLink(contact.id),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  minimumSize: const Size(0, 36),
                                  foregroundColor: AppColors.error,
                                ),
                                icon: const Icon(
                                  Icons.link_off_rounded,
                                  size: 16,
                                ),
                                label: const Text('Thu hồi liên kết'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            if (state.notes.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              const Text('Ghi chú & Check-in an toàn', style: AppTypography.h3),
              const SizedBox(height: AppSpacing.xs),
              for (final note in state.notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: AppCard(
                    key: Key('safety_note_card_${note.id}'),
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(note.title, style: AppTypography.h3),
                            ),
                            AppBadge(
                              label: _shortStatusLabel(note.sendStatus),
                              color: _badgeColorForStatus(note.sendStatus),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(note.note, style: AppTypography.bodyM),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          note.statusMessage,
                          style: AppTypography.caption.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            if (state.events.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              const Text(
                'Nhật ký thao tác khẩn cấp / kiểm thử',
                style: AppTypography.h3,
              ),
              const SizedBox(height: AppSpacing.xs),
              Container(
                key: const Key('safety_event_log'),
                child: Column(
                  children: [
                    for (final ev in state.events)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: _SosEventMilestoneCard(
                          key: Key('safety_event_card_${ev.serverId ?? ev.id}'),
                          entry: ev,
                          isCompactTopCard: false,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
          const SizedBox(height: AppSpacing.lg),
          AppCard(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Thông tin viễn thông & Miễn trừ trách nhiệm',
                  style: AppTypography.h3,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  state.directoryBundle.offlineTelecomNotice,
                  style: AppTypography.bodyS.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  state.directoryBundle.disclaimer,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Color _consentBadgeColor(SafetyContactConsentStatus status) {
    switch (status) {
      case SafetyContactConsentStatus.accepted:
        return AppColors.success;
      case SafetyContactConsentStatus.pending:
        return AppColors.warning;
      case SafetyContactConsentStatus.revoked:
      case SafetyContactConsentStatus.declined:
        return AppColors.error;
      case SafetyContactConsentStatus.unlinked:
        return AppColors.textSecondary;
    }
  }

  static AppStateBannerTone _bannerToneForStatus(
    SafetyNetworkSendStatus? status,
  ) {
    switch (status) {
      case SafetyNetworkSendStatus.notSentOffline:
      case SafetyNetworkSendStatus.dialerFailed:
        return AppStateBannerTone.warning;
      default:
        return AppStateBannerTone.info;
    }
  }

  static IconData _bannerIconForStatus(SafetyNetworkSendStatus? status) {
    switch (status) {
      case SafetyNetworkSendStatus.notSentOffline:
        return Icons.cloud_off_rounded;
      case SafetyNetworkSendStatus.dialerFailed:
        return Icons.warning_amber_rounded;
      case SafetyNetworkSendStatus.sandboxSimulated:
        return Icons.science_outlined;
      case SafetyNetworkSendStatus.sentOnline:
        return Icons.cloud_done_outlined;
      default:
        return Icons.info_outline_rounded;
    }
  }

  static String _shortStatusLabel(SafetyNetworkSendStatus status) {
    switch (status) {
      case SafetyNetworkSendStatus.sandboxSimulated:
        return 'Kiểm thử (Sandbox)';
      case SafetyNetworkSendStatus.sentOnline:
        return 'Đã gửi máy chủ';
      case SafetyNetworkSendStatus.notSentOffline:
        return 'Chưa gửi (mất mạng)';
      case SafetyNetworkSendStatus.localOnly:
        return 'Lưu cục bộ';
      case SafetyNetworkSendStatus.dialerOpened:
        return 'Đã mở quay số';
      case SafetyNetworkSendStatus.dialerFailed:
        return 'Không mở được quay số';
    }
  }

  static Color _badgeColorForStatus(SafetyNetworkSendStatus status) {
    switch (status) {
      case SafetyNetworkSendStatus.sentOnline:
      case SafetyNetworkSendStatus.dialerOpened:
        return AppColors.success;
      case SafetyNetworkSendStatus.notSentOffline:
      case SafetyNetworkSendStatus.sandboxSimulated:
        return AppColors.warning;
      case SafetyNetworkSendStatus.dialerFailed:
        return AppColors.error;
      case SafetyNetworkSendStatus.localOnly:
        return AppColors.primary;
    }
  }
}

class _IncomingTrustedSection extends ConsumerStatefulWidget {
  final List<IncomingTrustedLinkRequest> incomingLinks;
  final List<IncomingSafetyAlert> incomingAlerts;
  final bool isForeground;

  const _IncomingTrustedSection({
    required this.incomingLinks,
    required this.incomingAlerts,
    required this.isForeground,
  });

  @override
  ConsumerState<_IncomingTrustedSection> createState() =>
      _IncomingTrustedSectionState();
}

class _IncomingTrustedSectionState
    extends ConsumerState<_IncomingTrustedSection> {
  @override
  void initState() {
    super.initState();
    _reportDisplayedForVisibleAlerts();
  }

  @override
  void didUpdateWidget(covariant _IncomingTrustedSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reportDisplayedForVisibleAlerts();
  }

  void _reportDisplayedForVisibleAlerts() {
    if (!widget.isForeground) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isForeground) return;
      for (final alert in widget.incomingAlerts) {
        if (alert.isUnacknowledged) {
          unawaited(
            ref
                .read(safetyProvider.notifier)
                .markIncomingAlertDisplayed(alert.eventId),
          );
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      key: const Key('safety_incoming_trusted_section'),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cảnh báo SOS & Liên kết tin cậy nhận được',
            style: AppTypography.h3,
          ),
          if (widget.incomingAlerts.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final alert in widget.incomingAlerts)
              Container(
                key: Key('safety_incoming_alert_card_${alert.eventId}'),
                margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: alert.isUnacknowledged
                      ? AppColors.error.withValues(alpha: 0.08)
                      : AppColors.surfaceContainer,
                  borderRadius: AppRadius.mdRadius,
                  border: Border.all(
                    color: alert.isUnacknowledged
                        ? AppColors.error
                        : AppColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.sos_rounded,
                          color: alert.isUnacknowledged
                              ? AppColors.error
                              : AppColors.success,
                          size: 20,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'SOS từ ${alert.senderDisplayName} (${alert.senderEmail})',
                            style: AppTypography.h3.copyWith(fontSize: 14),
                          ),
                        ),
                        AppBadge(
                          label: alert.isEventCancelledOrResolved
                              ? 'Người gửi đã hủy SOS'
                              : alert.deliveryStatus.labelVi,
                          color: alert.isEventCancelledOrResolved
                              ? AppColors.textSecondary
                              : (alert.deliveryStatus ==
                                      EmergencyRecipientStatus.acknowledged
                                  ? AppColors.success
                                  : AppColors.error),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      alert.isEventCancelledOrResolved
                          ? '${alert.message ?? "Tín hiệu SOS"} · Người gửi đã hủy cảnh báo — quyền xem vị trí trực tiếp đã đóng.'
                          : '${alert.message ?? "Cần hỗ trợ khẩn cấp"} · Tọa độ: ${alert.latitude.toStringAsFixed(5)}, ${alert.longitude.toStringAsFixed(5)}',
                      style: AppTypography.bodyS,
                    ),
                    if (alert.isUnacknowledged) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Hãy liên hệ người gửi hoặc bấm “Xác nhận đã xem” bên dưới.',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (alert.resendCount > 0)
                      Text(
                        'Đã gửi lại: ${alert.resendCount} lần',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    _IncomingAlertSupportDetail(eventId: alert.eventId),
                    if (alert.isUnacknowledged) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton.icon(
                          key: Key('safety_ack_alert_${alert.eventId}'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.error,
                            foregroundColor: AppColors.onError,
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => ref
                              .read(safetyProvider.notifier)
                              .acknowledgeIncomingAlert(alert.eventId),
                          icon: const ExcludeSemantics(
                            child: Icon(Icons.check_circle_outline, size: 16),
                          ),
                          label: const Text('Xác nhận đã xem'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
          if (widget.incomingLinks.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            for (final req in widget.incomingLinks)
              Container(
                key: Key('safety_incoming_link_card_${req.contactId}'),
                margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: const BoxDecoration(
                  color: AppColors.surfaceContainer,
                  borderRadius: AppRadius.smRadius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${req.ownerDisplayName} (${req.ownerEmail})',
                            style: AppTypography.h3.copyWith(fontSize: 14),
                          ),
                        ),
                        AppBadge(
                          label: req.consentStatus.labelVi,
                          color: req.consentStatus ==
                                  SafetyContactConsentStatus.accepted
                              ? AppColors.success
                              : (req.consentStatus ==
                                      SafetyContactConsentStatus.pending
                                  ? AppColors.warning
                                  : AppColors.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Mời bạn nhận cảnh báo an toàn (${PersonalSafetyContact.relationLabel(req.relation)})',
                      style: AppTypography.bodyS.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (req.consentStatus == SafetyContactConsentStatus.pending)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ElevatedButton.icon(
                            key: Key('safety_accept_link_${req.contactId}'),
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(0, 38),
                            ),
                            onPressed: () => ref
                                .read(safetyProvider.notifier)
                                .acceptIncomingLink(req.contactId),
                            icon: const Icon(Icons.check_rounded, size: 16),
                            label: const Text('Đồng ý nhận cảnh báo'),
                          ),
                          OutlinedButton(
                            key: Key('safety_decline_link_${req.contactId}'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 38),
                            ),
                            onPressed: () => ref
                                .read(safetyProvider.notifier)
                                .declineIncomingLink(req.contactId),
                            child: const Text('Từ chối'),
                          ),
                        ],
                      )
                    else if (req.consentStatus ==
                        SafetyContactConsentStatus.accepted)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: Key('safety_b_revoke_link_${req.contactId}'),
                          onPressed: () => ref
                              .read(safetyProvider.notifier)
                              .revokeContactLink(req.contactId),
                          icon: const Icon(
                            Icons.link_off_rounded,
                            size: 16,
                            color: AppColors.error,
                          ),
                          label: const Text(
                            'Ngừng nhận cảnh báo',
                            style: TextStyle(color: AppColors.error),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SosEventMilestoneCard extends ConsumerWidget {
  final SafetyEventLogEntry entry;
  final bool isCompactTopCard;

  const _SosEventMilestoneCard({
    super.key,
    required this.entry,
    required this.isCompactTopCard,
  });

  Color _statusBadgeColor() {
    if (entry.isUnsentWithoutServerId || entry.cancelPendingConfirmation) {
      return AppColors.warning;
    }
    if (entry.isCancelledOrResolved) {
      return AppColors.textSecondary;
    }
    if (entry.isSandbox) {
      return AppColors.warning;
    }
    if (entry.milestones?.acknowledgedReached == true) {
      return AppColors.success;
    }
    return AppColors.error;
  }

  Future<void> _confirmAndCancelSos(
    BuildContext context,
    WidgetRef ref,
    String eventId,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        key: const Key('safety_cancel_sos_confirm_dialog'),
        title: const Text('Hủy cảnh báo SOS?', style: AppTypography.h3),
        content: const Text(
          'Máy chủ sẽ kết thúc sự kiện SOS này, thông báo cho người liên hệ tin cậy rằng bạn đã an toàn và đóng quyền xem vị trí trực tiếp.',
          style: AppTypography.bodyM,
        ),
        actions: [
          TextButton(
            key: const Key('safety_cancel_sos_confirm_dismiss'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Giữ cảnh báo'),
          ),
          ElevatedButton(
            key: const Key('safety_cancel_sos_confirm_proceed'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Xác nhận hủy'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await ref.read(safetyProvider.notifier).cancelEmergencyEvent(
          eventId,
          reason: 'Đã an toàn, chủ động hủy trên ứng dụng',
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final safetyState = ref.watch(safetyProvider);
    final milestones = entry.milestones;
    final eventId = entry.serverId;
    final isCancelled = entry.isCancelledOrResolved;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isCompactTopCard
            ? AppColors.surfaceContainer
            : AppColors.surface,
        borderRadius: AppRadius.mdRadius,
        border: Border.all(
          color: entry.isUnsentWithoutServerId || entry.cancelPendingConfirmation
              ? AppColors.warning
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isCompactTopCard
                    ? (entry.isUnsentWithoutServerId
                        ? 'Tín hiệu SOS chưa gửi được'
                        : (entry.isSandbox
                            ? 'Trạng thái kiểm thử Sandbox gần nhất'
                            : 'Tiến trình cảnh báo SOS'))
                    : '${entry.targetLabel} (${entry.targetNumber})',
                style: AppTypography.h3.copyWith(fontSize: 14.5),
              ),
              AppBadge(
                key: Key(
                  '${isCompactTopCard ? "top_" : ""}sos_status_badge_${eventId ?? entry.id}',
                ),
                label: entry.honestStatusBadgeLabelVi,
                color: _statusBadgeColor(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            entry.statusMessage,
            style: AppTypography.bodyS.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          if (entry.isUnsentWithoutServerId) ...[
            const SizedBox(height: 8),
            Container(
              key: Key(
                '${isCompactTopCard ? "top_" : ""}safety_unsent_offline_box_${entry.id}',
              ),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade700),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chưa gửi · Thử gửi lại',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Colors.amber.shade900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tín hiệu chưa lên tới máy chủ nên người liên hệ CHƯA nhận được cảnh báo. Khi có mạng, bấm nút bên dưới để gửi lại với cùng mã yêu cầu.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.amber.shade900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: 'Thử gửi lại tín hiệu SOS chưa gửi',
                    child: FilledButton.tonalIcon(
                      key: Key(
                        isCompactTopCard
                            ? 'safety_top_retry_unsent_${entry.id}'
                            : 'safety_retry_unsent_${entry.id}',
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 42),
                      ),
                      onPressed: safetyState.isSavingData
                          ? null
                          : () => ref
                              .read(safetyProvider.notifier)
                              .retryUnsentEmergencyEvent(entry.id),
                      icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                      label: const Text(
                        'Chưa gửi · Thử gửi lại',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (entry.cancelPendingConfirmation && !isCancelled) ...[
            const SizedBox(height: 8),
            Container(
              key: Key(
                '${isCompactTopCard ? "top_" : ""}safety_cancel_unconfirmed_box_${eventId ?? entry.id}',
              ),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.deepOrange.shade600),
              ),
              child: Text(
                'Yêu cầu hủy cảnh báo CHƯA ĐƯỢC XÁC NHẬN do mất mạng ngay lúc hủy. Tín hiệu SOS trên máy chủ có thể vẫn đang phát — vui lòng bấm "Hủy cảnh báo" lại ngay khi có mạng.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.deepOrange.shade900,
                ),
              ),
            ),
          ],
          if (isCancelled) ...[
            const SizedBox(height: 8),
            Container(
              key: Key(
                '${isCompactTopCard ? "top_" : ""}safety_cancel_confirmed_box_${eventId ?? entry.id}',
              ),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                entry.serverCancelSummaryVi ??
                    'Máy chủ xác nhận đã hủy cảnh báo SOS (trạng thái máy chủ: ${entry.eventStatus} · Đã đóng chia sẻ vị trí khẩn cấp).',
                style: AppTypography.bodyS.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDeep,
                ),
              ),
            ),
          ],
          if (entry.isSandbox && milestones != null) ...[
            const SizedBox(height: 8),
            _MilestoneRow(
              index: 1,
              title: 'Máy chủ ghi nhận sự kiện Sandbox',
              reached: milestones.serverRecordedReached,
              subtitle: milestones.serverRecordedReached
                  ? 'ĐẠT (${_formatShortClock(milestones.serverRecordedAt)}) — Không phát cảnh báo tới B'
                  : 'Chưa ghi nhận',
            ),
          ] else if (!entry.isSandbox && milestones != null) ...[
            const SizedBox(height: 8),
            if (!isCancelled)
              Container(
                key: Key(
                  '${isCompactTopCard ? "top_" : ""}safety_honest_stage_callout_${eventId ?? entry.id}',
                ),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: milestones.acknowledgedReached
                      ? Colors.green.shade50
                      : Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: milestones.acknowledgedReached
                        ? Colors.green.shade600
                        : Colors.blue.shade600,
                  ),
                ),
                child: Text(
                  milestones.acknowledgedReached
                      ? 'Người nhận đã xác nhận: Người liên hệ đã bấm xác nhận xem cảnh báo SOS (${milestones.acknowledgedCount}/${milestones.totalRecipients}).'
                      : 'Máy chủ đã ghi nhận: Hệ thống đã lưu tín hiệu SOS — đang chờ người nhận mở xem và bấm xác nhận.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: milestones.acknowledgedReached
                        ? Colors.green.shade900
                        : Colors.blue.shade900,
                  ),
                ),
              ),
            _MilestoneRow(
              key: eventId != null
                  ? Key(
                      '${isCompactTopCard ? "top_" : ""}milestone_1_$eventId',
                    )
                  : null,
              index: 1,
              title: 'Mốc 1 · Máy chủ ghi nhận sự kiện',
              reached: milestones.serverRecordedReached,
              subtitle: milestones.serverRecordedReached
                  ? 'ĐẠT lúc ${_formatShortClock(milestones.serverRecordedAt)}'
                  : 'Chưa ghi nhận',
            ),
            const SizedBox(height: 4),
            _MilestoneRow(
              key: eventId != null
                  ? Key(
                      '${isCompactTopCard ? "top_" : ""}milestone_2_$eventId',
                    )
                  : null,
              index: 2,
              title: 'Mốc 2 · Thiết bị B hiển thị cảnh báo',
              reached: milestones.deviceDisplayedReached,
              subtitle: milestones.totalRecipients == 0
                  ? 'Chưa có liên hệ tin cậy ở trạng thái Đã đồng ý'
                  : (milestones.deviceDisplayedReached
                      ? 'ĐẠT lúc ${_formatShortClock(milestones.deviceDisplayedAt)} (${milestones.deviceDisplayedCount}/${milestones.totalRecipients})'
                      : 'Chờ thiết bị B hiển thị cảnh báo...'),
            ),
            const SizedBox(height: 4),
            _MilestoneRow(
              key: eventId != null
                  ? Key(
                      '${isCompactTopCard ? "top_" : ""}milestone_3_$eventId',
                    )
                  : null,
              index: 3,
              title: 'Mốc 3 · B bấm xác nhận đã xem',
              reached: milestones.acknowledgedReached,
              subtitle: milestones.totalRecipients == 0
                  ? 'Chưa có người nhận hợp lệ'
                  : (milestones.acknowledgedReached
                      ? 'ĐẠT lúc ${_formatShortClock(milestones.acknowledgedAt)} (${milestones.acknowledgedCount}/${milestones.totalRecipients})'
                      : 'Chờ B bấm xác nhận đã xem...'),
            ),
            if (entry.recipients.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final r in entry.recipients)
                Text(
                  '• ${r.recipientDisplayName} (${r.recipientEmail ?? ""}): ${r.status.labelVi}',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
            ],
          ],
          if (eventId != null &&
              !isCancelled &&
              ref.watch(safetyTrustedAlertClientProvider).isEnabled) ...[
            const SizedBox(height: 10),
            if (entry.resendCount > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Đã gửi lại: ${entry.resendCount} lần',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!entry.isSandbox)
                  Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: 'Thử gửi lại cảnh báo SOS',
                    child: OutlinedButton.icon(
                      key: Key(
                        isCompactTopCard
                            ? 'safety_top_resend_$eventId'
                            : 'safety_resend_event_$eventId',
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(48, 40),
                      ),
                      onPressed: safetyState.isSavingData
                          ? null
                          : () => ref
                              .read(safetyProvider.notifier)
                              .resendEmergencyEvent(eventId),
                      icon: const Icon(Icons.replay_rounded, size: 16),
                      label: const Text('Thử gửi lại'),
                    ),
                  ),
                Semantics(
                  button: true,
                  excludeSemantics: true,
                  label: 'Hủy cảnh báo SOS',
                  child: OutlinedButton.icon(
                    key: Key(
                      isCompactTopCard
                          ? 'safety_top_cancel_$eventId'
                          : 'safety_cancel_event_$eventId',
                    ),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(48, 40),
                      foregroundColor: AppColors.error,
                      side: const BorderSide(color: AppColors.error),
                    ),
                    onPressed: safetyState.isSavingData
                        ? null
                        : () => _confirmAndCancelSos(context, ref, eventId),
                    icon: const Icon(Icons.cancel_outlined, size: 16),
                    label: const Text('Hủy cảnh báo'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _MilestoneRow extends StatelessWidget {
  final int index;
  final String title;
  final bool reached;
  final String subtitle;

  const _MilestoneRow({
    super.key,
    required this.index,
    required this.title,
    required this.reached,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final color = reached ? AppColors.success : AppColors.textSecondary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          reached ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
          size: 18,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTypography.bodyS.copyWith(
                  fontWeight: FontWeight.w700,
                  color: reached ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
              Text(
                subtitle,
                style: AppTypography.caption.copyWith(
                  color: reached ? AppColors.success : AppColors.textSecondary,
                  fontWeight: reached ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DirectoryEntryCard extends StatelessWidget {
  final EmergencyDirectoryEntry entry;
  final VoidCallback onTap;

  const _DirectoryEntryCard({
    required this.entry,
    required this.onTap,
  });

  IconData _iconForEntry() {
    switch (entry.phoneNumber) {
      case '112':
        return Icons.emergency_share_outlined;
      case '113':
        return Icons.local_police_outlined;
      case '114':
        return Icons.local_fire_department_outlined;
      case '115':
        return Icons.medical_services_outlined;
      case '111':
        return Icons.child_care_outlined;
      default:
        return Icons.support_agent_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEmergencyCatA =
        entry.category == EmergencyCategory.emergencyNational;
    final accent = isEmergencyCatA ? AppColors.error : AppColors.primary;

    return AppCard(
      key: Key('safety_emergency_tile_${entry.phoneNumber}'),
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: AppRadius.mdRadius,
                ),
                child: Icon(_iconForEntry(), color: accent),
              ),
              const SizedBox(width: AppSpacing.mdSmall),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${entry.displayNumber} — ${entry.displayName}',
                      style: AppTypography.h3,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.governingAuthority,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.phone_forwarded_outlined, color: accent),
            ],
          ),
          if (entry.description != null && entry.description!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              entry.description!,
              style: AppTypography.bodyS.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (entry.physicalAddress != null &&
              entry.physicalAddress!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Địa chỉ: ${entry.physicalAddress}',
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (entry.dialNote != null && entry.dialNote!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              entry.dialNote!,
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (entry.secondaryPhone != null &&
              entry.secondaryPhone!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Số phụ (chưa rõ cước): ${entry.secondaryPhone}',
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              if (entry.isVerified24x7)
                const AppBadge(
                  label: '24/7',
                  icon: Icons.schedule_rounded,
                  color: AppColors.success,
                ),
              if (entry.isVerifiedFree)
                const AppBadge(
                  label: 'Miễn phí',
                  icon: Icons.verified_outlined,
                  color: AppColors.primary,
                ),
              if (entry.hasUnknownMetadata)
                AppBadge(
                  label: entry.neutralBadge ?? 'Thông tin hỗ trợ du khách',
                  icon: Icons.info_outline_rounded,
                  color: AppColors.textSecondary,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ForegroundGpsCard extends StatelessWidget {
  final UserLocationState locState;
  final VoidCallback onRefresh;
  final VoidCallback? onCopy;
  final VoidCallback onOpenSettings;

  const _ForegroundGpsCard({
    required this.locState,
    required this.onRefresh,
    required this.onCopy,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final fix = locState.fix;
    final String statusText;
    if (fix != null) {
      statusText =
          '${fix.latitude.toStringAsFixed(6)}, ${fix.longitude.toStringAsFixed(6)} · ${locState.label ?? ''}';
    } else if (locState.status == UserLocationStatus.denied &&
        locState.permissionState == LocationPermissionState.deniedForever) {
      statusText =
          'Quyền vị trí đã bị từ chối vĩnh viễn. Vẫn có thể gọi khẩn cấp bình thường.';
    } else if (locState.status == UserLocationStatus.denied) {
      statusText =
          'Chưa cấp quyền vị trí. Nhấn "Làm mới vị trí" để đọc tọa độ khi cần.';
    } else {
      statusText = 'Chưa lấy tọa độ GPS hiện tại (chỉ đọc khi mở màn hình).';
    }

    return AppCard(
      key: const Key('safety_gps_card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Tọa độ GPS hiện tại (Foreground)',
              style: AppTypography.h3),
          const SizedBox(height: AppSpacing.xs),
          Text(
            statusText,
            style: AppTypography.bodyS.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              OutlinedButton.icon(
                key: const Key('safety_gps_refresh_button'),
                onPressed: locState.status == UserLocationStatus.requesting
                    ? null
                    : onRefresh,
                icon: const Icon(Icons.my_location_outlined, size: 16),
                label: const Text('Làm mới vị trí'),
              ),
              OutlinedButton.icon(
                key: const Key('safety_gps_copy_button'),
                onPressed: onCopy,
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: const Text('Sao chép tọa độ'),
              ),
              if (locState.permissionState ==
                  LocationPermissionState.deniedForever)
                TextButton(
                  onPressed: onOpenSettings,
                  child: const Text('Mở Cài đặt hệ thống'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddContactDialog extends StatefulWidget {
  const _AddContactDialog();

  @override
  State<_AddContactDialog> createState() => _AddContactDialogState();
}

class _AddContactDialogState extends State<_AddContactDialog> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  String _relation = 'family';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('safety_add_contact_dialog'),
      title: const Text(
        'Thêm người liên hệ tin cậy',
        style: AppTypography.h3,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTextField(
              key: const Key('safety_contact_name_input'),
              controller: _nameCtrl,
              labelText: 'Họ và tên',
              hintText: 'Ví dụ: Minh Anh',
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              key: const Key('safety_contact_phone_input'),
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              labelText: 'Số điện thoại',
              hintText: 'Ví dụ: 0901234567',
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              key: const Key('safety_contact_email_input'),
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              labelText: 'Email TK GoMate để nhận cảnh báo (tùy chọn)',
              hintText: 'Ví dụ: nguoithan@wanderai.test',
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String>(
              key: const Key('safety_contact_relation_select'),
              initialValue: _relation,
              decoration: const InputDecoration(
                labelText: 'Mối quan hệ',
              ),
              items: const [
                DropdownMenuItem(value: 'family', child: Text('Gia đình')),
                DropdownMenuItem(value: 'friend', child: Text('Bạn bè')),
                DropdownMenuItem(
                    value: 'colleague', child: Text('Đồng nghiệp')),
                DropdownMenuItem(value: 'embassy', child: Text('Đại sứ quán')),
                DropdownMenuItem(value: 'other', child: Text('Khác')),
              ],
              onChanged: (val) {
                if (val != null) {
                  setState(() => _relation = val);
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          key: const Key('safety_contact_save_button'),
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text,
            phone: _phoneCtrl.text,
            relation: _relation,
            linkedEmail:
                _emailCtrl.text.trim().isEmpty ? null : _emailCtrl.text.trim(),
          )),
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _LinkContactEmailDialog extends StatefulWidget {
  final String contactName;
  const _LinkContactEmailDialog({required this.contactName});

  @override
  State<_LinkContactEmailDialog> createState() =>
      _LinkContactEmailDialogState();
}

class _LinkContactEmailDialogState extends State<_LinkContactEmailDialog> {
  final _emailCtrl = TextEditingController();

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('safety_link_email_dialog'),
      title: Text(
        'Liên kết tài khoản cho ${widget.contactName}',
        style: AppTypography.h3,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Người nhận sẽ thấy yêu cầu đồng ý nhận cảnh báo an toàn trên ứng dụng GoMate.',
            style: AppTypography.bodyS.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(
            key: const Key('safety_link_email_input'),
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            labelText: 'Email tài khoản GoMate của B',
            hintText: 'nguoithan@wanderai.test',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          key: const Key('safety_link_email_submit'),
          onPressed: () => Navigator.of(context).pop(_emailCtrl.text.trim()),
          child: const Text('Gửi yêu cầu'),
        ),
      ],
    );
  }
}

class _AddNoteDialog extends StatefulWidget {
  const _AddNoteDialog();

  @override
  State<_AddNoteDialog> createState() => _AddNoteDialogState();
}

class _AddNoteDialogState extends State<_AddNoteDialog> {
  final _titleCtrl = TextEditingController(text: 'Check-in an toàn');
  final _noteCtrl = TextEditingController();
  bool _syncOnline = true;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('safety_add_note_dialog'),
      title: const Text(
        'Thêm ghi chú / Check-in an toàn',
        style: AppTypography.h3,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTextField(
              key: const Key('safety_note_title_input'),
              controller: _titleCtrl,
              labelText: 'Tiêu đề',
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              key: const Key('safety_note_body_input'),
              controller: _noteCtrl,
              labelText: 'Nội dung ghi chú',
              hintText: 'Ví dụ: Đã đến khách sạn an toàn',
              maxLines: 3,
            ),
            const SizedBox(height: AppSpacing.xs),
            CheckboxListTile(
              key: const Key('safety_note_sync_checkbox'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Gửi đồng bộ lên máy chủ',
                style: AppTypography.bodyS,
              ),
              value: _syncOnline,
              onChanged: (v) => setState(() => _syncOnline = v ?? true),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          key: const Key('safety_note_save_button'),
          onPressed: () => Navigator.of(context).pop((
            title: _titleCtrl.text,
            note: _noteCtrl.text,
            syncOnline: _syncOnline,
          )),
          child: const Text('Lưu ghi chú'),
        ),
      ],
    );
  }
}

class _IncomingAlertSupportDetail extends StatefulWidget {
  final String eventId;

  const _IncomingAlertSupportDetail({required this.eventId});

  @override
  State<_IncomingAlertSupportDetail> createState() =>
      _IncomingAlertSupportDetailState();
}

class _IncomingAlertSupportDetailState
    extends State<_IncomingAlertSupportDetail> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 2),
        InkWell(
          key: Key('safety_support_detail_toggle_${widget.eventId}'),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              _expanded ? 'Ẩn chi tiết hỗ trợ ▲' : 'Chi tiết hỗ trợ ▼',
              style: AppTypography.caption.copyWith(
                color: AppColors.textTertiary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        if (_expanded)
          SelectableText(
            'Mã sự kiện: ${widget.eventId}',
            key: Key('safety_incoming_alert_event_id_${widget.eventId}'),
            style: AppTypography.caption.copyWith(
              fontFamily: 'monospace',
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
      ],
    );
  }
}
