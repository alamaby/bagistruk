import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/format/app_format.dart';
import '../../../core/format/currency_formatter.dart';
import '../../../core/router/routes.dart';
import '../../../domain/entities/monthly_spending_insight.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../shared/widgets/plus_info_icon.dart';
import '../utils/bill_category_labels.dart';

class MonthlyInsightSection extends StatelessWidget {
  const MonthlyInsightSection({
    super.key,
    required this.isPlus,
    required this.insight,
    required this.month,
    required this.currency,
    required this.availableCurrencies,
    required this.canGoNext,
    required this.canGoPrevious,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onCurrencyChanged,
  });
  final bool isPlus;
  final AsyncValue<MonthlySpendingInsight?> insight;
  final DateTime month;
  final String currency;
  final List<String> availableCurrencies;
  final bool canGoNext;
  final bool canGoPrevious;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final ValueChanged<String> onCurrencyChanged;

  @override
  Widget build(BuildContext context) {
    final currencyFormat = CurrencyFormatter.of(currency);
    if (!isPlus) {
      return _InsightShell(
        locked: true,
        child: _LockedInsightPreview(currency: currencyFormat),
      );
    }
    return insight.when(
      loading: () => _InsightShell(
        child: Padding(
          padding: EdgeInsets.all(16.w),
          child: Row(
            children: [
              SizedBox(
                width: 18.r,
                height: 18.r,
                child: const CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: Text(
                  AppL10n.of(context).monthlyInsightLoading,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.sp),
                ),
              ),
            ],
          ),
        ),
      ),
      error: (_, _) => _InsightShell(
        child: Padding(
          padding: EdgeInsets.all(16.w),
          child: Text(
            AppL10n.of(context).monthlyInsightError,
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontSize: 13.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      data: (data) {
        if (data == null || !data.isPlus) {
          return _InsightShell(
            locked: true,
            child: _LockedInsightPreview(currency: currencyFormat),
          );
        }
        return _InsightShell(
          child: _MonthlyInsightCard(
            insight: data,
            month: month,
            currency: currencyFormat,
            selectedCurrency: currency,
            availableCurrencies: availableCurrencies,
            canGoNext: canGoNext,
            canGoPrevious: canGoPrevious,
            onPreviousMonth: onPreviousMonth,
            onNextMonth: onNextMonth,
            onCurrencyChanged: onCurrencyChanged,
          ),
        );
      },
    );
  }
}

class _InsightShell extends StatelessWidget {
  const _InsightShell({required this.child, this.locked = false});
  final Widget child;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 8.h),
      child: Container(
        decoration: BoxDecoration(
          color: locked ? scheme.surfaceContainerHigh : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(14.r),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: child,
      ),
    );
  }
}

class _LockedInsightPreview extends StatelessWidget {
  const _LockedInsightPreview({required this.currency});
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.all(16.w),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.insights_outlined, color: scheme.onSurfaceVariant),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.monthlyInsightTitle,
                        style: TextStyle(
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    PlusInfoIcon(
                      title: l10n.monthlyInsightTitle,
                      message: l10n.monthlyInsightLockedSubtitle,
                      iconColor: scheme.onSurfaceVariant,
                    ),
                    SmallPlusPill(color: scheme.onSurfaceVariant),
                  ],
                ),
                SizedBox(height: 12.h),
                BlurredMetricRow(currency: currency),
              ],
            ),
          ),
          SizedBox(width: 8.w),
          IconButton.filledTonal(
            tooltip: l10n.historyUpgradeCta,
            onPressed: () => context.goNamed(Routes.settingsName),
            icon: const Icon(Icons.workspace_premium_outlined),
          ),
        ],
      ),
    );
  }
}

class _MonthlyInsightCard extends StatelessWidget {
  const _MonthlyInsightCard({
    required this.insight,
    required this.month,
    required this.currency,
    required this.selectedCurrency,
    required this.availableCurrencies,
    required this.canGoNext,
    required this.canGoPrevious,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onCurrencyChanged,
  });
  final MonthlySpendingInsight insight;
  final DateTime month;
  final NumberFormat currency;
  final String selectedCurrency;
  final List<String> availableCurrencies;
  final bool canGoNext;
  final bool canGoPrevious;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final ValueChanged<String> onCurrencyChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final monthLabel = DateFormat.MMMM(
      AppFormat.intlLocaleOf(Localizations.localeOf(context)),
    ).format(month);
    final mom = insight.monthOverMonthPercent;
    final showCurrencySelector = availableCurrencies.length > 1;
    return Padding(
      padding: EdgeInsets.all(16.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: l10n.monthlyInsightPreviousMonth,
                onPressed: canGoPrevious ? onPreviousMonth : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.insights, color: scheme.primary, size: 20.r),
                        SizedBox(width: 8.w),
                        Expanded(
                          child: Text(
                            l10n.monthlyInsightTitle,
                            style: TextStyle(
                              fontSize: 15.sp,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        SmallPlusPill(color: scheme.primary),
                      ],
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      l10n.monthlyInsightMonth(monthLabel, month.year),
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12.sp,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.monthlyInsightNextMonth,
                onPressed: canGoNext ? onNextMonth : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (showCurrencySelector) ...[
            SizedBox(height: 10.h),
            Wrap(
              spacing: 8.w,
              runSpacing: 4.h,
              children: availableCurrencies
                  .map(
                    (code) => ChoiceChip(
                      label: Text(code),
                      selected: code == selectedCurrency,
                      showCheckmark: false,
                      onSelected: (_) => onCurrencyChanged(code),
                      visualDensity: VisualDensity.compact,
                      selectedColor: scheme.primaryContainer,
                      labelStyle: TextStyle(
                        fontSize: 12.sp,
                        color: code == selectedCurrency
                            ? scheme.onPrimaryContainer
                            : null,
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          SizedBox(height: 12.h),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: l10n.monthlyInsightTotal,
                  value: currency.format(insight.totalAmount),
                ),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: _MetricTile(
                  label: l10n.monthlyInsightAverage,
                  value: currency.format(insight.averageBillAmount),
                ),
              ),
            ],
          ),
          SizedBox(height: 10.h),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: l10n.monthlyInsightBills,
                  value: '${insight.billCount}',
                ),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: _MetricTile(
                  label: l10n.monthlyInsightOutstanding,
                  value: currency.format(insight.outstandingAmount),
                ),
              ),
            ],
          ),
          if (mom != null) ...[
            SizedBox(height: 12.h),
            _MonthComparison(percent: mom),
          ],
          if (insight.monthlyTrend.isNotEmpty) ...[
            SizedBox(height: 14.h),
            _TrendBars(points: insight.monthlyTrend, currency: currency),
          ],
          if (insight.topMerchants.isNotEmpty) ...[
            SizedBox(height: 14.h),
            Text(
              l10n.monthlyInsightTopMerchants,
              style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 6.h),
            ...insight.topMerchants.map(
              (m) => _MerchantRow(merchant: m, currency: currency),
            ),
          ],
          if (insight.byCategory.isNotEmpty) ...[
            SizedBox(height: 14.h),
            Text(
              l10n.monthlyInsightByCategory,
              style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 6.h),
            ...insight.byCategory.map(
              (c) => _CategoryRow(category: c, currency: currency),
            ),
          ],
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(10.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.sp),
          ),
          SizedBox(height: 4.h),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _MonthComparison extends StatelessWidget {
  const _MonthComparison({required this.percent});
  final double percent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isUp = percent > 0;
    final isFlat = percent.abs() < 0.01;
    final icon = isFlat
        ? Icons.trending_flat
        : isUp
        ? Icons.trending_up
        : Icons.trending_down;
    final label = isFlat
        ? l10n.monthlyInsightNoChange
        : isUp
        ? l10n.monthlyInsightIncrease(percent.abs().toStringAsFixed(1))
        : l10n.monthlyInsightDecrease(percent.abs().toStringAsFixed(1));
    return Row(
      children: [
        Icon(icon, color: scheme.primary, size: 18.r),
        SizedBox(width: 8.w),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12.sp, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _TrendBars extends StatelessWidget {
  const _TrendBars({required this.points, required this.currency});
  final List<MonthlySpendingTrendPoint> points;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final maxAmount = points.fold<double>(
      0,
      (max, p) => p.totalAmount > max ? p.totalAmount : max,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: points
          .map((point) {
            final ratio = maxAmount <= 0 ? 0.04 : point.totalAmount / maxAmount;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 4.w),
                child: Column(
                  children: [
                    Tooltip(
                      message: currency.format(point.totalAmount),
                      child: Container(
                        height: (52.h * ratio.clamp(0.04, 1)).toDouble(),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(6.r),
                        ),
                      ),
                    ),
                    SizedBox(height: 6.h),
                    Text(
                      DateFormat.MMM().format(point.monthStart),
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11.sp,
                      ),
                    ),
                  ],
                ),
              ),
            );
          })
          .toList(growable: false),
    );
  }
}

class _MerchantRow extends StatelessWidget {
  const _MerchantRow({required this.merchant, required this.currency});
  final MerchantSpendingInsight merchant;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4.h),
      child: Row(
        children: [
          Expanded(
            child: Text(
              merchant.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.sp),
            ),
          ),
          SizedBox(width: 8.w),
          Text(
            currency.format(merchant.totalAmount),
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category, required this.currency});
  final CategorySpendingInsight category;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4.h),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${categoryLabel(category.category, AppL10n.of(context))} • ${category.billCount}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.sp),
            ),
          ),
          SizedBox(width: 8.w),
          Text(
            currency.format(category.totalAmount),
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class SmallPlusPill extends StatelessWidget {
  const SmallPlusPill({super.key, required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return Semantics(
      label: l10n.commonPlus,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 2.h),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999.r),
        ),
        child: Text(
          l10n.commonPlus,
          style: TextStyle(
            color: color,
            fontSize: 11.sp,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class BlurredMetricRow extends StatelessWidget {
  const BlurredMetricRow({super.key, required this.currency});
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            label: AppL10n.of(context).monthlyInsightTotal,
            value: currency.format(0),
          ),
        ),
        SizedBox(width: 10.w),
        Expanded(
          child: _MetricTile(
            label: AppL10n.of(context).monthlyInsightBills,
            value: '--',
          ),
        ),
      ],
    );
  }
}
