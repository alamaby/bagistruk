import 'package:bagistruk/core/format/app_format.dart';
import 'package:bagistruk/domain/entities/deleted_bill.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/l10n/generated/app_l10n.dart';
import 'package:bagistruk/presentation/bills/providers/bill_list_notifier.dart';
import 'package:bagistruk/presentation/bills/screens/deleted_bills_screen.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  testWidgets('renders deletedAt in local timezone with bill title and restore button', (
    tester,
  ) async {
    final deletedAtUtc = DateTime.utc(2026, 12, 23, 15, 49);
    final expiresAtUtc = DateTime.utc(2027, 3, 23, 15, 49);
    final bill = DeletedBill(
      id: 'bill-del-1',
      title: 'Parkir Mall',
      totalAmount: 15000,
      currencyCode: 'IDR',
      isSettled: false,
      createdAt: deletedAtUtc,
      deletedAt: deletedAtUtc,
      deleteExpiresAt: expiresAtUtc,
    );

    final plusStatus = OcrCreditStatus(
      planCode: 'plus',
      balance: 58,
      monthlyAllowance: 60,
      adsEnabled: false,
      plusFeaturesEnabled: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ocrCreditStatusProvider.overrideWithValue(
            AsyncValue.data(plusStatus),
          ),
          deletedBillListProvider.overrideWith(() => _StubDeletedBills([bill])),
        ],
        child: MaterialApp(
          locale: const Locale('id'),
          localizationsDelegates: AppL10n.localizationsDelegates,
          supportedLocales: AppL10n.supportedLocales,
          home: ScreenUtilInit(
            designSize: const Size(393, 852),
            child: const DeletedBillsScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final expectedTime = DateFormat.Hm(
      AppFormat.intlLocaleOf(const Locale('id')),
    ).format(deletedAtUtc.toLocal());
    final expectedDate = AppFormat.longDate(
      AppFormat.intlLocaleOf(const Locale('id')),
    ).format(deletedAtUtc.toLocal());

    expect(find.text('Parkir Mall'), findsOneWidget);
    expect(find.textContaining('$expectedDate $expectedTime'), findsOneWidget);
    expect(find.byTooltip('Pulihkan'), findsOneWidget);
  });
}

class _StubDeletedBills extends DeletedBillListNotifier {
  _StubDeletedBills(this._bills);
  final List<DeletedBill> _bills;

  @override
  Future<List<DeletedBill>> build() async => _bills;
}
