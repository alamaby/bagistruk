import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../core/format/currency_formatter.dart';
import '../../../domain/entities/history_summary.dart';
import '../../../l10n/generated/app_l10n.dart';

class HistorySummaryCards extends StatefulWidget {
  const HistorySummaryCards({
    super.key,
    required this.summary,
    required this.defaultCurrency,
  });
  final HistorySummary summary;
  final String defaultCurrency;

  @override
  State<HistorySummaryCards> createState() => _HistorySummaryCardsState();
}

class _HistorySummaryCardsState extends State<HistorySummaryCards> {
  static const _autoRotateInterval = Duration(seconds: 4);
  static const _pageDuration = Duration(milliseconds: 300);

  final PageController _controller = PageController();
  Timer? _timer;
  bool _userInteracting = false;
  int _currentPage = 0;
  late List<OutstandingByCurrency> _ordered;

  bool get _isCarousel => _ordered.length > 1;

  @override
  void initState() {
    super.initState();
    _ordered = _orderOutstanding();
    _startAutoRotate();
  }

  @override
  void didUpdateWidget(covariant HistorySummaryCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.outstanding != widget.summary.outstanding) {
      _ordered = _orderOutstanding();
      _startAutoRotate();
      if (_currentPage >= _ordered.length) {
        _currentPage = 0;
        _controller.jumpToPage(0);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Default currency first, then remaining currencies alphabetically.
  List<OutstandingByCurrency> _orderOutstanding() {
    final list = [...widget.summary.outstanding];
    list.sort((a, b) {
      if (a.currency == widget.defaultCurrency) return -1;
      if (b.currency == widget.defaultCurrency) return 1;
      return a.currency.compareTo(b.currency);
    });
    return list;
  }

  void _startAutoRotate() {
    _timer?.cancel();
    _timer = null;
    if (!_isCarousel) return;
    if (WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations) {
      return;
    }
    _timer = Timer.periodic(_autoRotateInterval, (_) {
      if (!mounted || _userInteracting || !_controller.hasClients) return;
      final current = _controller.page?.round() ?? 0;
      final next = current >= _ordered.length - 1 ? 0 : current + 1;
      _controller.animateToPage(
        next,
        duration: _pageDuration,
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final totalBills = widget.summary.totalBillCount;
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 8.h),
      child: Row(
        children: [
          Expanded(
            child: _StatCard(
              label: l10n.historyTotalBills,
              value: '$totalBills',
              icon: Icons.receipt_long_outlined,
              color: scheme.primaryContainer,
              onColor: scheme.onPrimaryContainer,
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(child: _buildOutstandingCard(context)),
        ],
      ),
    );
  }

  Widget _buildOutstandingCard(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final outstanding = _ordered;

    if (outstanding.isEmpty) {
      final zero = CurrencyFormatter.of(widget.defaultCurrency).format(0);
      return _StatCard(
        label: l10n.historyOutstanding,
        value: zero,
        icon: Icons.account_balance_wallet_outlined,
        color: scheme.tertiaryContainer,
        onColor: scheme.onTertiaryContainer,
      );
    }

    if (!_isCarousel) {
      final entry = outstanding.first;
      final entryFormat = CurrencyFormatter.of(entry.currency);
      return _StatCard(
        label: l10n.historyOutstanding,
        value: entryFormat.format(entry.amount),
        icon: Icons.account_balance_wallet_outlined,
        color: scheme.tertiaryContainer,
        onColor: scheme.onTertiaryContainer,
      );
    }

    return _StatCardShell(
      label: l10n.historyOutstanding,
      icon: Icons.account_balance_wallet_outlined,
      color: scheme.tertiaryContainer,
      onColor: scheme.onTertiaryContainer,
      child: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  setState(() => _userInteracting = true);
                } else if (notification is ScrollEndNotification) {
                  setState(() => _userInteracting = false);
                  _startAutoRotate();
                }
                return false;
              },
              child: PageView.builder(
                controller: _controller,
                itemCount: outstanding.length,
                onPageChanged: (page) => setState(() => _currentPage = page),
                itemBuilder: (context, index) {
                  final entry = outstanding[index];
                  final entryFormat = CurrencyFormatter.of(entry.currency);
                  return Semantics(
                    label:
                        '${l10n.historyOutstanding}: '
                        '${entryFormat.format(entry.amount)}. '
                        '${l10n.historyOutstandingCarouselPage(index + 1, outstanding.length)}.',
                    child: _CardValueText(
                      value: entryFormat.format(entry.amount),
                      color: scheme.onTertiaryContainer,
                    ),
                  );
                },
              ),
            ),
          ),
          if (_isCarousel)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  outstanding.length,
                  (i) => AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: EdgeInsets.symmetric(horizontal: 2.w),
                    width: _currentPage == i ? 8.w : 5.w,
                    height: 5.h,
                    decoration: BoxDecoration(
                      color: _currentPage == i
                          ? scheme.onTertiaryContainer
                          : scheme.onTertiaryContainer.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999.r),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Single-line scaled value shown inside a summary stat card.
class _CardValueText extends StatelessWidget {
  const _CardValueText({required this.value, required this.color});
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 18.sp,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Stat card shell. Both summary cards share this exact structure and a fixed
/// value area so they always have the same height — regardless of whether the
/// outstanding side shows a single value, a carousel, or an empty state.
class _StatCardShell extends StatelessWidget {
  const _StatCardShell({
    required this.label,
    required this.icon,
    required this.color,
    required this.onColor,
    required this.child,
  });
  final String label;
  final IconData icon;
  final Color color;
  final Color onColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: onColor, size: 20.r),
              SizedBox(width: 6.w),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.sp,
                    color: onColor.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 6.h),
          SizedBox(height: 40.h, child: child),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.onColor,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    return _StatCardShell(
      label: label,
      icon: icon,
      color: color,
      onColor: onColor,
      child: _CardValueText(value: value, color: onColor),
    );
  }
}

class HistoryEmptyState extends StatelessWidget {
  const HistoryEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(24.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 56.r,
              color: scheme.onSurfaceVariant,
            ),
            SizedBox(height: 12.h),
            Text(
              l10n.historyEmptyMessage,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14.sp, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class HistoryFilteredEmptyState extends StatelessWidget {
  const HistoryFilteredEmptyState({
    super.key,
    required this.onReset,
    this.query,
  });
  final VoidCallback onReset;
  final String? query;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(24.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.filter_alt_off_outlined,
              size: 56.r,
              color: scheme.onSurfaceVariant,
            ),
            SizedBox(height: 12.h),
            Text(
              l10n.historyFilterEmpty,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14.sp, color: scheme.onSurfaceVariant),
            ),
            if (query != null) ...[
              SizedBox(height: 4.h),
              Text(
                l10n.historyFilterEmptyQuery(query!),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.sp, color: scheme.outline),
              ),
            ],
            SizedBox(height: 16.h),
            FilledButton.tonal(
              onPressed: onReset,
              child: Text(l10n.historyFilterReset),
            ),
          ],
        ),
      ),
    );
  }
}
