import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/billing/share_link_token.dart';
import '../../../core/config/app_constants.dart';
import '../../../core/format/app_format.dart';
import '../../../core/router/routes.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../providers/bill_share_link_notifier.dart';

/// Owner-side share-link controls (M2/F5): create/copy a 7-day read-only
/// link, show its expiry while active, revoke it. The raw token lives only
/// in the creating session (clipboard + in-memory `lastLink`); reopening the
/// screen shows expiry + revoke for the active row resolved by hash lookup.
class BillShareLinkSection extends ConsumerStatefulWidget {
  const BillShareLinkSection({super.key, required this.billId});

  final String billId;

  @override
  ConsumerState<BillShareLinkSection> createState() =>
      _BillShareLinkSectionState();
}

class _BillShareLinkSectionState extends ConsumerState<BillShareLinkSection> {
  /// Guards the create button while an RPC is in flight. A rapid double-tap
  /// would otherwise fire two creates — the second one bouncing off the
  /// Free 1-active cap with a confusing limit/upgrade snackbar.
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref
          .read(billShareLinkFamily(widget.billId).notifier)
          .load(widget.billId),
    );
  }

  /// Two-line share text: tappable link first, then a localized fallback
  /// line for recipients without the app (custom-scheme links are dead
  /// text there). See plan 2026-09-08-share-link-deferred.
  String _shareText(AppL10n l10n, String link) => ShareLinkToken.shareText(
    link: link,
    fallbackLine: l10n.shareLinkWebFallback(AppConstants.websiteUrl),
  );

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    if (_creating) return;
    final proceed = await _confirmIfExpiring(context, ref, isRotate: false);
    if (!proceed || !context.mounted) return;
    setState(() => _creating = true);
    try {
      final result = await ref
          .read(billShareLinkFamily(widget.billId).notifier)
          .createAndCopy(widget.billId);
      if (!context.mounted) return;
      await _afterCreate(context, ref, result);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  /// Pre-create warning: creating a link can kill older link(s) (Free global
  /// 1-active, Plus FIFO at 5). Returns true when nothing will die or the
  /// user confirmed. Fail-safe: an unknown quota still warns Free users
  /// (assume the worst) but never blocks creation.
  Future<bool> _confirmIfExpiring(
    BuildContext context,
    WidgetRef ref, {
    required bool isRotate,
  }) async {
    final l10n = AppL10n.of(context);
    final quota = ref.read(shareQuotaProvider).value;
    final isPlus =
        quota?.isPlus ??
        switch (ref.read(ocrCreditStatusProvider)) {
          AsyncData(:final value) => value?.isPlus ?? false,
          _ => false,
        };
    String? title;
    String? body;
    if (isRotate) {
      title = l10n.shareLinkWarnRotateTitle;
      body = l10n.shareLinkWarnRotateBody;
    } else if (quota != null) {
      if (!quota.willExpireOld) return true;
      if (quota.isPlus) {
        title = l10n.shareLinkWarnPlusTitle;
        body = l10n.shareLinkWarnPlusBody;
      } else {
        title = l10n.shareLinkWarnFreeTitle;
        body = l10n.shareLinkWarnFreeBody;
      }
    } else if (!isPlus) {
      title = l10n.shareLinkWarnFreeTitle;
      body = l10n.shareLinkWarnFreeBody;
    } else {
      return true;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title!),
        content: Text(body!),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancelAction),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.shareLinkWarnContinue),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Shows the snackbar for a create outcome, then reconciles the panel
  /// against the server: a failed/limited create must not leave a stale
  /// "no link" button when a live link actually exists (e.g. the token was
  /// created server-side but the response was lost, or the state predates
  /// a link made on another device).
  Future<void> _afterCreate(
    BuildContext context,
    WidgetRef ref,
    ShareLinkResult result,
  ) async {
    final notifier = ref.read(billShareLinkFamily(widget.billId).notifier);
    // Quota counts changed server-side — refresh the note + future warnings.
    ref.invalidate(shareQuotaProvider);
    if (result.link == null) {
      await notifier.load(widget.billId);
      if (!context.mounted) return;
    }
    final l10n = AppL10n.of(context);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (result.link != null) {
      // Tell the truth about auto-revoked older links (global quota).
      final quota = ref.read(shareQuotaProvider).value;
      final isPlus =
          quota?.isPlus ??
          switch (ref.read(ocrCreditStatusProvider)) {
            AsyncData(:final value) => value?.isPlus ?? false,
            _ => false,
          };
      final message = result.revokedCount > 0
          ? (isPlus
                ? l10n.shareLinkRevokedOldPlus
                : l10n.shareLinkRevokedOldFree)
          : l10n.shareLinkCopied;
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          persist: false,
          action: SnackBarAction(
            label: l10n.splitSummaryShare,
            onPressed: () {
              final link = ref
                  .read(billShareLinkFamily(widget.billId))
                  .value
                  ?.lastLink;
              if (link != null) Share.share(_shareText(l10n, link));
            },
          ),
        ),
      );
      return;
    }
    if (ref.read(billShareLinkFamily(widget.billId)).value != null) {
      return; // load() found the live link — panel now shows it, no error UI.
    }
    if (result.rateLimited) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.shareLinkRateLimited)),
      );
    } else if (result.limited) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.shareLinkFreeLimit),
          behavior: SnackBarBehavior.floating,
          persist: false,
          action: SnackBarAction(
            label: l10n.billingUpgradePlus,
            onPressed: () => context.pushNamed(Routes.settingsName),
          ),
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.shareLinkCreateFailed)),
      );
    }
  }

  /// Active-link body with skew-tolerant countdown. Server `expires_at` is
  /// the sole source of truth: once remaining hits zero we render the
  /// expired state (revoking a dead token would be a pointless no-op) and
  /// offer a fresh create instead.
  Widget _activeLinkBody(
    BuildContext context,
    WidgetRef ref,
    AppL10n l10n,
    ColorScheme scheme,
    BillShareState? value,
  ) {
    final expiresAt = value!.expiresAt;
    final remaining = ShareLinkCountdown.remaining(
      expiresAt: expiresAt,
      now: DateTime.now(),
    );
    if (remaining == Duration.zero) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.shareLinkExpired,
            style: TextStyle(fontSize: 13.sp, color: scheme.error),
          ),
          SizedBox(height: 8.h),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _creating ? null : () => _create(context, ref),
              icon: const Icon(Icons.content_copy_outlined),
              label: Text(l10n.shareLinkCreate),
            ),
          ),
        ],
      );
    }
    final countdown = remaining.inHours >= 24
        ? l10n.shareLinkCountdownDays(remaining.inHours ~/ 24)
        : remaining.inHours >= 1
        ? l10n.shareLinkCountdownHours(remaining.inHours)
        : l10n.shareLinkCountdownMinutes(
            ShareLinkCountdown.wholeMinutes(remaining),
          );
    // One compact row: countdown text on the left, icon-only actions on
    // the right (re-share when this session holds the raw link, revoke).
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                countdown,
                style: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              SizedBox(height: 2.h),
              Text(
                l10n.shareLinkExpiresIn(
                  DateFormat.yMMMd(
                    AppFormat.intlLocaleOf(Localizations.localeOf(context)),
                  ).format(expiresAt.toLocal()),
                ),
                style: TextStyle(
                  fontSize: 13.sp,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (value.lastLink != null)
          IconButton(
            tooltip: l10n.splitSummaryShare,
            visualDensity: VisualDensity.compact,
            onPressed: _creating
                ? null
                : () => Share.share(_shareText(l10n, value.lastLink!)),
            icon: const Icon(Icons.share_outlined),
          ),
        // Always available while a link is active: re-copies the known raw
        // link, or rotates (revoke + fresh create) when this session never
        // saw the raw token.
        IconButton(
          tooltip: l10n.shareLinkCreate,
          visualDensity: VisualDensity.compact,
          onPressed: _creating ? null : () => _recopy(context, ref),
          icon: const Icon(Icons.content_copy_outlined),
        ),
        IconButton(
          tooltip: l10n.shareLinkRevoke,
          visualDensity: VisualDensity.compact,
          onPressed: _creating
              ? null
              : () => _revoke(context, ref, value.tokenId),
          icon: const Icon(Icons.link_off_outlined),
        ),
      ],
    );
  }

  Future<void> _recopy(BuildContext context, WidgetRef ref) async {
    if (_creating) return;
    // Rotating (this session never saw the raw token) kills the current
    // link — warn first. A plain re-copy kills nothing.
    final current = ref.read(billShareLinkFamily(widget.billId)).value;
    final wasRotate = current != null && current.lastLink == null;
    if (wasRotate) {
      final proceed = await _confirmIfExpiring(context, ref, isRotate: true);
      if (!proceed || !context.mounted) return;
    }
    setState(() => _creating = true);
    try {
      final result = await ref
          .read(billShareLinkFamily(widget.billId).notifier)
          .recopyOrRotate(widget.billId);
      if (!context.mounted) return;
      ref.invalidate(shareQuotaProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              result.link == null
                  ? AppL10n.of(context).shareLinkCreateFailed
                  : wasRotate
                  ? AppL10n.of(context).shareLinkRotated
                  : AppL10n.of(context).shareLinkCopied,
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    String tokenId,
  ) async {
    final ok = await ref
        .read(billShareLinkFamily(widget.billId).notifier)
        .revoke(tokenId);
    if (!context.mounted) return;
    if (ok) ref.invalidate(shareQuotaProvider);
    final l10n = AppL10n.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok ? l10n.shareLinkRevoked : l10n.shareLinkCreateFailed,
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final async = ref.watch(billShareLinkFamily(widget.billId));
    final quota = ref.watch(shareQuotaProvider).value;
    final isPlus =
        quota?.isPlus ??
        switch (ref.watch(ocrCreditStatusProvider)) {
          AsyncData(:final value) => value?.isPlus ?? false,
          _ => false,
        };

    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.link_outlined,
                size: 18.r,
                color: scheme.onSurfaceVariant,
              ),
              SizedBox(width: 8.w),
              Text(
                l10n.shareLinkSectionTitle,
                style: TextStyle(
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          // Permanent quota note so the limit is known before intent forms
          // (the dialog alone only fires at tap time).
          Text(
            quota == null
                ? (isPlus
                      ? l10n.shareLinkQuotaPlusNote
                      : l10n.shareLinkQuotaFreeNote)
                : (quota.isPlus
                      ? l10n.shareLinkQuotaPlusUsed(
                          quota.activeCount,
                          quota.maxAllowed,
                        )
                      : l10n.shareLinkQuotaFreeNote),
            style: TextStyle(fontSize: 12.sp, color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: 8.h),
          switch (async) {
            AsyncLoading() => const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: CircularProgressIndicator(),
              ),
            ),
            AsyncError() => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.shareLinkCreateFailed,
                  style: TextStyle(fontSize: 13.sp, color: scheme.error),
                ),
                SizedBox(height: 8.h),
                OutlinedButton.icon(
                  onPressed: () => ref
                      .read(billShareLinkFamily(widget.billId).notifier)
                      .load(widget.billId),
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(l10n.retry),
                ),
              ],
            ),
            AsyncData(:final value) when value == null => SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _creating ? null : () => _create(context, ref),
                icon: const Icon(Icons.content_copy_outlined),
                label: Text(l10n.shareLinkCreate),
              ),
            ),
            AsyncData(:final value) => _activeLinkBody(
              context,
              ref,
              l10n,
              scheme,
              value,
            ),
          },
        ],
      ),
    );
  }
}
