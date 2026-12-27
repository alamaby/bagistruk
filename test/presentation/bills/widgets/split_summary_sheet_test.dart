import 'dart:async';

import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/entities/transfer_bank_info.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:bagistruk/presentation/bills/widgets/split_summary_sheet.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/settings/providers/transfer_bank_info_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/widget_test_harness.dart';

const _freeStatus = OcrCreditStatus(
  planCode: 'free',
  balance: 8,
  monthlyAllowance: 10,
  adsEnabled: true,
  plusFeaturesEnabled: false,
);

const _plusStatus = OcrCreditStatus(
  planCode: 'plus',
  balance: 90,
  monthlyAllowance: 100,
  adsEnabled: false,
  plusFeaturesEnabled: true,
);

const _fakeBankInfo = TransferBankInfo(
  bankName: 'Bank Contoh',
  accountName: 'Siti Contoh',
  accountNumber: '000011112222',
);

SplitState _sampleSplitState() => SplitState(
  bill: Bill(
    id: 'b1',
    title: 'Makan Siang',
    totalAmount: 50000,
    currencyCode: 'IDR',
    createdAt: DateTime.utc(2026, 12, 25),
  ),
  items: const [
    Item(id: 'i1', billId: 'b1', name: 'Nasi Goreng', price: 50000, qty: 1),
  ],
  participants: const [Participant(id: 'p1', billId: 'b1', name: 'Budi')],
  assignments: const [Assignment(id: 'a1', itemId: 'i1', participantId: 'p1')],
);

List<String> _mockClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>?;
        final text = args?['text'];
        if (text is String) {
          copied.add(text);
        }
      }
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  return copied;
}

ButtonStyleButton _buttonForLabel(WidgetTester tester, String label) {
  final finder = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  return tester.widget<ButtonStyleButton>(finder);
}

Future<void> _pumpSummarySheet(
  WidgetTester tester, {
  required OcrCreditStatus creditStatus,
  Future<TransferBankInfo?> Function()? loadBankInfo,
}) async {
  await setTestViewport(tester, size: const Size(390, 900));
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        ocrCreditStatusProvider.overrideWithValue(AsyncData(creditStatus)),
        transferBankInfoProvider.overrideWith(
          (ref) => loadBankInfo != null ? loadBankInfo() : Future.value(null),
        ),
      ],
      child: buildTestApp(child: SplitSummarySheet(state: _sampleSplitState())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Free user sees Basic and All participants recap without Plus templates or badges',
    (tester) async {
      await _pumpSummarySheet(tester, creditStatus: _freeStatus);

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      final sheet = find.byType(BottomSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Basic')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('All participants recap'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Compact message')),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Detailed message')),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Plus')),
        findsNothing,
      );
    },
  );

  testWidgets('Plus user sees all four settlement message templates', (
    tester,
  ) async {
    await _pumpSummarySheet(tester, creditStatus: _plusStatus);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Basic')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('All participants recap')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Compact message')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Detailed message')),
      findsOneWidget,
    );
  });

  testWidgets('Free user copying Basic message includes transfer bank info', (
    tester,
  ) async {
    final copied = _mockClipboard(tester);
    await _pumpSummarySheet(
      tester,
      creditStatus: _freeStatus,
      loadBankInfo: () async => _fakeBankInfo,
    );

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Basic'));
    await tester.pumpAndSettle();

    expect(copied, hasLength(1));
    expect(copied.single, contains(_fakeBankInfo.bankName));
    expect(copied.single, contains(_fakeBankInfo.accountName));
    expect(copied.single, contains(_fakeBankInfo.accountNumber));
  });

  testWidgets(
    'waits for delayed bank info loaded after Copy tap and includes it in message',
    (tester) async {
      final copied = _mockClipboard(tester);
      final bankCompleter = Completer<TransferBankInfo?>();
      await _pumpSummarySheet(
        tester,
        creditStatus: _freeStatus,
        loadBankInfo: () => bankCompleter.future,
      );

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();

      expect(_buttonForLabel(tester, 'Copy').onPressed, isNull);
      expect(_buttonForLabel(tester, 'Share').onPressed, isNull);

      await tester.tap(find.text('Basic'));
      await tester.pump();
      expect(copied, isEmpty);

      bankCompleter.complete(_fakeBankInfo);
      await tester.pumpAndSettle();

      expect(copied, hasLength(1));
      expect(copied.single, contains(_fakeBankInfo.bankName));
      expect(copied.single, contains(_fakeBankInfo.accountName));
      expect(copied.single, contains(_fakeBankInfo.accountNumber));
      expect(_buttonForLabel(tester, 'Copy').onPressed, isNotNull);
      expect(_buttonForLabel(tester, 'Share').onPressed, isNotNull);
    },
  );

  testWidgets(
    'times out after 3s when bank info never completes and copies without bank info',
    (tester) async {
      final copied = _mockClipboard(tester);
      final neverCompletes = Completer<TransferBankInfo?>();
      await _pumpSummarySheet(
        tester,
        creditStatus: _freeStatus,
        loadBankInfo: () => neverCompletes.future,
      );

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Basic'));
      await tester.pump();
      expect(copied, isEmpty);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(copied, hasLength(1));
      expect(copied.single, contains('Makan Siang'));
      expect(copied.single, contains('Nasi Goreng'));
      expect(copied.single, isNot(contains('Transfer to')));
      expect(_buttonForLabel(tester, 'Copy').onPressed, isNotNull);
      expect(_buttonForLabel(tester, 'Share').onPressed, isNotNull);
    },
  );

  testWidgets('fetch slower than the 3s cap is reused by the next Copy', (
    tester,
  ) async {
    final copied = _mockClipboard(tester);
    final slowFetch = Completer<TransferBankInfo?>();
    var attempts = 0;
    await _pumpSummarySheet(
      tester,
      creditStatus: _freeStatus,
      loadBankInfo: () {
        attempts++;
        return slowFetch.future;
      },
    );

    Future<void> copyBasic() async {
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Basic'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }

    await copyBasic();
    expect(copied.single, isNot(contains(_fakeBankInfo.accountNumber)));

    slowFetch.complete(_fakeBankInfo);
    await copyBasic();
    expect(copied.last, contains(_fakeBankInfo.accountNumber));
    expect(attempts, 1);
  });

  testWidgets('dismissing template picker re-enables Copy and Share buttons', (
    tester,
  ) async {
    await _pumpSummarySheet(tester, creditStatus: _freeStatus);

    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();

    expect(_buttonForLabel(tester, 'Copy').onPressed, isNull);
    expect(_buttonForLabel(tester, 'Share').onPressed, isNull);

    // Dismiss the modal bottom sheet without choosing a template.
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();

    expect(_buttonForLabel(tester, 'Copy').onPressed, isNotNull);
    expect(_buttonForLabel(tester, 'Share').onPressed, isNotNull);
  });

  testWidgets('refetches failed bank info so next Copy succeeds', (
    tester,
  ) async {
    final copied = _mockClipboard(tester);
    var attempts = 0;
    await _pumpSummarySheet(
      tester,
      creditStatus: _freeStatus,
      loadBankInfo: () async {
        attempts++;
        if (attempts == 1) {
          throw Exception('transient bank fetch error');
        }
        return _fakeBankInfo;
      },
    );

    // Initial copy fails bank info fetch and falls back without bank details.
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Basic'));
    await tester.pumpAndSettle();

    expect(copied, hasLength(1));
    expect(copied.single, isNot(contains(_fakeBankInfo.accountNumber)));
    expect(attempts, 1);

    // Second copy refetches because the cached state is a terminal error.
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Basic'));
    await tester.pumpAndSettle();

    expect(copied, hasLength(2));
    expect(copied.last, contains(_fakeBankInfo.bankName));
    expect(copied.last, contains(_fakeBankInfo.accountName));
    expect(copied.last, contains(_fakeBankInfo.accountNumber));
    expect(attempts, 2);
  });
}
