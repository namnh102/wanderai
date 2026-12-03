import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../../core/network/network_reachability_probe.dart';
import '../data/auth_models.dart';
import '../data/auth_repository.dart';
import '../data/auth_social_port.dart';

/// Authentication states.
enum AuthStatus { unknown, authenticated, unauthenticated }

enum AuthActionOutcome { success, cancelled, error }

class AuthActionResult {
  final AuthActionOutcome outcome;
  final String? message;
  final String? errorCode;
  final bool isNetworkError;

  const AuthActionResult({
    required this.outcome,
    this.message,
    this.errorCode,
    this.isNetworkError = false,
  });

  const AuthActionResult.success({this.message})
      : outcome = AuthActionOutcome.success,
        errorCode = null,
        isNetworkError = false;

  const AuthActionResult.cancelled({this.message})
      : outcome = AuthActionOutcome.cancelled,
        errorCode = null,
        isNetworkError = false;

  const AuthActionResult.error({
    required String this.message,
    this.errorCode,
    this.isNetworkError = false,
  }) : outcome = AuthActionOutcome.error;

  bool get isSuccess => outcome == AuthActionOutcome.success;
  bool get isCancelled => outcome == AuthActionOutcome.cancelled;
  bool get isError => outcome == AuthActionOutcome.error;
}

class AuthState {
  final AuthStatus status;
  final String? errorMessage;
  final int sessionEpoch;
  final String? userId;
  final bool isOfflineUnverified;
  final bool isRestoring;

  const AuthState({
    required this.status,
    this.errorMessage,
    this.sessionEpoch = 0,
    this.userId,
    this.isOfflineUnverified = false,
    this.isRestoring = false,
  });

  const AuthState.unknown()
      : status = AuthStatus.unknown,
        errorMessage = null,
        sessionEpoch = 0,
        userId = null,
        isOfflineUnverified = false,
        isRestoring = true;

  const AuthState.authenticated({
    this.sessionEpoch = 0,
    this.userId,
    this.isOfflineUnverified = false,
    this.isRestoring = false,
    this.errorMessage,
  }) : status = AuthStatus.authenticated;

  const AuthState.unauthenticated({
    this.errorMessage,
    this.sessionEpoch = 0,
  })  : status = AuthStatus.unauthenticated,
        userId = null,
        isOfflineUnverified = false,
        isRestoring = false;
}

/// Single source of truth for authentication.
class AuthNotifier extends StateNotifier<AuthState> {
  final AuthRepository _repo;
  final AuthSocialPort? _socialPort;
  final SessionEpochController _epoch;
  final NetworkReachabilityProbe _reachabilityProbe;

  AuthNotifier(
    this._repo, {
    AuthSocialPort? socialPort,
    SessionEpochController? epochController,
    NetworkReachabilityProbe? reachabilityProbe,
  })  : _socialPort = socialPort,
        _epoch = epochController ?? SessionEpochController(),
        _reachabilityProbe =
            reachabilityProbe ?? const DefaultNetworkReachabilityProbe(),
        super(const AuthState.unknown()) {
    _init();
  }

  bool get _usesConcreteAuthRepo => _repo.runtimeType == AuthRepository;

  Future<void> _init() async {
    final initEpoch = _epoch.current;
    if (!_usesConcreteAuthRepo) {
      final hasToken = await _repo.restoreSession();
      if (!mounted || _epoch.current != initEpoch) return;
      state = hasToken
          ? AuthState.authenticated(sessionEpoch: initEpoch)
          : AuthState.unauthenticated(sessionEpoch: initEpoch);
      return;
    }

    final result = await _repo.restoreSessionDetailed();
    if (!mounted || _epoch.current != initEpoch) return;
    _applyRestoreResult(result, epoch: initEpoch);
  }

  void _applyRestoreResult(SessionRestoreResult result, {required int epoch}) {
    switch (result.status) {
      case SessionRestoreStatus.authenticated:
        state = AuthState.authenticated(
          sessionEpoch: epoch,
          userId: result.userId,
          isOfflineUnverified: false,
          isRestoring: false,
        );
      case SessionRestoreStatus.offlineUnverified:
        state = AuthState.authenticated(
          sessionEpoch: epoch,
          userId: result.userId,
          isOfflineUnverified: true,
          isRestoring: false,
          errorMessage: result.message,
        );
      case SessionRestoreStatus.invalidOrRevoked:
        state = AuthState.unauthenticated(
          sessionEpoch: epoch,
          errorMessage: result.message,
        );
      case SessionRestoreStatus.unauthenticated:
        state = AuthState.unauthenticated(sessionEpoch: epoch);
    }
  }

  /// Re-validates the stored session after cold-start network loss (`Thử lại`).
  Future<bool> retrySessionRestore() async {
    final currentEpoch = _epoch.current;
    if (!_usesConcreteAuthRepo) {
      final ok = await _repo.restoreSession();
      if (!mounted || _epoch.current != currentEpoch) return false;
      state = ok
          ? AuthState.authenticated(sessionEpoch: currentEpoch)
          : AuthState.unauthenticated(sessionEpoch: currentEpoch);
      return ok;
    }

    if (state.status == AuthStatus.authenticated) {
      state = AuthState.authenticated(
        sessionEpoch: currentEpoch,
        userId: state.userId,
        isOfflineUnverified: state.isOfflineUnverified,
        isRestoring: true,
        errorMessage: state.errorMessage,
      );
    }

    final result = await _repo.restoreSessionDetailed();
    if (!mounted || _epoch.current != currentEpoch) return false;

    if (result.status == SessionRestoreStatus.invalidOrRevoked) {
      final nextEpoch = _epoch.advance();
      state = AuthState.unauthenticated(
        sessionEpoch: nextEpoch,
        errorMessage: result.message,
      );
      return false;
    }

    _applyRestoreResult(result, epoch: currentEpoch);
    return result.status == SessionRestoreStatus.authenticated;
  }

  /// Cancels any in-flight login/register/OAuth attempt so its late response
  /// cannot overwrite credentials or mutate UI state.
  void cancelPendingAuth() {
    final nextEpoch = _epoch.advance();
    if (state.status != AuthStatus.authenticated) {
      state = AuthState.unauthenticated(sessionEpoch: nextEpoch);
    }
  }

  void clearError() {
    if (state.status == AuthStatus.unauthenticated &&
        state.errorMessage != null) {
      state = AuthState.unauthenticated(sessionEpoch: _epoch.current);
    }
  }

  Future<bool> login(String email, String password) async {
    clearError();
    final attemptEpoch = _epoch.advance();
    try {
      await _repo.login(LoginRequest(email: email, password: password));
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.authenticated(
        sessionEpoch: attemptEpoch,
        userId: _repo.currentUserId,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || _epoch.current != attemptEpoch) return false;
      final mapped = await _mapErrorAsync(e);
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.unauthenticated(
        sessionEpoch: attemptEpoch,
        errorMessage: mapped,
      );
      return false;
    } catch (_) {
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.unauthenticated(
        sessionEpoch: attemptEpoch,
        errorMessage: 'Không thể đăng nhập lúc này. Vui lòng thử lại.',
      );
      return false;
    }
  }

  Future<bool> register(String name, String email, String password) async {
    clearError();
    final attemptEpoch = _epoch.advance();
    try {
      await _repo.register(
        RegisterRequest(name: name, email: email, password: password),
      );
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.authenticated(
        sessionEpoch: attemptEpoch,
        userId: _repo.currentUserId,
      );
      return true;
    } on DioException catch (e) {
      if (!mounted || _epoch.current != attemptEpoch) return false;
      final mapped = await _mapErrorAsync(e);
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.unauthenticated(
        sessionEpoch: attemptEpoch,
        errorMessage: mapped,
      );
      return false;
    } catch (_) {
      if (!mounted || _epoch.current != attemptEpoch) return false;
      state = AuthState.unauthenticated(
        sessionEpoch: attemptEpoch,
        errorMessage: 'Không thể tạo tài khoản lúc này. Vui lòng thử lại.',
      );
      return false;
    }
  }

  Future<AuthActionResult> signInWithGoogle() =>
      _signInWithProvider(SocialAuthProvider.google);

  Future<AuthActionResult> signInWithFacebook() =>
      _signInWithProvider(SocialAuthProvider.facebook);

  Future<AuthActionResult> _signInWithProvider(
    SocialAuthProvider provider,
  ) async {
    clearError();
    final port = _socialPort;
    if (port == null) {
      return const AuthActionResult.error(
        message: 'Chưa cấu hình đăng nhập mạng xã hội.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    }

    final attemptEpoch = _epoch.advance();
    final socialResult = provider == SocialAuthProvider.google
        ? await port.signInWithGoogle()
        : await port.signInWithFacebook();

    if (!mounted || _epoch.current != attemptEpoch) {
      return const AuthActionResult.cancelled();
    }

    switch (socialResult) {
      case SocialAuthCancelled():
        state = AuthState.unauthenticated(sessionEpoch: attemptEpoch);
        return const AuthActionResult.cancelled();
      case SocialAuthFailure(:final message, :final errorCode):
        state = AuthState.unauthenticated(
          sessionEpoch: attemptEpoch,
          errorMessage: message,
        );
        return AuthActionResult.error(message: message, errorCode: errorCode);
      case SocialAuthSuccess(:final token):
        try {
          if (provider == SocialAuthProvider.google) {
            await _repo.loginWithGoogle(token);
          } else {
            await _repo.loginWithFacebook(token);
          }
          if (!mounted || _epoch.current != attemptEpoch) {
            return const AuthActionResult.cancelled();
          }
          state = AuthState.authenticated(
            sessionEpoch: attemptEpoch,
            userId: _repo.currentUserId,
          );
          return const AuthActionResult.success();
        } on DioException catch (e) {
          if (!mounted || _epoch.current != attemptEpoch) {
            return const AuthActionResult.cancelled();
          }
          final details = ApiErrorDetails.fromDioException(e);
          final msg = await _mapErrorAsync(e);
          if (!mounted || _epoch.current != attemptEpoch) {
            return const AuthActionResult.cancelled();
          }
          state = AuthState.unauthenticated(
            sessionEpoch: attemptEpoch,
            errorMessage: msg,
          );
          return AuthActionResult.error(
            message: msg,
            errorCode: details.errorCode,
            isNetworkError: details.isOfflineOrTransient,
          );
        } catch (_) {
          if (!mounted || _epoch.current != attemptEpoch) {
            return const AuthActionResult.cancelled();
          }
          const msg = 'Không thể hoàn tất đăng nhập. Vui lòng thử lại.';
          state = AuthState.unauthenticated(
            sessionEpoch: attemptEpoch,
            errorMessage: msg,
          );
          return const AuthActionResult.error(message: msg);
        }
    }
  }

  Future<AuthActionResult> requestPasswordReset(String email) async {
    try {
      final res = await _repo.forgotPassword(email.trim());
      return AuthActionResult.success(message: res.message);
    } on DioException catch (e) {
      final details = ApiErrorDetails.fromDioException(e);
      final msg = await _mapErrorAsync(e);
      return AuthActionResult.error(
        message: msg,
        errorCode: details.errorCode,
        isNetworkError: details.isOfflineOrTransient,
      );
    } catch (_) {
      return const AuthActionResult.error(
        message: 'Không thể gửi yêu cầu khôi phục mật khẩu. Vui lòng thử lại.',
      );
    }
  }

  Future<ResetTokenValidationResult> validateResetToken(String token) async {
    try {
      return await _repo.validateResetToken(token.trim());
    } on DioException catch (e) {
      final details = ApiErrorDetails.fromDioException(e);
      final msg = await _mapErrorAsync(e);
      return ResetTokenValidationResult(
        valid: false,
        errorCode: details.errorCode,
        message: msg,
        isNetworkError: details.isOfflineOrTransient,
        isTransientError: details.isOfflineOrTransient,
      );
    } catch (_) {
      return const ResetTokenValidationResult(
        valid: false,
        message: 'Không thể kiểm tra liên kết đặt lại mật khẩu.',
        isTransientError: true,
      );
    }
  }

  Future<AuthActionResult> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    try {
      final res = await _repo.resetPassword(
        token: token.trim(),
        newPassword: newPassword,
      );
      return AuthActionResult.success(message: res.message);
    } on DioException catch (e) {
      final details = ApiErrorDetails.fromDioException(e);
      final msg = await _mapErrorAsync(e);
      return AuthActionResult.error(
        message: msg,
        errorCode: details.errorCode,
        isNetworkError: details.isOfflineOrTransient,
      );
    } catch (_) {
      return const AuthActionResult.error(
        message: 'Không thể đặt lại mật khẩu. Vui lòng thử lại.',
      );
    }
  }

  Future<void> logout() async {
    final logoutEpoch = _epoch.advance();
    await _repo.logout();
    final port = _socialPort;
    if (port != null) {
      await port
          .signOutAll()
          .timeout(const Duration(seconds: 3))
          .catchError((_) {});
    }
    if (!mounted || _epoch.current != logoutEpoch) return;
    state = AuthState.unauthenticated(sessionEpoch: logoutEpoch);
  }

  /// Syncs unauthenticated UI state after automatic 401/403 refresh failure.
  void handleSessionExpired() {
    if (state.status == AuthStatus.authenticated) {
      final expiredEpoch = _epoch.advance();
      state = AuthState.unauthenticated(
        sessionEpoch: expiredEpoch,
        errorMessage: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
      );
    }
  }

  static const String _offlineMessage = 'Không có kết nối mạng.';
  static const String _serverUnreachableMessage =
      'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.';

  static bool _isExplicitServerEndpointFailure(String rawLower) {
    return rawLower.contains('connection refused') ||
        rawLower.contains('connection reset') ||
        rawLower.contains('handshakeexception') ||
        rawLower.contains('certificate_verify_failed') ||
        rawLower.contains('tlsexception');
  }

  static bool _isExplicitLocalOfflineFailure(String rawLower) {
    return rawLower.contains('network is unreachable') ||
        rawLower.contains('network unreachable') ||
        rawLower.contains('no route to host') ||
        rawLower.contains('software caused connection abort');
  }

  /// Map API/network/DNS errors and canonical `HttpExceptionFilter` `errorCode`s
  /// to user-friendly Vietnamese messages, separating device offline from
  /// server DNS/endpoint failures (`WANDY-MOB-03`).
  Future<String> _mapErrorAsync(DioException e) async {
    final details = ApiErrorDetails.fromDioException(e);
    final status = details.statusCode;

    if (status == 502 ||
        status == 503 ||
        status == 504 ||
        status == 521 ||
        status == 522 ||
        status == 523 ||
        status == 524 ||
        status == 530) {
      return _serverUnreachableMessage;
    }

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return _serverUnreachableMessage;
    }

    if (details.isConnectivityError || details.isNetworkError) {
      final rawLower = '${e.error ?? ''} ${e.message ?? ''}'.toLowerCase();
      if (_isExplicitServerEndpointFailure(rawLower)) {
        return _serverUnreachableMessage;
      }
      if (_isExplicitLocalOfflineFailure(rawLower)) {
        return _offlineMessage;
      }
      final hasInternet = await _reachabilityProbe.hasInternetAccess();
      return hasInternet ? _serverUnreachableMessage : _offlineMessage;
    }

    return _mapNonNetworkError(details);
  }

  String _mapNonNetworkError(ApiErrorDetails details) {
    switch (details.errorCode) {
      case 'INVALID_CREDENTIALS':
        return details.message ?? 'Email hoặc mật khẩu không đúng.';
      case 'EMAIL_ALREADY_EXISTS':
        return details.message ?? 'Email đã được sử dụng.';
      case 'RESET_TOKEN_INVALID':
        return details.message ?? 'Liên kết đặt lại mật khẩu không hợp lệ.';
      case 'RESET_TOKEN_EXPIRED':
        return details.message ?? 'Liên kết đặt lại mật khẩu đã hết hạn.';
      case 'RESET_TOKEN_USED':
        return details.message ?? 'Liên kết đặt lại mật khẩu đã được sử dụng.';
      case 'OAUTH_TOKEN_INVALID':
        return details.message ?? 'Mã xác thực từ nhà cung cấp không hợp lệ.';
      case 'OAUTH_EMAIL_UNAVAILABLE':
        return details.message ??
            'Tài khoản mạng xã hội chưa chia sẻ email. Vui lòng dùng phương thức khác.';
      case 'OAUTH_PROVIDER_ERROR':
        return details.message ??
            'Không thể xác thực với nhà cung cấp lúc này. Vui lòng thử lại.';
    }

    if (details.statusCode == 429) {
      return 'Bạn đã thử quá nhiều lần. Vui lòng đợi ít phút rồi thử lại.';
    }
    if (details.statusCode == 401) {
      return details.message ?? 'Email hoặc mật khẩu không đúng.';
    }
    if (details.statusCode == 400 || details.statusCode == 410) {
      final msg = details.message;
      if (msg != null) {
        if (msg.contains('đã được sử dụng') || msg.contains('already')) {
          return 'Email đã được sử dụng.';
        }
        return msg;
      }
    }
    if (details.statusCode != null && details.statusCode! >= 500) {
      return _serverUnreachableMessage;
    }
    if (details.message != null) {
      return details.message!;
    }
    return 'Có lỗi xảy ra. Vui lòng thử lại.';
  }
}

/// Riverpod provider for AuthRepository.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final dio = ref.read(apiClientProvider);
  final epochController = ref.read(sessionEpochControllerProvider);
  return AuthRepository(dio, sessionEpoch: epochController);
});

/// Riverpod provider for auth state — single source of truth.
final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final repo = ref.read(authRepositoryProvider);
  final socialPort = ref.read(authSocialPortProvider);
  final epochController = ref.read(sessionEpochControllerProvider);
  final reachabilityProbe = ref.read(networkReachabilityProbeProvider);
  final notifier = AuthNotifier(
    repo,
    socialPort: socialPort,
    epochController: epochController,
    reachabilityProbe: reachabilityProbe,
  );
  ref.listen<int>(authSessionExpiredSignalProvider, (prev, next) {
    if (prev != next) {
      notifier.handleSessionExpired();
    }
  });
  return notifier;
});
