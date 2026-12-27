import 'dart:async';

import 'package:bagistruk/core/format/currency_formatter.dart';
import 'package:bagistruk/data/services/settlement_reminder_service.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/entities/shared_bill.dart' as shared_bill;
import 'package:bagistruk/domain/entities/transfer_bank_info.dart';
import 'package:bagistruk/presentation/bills/providers/bill_detail_notifier.dart'
    show
        BillDetailActionError,
        BillDetailActionErrorKind,
        BillDetailNotifier,
        BillDetailState,
        billDetailFamily;
import 'package:bagistruk/presentation/bills/providers/bill_share_link_notifier.dart'
    show BillShareLink, BillShareState, billShareLinkFamily, shareQuotaProvider;
import 'package:bagistruk/presentation/bills/screens/bill_detail_screen.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/settings/providers/transfer_bank_info_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/widget_test_harness.dart';

const _billId = 'bill-detail-1';

const _freeStatus = OcrCreditStatus(
  planCode: 'free',
  balance: 5,
  monthlyAllowance: 10,
  adsEnabled: true,
  plusFeaturesEnabled: false,
);

const _freeQuotaEmpty = shared_bill.ShareQuota(
  isPlus: false,
  activeCount: 0,
  maxAllowed: 1,
);

BillDetailState _detailState({
  bool alicePaid = false,
  bool bobPaid = true,
  bool isSettled = false,
}) => BillDetailState(
  bill: Bill(
    id: _billId,
    title: 'Office Lunch',
    totalAmount: 100000,
    currencyCode: 'IDR',
    isSettled: isSettled,
    createdAt: DateTime.utc(2026, 9, 2),
  ),
  items: const [
    Item(id: 'i1', billId: _billId, name: 'Sushi', price: 60000, qty: 1),
    Item(id: 'i2', billId: _billId, name: 'Ramen', price: 40000, qty: 1),
  ],
  participants: [
    Participant(id: 'p1', billId: _billId, name: 'Alice', isPaid: alicePaid),
    Participant(id: 'p2', billId: _billId, name: 'Bob', isPaid: bobPaid),
  ],
  assignments: const [
    Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
    Assignment(id: 'a2', itemId: 'i2', participantId: 'p2'),
  ],
);

class _FakeBillDetail extends BillDetailNotifier {
  _FakeBillDetail(this._initial, {this.toggleError});

  final BillDetailState _initial;
  final BillDetailActionError? toggleError;
  final List<String> toggledParticipantIds = [];

  @override
  Future<BillDetailState> build(String billId) async => _initial;

  @override
  Future<BillDetailActionError?> toggleParticipantPaymentStatus(
    String participantId,
  ) async {
    toggledParticipantIds.add(participantId);
    if (toggleError != null) return toggleError;
    final current = state.value;
    if (current != null) {
      final nextParticipants = current.participants
          .map((p) => p.id == participantId ? p.copyWith(isPaid: !p.isPaid) : p)
          .toList();
      final allPaid = nextParticipants.every((p) => p.isPaid);
      state = AsyncData(
        current.copyWith(
          participants: nextParticipants,
          bill: current.bill.copyWith(isSettled: allPaid),
        ),
      );
    }
    return null;
  }
}

class _FakeLoadingBillDetail extends BillDetailNotifier {
  @override
  Future<BillDetailState> build(String billId) =>
      Completer<BillDetailState>().future;
}

class _FakeFlakyBillDetail extends BillDetailNotifier {
  int buildCalls = 0;
  bool shouldFail = true;

  @override
  Future<BillDetailState> build(String billId) async {
    buildCalls++;
    if (shouldFail) {
      throw Exception('network failed');
    }
    return _detailState();
  }
}

class _FakeBillShareLink extends BillShareLink {
  @override
  Future<BillShareState?> build(String billId) async => null;

  @override
  Future<void> load(String billId) async {}
}

class _NoopReminderService extends Fake implements SettlementReminderService {
  @override
  Future<void> cancelForBill(String billId) async {}

  @override
  Future<void> scheduleForBill({
    required String billId,
    required String notificationTitle,
    required String notificationBody,
    required DateTime createdAt,
    bool isSettled = false,
  }) async {}
}

Future<void> _pumpDetail(
  WidgetTester tester, {
  required BillDetailNotifier Function() createDetailNotifier,
  Future<TransferBankInfo?> Function()? loadBankInfo,
}) async {
  await setTestViewport(tester);
  // Ahem test font renders `billDetailPaidProgress` 15px wider than 326px
  // inside `_HeaderCard`'s unwrapped Row at 390px
  // (lib/presentation/bills/screens/bill_detail_screen.dart:594).
  tester.platformDispatcher.textScaleFactorTestValue = 0.8;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        billDetailFamily.overrideWith(createDetailNotifier),
        ocrCreditStatusProvider.overrideWithValue(const AsyncData(_freeStatus)),
        transferBankInfoProvider.overrideWith(
          (ref) => loadBankInfo != null ? loadBankInfo() : Future.value(null),
        ),
        billShareLinkFamily.overrideWith(_FakeBillShareLink.new),
        shareQuotaProvider.overrideWithValue(const AsyncData(_freeQuotaEmpty)),
        settlementReminderServiceProvider.overrideWith(
          (ref) async => _NoopReminderService(),
        ),
      ],
      child: buildTestApp(
        useScaffold: false,
        child: const BillDetailScreen(billId: _billId),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  final idr = CurrencyFormatter.of('IDR');

  testWidgets(
    'renders title, grand total, status badge, paid progress, and participant rows',
    (tester) async {
      await _pumpDetail(
        tester,
        createDetailNotifier: () => _FakeBillDetail(_detailState()),
      );

      expect(find.text('Office Lunch'), findsOneWidget);
      expect(find.text(idr.format(100000)), findsOneWidget);
      expect(find.text('Unpaid'), findsOneWidget);
      expect(find.text('1/2 participants have paid'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text(idr.format(60000)), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text(idr.format(40000)), findsOneWidget);
      expect(find.byType(Switch), findsNWidgets(2));
    },
  );

  testWidgets(
    'tapping participant toggle calls notifier and updates settled state',
    (tester) async {
      final fake = _FakeBillDetail(
        _detailState(alicePaid: false, bobPaid: true),
      );
      await _pumpDetail(tester, createDetailNotifier: () => fake);

      final aliceSwitch = find.byType(Switch).first;
      await tester.ensureVisible(aliceSwitch);
      await tester.tap(aliceSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.toggledParticipantIds, ['p1']);
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('2/2 participants have paid'), findsOneWidget);
    },
  );

  testWidgets(
    'shows error snackbar when toggleParticipantPaymentStatus returns error',
    (tester) async {
      final fake = _FakeBillDetail(
        _detailState(),
        toggleError: const BillDetailActionError(
          BillDetailActionErrorKind.saveStatusFailed,
          'offline',
        ),
      );
      await _pumpDetail(tester, createDetailNotifier: () => fake);

      final aliceSwitch = find.byType(Switch).first;
      await tester.ensureVisible(aliceSwitch);
      await tester.tap(aliceSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fake.toggledParticipantIds, ['p1']);
      expect(find.text('Could not save status: offline'), findsOneWidget);
    },
  );

  testWidgets('overflow menu exposes Rename, Duplicate, and Save as template', (
    tester,
  ) async {
    await _pumpDetail(
      tester,
      createDetailNotifier: () => _FakeBillDetail(_detailState()),
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Save as template'), findsOneWidget);
  });

  testWidgets('loading state renders LoadingView', (tester) async {
    await _pumpDetail(tester, createDetailNotifier: _FakeLoadingBillDetail.new);

    expect(find.text('Loading details…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'error state renders retry button that invalidates billDetailFamily',
    (tester) async {
      final fake = _FakeFlakyBillDetail();
      await _pumpDetail(tester, createDetailNotifier: () => fake);

      expect(find.textContaining('network failed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      final callsBeforeRetry = fake.buildCalls;

      fake.shouldFail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(fake.buildCalls, greaterThan(callsBeforeRetry));
      expect(find.text('Office Lunch'), findsOneWidget);
    },
  );

  testWidgets('rapid double-tap on share button triggers only one share', (
    tester,
  ) async {
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    final shareCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      shareChannel,
      (call) async {
        shareCalls.add(call);
        return 'ok';
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        shareChannel,
        null,
      );
    });

    final bankCompleter = Completer<TransferBankInfo?>();
    await _pumpDetail(
      tester,
      createDetailNotifier: () => _FakeBillDetail(_detailState()),
      loadBankInfo: () => bankCompleter.future,
    );

    final shareButtonFinder = find
        .ancestor(
          of: find.byIcon(Icons.share_outlined).first,
          matching: find.byType(IconButton),
        )
        .first;
    final aliceSwitchFinder = find.byType(Switch).first;

    await tester.ensureVisible(shareButtonFinder);
    await tester.tap(shareButtonFinder);
    await tester.pump();

    expect(tester.widget<IconButton>(shareButtonFinder).onPressed, isNull);
    expect(tester.widget<Switch>(aliceSwitchFinder).onChanged, isNotNull);

    // Second rapid tap while bank info is still loading must be ignored.
    await tester.tap(shareButtonFinder, warnIfMissed: false);
    await tester.pump();

    bankCompleter.complete(null);
    await tester.pumpAndSettle();

    expect(shareCalls, hasLength(1));
    expect(shareCalls.single.method, 'share');
    expect(tester.widget<IconButton>(shareButtonFinder).onPressed, isNotNull);
  });
}
