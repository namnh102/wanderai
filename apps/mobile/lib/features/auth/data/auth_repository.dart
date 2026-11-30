import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'auth_models.dart';

/// Authentication repository — single abstraction for all auth operations.
///
/// Screens/providers call this, NOT Dio directly.
/// Handles token persistence via SharedPreferences.
class AuthRepository {
  final Dio _dio;
  String? _cachedUserId;

  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';

  AuthRepository(this._dio);

  /// Synchronously exposes the authenticated user ID decoded from the active JWT `sub` claim.
  String? get currentUserId => _cachedUserId;

  /// Extracts the canonical `sub` user ID from a JWT access token without network calls.
  static String? extractUserIdFromJwt(String? token) {
    if (token == null || token.trim().isEmpty) return null;
    final parts = token.trim().split('.');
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
    final response = await _dio.post('/auth/login', data: request.toJson());
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(tokens);
    return tokens;
  }

  /// POST /auth/register
  Future<AuthTokens> register(RegisterRequest request) async {
    final response = await _dio.post('/auth/register', data: request.toJson());
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(tokens);
    return tokens;
  }

  /// POST /auth/oauth/google
  Future<AuthTokens> loginWithGoogle(String idToken) async {
    final response = await _dio.post(
      '/auth/oauth/google',
      data: {'idToken': idToken},
    );
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(tokens);
    return tokens;
  }

  /// POST /auth/oauth/facebook
  Future<AuthTokens> loginWithFacebook(String accessToken) async {
    final response = await _dio.post(
      '/auth/oauth/facebook',
      data: {'accessToken': accessToken},
    );
    final tokens = AuthTokens.fromJson(response.data['data']);
    await _saveTokens(tokens);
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

  /// Remove stored tokens.
  Future<void> logout() async {
    _cachedUserId = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accessTokenKey);
    await prefs.remove(_refreshTokenKey);
  }

  /// Check if a stored access token exists.
  Future<bool> isAuthenticated() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_accessTokenKey);
    _cachedUserId = extractUserIdFromJwt(token);
    return token != null && token.isNotEmpty;
  }

  /// Restore session — returns true if a stored token exists.
  Future<bool> restoreSession() async {
    return isAuthenticated();
  }

  /// Read the stored access token (for API client interceptor).
  Future<String?> getAccessToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_accessTokenKey);
    _cachedUserId = extractUserIdFromJwt(token) ?? _cachedUserId;
    return token;
  }

  Future<void> _saveTokens(AuthTokens tokens) async {
    _cachedUserId = extractUserIdFromJwt(tokens.accessToken);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accessTokenKey, tokens.accessToken);
    await prefs.setString(_refreshTokenKey, tokens.refreshToken);
  }
}
