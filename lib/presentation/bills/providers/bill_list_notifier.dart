import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/error/failure.dart';
import '../../../core/error/result.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/deleted_bill.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';

part 'bill_list_notifier.g.dart';

@riverpod
class DeletedBillListNotifier extends _$DeletedBillListNotifier {
  @override
  Future<List<DeletedBill>> build() async {
    final repo = ref.watch(billRepositoryProvider);
    final creditStatus = await ref.watch(ocrCreditStatusProvider.future);
    if (!(creditStatus?.isPlus ?? false)) return const [];

    final result = await repo.listDeletedBills();
    return switch (result) {
      Success(:final data) => data,
      ResultFailure(:final failure) => throw _FailureException(failure),
    };
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => build());
  }

  Future<Result<void>> restoreBill(String id) async {
    final repo = ref.read(billRepositoryProvider);
    final result = await repo.restoreDeletedBill(id);
    if (result is Success<void>) {
      // Business rule: a restored bill must immediately reappear in the
      // History screen and recalculate monthly spending insights.
      ref.invalidate(historyListProvider);
      ref.invalidate(monthlySpendingInsightProvider);
      await refresh();
    }
    return result;
  }
}

/// Internal — repository [Failure] wrapped so [AsyncValue] error channel keeps
/// the typed failure intact instead of stringifying it.
class _FailureException implements Exception {
  _FailureException(this.failure);
  final Failure failure;
  @override
  String toString() => failure.toString();
}
