import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';

import '../../../core/billing/plus_feature_limits.dart';
import '../../../core/error/result.dart';
import '../../../core/format/app_format.dart';
import '../../../core/router/routes.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/auth_snapshot.dart';
import '../../../domain/entities/user_profile.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../../core/ads/ad_config.dart';
import '../../../core/ads/ad_service.dart';
import '../../ads/widgets/banner_ad_widget.dart';
import '../../auth/providers/auth_providers.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../providers/ad_privacy_options_provider.dart';
import '../../shared/widgets/failure_view.dart';
import '../../shared/widgets/plus_info_icon.dart';
import '../providers/profile_notifier.dart';
import '../providers/settings_actions.dart';
import '../widgets/billing_section.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/currency_picker_sheet.dart';
import '../widgets/edit_name_sheet.dart';
import '../widgets/language_picker_sheet.dart';
import '../widgets/theme_picker_sheet.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  // Guard supaya `ensureSignedIn` hanya dipicu sekali per mount, walaupun
  // build dijalankan ulang oleh perubahan state lain.
  bool _ensuringSession = false;
  // Non-null ketika lazy anon sign-in gagal → tampilkan error+retry, bukan
  // spinner permanen.
  Object? _sessionError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final authSnap = switch (ref.watch(authStateProvider)) {
      AsyncData<AuthSnapshot>(:final value) => value,
      _ => null,
    };

    // Belum ada session sama sekali (cold start sebelum lazy anon dijalankan).
    // Settings adalah surface read-only ringan (bahasa, tema, mata uang) yang
    // historis selalu bisa diakses — kita pakai jalur lazy anon yang sama
    // dengan scan/save bill supaya UX tidak berubah dari versi sebelumnya:
    // langsung tampilkan settings dengan profil anon ketimbang memaksa user
    // melalui paywall login.
    if (authSnap?.userId == null) {
      // Lazy anon sign-in gagal sebelumnya → jangan biarkan spinner selamanya;
      // tawarkan retry.
      if (_sessionError != null) {
        return Scaffold(
          appBar: AppBar(title: Text(l10n.settingsTitle)),
          body: FailureView.message(
            message: l10n.errorGeneric,
            onRetry: () => setState(() {
              _sessionError = null;
              _ensuringSession = false;
            }),
          ),
        );
      }
      if (!_ensuringSession) {
        _ensuringSession = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          final res = await ref.read(authRepositoryProvider).ensureSignedIn();
          if (!mounted) return;
          // Sukses → authStateProvider emit userId → widget rebuild & lanjut ke
          // body profil. Gagal → tampilkan error+retry, bukan spinner abadi.
          if (res is ResultFailure<String>) {
            setState(() => _sessionError = res.failure);
          }
        });
      }
      return Scaffold(
        appBar: AppBar(title: Text(l10n.settingsTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final profileAsync = ref.watch(profileProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: profileAsync.when(
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => FailureView.message(
          message: l10n.errorGeneric,
          onRetry: () => ref.invalidate(profileProvider),
        ),
        data: (profile) => _SettingsBody(profile: profile),
      ),
    );
  }
}

class _SettingsBody extends ConsumerStatefulWidget {
  const _SettingsBody({required this.profile});

  final UserProfile profile;

  @override
  ConsumerState<_SettingsBody> createState() => _SettingsBodyState();
}

class _SettingsBodyState extends ConsumerState<_SettingsBody> {
  bool _resettingPassword = false;

  UserProfile get profile => widget.profile;

  static String _entitlementExpiryLabel(
    AppL10n l10n,
    String? source,
    String date,
  ) {
    return switch (source) {
      'google_play_subscription' => l10n.creditPlusExpiresAt(date),
      'trial_plus' => l10n.creditTrialExpiresAt(date),
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final theme = Theme.of(context);
    final isAnon = profile.isAnonymous;
    final creditStatus = switch (ref.watch(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value,
      _ => null,
    };

    return ListView(
      padding: EdgeInsets.symmetric(vertical: 8.h),
      children: [
        _SectionHeader(l10n.accountSection),
        ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(
            isAnon
                ? l10n.anonDisplayName
                : (profile.displayName?.trim().isNotEmpty == true
                      ? profile.displayName!
                      : l10n.displayNameFallback),
          ),
          subtitle: Text(isAnon ? l10n.guestAccount : (profile.email ?? '—')),
        ),
        ListTile(
          leading: const Icon(Icons.document_scanner_outlined),
          title: Text(l10n.creditScanTitle),
          subtitle: creditStatus == null
              ? Text(l10n.creditStatusLoading)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.creditStatusRemaining(
                        creditStatus.balance,
                        creditStatus.monthlyAllowance,
                        creditStatus.planCode,
                      ),
                    ),
                    // Monthly grants expire at current_period_end (1st of
                    // next month; trial Plus: earlier of that or trial end).
                    // Anonymous one-time grants have no cycle → null → hidden.
                    if (creditStatus.currentPeriodEnd != null) ...[
                      SizedBox(height: 2.h),
                      Text(
                        l10n.creditStatusResetDate(
                          AppFormat.longDate(
                            AppFormat.intlLocaleOf(
                              Localizations.localeOf(context),
                            ),
                          ).format(creditStatus.currentPeriodEnd!.toLocal()),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (creditStatus.entitlementExpiresAt != null) ...[
                      SizedBox(height: 2.h),
                      Text(
                        _entitlementExpiryLabel(
                          l10n,
                          creditStatus.entitlementSource,
                          AppFormat.longDate(
                            AppFormat.intlLocaleOf(
                              Localizations.localeOf(context),
                            ),
                          ).format(
                            creditStatus.entitlementExpiresAt!.toLocal(),
                          ),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
        BillingSection(
          isAnonymous: isAnon,
          isPlus: creditStatus?.isPlus ?? false,
        ),
        if (!isAnon)
          ListTile(
            leading: const _PlusFeatureLeadingIcon(
              icon: Icons.account_balance_outlined,
            ),
            title: Text(l10n.transferBankSettingsTitle),
            subtitle: Text(
              (creditStatus?.isPlus ?? false)
                  ? l10n.transferBankSettingsSubtitle
                  : l10n.plusOnlyShort,
            ),
            trailing: _SettingsTileTrailing(
              infoTitle: l10n.transferBankSettingsTitle,
              infoMessage: l10n.transferBankSettingsLockedSubtitle,
              showInfo: !(creditStatus?.isPlus ?? false),
            ),
            onTap: () => context.pushNamed(Routes.transferBankInfoName),
          ),
        if (!isAnon)
          ListTile(
            leading: const _PlusFeatureLeadingIcon(
              icon: Icons.restore_from_trash_outlined,
            ),
            title: Text(l10n.deletedBillsTitle),
            subtitle: Text(
              (creditStatus?.isPlus ?? false)
                  ? l10n.deletedBillsSettingsSubtitle(
                      PlusFeatureLimits.trashRetentionDaysPlus,
                    )
                  : l10n.plusOnlyShort,
            ),
            trailing: _SettingsTileTrailing(
              infoTitle: l10n.deletedBillsTitle,
              infoMessage: l10n.deletedBillsRetentionPlus(
                PlusFeatureLimits.trashRetentionDaysPlus,
              ),
              showInfo: !(creditStatus?.isPlus ?? false),
            ),
            onTap: () => context.pushNamed(Routes.deletedBillsName),
          ),
        if (!isAnon)
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(l10n.changeName),
            onTap: () => _onChangeName(context),
          ),
        if (!isAnon)
          ListTile(
            leading: _resettingPassword
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Icon(Icons.lock_reset_outlined),
            title: Text(l10n.resetPassword),
            enabled: !_resettingPassword,
            onTap: _resettingPassword
                ? null
                : () => _onResetPassword(context, profile.email ?? ''),
          ),
        ListTile(
          leading: Icon(
            Icons.delete_forever_outlined,
            color: theme.colorScheme.error,
          ),
          title: Text(
            l10n.deleteAccount,
            style: TextStyle(color: theme.colorScheme.error),
          ),
          subtitle: Text(l10n.deleteAccountSubtitle),
          onTap: () => _onDeleteAccount(context),
        ),
        const Divider(),
        _SectionHeader(l10n.preferencesSection),
        ListTile(
          leading: const Icon(Icons.payments_outlined),
          title: Text(l10n.currencyLabel),
          trailing: Text(
            profile.defaultCurrency,
            style: theme.textTheme.bodyMedium,
          ),
          onTap: () => _onPickCurrency(context, profile.defaultCurrency),
        ),
        ListTile(
          leading: const Icon(Icons.language_outlined),
          title: Text(l10n.languageLabel),
          trailing: Text(
            profile.languagePref.toUpperCase(),
            style: theme.textTheme.bodyMedium,
          ),
          onTap: () => _onPickLanguage(context, profile.languagePref),
        ),
        ListTile(
          leading: const Icon(Icons.brightness_6_outlined),
          title: Text(l10n.themeLabel),
          trailing: Text(
            themeModeLabel(l10n, profile.themePref),
            style: theme.textTheme.bodyMedium,
          ),
          onTap: () => _onPickTheme(context, profile.themePref),
        ),
        if (!isAnon)
          ListTile(
            leading: const Icon(Icons.mark_email_read_outlined),
            title: Text(l10n.settingsMarketingOptIn),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.settingsMarketingOptInSubtitle),
                const SizedBox(height: 2),
                Text(
                  l10n.settingsMarketingOptInWebHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            isThreeLine: true,
            trailing: Switch.adaptive(
              value: profile.marketingEmailOptIn,
              onChanged: (v) async {
                final res = await ref
                    .read(profileProvider.notifier)
                    .updateMarketingOptIn(
                      optedIn: v,
                      source: 'settings_toggle',
                    );
                if (context.mounted && res is ResultFailure<void>) {
                  _snack(context, AppL10n.of(context).errorGeneric);
                }
              },
            ),
          ),
        _AdPrivacyTile(),
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: Text(l10n.onboardingSettingsTile),
          onTap: () => context.push('${Routes.onboarding}?mode=replay'),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w),
          child: const BannerAdWidget(placement: BannerAdPlacement.settings),
        ),
        const Divider(),
        _SectionHeader(l10n.aboutTitle),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(l10n.aboutSettingsTile),
          onTap: () => context.pushNamed(Routes.aboutName),
        ),
        SizedBox(height: 24.h),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w),
          child: isAnon
              ? FilledButton.icon(
                  icon: const Icon(Icons.person_add_alt_1),
                  onPressed: () => context.pushNamed(Routes.registerName),
                  label: Text(l10n.registerPermanent),
                )
              : FilledButton.icon(
                  icon: const Icon(Icons.logout),
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.errorContainer,
                    foregroundColor: theme.colorScheme.onErrorContainer,
                  ),
                  onPressed: () => _onLogout(context),
                  label: Text(l10n.logout),
                ),
        ),
        SizedBox(height: 24.h),
        SizedBox(height: 12.h),
      ],
    );
  }

  Future<void> _onChangeName(BuildContext context) async {
    final next = await showEditNameSheet(context, profile.displayName ?? '');
    if (next == null || next.trim().isEmpty) return;
    final res = await ref
        .read(profileProvider.notifier)
        .updateDisplayName(next);
    if (!context.mounted) return;
    if (res is ResultFailure<void>)
      _snack(context, AppL10n.of(context).errorGeneric);
  }

  Future<void> _onResetPassword(BuildContext context, String email) async {
    final l10n = AppL10n.of(context);
    if (email.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: l10n.resetPasswordConfirmTitle,
      body: l10n.resetPasswordConfirmBody(email),
      confirmLabel: l10n.saveAction,
    );
    if (ok != true || !context.mounted) return;
    setState(() => _resettingPassword = true);
    final res = await ref
        .read(authRepositoryProvider)
        .resetPasswordForEmail(email);
    if (!context.mounted) return;
    setState(() => _resettingPassword = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            res is Success<void> ? l10n.resetPasswordSent : l10n.errorGeneric,
          ),
        ),
      );
  }

  Future<void> _onPickCurrency(BuildContext context, String current) async {
    final code = await showCurrencyPickerSheet(context, current);
    if (code == null || code == current) return;
    final res = await ref.read(profileProvider.notifier).updateCurrency(code);
    if (!context.mounted) return;
    if (res is ResultFailure<void>)
      _snack(context, AppL10n.of(context).errorGeneric);
  }

  Future<void> _onPickLanguage(BuildContext context, String current) async {
    final code = await showLanguagePickerSheet(context, current);
    if (code == null || code == current) return;
    final res = await ref.read(profileProvider.notifier).updateLanguage(code);
    if (!context.mounted) return;
    if (res is ResultFailure<void>)
      _snack(context, AppL10n.of(context).errorGeneric);
  }

  Future<void> _onPickTheme(BuildContext context, String current) async {
    final mode = await showThemePickerSheet(context, current);
    if (mode == null || mode == current) return;
    final res = await ref.read(profileProvider.notifier).updateTheme(mode);
    if (!context.mounted) return;
    if (res is ResultFailure<void>)
      _snack(context, AppL10n.of(context).errorGeneric);
  }

  Future<void> _onLogout(BuildContext context) async {
    final l10n = AppL10n.of(context);
    final ok = await showConfirmDialog(
      context,
      title: l10n.confirmLogoutTitle,
      body: l10n.confirmLogoutBody,
      confirmLabel: l10n.logout,
      destructive: true,
    );
    if (ok != true || !context.mounted) return;
    await performLogout(ref);
    // Router redirect handles navigation back to /scan when authState emits.
  }

  Future<void> _onDeleteAccount(BuildContext context) async {
    final l10n = AppL10n.of(context);
    final firstOk = await showConfirmDialog(
      context,
      title: l10n.deleteAccountConfirmTitle,
      body: l10n.deleteAccountConfirmBody,
      confirmLabel: l10n.deleteAccount,
      destructive: true,
    );
    if (firstOk != true || !context.mounted) return;

    final phraseOk = await _showDeleteAccountPhraseDialog(context);
    if (phraseOk != true || !context.mounted) return;

    _showBlockingProgress(context, l10n.deleteAccountInProgress);
    final res = await performDeleteAccount(ref);
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    if (!context.mounted) return;

    if (res is Success<void>) {
      context.goNamed(Routes.scanName);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.deleteAccountSuccess)));
    } else {
      _snack(context, l10n.errorGeneric);
    }
  }

  Future<bool?> _showDeleteAccountPhraseDialog(BuildContext context) {
    final phrase = AppL10n.of(context).deleteAccountConfirmPhrase;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeleteAccountPhraseDialog(phrase: phrase),
    );
  }

  void _showBlockingProgress(BuildContext context, String message) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(width: 16.w),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      ),
    );
  }

  void _snack(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

class _SettingsTileTrailing extends StatelessWidget {
  const _SettingsTileTrailing({
    required this.infoTitle,
    required this.infoMessage,
    required this.showInfo,
  });

  final String infoTitle;
  final String infoMessage;
  final bool showInfo;

  @override
  Widget build(BuildContext context) {
    if (!showInfo) return const Icon(Icons.chevron_right);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PlusInfoIcon(title: infoTitle, message: infoMessage),
        const Icon(Icons.chevron_right),
      ],
    );
  }
}

class _PlusFeatureLeadingIcon extends StatelessWidget {
  const _PlusFeatureLeadingIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 40.r,
      height: 40.r,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Align(alignment: Alignment.centerLeft, child: Icon(icon)),
          Positioned(
            right: 2.r,
            bottom: 2.r,
            child: Container(
              padding: EdgeInsets.all(2.r),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.surface, width: 1.5.r),
              ),
              child: Icon(
                Icons.workspace_premium_outlined,
                size: 13.r,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 8.h),
      child: Text(
        label.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.primary,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _DeleteAccountPhraseDialog extends StatefulWidget {
  const _DeleteAccountPhraseDialog({required this.phrase});

  final String phrase;

  @override
  State<_DeleteAccountPhraseDialog> createState() =>
      _DeleteAccountPhraseDialogState();
}

class _DeleteAccountPhraseDialogState
    extends State<_DeleteAccountPhraseDialog> {
  // Owned by the dialog State so Flutter disposes it after the exit animation.
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final canDelete = _controller.text.trim() == widget.phrase;
    return AlertDialog(
      title: Text(l10n.deleteAccountTypeTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.deleteAccountTypeBody(widget.phrase)),
          SizedBox(height: 12.h),
          TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: widget.phrase,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (canDelete) Navigator.of(context).pop(true);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancelAction),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.errorContainer,
            foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
          ),
          onPressed: canDelete ? () => Navigator.of(context).pop(true) : null,
          child: Text(l10n.deleteAccount),
        ),
      ],
    );
  }
}

class _AdPrivacyTile extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final required = switch (ref.watch(adPrivacyOptionsRequiredProvider)) {
      AsyncData(:final value) => value,
      _ => false,
    };
    if (!required) return const SizedBox.shrink();
    final l10n = AppL10n.of(context);
    final theme = Theme.of(context);
    return ListTile(
      leading: const Icon(Icons.privacy_tip_outlined),
      title: Text(l10n.adPrivacyChoicesTitle),
      subtitle: Text(
        l10n.adPrivacyChoicesSubtitle,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onTap: () => AdService.showConsentFormIfAvailable(),
    );
  }
}
