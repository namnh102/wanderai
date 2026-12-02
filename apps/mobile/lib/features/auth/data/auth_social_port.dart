import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

enum SocialAuthProvider { google, facebook }

sealed class SocialAuthResult {
  const SocialAuthResult();
}

class SocialAuthSuccess extends SocialAuthResult {
  final String token;
  final String? email;
  final String? displayName;

  const SocialAuthSuccess(
    this.token, {
    this.email,
    this.displayName,
  });
}

class SocialAuthCancelled extends SocialAuthResult {
  const SocialAuthCancelled();
}

class SocialAuthFailure extends SocialAuthResult {
  final String message;
  final String? errorCode;

  const SocialAuthFailure(this.message, {this.errorCode});
}

/// Mockable boundary around native Google Sign-In and Facebook Login SDKs.
abstract class AuthSocialPort {
  Future<SocialAuthResult> signInWithGoogle();
  Future<SocialAuthResult> signInWithFacebook();
  Future<void> signOutAll();
}

extension AuthSocialPortCapabilityX on AuthSocialPort {
  bool get isGoogleConfigured => this is SdkAuthSocialPort
      ? (this as SdkAuthSocialPort).isGoogleConfiguredForPlatform
      : true;

  bool get isFacebookConfigured => this is SdkAuthSocialPort
      ? (this as SdkAuthSocialPort).isFacebookConfiguredForPlatform
      : true;
}

class SdkAuthSocialPort implements AuthSocialPort {
  static const String _envGoogleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );
  static const String _envFacebookAppId = String.fromEnvironment(
    'FACEBOOK_APP_ID',
    defaultValue: '',
  );
  static const String _placeholderFacebookAppId = '0000000000000000';

  final String _googleServerClientId;
  final String _facebookAppId;
  final TargetPlatform? _platformOverride;

  Future<void>? _googleInitFuture;

  SdkAuthSocialPort({
    String? googleServerClientId,
    String? facebookAppId,
    TargetPlatform? platformOverride,
  })  : _googleServerClientId =
            (googleServerClientId ?? _envGoogleServerClientId).trim(),
        _facebookAppId = (facebookAppId ?? _envFacebookAppId).trim(),
        _platformOverride = platformOverride;

  TargetPlatform get _platform => _platformOverride ?? defaultTargetPlatform;

  bool get isGoogleConfiguredForPlatform {
    if (_platform == TargetPlatform.android) {
      return _googleServerClientId.isNotEmpty;
    }
    return true;
  }

  bool get isFacebookConfiguredForPlatform {
    if (_platform == TargetPlatform.android ||
        _platform == TargetPlatform.iOS) {
      return _facebookAppId.isNotEmpty &&
          _facebookAppId != _placeholderFacebookAppId;
    }
    return _facebookAppId.isNotEmpty;
  }

  static String mapGoogleSdkError(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return 'Đăng nhập Google thất bại. Vui lòng thử lại.';
    }
    final low = text.toLowerCase();
    if (low.contains('serverclientid') ||
        low.contains('10:') ||
        low.contains('12500') ||
        low.contains('developer error') ||
        low.contains('configuration')) {
      return 'Đăng nhập Google chưa được cấu hình cho bản dựng này. Vui lòng dùng Email và mật khẩu.';
    }
    if (low.contains('network') || low.contains('7:')) {
      return 'Không có kết nối mạng tới Google. Vui lòng kiểm tra kết nối và thử lại.';
    }
    final hasVietnamese = RegExp(r'[àáảãạăắằẳẵặâấầẩẫậèéẻẽẹêếềểễệìíỉĩịòóỏõọôốồổỗộơớờởỡợùúủũụưứừửữựỳýỷỹỵđ]', caseSensitive: false).hasMatch(text);
    return hasVietnamese ? text : 'Đăng nhập Google thất bại. Vui lòng thử lại.';
  }

  static String mapFacebookSdkError(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) {
      return 'Đăng nhập Facebook thất bại. Vui lòng thử lại.';
    }
    final low = text.toLowerCase();
    if (low.contains('invalid app id') ||
        low.contains('0000000000000000') ||
        low.contains('client token') ||
        low.contains('key hash') ||
        low.contains('configuration')) {
      return 'Đăng nhập Facebook chưa được cấu hình cho bản dựng này. Vui lòng dùng Email và mật khẩu.';
    }
    if (low.contains('network') || low.contains('connection')) {
      return 'Không có kết nối mạng tới Facebook. Vui lòng kiểm tra kết nối và thử lại.';
    }
    final hasVietnamese = RegExp(r'[àáảãạăắằẳẵặâấầẩẫậèéẻẽẹêếềểễệìíỉĩịòóỏõọôốồổỗộơớờởỡợùúủũụưứừửữựỳýỷỹỵđ]', caseSensitive: false).hasMatch(text);
    return hasVietnamese
        ? text
        : 'Đăng nhập Facebook thất bại. Vui lòng thử lại.';
  }

  Future<void> _ensureGoogleInitialized() {
    return _googleInitFuture ??= GoogleSignIn.instance.initialize(
      serverClientId:
          _googleServerClientId.isEmpty ? null : _googleServerClientId,
    );
  }

  @override
  Future<SocialAuthResult> signInWithGoogle() async {
    if (!isGoogleConfiguredForPlatform) {
      return const SocialAuthFailure(
        'Đăng nhập Google chưa được cấu hình trên môi trường này. Vui lòng dùng Email và mật khẩu.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    }

    try {
      await _ensureGoogleInitialized();
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        return const SocialAuthFailure(
          'Thiết bị hiện tại chưa hỗ trợ đăng nhập Google.',
          errorCode: 'OAUTH_PROVIDER_ERROR',
        );
      }
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken?.trim();
      if (idToken == null || idToken.isEmpty) {
        return const SocialAuthFailure(
          'Không nhận được mã xác thực từ Google. Vui lòng kiểm tra cấu hình Google OAuth.',
          errorCode: 'OAUTH_TOKEN_INVALID',
        );
      }
      return SocialAuthSuccess(
        idToken,
        email: account.email,
        displayName: account.displayName,
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return const SocialAuthCancelled();
      }
      return SocialAuthFailure(
        mapGoogleSdkError(e.description),
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    } on MissingPluginException {
      return const SocialAuthFailure(
        'Đăng nhập Google chưa sẵn sàng trên nền tảng này.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    } on PlatformException catch (e) {
      if (e.code.toLowerCase().contains('cancel')) {
        return const SocialAuthCancelled();
      }
      return SocialAuthFailure(
        mapGoogleSdkError(e.message),
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    } catch (_) {
      return const SocialAuthFailure(
        'Không thể kết nối tới Google. Vui lòng thử lại.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    }
  }

  @override
  Future<SocialAuthResult> signInWithFacebook() async {
    if (!isFacebookConfiguredForPlatform) {
      return const SocialAuthFailure(
        'Đăng nhập Facebook chưa được cấu hình trên môi trường này. Vui lòng dùng Email và mật khẩu.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    }

    try {
      final result = await FacebookAuth.instance.login(
        permissions: const ['email', 'public_profile'],
      );
      switch (result.status) {
        case LoginStatus.success:
          final token = result.accessToken?.tokenString.trim();
          if (token == null || token.isEmpty) {
            return const SocialAuthFailure(
              'Không nhận được mã truy cập từ Facebook.',
              errorCode: 'OAUTH_TOKEN_INVALID',
            );
          }
          return SocialAuthSuccess(token);
        case LoginStatus.cancelled:
          return const SocialAuthCancelled();
        case LoginStatus.operationInProgress:
          return const SocialAuthFailure(
            'Phiên đăng nhập Facebook đang được xử lý.',
            errorCode: 'OAUTH_PROVIDER_ERROR',
          );
        case LoginStatus.failed:
          return SocialAuthFailure(
            mapFacebookSdkError(result.message),
            errorCode: 'OAUTH_PROVIDER_ERROR',
          );
      }
    } on MissingPluginException {
      return const SocialAuthFailure(
        'Đăng nhập Facebook chưa sẵn sàng trên nền tảng này.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    } on PlatformException catch (e) {
      if (e.code.toLowerCase().contains('cancel')) {
        return const SocialAuthCancelled();
      }
      return SocialAuthFailure(
        mapFacebookSdkError(e.message),
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    } catch (_) {
      return const SocialAuthFailure(
        'Không thể kết nối tới Facebook. Vui lòng thử lại.',
        errorCode: 'OAUTH_PROVIDER_ERROR',
      );
    }
  }

  @override
  Future<void> signOutAll() async {
    if (_googleInitFuture != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }
    if (isFacebookConfiguredForPlatform) {
      try {
        await FacebookAuth.instance.logOut();
      } catch (_) {}
    }
  }
}

final authSocialPortProvider = Provider<AuthSocialPort>((ref) {
  return SdkAuthSocialPort();
});
