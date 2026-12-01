import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../safety/data/safety_models.dart';
import '../../../safety/data/safety_trusted_alert_client.dart';
import '../../../safety/providers/safety_provider.dart';
import '../../providers/notification_provider.dart';

/// AppBar notification bell displaying authoritative unread badge count.
class NotificationBellButton extends ConsumerWidget {
  const NotificationBellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unreadCount =
        ref.watch(notificationsProvider.select((s) => s.unreadCount));
    final badgeText = unreadCount > 99 ? '99+' : '$unreadCount';

    return IconButton(
      key: const Key('app_notification_bell_button'),
      tooltip: 'Thông báo',
      visualDensity: VisualDensity.compact,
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
              child: Container(
                key: const Key('app_notification_unread_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 17, minHeight: 17),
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

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final unackedAlerts =
        ref.watch(safetyProvider.select((s) => s.unacknowledgedAlerts));
    if (unackedAlerts.isEmpty) {
      return widget.child;
    }

    final topAlert = unackedAlerts.first;
    return Column(
      children: [
        _GlobalIncomingSosBanner(
          key: ValueKey('global_sos_banner_${topAlert.eventId}'),
          alert: topAlert,
          isForeground: _isForeground,
          extraAlertCount: unackedAlerts.length - 1,
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}

class _GlobalIncomingSosBanner extends ConsumerStatefulWidget {
  final IncomingSafetyAlert alert;
  final bool isForeground;
  final int extraAlertCount;

  const _GlobalIncomingSosBanner({
    super.key,
    required this.alert,
    required this.isForeground,
    this.extraAlertCount = 0,
  });

  @override
  ConsumerState<_GlobalIncomingSosBanner> createState() =>
      _GlobalIncomingSosBannerState();
}

class _GlobalIncomingSosBannerState
    extends ConsumerState<_GlobalIncomingSosBanner> {
  bool _ackInFlight = false;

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

  @override
  Widget build(BuildContext context) {
    final a = widget.alert;
    final coords =
        '${a.latitude.toStringAsFixed(5)}, ${a.longitude.toStringAsFixed(5)}';

    return Material(
      color: AppColors.error,
      elevation: 4,
      child: SafeArea(
        bottom: false,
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
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => context.go('/safety'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Mở tab An toàn'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    key: Key('global_ack_sos_button_${a.eventId}'),
                    onPressed: _ackInFlight
                        ? null
                        : () async {
                            setState(() => _ackInFlight = true);
                            await ref
                                .read(safetyProvider.notifier)
                                .acknowledgeIncomingAlert(a.eventId);
                            await ref
                                .read(notificationsProvider.notifier)
                                .load(silent: true);
                            if (mounted) {
                              setState(() => _ackInFlight = false);
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.error,
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 38),
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text(
                      'Xác nhận đã xem',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
