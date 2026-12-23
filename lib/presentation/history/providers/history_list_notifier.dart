import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/billing/plus_feature_limits.dart';
import '../../../core/error/failure.dart';
import '../../../core/error/result.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/bill_payment_status.dart';
import '../../../domain/entities/history_bill.dart';
import '../../../domain/entities/history_bill_page.dart';
import '../../../domain/entities/history_cursor.dart';
import '../../../domain/entities/history_summary.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';
import 'history_filter_notifier.dart';

part 'history_list_notifier.freezed.dart';
part 'history_list_notifier.g.dart';

@freezed
abstract class HistoryListState with _$HistoryListState {
  const factory HistoryListState({
    @Default([]) List<HistoryBill> items,
    HistoryCursor? nextCursor,
    HistorySummary? summary,
    @Default(false) bool hasMore,
    @Default(false) bool isLoadingInitial,
    @Default(false) bool isLoadingMore,
    Failure? initialFailure,
    Failure? loadMoreFailure,
  }) = _HistoryListState;

  const HistoryListState._();
}

@riverpod
class HistoryListNotifier extends _$HistoryListNotifier {
  /// Cached summary. Persisted across `build()` invocations so that amount-sort
  /// normalization sees the same currency list as before the filter change.
  HistorySummary? _lastSummary;

  /// Monotonically increasing generation for first-page loads (initial load,
  /// filter change, and manual refresh). Responses whose captured id no longer
  /// matches are stale and must not overwrite newer state.
  int _firstPageRequestId = 0;

  @override
  HistoryListState build() {
    ref.watch(historyFilterProvider);
    ref.watch(ocrCreditStatusProvider);
    final requestId = ++_firstPageRequestId;
    Future<void>.microtask(() => _loadFirstPage(requestId));
    return HistoryListState(
      isLoadingInitial: true,
      summary: _lastSummary,
    );
  }

  Future<void> _loadFirstPage(int requestId) async {
    if (!ref.mounted || requestId != _firstPageRequestId) return;
    state = state.copyWith(
      isLoadingInitial: true,
      initialFailure: null,
      loadMoreFailure: null,
    );
    final failure = await _fetchPage(
      cursor: null,
      append: false,
      requestId: requestId,
    );
    if (!ref.mounted || requestId != _firstPageRequestId) return;
    state = state.copyWith(isLoadingInitial: false, initialFailure: failure);
  }

  Future<void> refresh() async {
    final requestId = ++_firstPageRequestId;
    state = state.copyWith(
      isLoadingInitial: true,
      initialFailure: null,
      loadMoreFailure: null,
    );
    final failure = await _fetchPage(
      cursor: null,
      append: false,
      requestId: requestId,
    );
    if (!ref.mounted || requestId != _firstPageRequestId) return;
    // Business rule: preserve existing loaded bills if pull-to-refresh fails,
    // but surface `initialFailure` when the list is empty so Retry on an error
    // screen never collapses into a misleading empty state.
    state = state.copyWith(
      isLoadingInitial: false,
      initialFailure: state.items.isEmpty ? failure : null,
    );
    if (failure == null) {
      ref.invalidate(monthlySpendingInsightProvider);
    }
  }

  Future<void> loadMore() async {
    if (state.isLoadingMore ||
        state.isLoadingInitial ||
        !state.hasMore ||
        state.nextCursor == null) {
      return;
    }
    final generation = _firstPageRequestId;
    state = state.copyWith(isLoadingMore: true, loadMoreFailure: null);
    final failure = await _fetchPage(
      cursor: state.nextCursor!,
      append: true,
      requestId: generation,
    );
    if (!ref.mounted || generation != _firstPageRequestId) return;
    state = state.copyWith(isLoadingMore: false, loadMoreFailure: failure);
  }

  /// Deletes a bill. Returns `true` on success, `false` when sign-in or the
  /// delete fails, so the caller can surface feedback instead of silently
  /// leaving the row in place.
  Future<bool> deleteBill(String billId) async {
    final repo = ref.read(billRepositoryProvider);
    final authRes = await repo.ensureSignedIn();
    if (!ref.mounted) return false;
    if (authRes is ResultFailure) return false;
    final result = await repo.deleteBill(billId);
    if (!ref.mounted) return false;
    if (result is ResultFailure) return false;

    state = state.copyWith(
      items: state.items.where((b) => b.id != billId).toList(growable: false),
    );
    await _updateSummary();
    if (!ref.mounted) return true;
    ref.invalidate(monthlySpendingInsightProvider);
    return true;
  }

  Future<void> _updateSummary({int? requestId}) async {
    if (!ref.mounted) return;
    final creditStatusAsync = ref.read(ocrCreditStatusProvider);
    final creditStatus = switch (creditStatusAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final historyDays = PlusFeatureLimits.historyDays(
      planCode: creditStatus?.planCode,
    );
    if (historyDays <= 0) return;
    final createdAfter = PlusFeatureLimits.historyCutoff(
      planCode: creditStatus?.planCode,
      now: DateTime.now(),
    );
    if (createdAfter == null) return;

    final filter = ref.read(historyFilterProvider);
    final repo = ref.read(billRepositoryProvider);
    final result = await repo.getHistorySummary(
      createdAfter: createdAfter,
      query: filter.effectiveQuery,
      category: filter.category,
    );
    if (!ref.mounted) return;
    if (requestId != null && requestId != _firstPageRequestId) return;
    if (result is Success<HistorySummary>) {
      _lastSummary = result.data;
      state = state.copyWith(summary: result.data);
    }
  }

  /// Loads one page. Returns the real [Failure] from the repository (or null
  /// on success) so the UI can distinguish "no connection" from "server error"
  /// instead of showing one generic message for every failure mode.
  Future<Failure?> _fetchPage({
    required HistoryCursor? cursor,
    required bool append,
    int? requestId,
  }) async {
    final filter = ref.read(historyFilterProvider);
    final creditStatusAsync = ref.read(ocrCreditStatusProvider);
    final creditStatus = switch (creditStatusAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final historyDays = PlusFeatureLimits.historyDays(
      planCode: creditStatus?.planCode,
    );
    if (historyDays <= 0) {
      _lastSummary = null;
      state = state.copyWith(items: [], hasMore: false, summary: null);
      return null;
    }

    final createdAfter = PlusFeatureLimits.historyCutoff(
      planCode: creditStatus?.planCode,
      now: DateTime.now(),
    );
    if (createdAfter == null) {
      state = state.copyWith(items: [], hasMore: false);
      return null;
    }

    final availableCurrencies =
        _lastSummary?.availableCurrencies ?? const <String>[];
    final normalized = normalizeHistoryFilter(filter, availableCurrencies);

    final repo = ref.read(billRepositoryProvider);
    final pageFuture = repo.listHistoryBillsPage(
      createdAfter: createdAfter,
      limit: 25,
      sort: _sortValue(normalized.sort),
      currencyCode: normalized.currencyCode,
      paymentStatus: normalized.paymentStatus != null
          ? _statusValue(normalized.paymentStatus!)
          : null,
      cursorSortValue: cursor?.sortValue,
      cursorCreatedAt: cursor?.createdAt,
      cursorId: cursor?.id,
      query: normalized.effectiveQuery,
      category: normalized.category,
    );
    // Start summary concurrently with the first page so initial load and
    // filter changes pay 1 RTT instead of 2 sequential round-trips.
    final summaryFuture = !append
        ? repo.getHistorySummary(
            createdAfter: createdAfter,
            query: filter.effectiveQuery,
            category: filter.category,
          )
        : null;

    final result = await pageFuture;

    if (!ref.mounted) {
      summaryFuture?.ignore();
      return null;
    }
    if (result case ResultFailure(:final failure)) {
      // Do not apply summary when the page load failed so `state.summary` and
      // `_lastSummary` never diverge from the visible list; discard quietly
      // to prevent unhandled async errors.
      summaryFuture?.ignore();
      return failure;
    }
    if (requestId != null && requestId != _firstPageRequestId) {
      summaryFuture?.ignore();
      return null;
    }

    final data = (result as Success<HistoryBillPage>).data;
    final existingIds = append
        ? state.items.map((b) => b.id).toSet()
        : const <String>{};
    final newItems = data.bills
        .where((b) => !existingIds.contains(b.id))
        .toList();
    final updatedItems = append ? [...state.items, ...newItems] : data.bills;
    state = state.copyWith(
      items: updatedItems,
      nextCursor: data.nextCursor,
      hasMore: data.hasMore,
    );

    if (summaryFuture != null) {
      final summaryRes = await summaryFuture;
      if (!ref.mounted) return null;
      if (requestId != null && requestId != _firstPageRequestId) return null;
      if (summaryRes is Success<HistorySummary>) {
        _lastSummary = summaryRes.data;
        state = state.copyWith(summary: summaryRes.data);
      }
    }

    return null;
  }

  static String _sortValue(HistorySort sort) => sort.name;
  static String _statusValue(BillPaymentStatus status) => status.name;
}
