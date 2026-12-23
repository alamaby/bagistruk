import '../../core/error/result.dart';
import '../entities/assignment.dart';
import '../entities/bill.dart';
import '../entities/bill_template.dart';
import '../entities/deleted_bill.dart';
import '../entities/history_bill_page.dart';
import '../entities/history_summary.dart';
import '../entities/item.dart';
import '../entities/participant.dart';
import '../entities/shared_bill.dart';

abstract interface class IBillRepository {
  Future<Result<List<Bill>>> listBills({DateTime? createdAfter});

  Future<Result<HistoryBillPage>> listHistoryBillsPage({
    required DateTime createdAfter,
    required int limit,
    required String sort,
    String? currencyCode,
    String? paymentStatus,
    String? cursorSortValue,
    DateTime? cursorCreatedAt,
    String? cursorId,
    String? query,
    String? category,
  });

  Future<Result<HistorySummary>> getHistorySummary({
    required DateTime createdAfter,
    String? query,
    String? category,
  });
  Future<Result<Bill>> getBill(String id);
  Future<Result<Bill>> createBill(Bill bill);
  Future<Result<String>> createBillWithItems(Bill bill, List<Item> items);
  Future<Result<String>> duplicateBill(String billId);

  /// Manual-bill daily quota pre-check (Free 1/hari, Plus 10/hari via
  /// `app_limits`). Returns remaining quota; the RPC raises
  /// `manual_bill_limit` (P0001) when exhausted.
  Future<Result<int>> checkManualBillLimit();
  Future<Result<Bill>> updateBill(Bill bill);
  Future<Result<void>> deleteBill(String id);
  Future<Result<void>> restoreDeletedBill(String id);
  Future<Result<List<DeletedBill>>> listDeletedBills();

  Future<Result<List<Item>>> listItems(String billId);
  Future<Result<List<Item>>> upsertItems(List<Item> items);

  Future<Result<List<Participant>>> listParticipants(String billId);
  Future<Result<Participant>> upsertParticipant(Participant participant);
  Future<Result<void>> deleteParticipant(String participantId);

  Future<Result<List<Assignment>>> listAssignments(String billId);
  Future<Result<List<Assignment>>> replaceAssignments(
    String billId,
    List<Assignment> assignments,
  );

  /// Idempotent session guard. Ensures a valid Supabase user session is
  /// available before write operations that require RLS authorization.
  Future<Result<void>> ensureSignedIn();

  /// Share-link (M2/F5): create a token (server auto-revokes older actives
  /// per the global quota — Free 1/user, Plus 5/user FIFO — and reports how
  /// many died via [BillShareLink.revokedCount]), revoke it, read the global
  /// quota for pre-create warnings, or resolve it publicly (no login).
  Future<Result<BillShareLink>> createShareToken({
    required String billId,
    required String tokenHash,
  });

  /// Returns the newest active (non-revoked, non-expired) share token for
  /// [billId], or `null` when none exists.
  Future<Result<BillShareLink?>> getActiveShareToken(String billId);
  Future<Result<void>> revokeShareToken(String tokenId);
  Future<Result<ShareQuota?>> getShareQuota();
  Future<Result<SharedBill?>> resolveShareToken(String tokenHash);

  /// M4/F12 bill templates (fase 1, tanpa grup). Server enforces Free max 5
  /// and snapshot validation; the client passes names/ids through.
  Future<Result<List<BillTemplate>>> listTemplates();
  Future<Result<String>> createTemplateFromBill({
    required String billId,
    required String name,
  });
  Future<Result<String>> instantiateTemplate(String templateId);
  Future<Result<void>> deleteTemplate(String templateId);
}
