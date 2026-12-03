import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import 'auth_models.dart';

enum SessionRestoreStatus {
  authenticated,
  unauthenticated,
  invalidOrRevoked,
  offlineUnverified,
}

class SessionRestoreResult {
  final SessionRestoreStatus status;
  final String? userId;
  final String? displayName;
  final String? message;

  const SessionRestoreResult({
    required this.status,
    this.userId,
    this.displayName,
    this.message,
  });
}

/// Authentication repository — single abstraction for all auth operations.
///
/// Screens/providers call this, NOT Dio directly.
/// Handles token persistence via SharedPreferences with strict session-epoch
/// isolation so delayed responses from an older login attempt can never
/// overwrite a newer session's credentials.
class AuthRepository {
  final Dio _dio;
  final SessionEpochController? _sessionEpoch;
  String? _cachedUserId;
  String? _cachedDisplayName;

  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';

  AuthRepository(this._dio, {SessionEpochController? sessionEpoch})
      : _sessionEpoch = sessionEpoch;

  /// Synchronously exposes the authenticated user ID decoded from JWT `sub`
  /// or verified via `/users/me`.
  String? get currentUserId => _cachedUserId;

  /// Synchronously exposes the last verified profile display name if known.
  String? get currentDisplayName => _cachedDisplayName;

  bool _isStaleEpoch(int? expectedEpoch) =>
      expectedEpoch != null &&
      _sessionEpoch != null &&
      _sessionEpoch!.current != expectedEpoch;

  /// Extracts the canonical `sub` user ID from a JWT access token without network calls.
  static String? extractUserIdFromJwt(String? token) {
    final sanitized = sanitizeStoredToken(token);
    if (sanitized == null) return null;
    final parts = sanitized.split('.');
    if (parts.length < 2) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(decoded);
      if (payload is Map) {
        final sub = payload['sub'];
        if (sub is String && sub.trim().isNotEmpty) {
          return sub.trim();
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// POST /auth/login
  Future<AuthTokens> login(LoginRequest request) async {
    final originEpoch = _sessionEpoch?.current;
    final response = await _dio.post('/auth/login', data: request.toJson());
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(tokens, expectedEpoch: originEpoch);
    return tokens;
  }

  /// POST /auth/register
  Future<AuthTokens> register(RegisterRequest request) async {
    final originEpoch = _sessionEpoch?.current;
    final response = await _dio.post('/auth/register', data: request.toJson());
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(
      tokens,
      expectedEpoch: originEpoch,
      displayNameHint: request.name.trim(),
    );
    return tokens;
  }

  /// POST /auth/oauth/google
  Future<AuthTokens> loginWithGoogle(String idToken) async {
    final originEpoch = _sessionEpoch?.current;
    final response = await _dio.post(
      '/auth/oauth/google',
      data: {'idToken': idToken},
    );
    final data = response.data['data'];
    final tokens = AuthTokens.fromJson(data);
    final oauthUser = data is Map ? data['user'] : null;
    await _saveTokens(
      tokens,
      expectedEpoch: originEpoch,
      userIdHint: oauthUser is Map ? (oauthUser['id'] as String?) : null,
      displayNameHint: oauthUser is Map ? (oauthUser['name'] as String?) : null,
    );
    return tokens;
  }

  /// POST /auth/oauth/facebook
  Future<AuthTokens> loginWithFacebook(String accessToken) async {
    final originEpoch = _sessionEpoch?.current;
    final response = await _dio.post(
      '/auth/oauth/facebook',
      data: {'accessToken': accessToken},
    );
    final data = response.data['data'];
    final tokens = AuthTokens.fromJson(data);
    final oauthUser = data is Map ? data['user'] : null;
    await _saveTokens(
      tokens,
      expectedEpoch: originEpoch,
      userIdHint: oauthUser is Map ? (oauthUser['id'] as String?) : null,
      displayNameHint: oauthUser is Map ? (oauthUser['name'] as String?) : null,
    );
    return tokens;
  }

  /// POST /auth/forgot-password
  Future<ForgotPasswordResult> forgotPassword(String email) async {
    final response = await _dio.post(
      '/auth/forgot-password',
      data: {'email': email},
    );
    final raw = response.data;
    final data = raw is Map && raw['data'] is Map
        ? Map<String, dynamic>.from(raw['data'] as Map)
        : const <String, dynamic>{};
    return ForgotPasswordResult.fromJson(data);
  }

  /// GET /auth/reset-password/validate?token=...
  Future<ResetTokenValidationResult> validateResetToken(String token) async {
    final response = await _dio.get(
      '/auth/reset-password/validate',
      queryParameters: {'token': token},
    );
    final raw = response.data;
    final data = raw is Map && raw['data'] is Map
        ? Map<String, dynamic>.from(raw['data'] as Map)
        : const <String, dynamic>{};
    return ResetTokenValidationResult.fromJson(data);
  }

  /// POST /auth/reset-password
  Future<ResetPasswordResult> resetPassword({
    required String token,
    required String newPassword,
  }) async {
    final response = await _dio.post(
      '/auth/reset-password',
      data: {'token': token, 'newPassword': newPassword},
    );
    final raw = response.data;
    final data = raw is Map && raw['data'] is Map
        ? Map<String, dynamic>.from(raw['data'] as Map)
        : const <String, dynamic>{};
    return ResetPasswordResult.fromJson(data);
  }

  /// Remove stored tokens if the originating epoch is still active.
  Future<void> logout() async {
    final originEpoch = _sessionEpoch?.current;
    if (_isStaleEpoch(originEpoch)) return;
    _cachedUserId = null;
    _cachedDisplayName = null;
    final prefs = await SharedPreferences.getInstance();
    if (_isStaleEpoch(originEpoch)) return;
    await prefs.remove(_accessTokenKey);
    if (_isStaleEpoch(originEpoch)) return;
    await prefs.remove(_refreshTokenKey);
  }

  /// Check if a stored header-safe access token or refresh token exists.
  Future<bool> isAuthenticated() async {
    final prefs = await SharedPreferences.getInstance();
    final token = sanitizeStoredToken(prefs.getString(_accessTokenKey));
    final refresh = sanitizeStoredToken(prefs.getString(_refreshTokenKey));
    _cachedUserId = extractUserIdFromJwt(token);
    return token != null || refresh != null;
  }

  /// Restore session — legacy boolean entry point preserved for test doubles.
  Future<bool> restoreSession() async {
    return isAuthenticated();
  }

  /// Restores and verifies the persisted session on app cold-start / reopen:
  /// - Valid access token: verifies `/users/me` (`200 OK`) -> `authenticated`
  /// - Expired/missing access token + valid refresh token: single-flight
  ///   `POST /auth/refresh` + retry `/users/me` -> `authenticated`
  /// - Corrupted or revoked tokens (`400/401/403` or invalid bytes): clears
  ///   stored credentials -> `invalidOrRevoked`
  /// - Offline / transient outage (`connectionError`, `timeout`, `5xx`):
  ///   preserves stored credentials -> `offlineUnverified`
  Future<SessionRestoreResult> restoreSessionDetailed() async {
    final originEpoch = _sessionEpoch?.current;
    final prefs = await SharedPreferences.getInstance();
    if (_isStaleEpoch(originEpoch)) {
      return const SessionRestoreResult(
        status: SessionRestoreStatus.unauthenticated,
      );
    }

    final rawAccess = prefs.getString(_accessTokenKey);
    final rawRefresh = prefs.getString(_refreshTokenKey);
    final hasAnyAccess = rawAccess != null && rawAccess.isNotEmpty;
    final hasAnyRefresh = rawRefresh != null && rawRefresh.isNotEmpty;

    if (!hasAnyAccess && !hasAnyRefresh) {
      _cachedUserId = null;
      _cachedDisplayName = null;
      return const SessionRestoreResult(
        status: SessionRestoreStatus.unauthenticated,
      );
    }

    final cleanAccess = sanitizeStoredToken(rawAccess);
    final cleanRefresh = sanitizeStoredToken(rawRefresh);

    if (hasAnyAccess && cleanAccess == null && !_isStaleEpoch(originEpoch)) {
      await prefs.remove(_accessTokenKey);
    }
    if (hasAnyRefresh && cleanRefresh == null && !_isStaleEpoch(originEpoch)) {
      await prefs.remove(_refreshTokenKey);
    }

    if (cleanAccess == null && cleanRefresh == null) {
      _cachedUserId = null;
      _cachedDisplayName = null;
      return const SessionRestoreResult(
        status: SessionRestoreStatus.invalidOrRevoked,
        message:
            'Phiên đăng nhập không hợp lệ hoặc dữ liệu xác thực bị hỏng. Vui lòng đăng nhập lại.',
      );
    }

    try {
      final resp = await _dio.get<dynamic>('/users/me');
      if (_isStaleEpoch(originEpoch)) {
        return const SessionRestoreResult(
          status: SessionRestoreStatus.unauthenticated,
        );
      }

      final latestAccess = sanitizeStoredToken(prefs.getString(_accessTokenKey));
      String? resolvedId = extractUserIdFromJwt(latestAccess);
      String? resolvedName;
      final rawBody = resp.data;
      final data = rawBody is Map ? rawBody['data'] : null;
      if (data is Map) {
        final apiId = (data['id'] as String?)?.trim();
        if (apiId != null && apiId.isNotEmpty) {
          resolvedId = apiId;
        }
        final profile = data['profile'];
        if (profile is Map) {
          final dn = (profile['displayName'] as String?)?.trim();
          if (dn != null && dn.isNotEmpty) {
            resolvedName = dn;
          }
        }
      }
      _cachedUserId = resolvedId;
      _cachedDisplayName = resolvedName;
      return SessionRestoreResult(
        status: SessionRestoreStatus.authenticated,
        userId: resolvedId,
        displayName: resolvedName,
      );
    } on DioException catch (e) {
      if (_isStaleEpoch(originEpoch)) {
        return const SessionRestoreResult(
          status: SessionRestoreStatus.unauthenticated,
        );
      }
      final details = ApiErrorDetails.fromDioException(e);
      if (details.statusCode == 401 || details.statusCode == 403) {
        final preservedRefresh =
            sanitizeStoredToken(prefs.getString(_refreshTokenKey));
        if (details.statusCode == 401 && preservedRefresh != null) {
          // `/users/me` returned 401 (expired access token), and `_JwtAuthInterceptor`
          // preserved `refresh_token` because `/auth/refresh` failed transiently
          // (offline / timeout / 5xx). Keep session & tokens intact for retry!
          _cachedUserId = extractUserIdFromJwt(cleanAccess);
          return SessionRestoreResult(
            status: SessionRestoreStatus.offlineUnverified,
            userId: _cachedUserId,
            message:
                'Không thể làm mới phiên do mất kết nối hoặc máy chủ tạm gián đoạn. Vui lòng thử lại.',
          );
        }
        if (!_isStaleEpoch(originEpoch)) {
          await prefs.remove(_accessTokenKey);
          await prefs.remove(_refreshTokenKey);
        }
        _cachedUserId = null;
        _cachedDisplayName = null;
        return const SessionRestoreResult(
          status: SessionRestoreStatus.invalidOrRevoked,
          message: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
        );
      }
      if (details.isOfflineOrTransient) {
        _cachedUserId = extractUserIdFromJwt(cleanAccess);
        final msg = details.isNetworkError
            ? 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.'
            : 'Không thể kết nối tới máy chủ. Vui lòng thử lại sau.';
        return SessionRestoreResult(
          status: SessionRestoreStatus.offlineUnverified,
          userId: _cachedUserId,
          message: msg,
        );
      }
      if (cleanAccess != null) {
        _cachedUserId = extractUserIdFromJwt(cleanAccess);
        return SessionRestoreResult(
          status: SessionRestoreStatus.authenticated,
          userId: _cachedUserId,
        );
      }
      _cachedUserId = null;
      _cachedDisplayName = null;
      return const SessionRestoreResult(
        status: SessionRestoreStatus.invalidOrRevoked,
        message: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    } catch (_) {
      if (_isStaleEpoch(originEpoch)) {
        return const SessionRestoreResult(
          status: SessionRestoreStatus.unauthenticated,
        );
      }
      _cachedUserId = extractUserIdFromJwt(cleanAccess);
      if (cleanAccess != null) {
        return SessionRestoreResult(
          status: SessionRestoreStatus.offlineUnverified,
          userId: _cachedUserId,
          message: 'Không thể kiểm tra phiên đăng nhập lúc này. Vui lòng thử lại.',
        );
      }
      return const SessionRestoreResult(
        status: SessionRestoreStatus.invalidOrRevoked,
        message: 'Phiên đăng nhập không hợp lệ. Vui lòng đăng nhập lại.',
      );
    }
  }

  /// Read the stored access token (for API client interceptor).
  Future<String?> getAccessToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = sanitizeStoredToken(prefs.getString(_accessTokenKey));
    _cachedUserId = extractUserIdFromJwt(token) ?? _cachedUserId;
    return token;
  }

  Future<void> _saveTokens(
    AuthTokens tokens, {
    int? expectedEpoch,
    String? userIdHint,
    String? displayNameHint,
  }) async {
    if (_isStaleEpoch(expectedEpoch)) return;
    final cleanAccess = sanitizeStoredToken(tokens.accessToken);
    final cleanRefresh = sanitizeStoredToken(tokens.refreshToken);
    if (cleanAccess == null || cleanRefresh == null) return;

    final prefs = await SharedPreferences.getInstance();
    if (_isStaleEpoch(expectedEpoch)) return;
    await prefs.setString(_accessTokenKey, cleanAccess);
    if (_isStaleEpoch(expectedEpoch)) return;
    await prefs.setString(_refreshTokenKey, cleanRefresh);
    if (_isStaleEpoch(expectedEpoch)) return;

    final trimmedId = userIdHint?.trim();
    _cachedUserId = (trimmedId != null && trimmedId.isNotEmpty)
        ? trimmedId
        : extractUserIdFromJwt(cleanAccess);
    final trimmedName = displayNameHint?.trim();
    _cachedDisplayName =
        (trimmedName != null && trimmedName.isNotEmpty) ? trimmedName : null;
  }
}
