import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/datasources/auth_remote_datasource.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/data/services/saved_participants_cache.dart';
import 'package:bagistruk/domain/entities/auth_snapshot.dart';
import 'package:bagistruk/domain/entities/deleted_bill.dart';
import 'package:bagistruk/domain/entities/history_bill_page.dart';
import 'package:bagistruk/domain/entities/history_summary.dart';
import 'package:bagistruk/domain/entities/monthly_spending_insight.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/saved_participant.dart';
import 'package:bagistruk/domain/entities/user_profile.dart';
import 'package:bagistruk/domain/repositories/i_auth_repository.dart';
import 'package:bagistruk/domain/repositories/i_bill_repository.dart';
import 'package:bagistruk/domain/repositories/i_profile_repository.dart';
import 'package:bagistruk/presentation/auth/providers/auth_providers.dart';
import 'package:bagistruk/presentation/bills/providers/bill_list_notifier.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/history/providers/history_list_notifier.dart';
import 'package:bagistruk/presentation/insights/providers/monthly_spending_insight_provider.dart';
import 'package:bagistruk/presentation/settings/providers/profile_notifier.dart';
import 'package:bagistruk/presentation/settings/providers/settings_actions.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthRepository extends Fake implements IAuthRepository {
  _FakeAuthRepository({this.userId = 'user-1'});

  String? userId;
  int signOutCalls = 0;
  int deleteAccountCalls = 0;
  Result<void> signOutResult = const Result.success(null);
  Result<void> deleteAccountResult = const Result.success(null);

  @override
  String? get currentUserId => userId;

  @override
  Future<Result<void>> signOut() async {
    signOutCalls++;
    return signOutResult;
  }

  @override
  Future<Result<void>> deleteAccount() async {
    deleteAccountCalls++;
    return deleteAccountResult;
  }
}

class _FakeAuthRemoteDataSource extends Fake implements AuthRemoteDataSource {
  int ensureSignedInCalls = 0;
  Object? ensureSignedInError;

  @override
  Future<String> ensureSignedIn() async {
    ensureSignedInCalls++;
    final error = ensureSignedInError;
    if (error != null) throw error;
    return 'anon-new';
  }
}

class _FakeSavedParticipantsCache extends Fake
    implements SavedParticipantsCache {
  final List<String> clearedUserIds = [];

  @override
  Future<void> clear(String userId) async {
    clearedUserIds.add(userId);
  }

  @override
  Future<List<SavedParticipant>> readAll(String userId) async => const [];
}

class _FakeProfileRepository extends Fake implements IProfileRepository {
  int getCurrentProfileCalls = 0;
  int getOcrCreditStatusCalls = 0;
  int getMonthlyInsightCalls = 0;

  @override
  Future<Result<UserProfile>> getCurrentProfile() async {
    getCurrentProfileCalls++;
    return const Result.success(
      UserProfile(id: 'user-1', isAnonymous: false),
    );
  }

  @override
  Future<Result<OcrCreditStatus>> getOcrCreditStatus() async {
    getOcrCreditStatusCalls++;
    return const Result.success(
      OcrCreditStatus(
        planCode: 'plus',
        balance: 10,
        monthlyAllowance: 50,
        adsEnabled: false,
        plusFeaturesEnabled: true,
      ),
    );
  }

  @override
  Future<Result<MonthlySpendingInsight>> getMonthlySpendingInsight({
    required DateTime month,
    required String currencyCode,
    String? category,
  }) async {
    getMonthlyInsightCalls++;
    return Result.success(
      MonthlySpendingInsight(
        planCode: 'plus',
        isPlus: true,
        monthStart: DateTime(month.year, month.month),
        totalAmount: 0,
        billCount: 0,
        averageBillAmount: 0,
        previousMonthTotal: 0,
        monthOverMonthPercent: null,
        outstandingAmount: 0,
        topMerchants: const [],
        monthlyTrend: const [],
        byCategory: const [],
      ),
    );
  }
}

class _FakeBillRepository extends Fake implements IBillRepository {
  int listHistoryCalls = 0;
  int listDeletedCalls = 0;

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
}

final _insightQuery = (
  month: DateTime(2026, 7),
  currencyCode: 'IDR',
  category: null,
);

void main() {
  late _FakeAuthRepository fakeAuthRepo;
  late _FakeAuthRemoteDataSource fakeAuthDs;
  late _FakeSavedParticipantsCache fakeCache;
  late _FakeProfileRepository fakeProfileRepo;
  late _FakeBillRepository fakeBillRepo;

  setUp(() {
    fakeAuthRepo = _FakeAuthRepository(userId: 'user-1');
    fakeAuthDs = _FakeAuthRemoteDataSource();
    fakeCache = _FakeSavedParticipantsCache();
    fakeProfileRepo = _FakeProfileRepository();
    fakeBillRepo = _FakeBillRepository();
  });

  Future<WidgetRef> pumpHost(WidgetTester tester) async {
    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(
            (ref) => Stream.value(
              const AuthSnapshot(
                userId: 'user-1',
                isAnonymous: false,
                emailConfirmed: true,
              ),
            ),
          ),
          authRepositoryProvider.overrideWithValue(fakeAuthRepo),
          authRemoteDataSourceProvider.overrideWithValue(fakeAuthDs),
          savedParticipantsCacheProvider.overrideWith((ref) async => fakeCache),
          profileRepositoryProvider.overrideWithValue(fakeProfileRepo),
          billRepositoryProvider.overrideWithValue(fakeBillRepo),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            capturedRef = ref;
            // Watch all five user-scoped providers so invalidations trigger
            // observable rebuilds.
            ref.watch(profileProvider);
            ref.watch(historyListProvider);
            ref.watch(deletedBillListProvider);
            ref.watch(monthlySpendingInsightProvider(_insightQuery));
            ref.watch(ocrCreditStatusProvider);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return capturedRef;
  }

  group('performLogout', () {
    testWidgets(
      'completes cleanly when ensureSignedIn throws offline, clears cache, and invalidates user-scoped providers',
      (tester) async {
        fakeAuthDs.ensureSignedInError = Exception('SocketException: offline');

        final ref = await pumpHost(tester);
        final profileBefore = fakeProfileRepo.getCurrentProfileCalls;
        final creditsBefore = fakeProfileRepo.getOcrCreditStatusCalls;
        final insightBefore = fakeProfileRepo.getMonthlyInsightCalls;
        final historyBefore = fakeBillRepo.listHistoryCalls;
        final deletedBefore = fakeBillRepo.listDeletedCalls;

        final res = await performLogout(ref);
        await tester.pumpAndSettle();

        expect(res, isA<Success<void>>());
        expect(fakeAuthRepo.signOutCalls, 1);
        expect(fakeAuthDs.ensureSignedInCalls, 1);
        expect(fakeCache.clearedUserIds, ['user-1']);
        expect(
          fakeProfileRepo.getCurrentProfileCalls,
          greaterThan(profileBefore),
        );
        expect(
          fakeProfileRepo.getOcrCreditStatusCalls,
          greaterThan(creditsBefore),
        );
        expect(
          fakeProfileRepo.getMonthlyInsightCalls,
          greaterThan(insightBefore),
        );
        expect(fakeBillRepo.listHistoryCalls, greaterThan(historyBefore));
        expect(fakeBillRepo.listDeletedCalls, greaterThan(deletedBefore));
      },
    );
  });

  group('performDeleteAccount', () {
    testWidgets(
      'clears saved participants cache and invalidates user-scoped providers on success',
      (tester) async {
        final ref = await pumpHost(tester);
        final profileBefore = fakeProfileRepo.getCurrentProfileCalls;
        final creditsBefore = fakeProfileRepo.getOcrCreditStatusCalls;
        final insightBefore = fakeProfileRepo.getMonthlyInsightCalls;
        final historyBefore = fakeBillRepo.listHistoryCalls;
        final deletedBefore = fakeBillRepo.listDeletedCalls;

        final res = await performDeleteAccount(ref);
        await tester.pumpAndSettle();

        expect(res, isA<Success<void>>());
        expect(fakeAuthRepo.deleteAccountCalls, 1);
        expect(fakeCache.clearedUserIds, ['user-1']);
        expect(
          fakeProfileRepo.getCurrentProfileCalls,
          greaterThan(profileBefore),
        );
        expect(
          fakeProfileRepo.getOcrCreditStatusCalls,
          greaterThan(creditsBefore),
        );
        expect(
          fakeProfileRepo.getMonthlyInsightCalls,
          greaterThan(insightBefore),
        );
        expect(fakeBillRepo.listHistoryCalls, greaterThan(historyBefore));
        expect(fakeBillRepo.listDeletedCalls, greaterThan(deletedBefore));
      },
    );

    testWidgets(
      'does not wipe caches or invalidate providers when deletion fails',
      (tester) async {
        fakeAuthRepo.deleteAccountResult = const Result.failure(
          Failure.server(code: 500, message: 'server error'),
        );

        final ref = await pumpHost(tester);
        final profileBefore = fakeProfileRepo.getCurrentProfileCalls;
        final creditsBefore = fakeProfileRepo.getOcrCreditStatusCalls;
        final insightBefore = fakeProfileRepo.getMonthlyInsightCalls;
        final historyBefore = fakeBillRepo.listHistoryCalls;
        final deletedBefore = fakeBillRepo.listDeletedCalls;

        final res = await performDeleteAccount(ref);
        await tester.pumpAndSettle();

        expect(res, isA<ResultFailure<void>>());
        expect(fakeAuthRepo.deleteAccountCalls, 1);
        expect(fakeCache.clearedUserIds, isEmpty);
        expect(fakeProfileRepo.getCurrentProfileCalls, profileBefore);
        expect(fakeProfileRepo.getOcrCreditStatusCalls, creditsBefore);
        expect(fakeProfileRepo.getMonthlyInsightCalls, insightBefore);
        expect(fakeBillRepo.listHistoryCalls, historyBefore);
        expect(fakeBillRepo.listDeletedCalls, deletedBefore);
      },
    );
  });
}
