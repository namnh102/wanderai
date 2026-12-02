import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_state_banner.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../data/auth_social_port.dart';
import '../providers/auth_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final String? redirectPath;

  const LoginScreen({super.key, this.redirectPath});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _emailFocusNode = FocusNode();
  final _passFocusNode = FocusNode();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;
  SocialAuthProvider? _socialLoading;
  String? _inlineError;
  String? _passwordFieldHintError;
  AppStateBannerTone _inlineTone = AppStateBannerTone.error;
  int _attemptSeq = 0;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _emailFocusNode.dispose();
    _passFocusNode.dispose();
    super.dispose();
  }

  bool get _isBusy => _loading || _socialLoading != null;

  bool _isNetworkMessage(String? msg) {
    if (msg == null) return false;
    return msg.contains('kết nối mạng') ||
        msg.contains('kết nối máy chủ') ||
        msg.contains('gián đoạn');
  }

  bool _isWrongCredentialMessage(String? msg) {
    if (msg == null) return false;
    return msg.contains('không đúng') || msg.contains('mật khẩu');
  }

  void _abortInflightAuth() {
    _attemptSeq++;
    ref.read(authProvider.notifier).cancelPendingAuth();
    setState(() {
      _loading = false;
      _socialLoading = null;
      _inlineError = null;
      _passwordFieldHintError = null;
    });
  }

  Future<void> _login() async {
    if (_isBusy) return;
    setState(() => _passwordFieldHintError = null);
    if (!_formKey.currentState!.validate()) return;
    final attemptId = ++_attemptSeq;
    setState(() {
      _loading = true;
      _inlineError = null;
    });

    if (widget.redirectPath != null) {
      ref.read(postLoginRedirectProvider.notifier).state = widget.redirectPath;
    }

    final ok = await ref.read(authProvider.notifier).login(
          _emailCtrl.text.trim(),
          _passCtrl.text,
        );

    if (!mounted || attemptId != _attemptSeq) return;
    setState(() {
      _loading = false;
      if (!ok) {
        final errorMsg =
            ref.read(authProvider).errorMessage ?? 'Đăng nhập thất bại.';
        _inlineError = errorMsg;
        _inlineTone = errorMsg.contains('kết nối mạng') ||
                errorMsg.contains('kết nối máy chủ')
            ? AppStateBannerTone.warning
            : AppStateBannerTone.error;
        if (_isWrongCredentialMessage(errorMsg)) {
          _passwordFieldHintError =
              'Kiểm tra lại mật khẩu hoặc bấm “Quên mật khẩu?” bên dưới.';
          _passFocusNode.requestFocus();
        }
      }
    });
  }

  Future<void> _socialLogin(SocialAuthProvider provider) async {
    if (_isBusy) return;
    final attemptId = ++_attemptSeq;
    setState(() {
      _socialLoading = provider;
      _inlineError = null;
      _passwordFieldHintError = null;
    });

    if (widget.redirectPath != null) {
      ref.read(postLoginRedirectProvider.notifier).state = widget.redirectPath;
    }

    final result = provider == SocialAuthProvider.google
        ? await ref.read(authProvider.notifier).signInWithGoogle()
        : await ref.read(authProvider.notifier).signInWithFacebook();

    if (!mounted || attemptId != _attemptSeq) return;
    setState(() {
      _socialLoading = null;
      if (result.isError) {
        _inlineError = result.message ?? 'Đăng nhập thất bại.';
        _inlineTone = result.isNetworkError
            ? AppStateBannerTone.warning
            : AppStateBannerTone.error;
      }
      // On AuthActionOutcome.cancelled, stay clean with no error banner.
    });
  }

  void _cancelLogin(String redirectPath) {
    _attemptSeq++;
    ref.read(authProvider.notifier).cancelPendingAuth();
    ref.read(authProvider.notifier).clearError();
    ref.read(postLoginRedirectProvider.notifier).state = null;
    ref.read(guestBrowseModeProvider.notifier).state = true;
    context.go(redirectPath);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveRedirect =
        widget.redirectPath ?? ref.watch(postLoginRedirectProvider);
    final authError = ref.watch(authProvider.select((s) => s.errorMessage));
    final displayedError = _isBusy ? null : (_inlineError ?? authError);
    final isNetworkBanner = _isNetworkMessage(displayedError);
    final effectiveBannerTone = _inlineError != null
        ? _inlineTone
        : (isNetworkBanner
            ? AppStateBannerTone.warning
            : AppStateBannerTone.error);

    final socialPort = ref.watch(authSocialPortProvider);
    final googleConfigured = socialPort.isGoogleConfigured;
    final facebookConfigured = socialPort.isFacebookConfigured;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final isKeyboardOpen = keyboardInset > 60;

    String? socialCapabilityNote;
    if (!googleConfigured && !facebookConfigured) {
      socialCapabilityNote =
          'Bản cài đặt hiện tại chưa cấu hình Google/Facebook — vui lòng đăng nhập bằng Email và mật khẩu.';
    } else if (!googleConfigured) {
      socialCapabilityNote =
          'Đăng nhập Google chưa cấu hình trên bản cài đặt này.';
    } else if (!facebookConfigured) {
      socialCapabilityNote =
          'Đăng nhập Facebook chưa cấu hình trên bản cài đặt này.';
    }

    return Scaffold(
      backgroundColor: AppColors.warmBackground,
      body: SafeArea(
        child: ResponsiveWrapper(
          maxWidth: 520,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactHeader =
                  isKeyboardOpen || constraints.maxHeight < 640;
              return SingleChildScrollView(
                key: const Key('login_scroll_view'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  isKeyboardOpen ? AppSpacing.md : AppSpacing.lg,
                  isKeyboardOpen ? AppSpacing.xs : (compactHeader ? AppSpacing.md : AppSpacing.lg),
                  isKeyboardOpen ? AppSpacing.md : AppSpacing.lg,
                  isKeyboardOpen ? AppSpacing.sm : AppSpacing.lg,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: isKeyboardOpen
                        ? 0
                        : (constraints.maxHeight - AppSpacing.lg * 2)
                            .clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!compactHeader) ...[
                            Center(
                              child: Container(
                                width: 56,
                                height: 56,
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.primary,
                                      AppColors.primaryDeep,
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius:
                                      BorderRadius.all(Radius.circular(16)),
                                ),
                                child: const Icon(
                                  Icons.explore_rounded,
                                  size: 30,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                          Text(
                            'GoMate',
                            textAlign: TextAlign.center,
                            style: AppTypography.h1.copyWith(
                              fontSize: compactHeader ? 19 : 26,
                              fontWeight: FontWeight.w800,
                              color: cs.primary,
                            ),
                          ),
                          if (!compactHeader) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Khám phá Việt Nam cùng AI',
                              textAlign: TextAlign.center,
                              style: AppTypography.bodyM.copyWith(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                          if (effectiveRedirect != null &&
                              effectiveRedirect.startsWith('/places/')) ...[
                            const SizedBox(height: AppSpacing.md),
                            const AppStateBanner(
                              key: Key('login_redirect_notice'),
                              icon: Icons.bookmark_added_outlined,
                              tone: AppStateBannerTone.info,
                              message:
                                  'Đăng nhập để lưu địa điểm và quay lại ngay nơi bạn đang xem.',
                            ),
                          ],
                          if (displayedError != null &&
                              displayedError.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.md),
                            AppStateBanner(
                              key: const Key('login_error_banner'),
                              message: displayedError,
                              tone: effectiveBannerTone,
                              actionLabel: isNetworkBanner ? 'Thử lại' : null,
                              onAction: isNetworkBanner ? _login : null,
                            ),
                          ],
                          SizedBox(
                            height:
                                compactHeader ? AppSpacing.sm : AppSpacing.lg,
                          ),
                          AppTextField(
                            key: const Key('login_email_input'),
                            controller: _emailCtrl,
                            focusNode: _emailFocusNode,
                            enabled: !_isBusy,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            labelText: 'Email',
                            hintText: 'ban@vidu.vn',
                            prefixIcon: const Icon(Icons.email_outlined),
                            onChanged: (_) {
                              ref.read(authProvider.notifier).clearError();
                              if (_inlineError != null ||
                                  _passwordFieldHintError != null) {
                                setState(() {
                                  _inlineError = null;
                                  _passwordFieldHintError = null;
                                });
                              }
                            },
                            onSubmitted: (_) => _passFocusNode.requestFocus(),
                            validator: (v) =>
                                (v == null || !v.trim().contains('@'))
                                    ? 'Email không hợp lệ'
                                    : null,
                          ),
                          SizedBox(
                            height:
                                isKeyboardOpen ? AppSpacing.sm : AppSpacing.md,
                          ),
                          AppTextField(
                            key: const Key('login_password_input'),
                            controller: _passCtrl,
                            focusNode: _passFocusNode,
                            enabled: !_isBusy,
                            obscureText: true,
                            showPasswordToggle: true,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            labelText: 'Mật khẩu',
                            errorText: _passwordFieldHintError,
                            prefixIcon: const Icon(Icons.lock_outlined),
                            onChanged: (_) {
                              ref.read(authProvider.notifier).clearError();
                              if (_inlineError != null ||
                                  _passwordFieldHintError != null) {
                                setState(() {
                                  _inlineError = null;
                                  _passwordFieldHintError = null;
                                });
                              }
                            },
                            onSubmitted: (_) => _isBusy ? null : _login(),
                            validator: (v) => (v == null || v.length < 6)
                                ? 'Mật khẩu ít nhất 6 ký tự'
                                : null,
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              key: const Key('login_forgot_password_button'),
                              onPressed: _isBusy
                                  ? null
                                  : () {
                                      ref
                                          .read(authProvider.notifier)
                                          .clearError();
                                      setState(() {
                                        _inlineError = null;
                                        _passwordFieldHintError = null;
                                      });
                                      context.push('/forgot-password');
                                    },
                              child: const Text('Quên mật khẩu?'),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          AppButton(
                            key: const Key('login_submit_button'),
                            text: _loading ? 'Đang đăng nhập...' : 'Đăng nhập',
                            isLoading: _loading,
                            isCompact: isKeyboardOpen,
                            onPressed: _isBusy ? null : _login,
                          ),
                          if (_isBusy) ...[
                            const SizedBox(height: AppSpacing.xs),
                            Center(
                              child: TextButton.icon(
                                key: const Key('login_abort_inflight_button'),
                                onPressed: _abortInflightAuth,
                                icon: const Icon(Icons.close_rounded, size: 18),
                                label: const Text(
                                  'Hủy đăng nhập · Đổi tài khoản',
                                ),
                              ),
                            ),
                          ],
                          SizedBox(
                            height: isKeyboardOpen
                                ? AppSpacing.xs
                                : AppSpacing.md,
                          ),
                          const Row(
                            children: [
                              Expanded(child: Divider()),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                ),
                                child: Text(
                                  'Hoặc tiếp tục với',
                                  style: AppTypography.caption,
                                ),
                              ),
                              Expanded(child: Divider()),
                            ],
                          ),
                          SizedBox(
                            height: isKeyboardOpen
                                ? AppSpacing.xs
                                : AppSpacing.mdSmall,
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: AppButton(
                                  key: const Key('login_google_button'),
                                  text: googleConfigured
                                      ? 'Google'
                                      : 'Google (Chưa bật)',
                                  icon: Icons.g_mobiledata_rounded,
                                  variant: googleConfigured
                                      ? AppButtonVariant.secondary
                                      : AppButtonVariant.tonal,
                                  isCompact: isKeyboardOpen,
                                  isLoading: _socialLoading ==
                                      SocialAuthProvider.google,
                                  onPressed: _isBusy
                                      ? null
                                      : () => _socialLogin(
                                            SocialAuthProvider.google,
                                          ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: AppButton(
                                  key: const Key('login_facebook_button'),
                                  text: facebookConfigured
                                      ? 'Facebook'
                                      : 'Facebook (Chưa bật)',
                                  icon: Icons.facebook_rounded,
                                  variant: facebookConfigured
                                      ? AppButtonVariant.secondary
                                      : AppButtonVariant.tonal,
                                  isCompact: isKeyboardOpen,
                                  isLoading: _socialLoading ==
                                      SocialAuthProvider.facebook,
                                  onPressed: _isBusy
                                      ? null
                                      : () => _socialLogin(
                                            SocialAuthProvider.facebook,
                                          ),
                                ),
                              ),
                            ],
                          ),
                          if (socialCapabilityNote != null) ...[
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              socialCapabilityNote,
                              key: const Key('login_social_config_notice'),
                              textAlign: TextAlign.center,
                              style: AppTypography.caption,
                            ),
                          ],
                          const SizedBox(height: AppSpacing.mdSmall),
                          Center(
                            child: TextButton(
                              key: const Key('login_go_register_button'),
                              onPressed: _isBusy
                                  ? null
                                  : () {
                                      ref
                                          .read(authProvider.notifier)
                                          .clearError();
                                      final target = effectiveRedirect != null
                                          ? '/register?redirect=${Uri.encodeComponent(effectiveRedirect)}'
                                          : '/register';
                                      context.go(target);
                                    },
                              child: const Text('Chưa có tài khoản? Đăng ký'),
                            ),
                          ),
                          if (effectiveRedirect != null)
                            Center(
                              child: TextButton.icon(
                                key: const Key('login_cancel_button'),
                                onPressed: _isBusy
                                    ? null
                                    : () => _cancelLogin(effectiveRedirect),
                                icon: const Icon(
                                  Icons.arrow_back_rounded,
                                  size: 18,
                                ),
                                label: const Text('Hủy đăng nhập · Quay lại'),
                              ),
                            ),
                          Center(
                            child: TextButton.icon(
                              key: const Key('login_guest_explore_button'),
                              onPressed: _isBusy
                                  ? null
                                  : () {
                                      ref
                                          .read(authProvider.notifier)
                                          .clearError();
                                      ref
                                          .read(
                                            postLoginRedirectProvider.notifier,
                                          )
                                          .state = null;
                                      ref
                                          .read(
                                            guestBrowseModeProvider.notifier,
                                          )
                                          .state = true;
                                      context.go('/');
                                    },
                              icon: const Icon(
                                Icons.explore_outlined,
                                size: 18,
                              ),
                              label: const Text('Khám phá trước khi đăng nhập'),
                            ),
                          ),
                          Center(
                            child: TextButton.icon(
                              key: const Key('login_emergency_safety_button'),
                              onPressed: _isBusy
                                  ? null
                                  : () {
                                      ref
                                          .read(authProvider.notifier)
                                          .clearError();
                                      ref
                                          .read(
                                            postLoginRedirectProvider.notifier,
                                          )
                                          .state = null;
                                      ref
                                          .read(
                                            guestBrowseModeProvider.notifier,
                                          )
                                          .state = true;
                                      context.go('/safety');
                                    },
                              icon: const Icon(Icons.shield_outlined, size: 18),
                              label: const Text(
                                'An toàn & Số khẩn cấp (Ngoại tuyến)',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
