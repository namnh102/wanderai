import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../safety/data/safety_models.dart';
import '../../../safety/data/safety_trusted_alert_client.dart';
import '../../../safety/providers/safety_provider.dart';
import '../../providers/notification_provider.dart';

/// Shared persistent focus anchor on the AppBar notification bell so screen
/// readers (TalkBack / VoiceOver) receive deterministic focus after the global
/// incoming SOS banner is acknowledged and unmounts.
final notificationBellFocusNodeProvider = Provider<FocusNode>((ref) {
  final node = FocusNode(debugLabel: 'app_notification_bell_focus');
  ref.onDispose(node.dispose);
  return node;
});

/// AppBar notification bell displaying authoritative unread badge count.
class NotificationBellButton extends ConsumerWidget {
  const NotificationBellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unreadCount =
        ref.watch(notificationsProvider.select((s) => s.unreadCount));
    final bellFocusNode = ref.watch(notificationBellFocusNodeProvider);
    final badgeText = unreadCount > 99 ? '99+' : '$unreadCount';
    final semanticLabel = unreadCount > 0
        ? 'Thông báo, $unreadCount thông báo chưa đọc'
        : 'Thông báo';

    return IconButton(
      key: const Key('app_notification_bell_button'),
      focusNode: bellFocusNode,
      tooltip: semanticLabel,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: () => context.push('/notifications'),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            unreadCount > 0
                ? Icons.notifications_active_outlined
                : Icons.notifications_none_rounded,
            color: AppColors.primary,
          ),
          if (unreadCount > 0)
            Positioned(
              right: -5,
              top: -4,
              child: ExcludeSemantics(
                child: Container(
                  key: const Key('app_notification_unread_badge'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  constraints:
                      const BoxConstraints(minWidth: 17, minHeight: 17),
                  decoration: BoxDecoration(
                    color: AppColors.error,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    badgeText,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Foreground single-flight in-app notification & incoming SOS alert synchronizer
/// mounted inside the authenticated shell.
class NotificationAutoSyncHost extends ConsumerStatefulWidget {
  final bool enabled;
  final Widget child;

  const NotificationAutoSyncHost({
    super.key,
    required this.enabled,
    required this.child,
  });

  @override
  ConsumerState<NotificationAutoSyncHost> createState() =>
      _NotificationAutoSyncHostState();
}

class _NotificationAutoSyncHostState
    extends ConsumerState<NotificationAutoSyncHost>
    with WidgetsBindingObserver {
  Timer? _pollTimer;
  bool _syncInFlight = false;
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleState =
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    if (widget.enabled) {
      Future.microtask(_triggerImmediateAndSchedule);
    }
  }

  @override
  void didUpdateWidget(covariant NotificationAutoSyncHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) {
      Future.microtask(_triggerImmediateAndSchedule);
    } else if (oldWidget.enabled && !widget.enabled) {
      _cancelTimer();
    }
  }

  bool get _isForeground =>
      _lifecycleState == AppLifecycleState.resumed ||
      _lifecycleState == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (!_isForeground) {
      _cancelTimer();
    } else if (widget.enabled) {
      unawaited(_triggerImmediateAndSchedule());
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _cancelTimer();
    _postAckFallbackFocusNode.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _cancelTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _triggerImmediateAndSchedule() async {
    if (!mounted || !widget.enabled) return;
    if (!_isForeground) return;
    await _runSingleFlightTick();
  }

  Future<void> _runSingleFlightTick() async {
    if (!mounted || !widget.enabled) return;
    if (_syncInFlight) return;
    _cancelTimer();
    _syncInFlight = true;
    try {
      await ref.read(notificationsProvider.notifier).load(silent: true);
      if (mounted &&
          widget.enabled &&
          _isForeground &&
          ref.read(safetyTrustedAlertClientProvider).isEnabled) {
        await ref.read(safetyProvider.notifier).syncLiveSafetyState(silent: true);
      }
    } finally {
      _syncInFlight = false;
      _scheduleNextIfEligible();
    }
  }

  void _scheduleNextIfEligible() {
    _cancelTimer();
    if (!mounted || !widget.enabled) return;
    if (!_isForeground) return;
    final interval = ref.read(notificationPollIntervalProvider);
    if (interval == null || interval <= Duration.zero) return;

    _pollTimer = Timer(interval, () {
      _pollTimer = null;
      if (!mounted || !widget.enabled || !_isForeground) {
        return;
      }
      unawaited(_runSingleFlightTick());
    });
  }

  final FocusNode _postAckFallbackFocusNode =
      FocusNode(debugLabel: 'post_sos_ack_fallback_focus');
  String? _lastAnnouncedEventId;

  void _transferFocusAfterSosAck(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bellFocus = ref.read(notificationBellFocusNodeProvider);
      if (bellFocus.context != null && bellFocus.canRequestFocus) {
        bellFocus.requestFocus();
      } else if (_postAckFallbackFocusNode.context != null &&
          _postAckFallbackFocusNode.canRequestFocus) {
        _postAckFallbackFocusNode.requestFocus();
      }
      // ignore: deprecated_member_use
      SemanticsService.announce(
        'Đã xác nhận đã xem cảnh báo SOS.',
        TextDirection.ltr,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final unackedAlerts =
        ref.watch(safetyProvider.select((s) => s.unacknowledgedAlerts));

    if (unackedAlerts.isEmpty) {
      _lastAnnouncedEventId = null;
      return Focus(
        focusNode: _postAckFallbackFocusNode,
        skipTraversal: true,
        child: widget.child,
      );
    }

    final topAlert = unackedAlerts.first;
    if (_lastAnnouncedEventId != topAlert.eventId && _isForeground) {
      _lastAnnouncedEventId = topAlert.eventId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // ignore: deprecated_member_use
        SemanticsService.announce(
          'Cảnh báo SOS khẩn cấp từ ${topAlert.senderDisplayName}. '
          '${topAlert.message ?? "Tín hiệu SOS cần hỗ trợ"}.',
          TextDirection.ltr,
        );
      });
    }

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Column(
        children: [
          Semantics(
            sortKey: const OrdinalSortKey(0.0, name: 'shell_sos_region'),
            explicitChildNodes: true,
            child: FocusTraversalOrder(
              order: const NumericFocusOrder(0.0),
              child: _GlobalIncomingSosBanner(
                key: ValueKey('global_sos_banner_${topAlert.eventId}'),
                alert: topAlert,
                isForeground: _isForeground,
                extraAlertCount: unackedAlerts.length - 1,
                onAllAlertsCleared: () => _transferFocusAfterSosAck(context),
              ),
            ),
          ),
          Expanded(
            child: Semantics(
              sortKey: const OrdinalSortKey(1.0, name: 'shell_sos_region'),
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(1.0),
                child: Focus(
                  focusNode: _postAckFallbackFocusNode,
                  skipTraversal: true,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlobalIncomingSosBanner extends ConsumerStatefulWidget {
  final IncomingSafetyAlert alert;
  final bool isForeground;
  final int extraAlertCount;
  final VoidCallback? onAllAlertsCleared;

  const _GlobalIncomingSosBanner({
    super.key,
    required this.alert,
    required this.isForeground,
    this.extraAlertCount = 0,
    this.onAllAlertsCleared,
  });

  @override
  ConsumerState<_GlobalIncomingSosBanner> createState() =>
      _GlobalIncomingSosBannerState();
}

class _GlobalIncomingSosBannerState
    extends ConsumerState<_GlobalIncomingSosBanner> {
  bool _ackInFlight = false;
  final FocusNode _alertSummaryFocusNode =
      FocusNode(debugLabel: 'global_sos_alert_summary_focus');
  final FocusNode _ackButtonFocusNode =
      FocusNode(debugLabel: 'global_sos_ack_button_focus');
  final FocusNode _openSafetyFocusNode =
      FocusNode(debugLabel: 'global_sos_open_safety_focus');

  @override
  void initState() {
    super.initState();
    _scheduleDisplayedReceiptIfVisible();
  }

  @override
  void didUpdateWidget(covariant _GlobalIncomingSosBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.alert.eventId != widget.alert.eventId ||
        (!oldWidget.isForeground && widget.isForeground)) {
      _scheduleDisplayedReceiptIfVisible();
    }
  }

  @override
  void dispose() {
    _alertSummaryFocusNode.dispose();
    _ackButtonFocusNode.dispose();
    _openSafetyFocusNode.dispose();
    super.dispose();
  }

  void _scheduleDisplayedReceiptIfVisible() {
    if (!widget.isForeground) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isForeground) return;
      unawaited(
        ref
            .read(safetyProvider.notifier)
            .markIncomingAlertDisplayed(widget.alert.eventId),
      );
    });
  }

  Future<void> _handleAcknowledge() async {
    if (_ackInFlight) return;
    final eventId = widget.alert.eventId;
    final onCleared = widget.onAllAlertsCleared;
    setState(() => _ackInFlight = true);
    await ref.read(safetyProvider.notifier).acknowledgeIncomingAlert(eventId);
    await ref.read(notificationsProvider.notifier).load(silent: true);
    final remaining = ref.read(safetyProvider).unacknowledgedAlerts;
    if (remaining.isEmpty) {
      onCleared?.call();
    } else if (mounted && _alertSummaryFocusNode.canRequestFocus) {
      _alertSummaryFocusNode.requestFocus();
    }
    if (mounted) {
      setState(() => _ackInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alert;
    final coords =
        '${a.latitude.toStringAsFixed(5)}, ${a.longitude.toStringAsFixed(5)}';
    final extraSuffix = widget.extraAlertCount > 0
        ? '. Còn ${widget.extraAlertCount} cảnh báo chưa xác nhận khác.'
        : '';
    final spokenAlertSummary =
        'Cảnh báo SOS khẩn cấp từ ${a.senderDisplayName}. '
        '${a.message ?? "Tín hiệu SOS cần hỗ trợ"}. '
        'Tọa độ $coords$extraSuffix';

    return Material(
      color: AppColors.error,
      elevation: 4,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          key: Key('global_sos_banner_semantics_${a.eventId}'),
          container: true,
          explicitChildNodes: true,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Container(
              key: Key('global_incoming_sos_banner_${a.eventId}'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. Alert content node (first in TalkBack reading order)
                  Semantics(
                    key: Key('global_sos_content_semantics_${a.eventId}'),
                    container: true,
                    liveRegion: true,
                    header: true,
                    sortKey: const OrdinalSortKey(
                      1.0,
                      name: 'sos_banner_item',
                    ),
                    label: spokenAlertSummary,
                    excludeSemantics: true,
                    child: FocusTraversalOrder(
                      order: const NumericFocusOrder(1.0),
                      child: Focus(
                        focusNode: _alertSummaryFocusNode,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.sos_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'CẢNH BÁO SOS KHẨN CẤP TỪ ${a.senderDisplayName.toUpperCase()}',
                                    style: AppTypography.h3.copyWith(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                                if (widget.extraAlertCount > 0)
                                  Text(
                                    '+${widget.extraAlertCount}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${a.message ?? "Tín hiệu SOS cần hỗ trợ"} · Tọa độ: $coords',
                              style: AppTypography.bodyS.copyWith(
                                color: Colors.white.withValues(alpha: 0.95),
                                fontSize: 12,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'eventId: ${a.eventId}',
                              key: Key('global_sos_event_id_${a.eventId}'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // 2. Action buttons (>= 48x48dp touch targets; "Xác nhận đã xem" read second, "Mở tab An toàn" third)
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(
                        sortKey: const OrdinalSortKey(
                          2.0,
                          name: 'sos_banner_item',
                        ),
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(2.0),
                          child: ElevatedButton.icon(
                            key: Key('global_ack_sos_button_${a.eventId}'),
                            focusNode: _ackButtonFocusNode,
                            onPressed: _ackInFlight ? null : _handleAcknowledge,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: AppColors.error,
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                            ),
                            icon: const ExcludeSemantics(
                              child: Icon(Icons.check_circle_outline, size: 18),
                            ),
                            label: Text(
                              _ackInFlight
                                  ? 'Đang xác nhận...'
                                  : 'Xác nhận đã xem',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        sortKey: const OrdinalSortKey(
                          3.0,
                          name: 'sos_banner_item',
                        ),
                        child: FocusTraversalOrder(
                          order: const NumericFocusOrder(3.0),
                          child: TextButton(
                            key: Key('global_open_safety_tab_${a.eventId}'),
                            focusNode: _openSafetyFocusNode,
                            onPressed: () => context.go('/safety'),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                            ),
                            child: const Text(
                              'Mở tab An toàn',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
