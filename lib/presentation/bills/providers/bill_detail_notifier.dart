import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/error/failure.dart';
import '../../../core/error/result.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/assignment.dart';
import '../../../domain/entities/bill.dart';
import '../../../domain/entities/item.dart';
import '../../../domain/entities/participant.dart';
import '../../../domain/services/bill_calculator.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';
import 'split_notifier.dart' show ParticipantTotal;

part 'bill_detail_notifier.freezed.dart';
part 'bill_detail_notifier.g.dart';

@freezed
abstract class BillDetailState with _$BillDetailState {
  const factory BillDetailState({
    required Bill bill,
    required List<Item> items,
    required List<Participant> participants,
    required List<Assignment> assignments,
  }) = _BillDetailState;

  const BillDetailState._();

  int get paidCount => participants.where((p) => p.isPaid).length;

  /// Per-participant proportional totals. Delegates to
  /// [BillCalculator.calculateBreakdown], the same code path the split screen
  /// uses, so the two screens can never disagree on money.
  List<ParticipantTotal> calculateTotals() {
    final breakdown = const BillCalculator().calculateBreakdown(
      items: items,
      assignments: assignments,
      participants: participants,
      tax: bill.tax,
      service: bill.service,
      totalAmount: bill.totalAmount,
      currencyCode: bill.currencyCode,
    );
    return [
      for (final b in breakdown)
        ParticipantTotal(
          participantId: b.participantId,
          subtotal: b.subtotal,
          tax: b.tax,
          service: b.service,
          total: b.total,
        ),
    ];
  }
}

/// Loads the bill graph for the detail screen and exposes the settlement
/// toggle. Strategy: optimistic UI update; on persist failure roll back to the
/// previous state. After a successful participant update, evaluate whether
/// the whole bill should flip `is_settled`.
@riverpod
class BillDetailNotifier extends _$BillDetailNotifier {
  @override
  Future<BillDetailState> build(String billId) async {
    final repo = ref.watch(billRepositoryProvider);

    // Fetch the 4 independent bill-graph tables concurrently to cut
    // screen-open latency from 4 sequential RTTs to 1.
    final (billRes, itemsRes, participantsRes, assignmentsRes) = await (
      repo.getBill(billId),
      repo.listItems(billId),
      repo.listParticipants(billId),
      repo.listAssignments(billId),
    ).wait;

    final bill = _unwrap(billRes);
    final items = _unwrap(itemsRes);
    final participants = _unwrap(participantsRes);
    final assignments = _unwrap(assignmentsRes);

    return BillDetailState(
      bill: bill,
      items: items,
      participants: participants,
      assignments: assignments,
    );
  }

  /// Renames the bill (used after duplication and anywhere a title edit is
  /// needed). Optimistic UI update with rollback on persist failure; empty
  /// titles are rejected by the caller (dialog validation), and a no-op
  /// rename (unchanged title) short-circuits without a network call.
  Future<BillDetailActionError?> renameBill(String title) async {
    final s = state.value;
    if (s == null) {
      return const BillDetailActionError(
        BillDetailActionErrorKind.stateNotReady,
      );
    }
    final next = title.trim();
    if (next.isEmpty || next == s.bill.title) return null;

    final previousTitle = s.bill.title;
    final updated = s.bill.copyWith(title: next);
    state = AsyncData(s.copyWith(bill: updated));
    final repo = ref.read(billRepositoryProvider);
    final res = await repo.updateBill(updated);
    if (!ref.mounted) return null;
    final cur = state.value;
    if (res is ResultFailure<Bill>) {
      // Roll back only the title on live state so concurrent payment toggles
      // or other edits made during the rename request stay intact.
      if (cur != null) {
        state = AsyncData(
          cur.copyWith(bill: cur.bill.copyWith(title: previousTitle)),
        );
      }
      return BillDetailActionError(
        BillDetailActionErrorKind.saveStatusFailed,
        res.failure.toString(),
      );
    }
    if (res is Success<Bill> && cur != null) {
      state = AsyncData(cur.copyWith(bill: res.data));
    }
    return null;
  }

  Future<BillDetailActionError?> toggleParticipantPaymentStatus(
    String participantId,
  ) async {
    final s = state.value;
    if (s == null) {
      return const BillDetailActionError(
        BillDetailActionErrorKind.stateNotReady,
      );
    }

    final idx = s.participants.indexWhere((p) => p.id == participantId);
    if (idx < 0) {
      return const BillDetailActionError(BillDetailActionErrorKind.notFound);
    }
    final old = s.participants[idx];
    final updated = old.copyWith(
      isPaid: !old.isPaid,
      paidAt: !old.isPaid ? DateTime.now() : null,
    );
    final nextList = [...s.participants]..[idx] = updated;

    state = AsyncData(s.copyWith(participants: nextList));

    final repo = ref.read(billRepositoryProvider);
    final res = await repo.upsertParticipant(updated);
    if (!ref.mounted) return null;
    if (res is ResultFailure<Participant>) {
      // Roll back only the failed participant in live state so concurrent
      // payment toggles on other participants are preserved.
      final cur = state.value;
      if (cur != null) {
        state = AsyncData(
          cur.copyWith(
            participants: cur.participants
                .map((p) => p.id == participantId ? old : p)
                .toList(),
          ),
        );
      }
      return BillDetailActionError(
        BillDetailActionErrorKind.saveStatusFailed,
        res.failure.toString(),
      );
    }

    // Recompute settlement status from the live post-await participant list so
    // rapid concurrent toggles cannot leave `bills.is_settled` out of sync.
    final cur = state.value;
    if (cur == null) return null;
    final allPaid =
        cur.participants.isNotEmpty && cur.participants.every((p) => p.isPaid);
    if (allPaid != cur.bill.isSettled) {
      final newBill = cur.bill.copyWith(isSettled: allPaid);
      final billRes = await repo.updateBill(newBill);
      if (!ref.mounted) return null;
      if (billRes is Success<Bill>) {
        final latest = state.value;
        if (latest != null) {
          state = AsyncData(latest.copyWith(bill: billRes.data));
        }
      }
    }
    // Keep History summary and Monthly Insight outstanding totals in sync
    // after payment-status mutations without requiring pull-to-refresh.
    ref.invalidate(historyListProvider);
    ref.invalidate(monthlySpendingInsightProvider);
    return null;
  }

  static T _unwrap<T>(Result<T> r) => switch (r) {
    Success(:final data) => data,
    ResultFailure(:final failure) => throw _FailureException(failure),
  };
}

class BillDetailActionError {
  const BillDetailActionError(this.kind, [this.message]);
  final BillDetailActionErrorKind kind;
  final String? message;
}

enum BillDetailActionErrorKind { notFound, saveStatusFailed, stateNotReady }

class _FailureException implements Exception {
  _FailureException(this.failure);
  final Failure failure;
  @override
  String toString() => failure.toString();
}
