import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/result.dart';
import '../../../core/router/routes.dart';
import '../../../data/providers.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../settings/providers/preferences_providers.dart';
import '../utils/auth_messages.dart';
import '../widgets/auth_text_field.dart';
import '../widgets/auth_validators.dart';
import '../widgets/google_sign_in_button.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.reason, this.from});

  final String? reason;

  /// Optional return path. When the screen is reached from a paywall sheet
  /// (e.g. tapping the Settings tab while signed-out), the caller passes the
  /// originating route here so a successful login lands the user back where
  /// they were instead of the legacy default of `/history`.
  final String? from;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  bool _googleLoading = false;
  bool _otpLoading = false;

  bool get _busy => _loading || _googleLoading || _otpLoading;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _loading = true);
    final repo = ref.read(authRepositoryProvider);
    final res = await repo.signInWithPassword(
      email: _email.text.trim(),
      password: _password.text,
    );
    if (!mounted) return;
    setState(() => _loading = false);
    switch (res) {
      case Success():
        context.go(widget.from ?? Routes.history);
      case ResultFailure(:final failure):
        _showError(friendlyAuthMessage(failure, AppL10n.of(context)));
    }
  }

  Future<void> _googleSignIn() async {
    if (_busy) return;
    setState(() => _googleLoading = true);
    final repo = ref.read(authRepositoryProvider);
    final res = await repo.signInWithGoogle();
    if (!mounted) return;
    setState(() => _googleLoading = false);
    switch (res) {
      case Success():
        context.go(widget.from ?? Routes.history);
      case ResultFailure(:final failure):
        _showError(friendlyAuthMessage(failure, AppL10n.of(context)));
    }
  }

  Future<void> _sendEmailOtp() async {
    if (_busy) return;
    final emailError = validateEmail(_email.text, AppL10n.of(context));
    if (emailError != null) {
      _showError(emailError);
      return;
    }

    setState(() => _otpLoading = true);
    final repo = ref.read(authRepositoryProvider);
    final email = _email.text.trim();
    final languageCode = ref.read(localePrefProvider).languageCode;
    final res = await repo.sendEmailOtp(
      email: email,
      languageCode: languageCode,
    );
    if (!mounted) return;
    setState(() => _otpLoading = false);

    switch (res) {
      case Success():
        context.go(
          Uri(
            path: Routes.verifyOtp,
            queryParameters: {
              'email': email,
              if (widget.from != null && widget.from!.isNotEmpty)
                'from': widget.from!,
            },
          ).toString(),
        );
      case ResultFailure(:final failure):
        _showError(friendlyAuthMessage(failure, AppL10n.of(context)));
    }
  }

  void _showError(String message) {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: scheme.errorContainer,
          content: Row(
            children: [
              Icon(
                Icons.error_outline,
                color: scheme.onErrorContainer,
                size: 20.r,
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontSize: 13.sp,
                  ),
                ),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final showSaveBanner = widget.reason == 'save_history';
    final showResetExpiredBanner = widget.reason == 'reset_expired';

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: AutofillGroup(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 16.h),
              children: [
                if (showSaveBanner) ...[
                  Container(
                    padding: EdgeInsets.all(14.w),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFA726).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12.r),
                      border: Border.all(
                        color: const Color(0xFFFFA726).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.bookmark_outline,
                          color: Color(0xFFFFA726),
                        ),
                        SizedBox(width: 12.w),
                        Expanded(
                          child: Text(
                            l10n.loginSaveBanner,
                            style: TextStyle(
                              fontSize: 13.sp,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 24.h),
                ],
                if (showResetExpiredBanner) ...[
                  Container(
                    padding: EdgeInsets.all(14.w),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12.r),
                      border: Border.all(
                        color: scheme.error.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: scheme.error,
                          size: 20.r,
                        ),
                        SizedBox(width: 12.w),
                        Expanded(
                          child: Text(
                            l10n.loginResetExpiredBanner,
                            style: TextStyle(
                              fontSize: 13.sp,
                              fontWeight: FontWeight.w600,
                              color: scheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 24.h),
                ],
                SizedBox(height: 16.h),
                Text(
                  l10n.loginWelcomeBack,
                  style: TextStyle(
                    fontSize: 26.sp,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                SizedBox(height: 8.h),
                Text(
                  l10n.loginSubtitle,
                  style: TextStyle(
                    fontSize: 14.sp,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                SizedBox(height: 32.h),
                AuthTextField(
                  controller: _email,
                  label: l10n.authFieldEmail,
                  icon: Icons.email_outlined,
                  hint: l10n.loginEmailHint,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  validator: (v) => validateEmail(v, l10n),
                  autofillHints: const [
                    AutofillHints.username,
                    AutofillHints.email,
                  ],
                ),
                SizedBox(height: 16.h),
                AuthTextField(
                  controller: _password,
                  label: l10n.authFieldPassword,
                  icon: Icons.lock_outline,
                  obscure: true,
                  textInputAction: TextInputAction.done,
                  validator: (v) => validatePassword(v, l10n),
                  onSubmitted: (_) => _submit(),
                  autofillHints: const [AutofillHints.password],
                ),
                SizedBox(height: 24.h),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _loading
                      ? SizedBox(
                          height: 20.r,
                          width: 20.r,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            valueColor: AlwaysStoppedAnimation(
                              scheme.onPrimary,
                            ),
                          ),
                        )
                      : Text(
                          l10n.loginButton,
                          style: TextStyle(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
                SizedBox(height: 12.h),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _sendEmailOtp,
                  icon: _otpLoading
                      ? SizedBox(
                          height: 18.r,
                          width: 18.r,
                          child: const CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.mark_email_unread_outlined),
                  label: Text(
                    _otpLoading ? l10n.loginOtpSending : l10n.loginOtpButton,
                    style: TextStyle(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SizedBox(height: 20.h),
                Row(
                  children: [
                    Expanded(child: Divider(color: scheme.outlineVariant)),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12.w),
                      child: Text(
                        l10n.loginOr,
                        style: TextStyle(
                          fontSize: 12.sp,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: scheme.outlineVariant)),
                  ],
                ),
                SizedBox(height: 20.h),
                GoogleSignInButton(
                  enabled: !_busy,
                  loading: _googleLoading,
                  onPressed: _googleSignIn,
                ),
                SizedBox(height: 24.h),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      l10n.loginNoAccount,
                      style: TextStyle(
                        fontSize: 13.sp,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    GestureDetector(
                      onTap: _busy
                          ? null
                          : () => context.pushReplacement(Routes.register),
                      child: Text(
                        l10n.loginRegisterLink,
                        style: TextStyle(
                          fontSize: 13.sp,
                          fontWeight: FontWeight.w700,
                          color: scheme.primary,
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
    );
  }
}
