import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/billing/plus_feature_limits.dart';
import '../../../core/router/routes.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../shared/widgets/plus_info_icon.dart';
import 'monthly_insight_section.dart';

class FreeHistoryPlusSheet extends StatelessWidget {
  const FreeHistoryPlusSheet({
    super.key,
    required this.freeDays,
    required this.plusDays,
    required this.currency,
  });

  final int freeDays;
  final int plusDays;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: 16.w,
            right: 16.w,
            top: 12.h,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16.h,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 32.w,
                    height: 4.h,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2.r),
                    ),
                  ),
                ),
                SizedBox(height: 16.h),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.historyFreePlusSheetTitle,
                        style: TextStyle(
                          fontSize: 18.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(width: 8.w),
                    SmallPlusPill(color: scheme.primary),
                  ],
                ),
                SizedBox(height: 16.h),
                _FreeSheetFeatureRow(
                  icon: Icons.history_toggle_off_outlined,
                  title: l10n.historyFreePlusHistoryTitle,
                  body: l10n.historyFreePlusHistoryBody(freeDays, plusDays),
                ),
                SizedBox(height: 12.h),
                _FreeSheetFeatureRow(
                  icon: Icons.insights_outlined,
                  title: l10n.monthlyInsightTitle,
                  body: l10n.monthlyInsightLockedSubtitle,
                ),
                SizedBox(height: 14.h),
                BlurredMetricRow(currency: currency),
                SizedBox(height: 20.h),
                FilledButton.icon(
                  icon: Icon(Icons.workspace_premium_outlined, size: 20.r),
                  label: Text(l10n.historyUpgradeCta),
                  onPressed: () => Navigator.of(context).pop(true),
                ),
                SizedBox(height: 8.h),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(l10n.historyFreePlusDismissAction),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FreeSheetFeatureRow extends StatelessWidget {
  const _FreeSheetFeatureRow({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(12.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: scheme.onSurfaceVariant, size: 22.r),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 4.h),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12.sp,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class FreeHistoryPlusBanner extends StatelessWidget {
  const FreeHistoryPlusBanner({
    super.key,
    required this.freeDays,
    required this.plusDays,
    required this.onTap,
  });

  final int freeDays;
  final int plusDays;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final semantics = l10n.historyFreePlusBannerSemantics(freeDays);
    final label = l10n.historyFreePlusBannerLabel(freeDays);
    return Semantics(
      button: true,
      label: semantics,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 8.h),
        child: Material(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14.r),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14.r),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: 48.h),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
                child: Row(
                  children: [
                    Icon(
                      Icons.history_toggle_off_outlined,
                      color: scheme.onSurfaceVariant,
                      size: 20.r,
                    ),
                    SizedBox(width: 10.w),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.sp,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    SizedBox(width: 8.w),
                    SmallPlusPill(color: scheme.primary),
                    SizedBox(width: 6.w),
                    Icon(
                      Icons.chevron_right,
                      color: scheme.onSurfaceVariant,
                      size: 20.r,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HistoryAccessBanner extends StatelessWidget {
  const HistoryAccessBanner({
    super.key,
    required this.isPlus,
    required this.hasHistoryAccess,
    required this.days,
    this.onDismiss,
  });
  final bool isPlus;
  final bool hasHistoryAccess;
  final int days;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bg = isPlus ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final fg = isPlus ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    final title = isPlus
        ? l10n.historyWindowPlus
        : hasHistoryAccess
        ? l10n.historyWindowFree
        : l10n.historyWindowAnonymous;
    final details = isPlus
        ? l10n.historyWindowSubtitle(days)
        : hasHistoryAccess
        ? l10n.historyWindowFreeSubtitle(
            PlusFeatureLimits.freeHistoryDays,
            PlusFeatureLimits.plusHistoryDays,
          )
        : l10n.historyWindowAnonymousSubtitle;
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 8.h),
      child: Container(
        padding: EdgeInsets.all(12.w),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14.r),
          border: Border.all(color: fg.withValues(alpha: 0.12)),
        ),
        child: Row(
          children: [
            Icon(
              isPlus
                  ? Icons.workspace_premium
                  : hasHistoryAccess
                  ? Icons.history_toggle_off_outlined
                  : Icons.lock_outline,
              color: fg,
              size: 22.r,
            ),
            SizedBox(width: 10.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8.w,
                    runSpacing: 4.h,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: fg,
                          fontSize: 13.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (isPlus)
                        Semantics(
                          label: l10n.commonPlus,
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 8.w,
                              vertical: 2.h,
                            ),
                            decoration: BoxDecoration(
                              color: fg.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999.r),
                            ),
                            child: Text(
                              l10n.commonPlus,
                              style: TextStyle(
                                color: fg,
                                fontSize: 11.sp,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      PlusInfoIcon(
                        title: title,
                        message: details,
                        iconColor: fg,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (isPlus && onDismiss != null) ...[
              SizedBox(width: 4.w),
              IconButton(
                tooltip: l10n.historyPlusBannerDismiss,
                onPressed: onDismiss,
                icon: Icon(Icons.close, color: fg, size: 20.r),
              ),
            ],
            if (!isPlus) ...[
              SizedBox(width: 8.w),
              IconButton.filledTonal(
                tooltip: l10n.historyUpgradeCta,
                onPressed: () => context.goNamed(Routes.settingsName),
                icon: const Icon(Icons.workspace_premium_outlined),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
