import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/bill_template.dart';
import 'package:bagistruk/domain/entities/deleted_bill.dart';
import 'package:bagistruk/domain/entities/history_bill_page.dart';
import 'package:bagistruk/domain/entities/history_summary.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/entities/shared_bill.dart';
import 'package:bagistruk/domain/repositories/i_bill_repository.dart';
import 'package:bagistruk/presentation/bills/providers/bill_list_notifier.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/history/providers/history_list_notifier.dart';
import 'package:bagistruk/presentation/insights/providers/monthly_spending_insight_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBillRepository implements IBillRepository {
  int listHistoryCalls = 0;
  int listDeletedCalls = 0;
  final List<String> restoredIds = [];
  Result<void> restoreResult = const Result.success(null);

  @override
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
  }) async {
    listHistoryCalls++;
    return const Result.success(HistoryBillPage(bills: [], hasMore: false));
  }

  @override
  Future<Result<HistorySummary>> getHistorySummary({
    required DateTime createdAfter,
    String? query,
    String? category,
  }) async => const Result.success(
    HistorySummary(
      totalBillCount: 0,
      availableCurrencies: [],
      outstanding: [],
    ),
  );

  @override
  Future<Result<List<DeletedBill>>> listDeletedBills() async {
    listDeletedCalls++;
    return const Result.success([]);
  }

  @override
  Future<Result<void>> restoreDeletedBill(String id) async {
    restoredIds.add(id);
    return restoreResult;
  }

  @override
  Future<Result<List<Bill>>> listBills({DateTime? createdAfter}) async =>
      const Result.success([]);

  @override
  Future<Result<Bill>> getBill(String id) => throw UnimplementedError();

  @override
  Future<Result<int>> checkManualBillLimit() => throw UnimplementedError();

  @override
  Future<Result<Bill>> createBill(Bill bill) => throw UnimplementedError();

  @override
  Future<Result<String>> createBillWithItems(Bill bill, List<Item> items) =>
      throw UnimplementedError();

  @override
  Future<Result<String>> duplicateBill(String billId) =>
      throw UnimplementedError();

  @override
  Future<Result<Bill>> updateBill(Bill bill) => throw UnimplementedError();

  @override
  Future<Result<void>> deleteBill(String id) => throw UnimplementedError();

  @override
  Future<Result<List<Item>>> listItems(String billId) =>
      throw UnimplementedError();

  @override
  Future<Result<List<Item>>> upsertItems(List<Item> items) =>
      throw UnimplementedError();

  @override
  Future<Result<List<Participant>>> listParticipants(String billId) =>
      throw UnimplementedError();

  @override
  Future<Result<Participant>> upsertParticipant(Participant participant) =>
      throw UnimplementedError();

  @override
  Future<Result<void>> deleteParticipant(String participantId) =>
      throw UnimplementedError();

  @override
  Future<Result<List<Assignment>>> listAssignments(String billId) =>
      throw UnimplementedError();

  @override
  Future<Result<List<Assignment>>> replaceAssignments(
    String billId,
    List<Assignment> assignments,
  ) => throw UnimplementedError();

  @override
  Future<Result<void>> ensureSignedIn() async => const Result.success(null);

  @override
  Future<Result<BillShareLink>> createShareToken({
    required String billId,
    required String tokenHash,
  }) => throw UnimplementedError();

  @override
  Future<Result<BillShareLink?>> getActiveShareToken(String billId) =>
      throw UnimplementedError();

  @override
  Future<Result<void>> revokeShareToken(String tokenId) =>
      throw UnimplementedError();

  @override
  Future<Result<ShareQuota?>> getShareQuota() => throw UnimplementedError();

  @override
  Future<Result<SharedBill?>> resolveShareToken(String tokenHash) =>
      throw UnimplementedError();

  @override
  Future<Result<List<BillTemplate>>> listTemplates() =>
      throw UnimplementedError();

  @override
  Future<Result<String>> createTemplateFromBill({
    required String billId,
    required String name,
  }) => throw UnimplementedError();

  @override
  Future<Result<String>> instantiateTemplate(String templateId) =>
      throw UnimplementedError();

  @override
  Future<Result<void>> deleteTemplate(String templateId) =>
      throw UnimplementedError();
}

const _plusStatus = OcrCreditStatus(
  planCode: 'plus',
  balance: 10,
  monthlyAllowance: 50,
  adsEnabled: false,
  plusFeaturesEnabled: true,
);

Future<void> _settleAsyncWork() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
}

void main() {
  late ProviderContainer container;
  late _FakeBillRepository fakeRepo;
  late int insightBuildCount;

  final insightQuery = (
    month: DateTime(2026, 7),
    currencyCode: 'IDR',
    category: null,
  );

  setUp(() {
    fakeRepo = _FakeBillRepository();
    insightBuildCount = 0;
    container = ProviderContainer(
      overrides: [
        billRepositoryProvider.overrideWithValue(fakeRepo),
        ocrCreditStatusProvider.overrideWithValue(
          const AsyncValue.data(_plusStatus),
        ),
        monthlySpendingInsightProvider.overrideWith((ref, query) async {
          insightBuildCount++;
          return null;
        }),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  group('DeletedBillListNotifier.restoreBill', () {
    test(
      'invalidates historyListProvider and monthlySpendingInsightProvider on success',
      () async {
        final historySub = container.listen(
          historyListProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final insightSub = container.listen(
          monthlySpendingInsightProvider(insightQuery),
          (_, _) {},
          fireImmediately: true,
        );
        final deletedSub = container.listen(
          deletedBillListProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          historySub.close();
          insightSub.close();
          deletedSub.close();
        });

        await _settleAsyncWork();
        expect(fakeRepo.listHistoryCalls, greaterThanOrEqualTo(1));
        expect(insightBuildCount, 1);

        final historyCallsBefore = fakeRepo.listHistoryCalls;
        final insightCallsBefore = insightBuildCount;
        final deletedCallsBefore = fakeRepo.listDeletedCalls;

        final res = await container
            .read(deletedBillListProvider.notifier)
            .restoreBill('bill-42');
        await _settleAsyncWork();

        expect(res, isA<Success<void>>());
        expect(fakeRepo.restoredIds, ['bill-42']);
        expect(fakeRepo.listHistoryCalls, greaterThan(historyCallsBefore));
        expect(insightBuildCount, greaterThan(insightCallsBefore));
        expect(fakeRepo.listDeletedCalls, greaterThan(deletedCallsBefore));
      },
    );

    test(
      'does not invalidate historyListProvider or monthlySpendingInsightProvider on failure',
      () async {
        fakeRepo.restoreResult = const Result.failure(
          Failure.network('offline'),
        );

        final historySub = container.listen(
          historyListProvider,
          (_, _) {},
          fireImmediately: true,
        );
        final insightSub = container.listen(
          monthlySpendingInsightProvider(insightQuery),
          (_, _) {},
          fireImmediately: true,
        );
        final deletedSub = container.listen(
          deletedBillListProvider,
          (_, _) {},
          fireImmediately: true,
        );
        addTearDown(() {
          historySub.close();
          insightSub.close();
          deletedSub.close();
        });

        await _settleAsyncWork();
        final historyCallsBefore = fakeRepo.listHistoryCalls;
        final insightCallsBefore = insightBuildCount;

        final res = await container
            .read(deletedBillListProvider.notifier)
            .restoreBill('bill-99');
        await _settleAsyncWork();

        expect(res, isA<ResultFailure<void>>());
        expect(fakeRepo.listHistoryCalls, historyCallsBefore);
        expect(insightBuildCount, insightCallsBefore);
      },
    );
  });
}
