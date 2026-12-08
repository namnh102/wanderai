import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/router/app_router.dart';
import '../core/theme/app_theme.dart';
import '../features/auth/providers/auth_provider.dart';
import '../features/trips/data/on_trip_companion_models.dart';
import '../features/trips/data/trip_reminder_platform_service.dart';
import '../features/trips/providers/trip_provider.dart';

const _allowedResetHosts = <String>{
  'app.gomate.vn',
  'gomate.vn',
  'www.gomate.vn',
};

/// Normalizes incoming custom-scheme or HTTPS deep links into in-app GoRouter
/// locations (for example `wanderai://reset-password?token=abc` ->
/// `/reset-password?token=abc`). Returns `null` for unsupported links.
String? normalizeAuthDeepLink(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final path = uri.path;
  final normalizedPath = path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;

  final isCustomReset = scheme == 'wanderai' &&
      ((host == 'reset-password' && (path.isEmpty || path == '/')) ||
          (host == 'app' && normalizedPath == '/reset-password'));
  final isHttpsReset = scheme == 'https' &&
      _allowedResetHosts.contains(host) &&
      normalizedPath == '/reset-password';

  if (isCustomReset || isHttpsReset) {
    final token = uri.queryParameters['token']?.trim();
    return Uri(
      path: '/reset-password',
      queryParameters: (token != null && token.isNotEmpty)
          ? {'token': token}
          : null,
    ).toString();
  }
  return null;
}

class WanderApp extends ConsumerStatefulWidget {
  const WanderApp({super.key});

  @override
  ConsumerState<WanderApp> createState() => _WanderAppState();
}

class _WanderAppState extends ConsumerState<WanderApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<Uri>? _linkSub;
  StreamSubscription<ReminderTapPayload>? _reminderTapSub;
  ReminderTapPayload? _deferredReminderTap;
  bool _checkedInitialReminderPayload = false;

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
    _initReminderTapHandling();
  }

  void _initReminderTapHandling() {
    final reminderSvc = ref.read(tripReminderPlatformServiceProvider);
    _reminderTapSub = reminderSvc.onReminderTapped.listen((payload) {
      if (!mounted) return;
      _routeOrDeferReminderTap(payload);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumeInitialReminderIfAuthReady();
    });
  }

  Future<void> _consumeInitialReminderIfAuthReady() async {
    if (!mounted) return;
    final authStatus = ref.read(authProvider).status;
    if (authStatus == AuthStatus.unknown) return;

    if (!_checkedInitialReminderPayload) {
      _checkedInitialReminderPayload = true;
      final initialPayload = await ref
          .read(tripReminderPlatformServiceProvider)
          .consumeInitialLaunchPayload();
      if (initialPayload != null && mounted) {
        _routeOrDeferReminderTap(initialPayload);
        return;
      }
    }

    if (_deferredReminderTap != null && authStatus == AuthStatus.authenticated) {
      final pending = _deferredReminderTap!;
      _deferredReminderTap = null;
      _routeOrDeferReminderTap(pending);
    }
  }

  void _routeOrDeferReminderTap(ReminderTapPayload payload) {
    if (!mounted) return;
    final authState = ref.read(authProvider);
    if (authState.status == AuthStatus.unknown) {
      _deferredReminderTap = payload;
      return;
    }

    if (authState.status != AuthStatus.authenticated) {
      _deferredReminderTap = payload;
      ref.read(appRouterProvider).go('/login');
      return;
    }

    final currentUserId =
        (ref.read(currentTripViewerIdProvider) ?? authState.userId ?? '').trim();
    final ownerId = payload.ownerUserId.trim();
    if (ownerId.isNotEmpty &&
        ownerId != 'local_session' &&
        currentUserId.isNotEmpty &&
        ownerId != currentUserId) {
      debugPrint(
        '[GoMate][ReminderGuard] blocked cross-account reminder tap '
        'owner=$ownerId current=$currentUserId tripId=${payload.tripId}',
      );
      _messengerKey.currentState
        ?..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            key: Key('reminder_wrong_account_blocked_snackbar'),
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Lời nhắc này thuộc tài khoản khác. Vui lòng đăng nhập đúng tài khoản để mở chuyến đi.',
            ),
          ),
        );
      return;
    }

    final targetRoute =
        '/trips/${payload.tripId}/on-trip?itemId=${Uri.encodeComponent(payload.itemId)}';
    debugPrint(
      '[GoMate][ReminderGuard] opening authorized reminder route=$targetRoute user=$currentUserId',
    );
    ref.read(appRouterProvider).go(targetRoute);
  }

  Future<void> _initDeepLinks() async {
    try {
      final appLinks = AppLinks();
      final initialUri = await appLinks.getInitialLink();
      if (initialUri != null && mounted) {
        _handleIncomingUri(initialUri);
      }
      _linkSub = appLinks.uriLinkStream.listen(
        _handleIncomingUri,
        onError: (_) {},
      );
    } on MissingPluginException {
      // Widget tests without native platform channel ignore deep-link init.
    } on PlatformException {
      // Safe fallback if native deep-link channel is unavailable.
    } catch (_) {
      // Never block app startup on deep-link plugin errors.
    }
  }

  void _handleIncomingUri(Uri uri) {
    if (!mounted) return;
    final target = normalizeAuthDeepLink(uri);
    if (target != null) {
      ref.read(appRouterProvider).go(target);
    }
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    _reminderTapSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthState>(authProvider, (prev, next) {
      if (prev?.status == AuthStatus.authenticated &&
          next.status != AuthStatus.authenticated) {
        _deferredReminderTap = null;
      }
      if (prev?.status != next.status && next.status != AuthStatus.unknown) {
        if (next.status == AuthStatus.authenticated &&
            (next.userId ?? '').trim().isNotEmpty) {
          unawaited(
            ref
                .read(tripReminderPlatformServiceProvider)
                .syncActiveOwner(next.userId!.trim()),
          );
        }
        _consumeInitialReminderIfAuthReady();
      }
    });
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'GoMate',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      theme: AppTheme.lightTheme,
      routerConfig: router,
    );
  }
}
