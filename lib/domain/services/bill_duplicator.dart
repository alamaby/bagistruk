import '../../core/error/failure.dart';
import '../../core/error/result.dart';
import '../repositories/i_bill_repository.dart';

/// M4/F12 bill duplication backed by the atomic `public.duplicate_bill` RPC.
///
/// Server-side transaction clones the bill header, items, participants (with
/// settlement reset), and remapped item assignments (preserving `share_weight`)
/// in a single round-trip with fresh IDs, `createdAt` now, and cleared
/// `receiptDate`.
class BillDuplicator {
  BillDuplicator(this._repo);
  final IBillRepository _repo;

  /// Duplicates [billId] and returns the new bill's id.
  Future<Result<String>> duplicate(String billId) async {
    final res = await _repo.duplicateBill(billId);
    if (res is ResultFailure<String> &&
        res.failure.toString().toLowerCase().contains('empty_bill')) {
      // Business rule: preserve the existing `empty_bill` sentinel failure
      // when the server rejects duplicating a bill that has no items.
      return const Result.failure(Failure.unknown('empty_bill', null));
    }
    return res;
  }
}
