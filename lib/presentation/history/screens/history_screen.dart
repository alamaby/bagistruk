import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/billing/plus_feature_limits.dart';
import '../../../core/format/app_format.dart';
import '../../../core/format/currency_formatter.dart';
import '../../../core/router/routes.dart';
import '../../../domain/entities/bill_payment_status.dart';
import '../../../domain/entities/ocr_result.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../../core/ads/ad_config.dart';
import '../../ads/widgets/banner_ad_widget.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';
import '../../settings/providers/preferences_providers.dart';
import '../../shared/widgets/failure_view.dart';
import '../../bills/utils/bill_duplicate_action.dart';
import '../../bills/utils/bill_reminder_sync.dart';
import '../../bills/widgets/bill_templates_sheet.dart';
import '../providers/history_filter_notifier.dart';
import '../utils/bill_category_labels.dart';
import '../utils/history_failure_message.dart';
import '../widgets/bill_status_badge.dart';
import '../widgets/history_banners.dart';
import '../widgets/history_filter_sheet.dart';
import '../widgets/history_summary_cards.dart';
import '../widgets/monthly_insight_section.dart';
import '../providers/history_list_notifier.dart';
import '../providers/history_plus_banner_notifier.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _scrollController = ScrollController();
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _searchDebounce;

  /// Bill IDs with a duplicate write currently in flight. One entry per
  /// bill disables only that row's copy button (no global lock).
  final Set<String> _duplicatingIds = {};

  /// Currently selected Monthly Insight month (first day of the month).
  DateTime _selectedInsightMonth = DateTime(
    DateTime.now().year,
    DateTime.now().month,
  );

  /// Explicitly chosen insight currency; `null` falls back to the default
  /// profile currency or the first available currency.
  String? _selectedInsightCurrency;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// 400ms-debounced search: typing only updates the query state once the
  /// user pauses (server round-trip + cursor reset happen there, not per
  /// keystroke). Compares `effectiveQuery` so trailing-space churn
  /// (`"kopi"` vs `"kopi "`) never fires a redundant page RPC.
  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      final notifier = ref.read(historyFilterProvider.notifier);
      final next = HistoryFilterState(
        sort: ref.read(historyFilterProvider).sort,
        paymentStatus: ref.read(historyFilterProvider).paymentStatus,
        currencyCode: ref.read(historyFilterProvider).currencyCode,
        category: ref.read(historyFilterProvider).category,
        query: value,
      ).effectiveQuery;
      if (next != ref.read(historyFilterProvider).effectiveQuery) {
        notifier.setQuery(value);
      }
    });
  }

  /// Enter/search key applies immediately instead of waiting out the debounce.
  void _onSearchSubmitted(String value) {
    _searchDebounce?.cancel();
    ref.read(historyFilterProvider.notifier).setQuery(value);
  }

  /// Resolves the effective insight currency. Keeps the user's choice while it
  /// remains available, otherwise prefers the default profile currency and
  /// finally the first available currency.
  String _effectiveInsightCurrency(
    List<String> currencies,
    String defaultCurrency,
  ) {
    if (currencies.isEmpty) return defaultCurrency;
    final selected = _selectedInsightCurrency;
    if (selected != null && currencies.contains(selected)) return selected;
    if (currencies.contains(defaultCurrency)) return defaultCurrency;
    return currencies.first;
  }

  bool _isFutureMonth(DateTime month) {
    final now = DateTime(DateTime.now().year, DateTime.now().month);
    return month.year > now.year ||
        (month.year == now.year && month.month > now.month);
  }

  /// Next is only reachable from a strictly earlier month (never the current
  /// or a future month).
  bool _canGoNextMonth(DateTime month) {
    final now = DateTime(DateTime.now().year, DateTime.now().month);
    return month.year < now.year ||
        (month.year == now.year && month.month < now.month);
  }

  /// Whether [month] overlaps the Plus/Free history visibility window.
  bool _canReachMonth(DateTime month, {required String? planCode}) {
    final cutoff = PlusFeatureLimits.historyCutoff(planCode: planCode);
    if (cutoff == null) return false;
    final lastDayUtc = DateTime.utc(month.year, month.month + 1, 0);
    final cutoffUtc = DateTime.utc(cutoff.year, cutoff.month, cutoff.day);
    return lastDayUtc.isAfter(cutoffUtc);
  }

  void _previousInsightMonth({required String? planCode}) {
    final prev = DateTime(
      _selectedInsightMonth.year,
      _selectedInsightMonth.month - 1,
    );
    if (!_canReachMonth(prev, planCode: planCode)) return;
    setState(() => _selectedInsightMonth = prev);
  }

  void _nextInsightMonth() {
    final next = DateTime(
      _selectedInsightMonth.year,
      _selectedInsightMonth.month + 1,
    );
    if (_isFutureMonth(next)) return;
    setState(() => _selectedInsightMonth = next);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter <= 400) {
      ref.read(historyListProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final HistoryListState historyState = ref.watch(historyListProvider);
    final filter = ref.watch(historyFilterProvider);
    final creditStatusAsync = ref.watch(ocrCreditStatusProvider);
    final creditStatus = switch (creditStatusAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final defaultCurrency = ref.watch(currencyPrefProvider);
    final insightCurrency = CurrencyFormatter.of(defaultCurrency);
    final planCode = creditStatus?.planCode;
    final isPlus = creditStatus?.isPlus ?? false;
    final historyDays = PlusFeatureLimits.historyDays(planCode: planCode);
    final hasHistoryAccess = historyDays > 0;
    final bannerState = ref.watch(historyPlusBannerProvider);
    final isBannerDismissed =
        bannerState is AsyncData<bool> && bannerState.value;
    final bannerReady = bannerState is AsyncData<bool>;
    final items = historyState.items;
    final summary = historyState.summary;
    final currencies = summary?.availableCurrencies ?? <String>[];
    final hasSummary = summary != null && summary.totalBillCount > 0;
    final hasItems = items.isNotEmpty;
    final selectedCurrency = _effectiveInsightCurrency(
      currencies,
      defaultCurrency,
    );
    final monthlyInsight = ref.watch(
      monthlySpendingInsightProvider((
        month: _selectedInsightMonth,
        currencyCode: selectedCurrency,
        category: null,
      )),
    );

    // Keep the search box in sync with external filter changes (e.g. reset)
    // without fighting keystrokes: only sync while unfocused.
    if (!_searchFocus.hasFocus && _searchCtrl.text != (filter.query ?? '')) {
      _searchCtrl.text = filter.query ?? '';
    }

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            await ref.read(historyListProvider.notifier).refresh();
          },
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              SliverAppBar(
                title: Text(l10n.historyTab),
                pinned: true,
                actions: [
                  IconButton(
                    tooltip: l10n.billTemplatesTooltip,
                    icon: const Icon(Icons.bookmark_outline),
                    onPressed: () => BillTemplatesSheet.show(context),
                  ),
                  IconButton(
                    tooltip: l10n.manualBillAction,
                    icon: const Icon(Icons.note_add_outlined),
                    onPressed: () => context.pushNamed(
                      Routes.billReviewName,
                      extra: OcrResult.manual(),
                    ),
                  ),
                  IconButton(
                    tooltip: filter.hasActiveFilters
                        ? '${l10n.historyFilterTooltip} (${l10n.historyFilterActiveBadge})'
                        : l10n.historyFilterTooltip,
                    icon: Badge(
                      isLabelVisible: filter.hasActiveFilters,
                      smallSize: 8,
                      child: const Icon(Icons.tune),
                    ),
                    onPressed: () =>
                        _openFilterSheet(context, ref, currencies, filter),
                  ),
                ],
              ),
              SliverToBoxAdapter(
                child: HistorySearchField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  onChanged: _onSearchChanged,
                  onSubmitted: _onSearchSubmitted,
                  onClear: () {
                    _searchDebounce?.cancel();
                    _searchCtrl.clear();
                    ref.read(historyFilterProvider.notifier).setQuery(null);
                  },
                ),
              ),
              if (summary != null)
                SliverToBoxAdapter(
                  child: HistorySummaryCards(
                    summary: summary,
                    defaultCurrency: defaultCurrency,
                  ),
                ),
              if (filter.hasActiveFilters && hasItems)
                SliverToBoxAdapter(
                  child: HistoryActiveFilterChips(
                    filter: filter,
                    currencies: currencies,
                    onRemoveStatus: () => ref
                        .read(historyFilterProvider.notifier)
                        .setPaymentStatus(null),
                    onRemoveCurrency: () {
                      final current = ref.read(historyFilterProvider);
                      final normalized = normalizeHistoryFilter(
                        current.copyWith(currencyCode: null),
                        currencies,
                      );
                      ref
                          .read(historyFilterProvider.notifier)
                          .apply(normalized);
                    },
                    onRemoveCategory: () => ref
                        .read(historyFilterProvider.notifier)
                        .setCategory(null),
                    onRemoveQuery: () {
                      _searchDebounce?.cancel();
                      _searchCtrl.clear();
                      ref.read(historyFilterProvider.notifier).setQuery(null);
                    },
                    onReset: () {
                      _searchDebounce?.cancel();
                      _searchCtrl.clear();
                      ref.read(historyFilterProvider.notifier).reset();
                    },
                  ),
                ),
              if (!isPlus && hasHistoryAccess)
                SliverToBoxAdapter(
                  child: FreeHistoryPlusBanner(
                    freeDays: PlusFeatureLimits.freeHistoryDays,
                    plusDays: PlusFeatureLimits.plusHistoryDays,
                    onTap: () => _showFreeHistoryPlusSheet(
                      context,
                      freeDays: PlusFeatureLimits.freeHistoryDays,
                      plusDays: PlusFeatureLimits.plusHistoryDays,
                      currency: insightCurrency,
                    ),
                  ),
                )
              else if (!isPlus || !isBannerDismissed)
                SliverToBoxAdapter(
                  child: HistoryAccessBanner(
                    isPlus: isPlus,
                    hasHistoryAccess: hasHistoryAccess,
                    days: historyDays,
                    onDismiss: isPlus && bannerReady && !isBannerDismissed
                        ? () => ref
                              .read(historyPlusBannerProvider.notifier)
                              .dismiss()
                        : null,
                  ),
                ),
              if (isPlus && hasHistoryAccess && hasSummary)
                SliverToBoxAdapter(
                  child: MonthlyInsightSection(
                    isPlus: isPlus,
                    insight: monthlyInsight,
                    month: _selectedInsightMonth,
                    currency: selectedCurrency,
                    availableCurrencies: currencies,
                    canGoNext: _canGoNextMonth(_selectedInsightMonth),
                    canGoPrevious: _canReachMonth(
                      _selectedInsightMonth,
                      planCode: planCode,
                    ),
                    onPreviousMonth: () =>
                        _previousInsightMonth(planCode: planCode),
                    onNextMonth: _nextInsightMonth,
                    onCurrencyChanged: (code) =>
                        setState(() => _selectedInsightCurrency = code),
                  ),
                ),
              if (hasItems)
                SliverToBoxAdapter(
                  child: _PaginationInfoLabel(
                    shown: items.length,
                    total: summary?.totalBillCount ?? items.length,
                    hasMore: historyState.hasMore,
                    isLoadingMore: historyState.isLoadingMore,
                    loadMoreFailed: historyState.loadMoreFailure != null,
                    filtered: filter.hasActiveFilters,
                  ),
                ),
              if (historyState.isLoadingInitial)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (historyState.initialFailure != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: FailureView.message(
                    message: historyFailureMessage(
                      historyState.initialFailure!,
                      l10n,
                    ),
                    onRetry: () =>
                        ref.read(historyListProvider.notifier).refresh(),
                  ),
                )
              else if (!hasHistoryAccess)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: HistoryEmptyState(),
                )
              else if (!hasSummary)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: HistoryEmptyState(),
                )
              else if (!hasItems && filter.hasActiveFilters)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: HistoryFilteredEmptyState(
                    query: filter.effectiveQuery,
                    onReset: () =>
                        ref.read(historyFilterProvider.notifier).reset(),
                  ),
                )
              else if (hasItems)
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16.w,
                    vertical: 8.h,
                  ),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => SizedBox(height: 8.h),
                    itemBuilder: (context, i) {
                      final bill = items[i];
                      final currency = CurrencyFormatter.of(bill.currencyCode);
                      final createdLabel = AppFormat.longDate(
                        AppFormat.intlLocaleOf(Localizations.localeOf(context)),
                      ).format(bill.createdAt);
                      return Dismissible(
                        key: ValueKey(bill.id),
                        direction: DismissDirection.endToStart,
                        background: const _HistorySwipeBackground(),
                        // Delete runs inside confirmDismiss (not onDismissed):
                        // the row must only disappear when the provider state
                        // actually drops it, so a failed delete or a
                        // cancelled dialog always leaves the row in place.
                        // Always returns false — list updates come from the
                        // provider, Dismissible must not self-animate.
                        confirmDismiss: (_) async {
                          await _confirmAndDeleteBill(
                            context,
                            ref,
                            bill.id,
                            bill.title,
                            currency.format(bill.totalAmount),
                          );
                          return false;
                        },
                        child: Card(
                          child: ListTile(
                            isThreeLine: true,
                            leading: BillStatusBadge(
                              status: bill.paymentStatus,
                              semanticLabel: _paymentStatusLabel(
                                l10n,
                                bill.paymentStatus,
                              ),
                            ),
                            title: Text(bill.title),
                            subtitle: Text(
                              '${currency.format(bill.totalAmount)}  •  ${_paymentStatusLabel(l10n, bill.paymentStatus)}  •  $createdLabel\n${categoryLabel(bill.category, l10n)}',
                            ),
                            trailing: IconButton(
                              tooltip: l10n.billDuplicateTooltip,
                              onPressed: _duplicatingIds.contains(bill.id)
                                  ? null
                                  : () => _duplicateBill(context, ref, bill.id),
                              icon: _duplicatingIds.contains(bill.id)
                                  ? SizedBox(
                                      width: 20.w,
                                      height: 20.w,
                                      child: const CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.copy_outlined),
                            ),
                            onTap: () => context.pushNamed(
                              Routes.billDetailName,
                              pathParameters: {'billId': bill.id},
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                )
              else
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: HistoryEmptyState(),
                ),
              if (historyState.isLoadingMore)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              if (historyState.loadMoreFailure != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 24.w,
                      vertical: 8.h,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          historyFailureMessage(
                            historyState.loadMoreFailure!,
                            l10n,
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.sp,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              ref.read(historyListProvider.notifier).loadMore(),
                          icon: const Icon(Icons.refresh),
                          label: Text(l10n.retry),
                        ),
                      ],
                    ),
                  ),
                ),
              SliverToBoxAdapter(child: SizedBox(height: 24.h)),
              const SliverToBoxAdapter(
                child: BannerAdWidget(placement: BannerAdPlacement.history),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _paymentStatusLabel(AppL10n l10n, BillPaymentStatus status) =>
      switch (status) {
        BillPaymentStatus.unassigned => l10n.historyStatusUnassigned,
        BillPaymentStatus.unpaid => l10n.historyStatusUnpaid,
        BillPaymentStatus.partial => l10n.historyStatusPartial,
        BillPaymentStatus.settled => l10n.historyStatusSettled,
      };

  /// M4/F12 one-tap duplicate from the history row. On success the list
  /// refreshes and the user lands on the fresh bill's detail screen;
  /// failures surface as a SnackBar (never a silent no-op).
  Future<void> _duplicateBill(
    BuildContext context,
    WidgetRef ref,
    String billId,
  ) async {
    setState(() => _duplicatingIds.add(billId));
    try {
      await duplicateBillWithFeedback(context, ref, billId);
    } finally {
      if (mounted) setState(() => _duplicatingIds.remove(billId));
    }
  }

  /// Shows the delete confirmation dialog and, when confirmed, deletes the
  /// bill. Returns `true` only when the bill was actually deleted, so swipe
  /// callers (`Dismissible.confirmDismiss`) can decide whether the row may
  /// go away. The dialog itself is the anti-accidental-swipe guard.
  Future<bool> _confirmAndDeleteBill(
    BuildContext context,
    WidgetRef ref,
    String billId,
    String billTitle,
    String formattedTotal,
  ) async {
    final l10n = AppL10n.of(context);
    // soft_delete_bill stamps delete_expires_at once at delete time using the
    // user's active tier (Free 30 days / Plus 90 days), so the dialog warns
    // with the exact retention period applied to this deletion.
    final retentionDays = PlusFeatureLimits.trashRetentionDays(
      isPlus: switch (ref.read(ocrCreditStatusProvider)) {
        AsyncData(:final value) => value?.isPlus ?? false,
        _ => false,
      },
    );
    final displayTitle = billTitle.trim();
    final confirmBody = displayTitle.isEmpty
        ? l10n
              .deleteBillConfirmBody('', formattedTotal, retentionDays)
              .trimLeft()
        : l10n.deleteBillConfirmBody(
            displayTitle,
            formattedTotal,
            retentionDays,
          );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteBillConfirmTitle),
        content: Text(confirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancelAction),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.errorContainer,
              foregroundColor: Theme.of(ctx).colorScheme.onErrorContainer,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.deleteBillAction),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    final deleted = await ref
        .read(historyListProvider.notifier)
        .deleteBill(billId);
    if (deleted) {
      // Deleted bills must not keep firing reminders (best-effort).
      cancelBillReminder(
        ref,
        billId: billId,
        logTag: 'HistoryScreen.reminderCancel failed',
      );
    }
    if (!context.mounted) return deleted;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(deleted ? l10n.deleteBillSuccess : l10n.errorGeneric),
        ),
      );
    return deleted;
  }

  void _openFilterSheet(
    BuildContext context,
    WidgetRef ref,
    List<String> currencies,
    HistoryFilterState currentFilter,
  ) {
    final draft = HistoryFilterState(
      sort: currentFilter.sort,
      paymentStatus: currentFilter.paymentStatus,
      currencyCode: currentFilter.currencyCode,
      category: currentFilter.category,
      query: currentFilter.query,
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
      builder: (ctx) => HistoryFilterSheet(
        initialFilter: draft,
        currencies: currencies,
        onApply: (applied) {
          final normalized = normalizeHistoryFilter(applied, currencies);
          ref.read(historyFilterProvider.notifier).apply(normalized);
        },
      ),
    );
  }

  Future<void> _showFreeHistoryPlusSheet(
    BuildContext context, {
    required int freeDays,
    required int plusDays,
    required NumberFormat currency,
  }) async {
    final shouldUpgrade = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
      builder: (ctx) => FreeHistoryPlusSheet(
        freeDays: freeDays,
        plusDays: plusDays,
        currency: currency,
      ),
    );
    if (shouldUpgrade == true && context.mounted) {
      context.goNamed(Routes.settingsName);
    }
  }
}

class _HistorySwipeBackground extends StatelessWidget {
  const _HistorySwipeBackground();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      alignment: Alignment.centerRight,
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: BorderRadius.circular(12.r),
      ),
      child: Icon(
        Icons.delete_outline,
        color: scheme.onError,
        semanticLabel: AppL10n.of(context).deleteBillAction,
        size: 24.r,
      ),
    );
  }
}

class _PaginationInfoLabel extends StatelessWidget {
  const _PaginationInfoLabel({
    required this.shown,
    required this.total,
    required this.hasMore,
    required this.isLoadingMore,
    required this.loadMoreFailed,
    required this.filtered,
  });

  final int shown;
  final int total;
  final bool hasMore;
  final bool isLoadingMore;
  final bool loadMoreFailed;
  final bool filtered;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final effectiveTotal = total < shown ? shown : total;
    final base = filtered
        ? l10n.historyFilterCount(shown, effectiveTotal)
        : l10n.historyPaginationShowing(shown, effectiveTotal);
    final allShown = !hasMore && !isLoadingMore && !loadMoreFailed;
    final text = allShown ? '$base · ${l10n.historyPaginationAllShown}' : base;
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 0),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.sp, color: scheme.onSurfaceVariant),
      ),
    );
  }
}
