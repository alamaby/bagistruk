import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:bagistruk/presentation/bills/widgets/split_summary_sheet.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/settings/providers/transfer_bank_info_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/widget_test_harness.dart';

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

Future<void> _pumpSummarySheet(
  WidgetTester tester, {
  required OcrCreditStatus creditStatus,
}) async {
  await setTestViewport(tester, size: const Size(390, 900));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ocrCreditStatusProvider.overrideWithValue(AsyncData(creditStatus)),
        transferBankInfoProvider.overrideWith((ref) async => null),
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
      await _pumpSummarySheet(
        tester,
        creditStatus: const OcrCreditStatus(
          planCode: 'free',
          balance: 8,
          monthlyAllowance: 10,
          adsEnabled: true,
          plusFeaturesEnabled: false,
        ),
      );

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
    await _pumpSummarySheet(
      tester,
      creditStatus: const OcrCreditStatus(
        planCode: 'plus',
        balance: 90,
        monthlyAllowance: 100,
        adsEnabled: false,
        plusFeaturesEnabled: true,
      ),
    );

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
}
