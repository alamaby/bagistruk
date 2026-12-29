import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/domain/entities/transfer_bank_info.dart';
import 'package:bagistruk/domain/repositories/i_profile_repository.dart';
import 'package:bagistruk/presentation/settings/providers/transfer_bank_info_provider.dart';
import 'package:bagistruk/presentation/settings/screens/transfer_bank_info_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/widget_test_harness.dart';

class _FakeProfileRepository extends Fake implements IProfileRepository {
  TransferBankInfo? lastSaved;

  @override
  Future<Result<void>> updateTransferBankInfo(TransferBankInfo? info) async {
    lastSaved = info;
    return const Success(null);
  }
}

void main() {
  testWidgets(
    'Free user can edit bank transfer fields and save without Plus lock',
    (tester) async {
      final repo = _FakeProfileRepository();
      await setTestViewport(tester, size: const Size(390, 900));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            transferBankInfoProvider.overrideWithValue(const AsyncData(null)),
            profileRepositoryProvider.overrideWithValue(repo),
          ],
          child: buildTestApp(
            useScaffold: false,
            child: const TransferBankInfoScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Plus only.'), findsNothing);

      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.at(0), 'BCA');
      await tester.enterText(fields.at(1), 'Budi Santoso');
      await tester.enterText(fields.at(2), '1234567890');
      await tester.pump();

      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save'),
      );
      expect(saveButton.onPressed, isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(repo.lastSaved?.bankName, 'BCA');
      expect(repo.lastSaved?.accountName, 'Budi Santoso');
      expect(repo.lastSaved?.accountNumber, '1234567890');
      expect(find.text('Bank transfer info saved.'), findsOneWidget);
    },
  );
}
