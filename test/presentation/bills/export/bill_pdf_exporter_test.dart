import 'dart:convert';

import 'package:bagistruk/core/format/app_format.dart';
import 'package:bagistruk/core/format/currency_formatter.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/entities/transfer_bank_info.dart';
import 'package:bagistruk/l10n/generated/app_l10n_en.dart';
import 'package:bagistruk/l10n/generated/app_l10n_id.dart';
import 'package:bagistruk/presentation/bills/export/bill_pdf_exporter.dart';
import 'package:bagistruk/presentation/bills/providers/bill_detail_notifier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

BillDetailState _state({
  String title = 'Bukber 12 orang',
  String currency = 'IDR',
  List<Item>? items,
  List<Participant>? participants,
  List<Assignment>? assignments,
}) {
  const billId = 'bill-abc12345';
  final its =
      items ??
      const [
        Item(id: 'i1', billId: billId, name: 'Nasi goreng', price: 50000, qty: 2),
        Item(id: 'i2', billId: billId, name: '', price: 10000, qty: 5),
      ];
  final parts =
      participants ??
      const [
        Participant(id: 'p1', billId: billId, name: 'Ani', isPaid: true),
        Participant(id: 'p2', billId: billId, name: 'Budi'),
      ];
  final assigns =
      assignments ??
      const [
        Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
        Assignment(id: 'a2', itemId: 'i1', participantId: 'p2'),
        Assignment(id: 'a3', itemId: 'i2', participantId: 'p2'),
      ];
  return BillDetailState(
    bill: Bill(
      id: billId,
      title: title,
      totalAmount: 165000,
      currencyCode: currency,
      tax: 10000,
      service: 5000,
      receiptDate: DateTime.utc(2026, 9, 2),
      createdAt: DateTime.utc(2026, 9, 2),
    ),
    items: its,
    participants: parts,
    assignments: assigns,
  );
}

String _normalizePdfMetadata(List<int> bytes) {
  // `pdf` generates a fresh timestamp and random document /ID on every save.
  return latin1
      .decode(bytes)
      .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate(NORM)')
      .replaceAll(RegExp(r'/ModDate\s*\([^)]*\)'), '/ModDate(NORM)')
      .replaceAll(
        RegExp(r'/ID\s*\[\s*<[^>]*>\s*<[^>]*>\s*\]'),
        '/ID[<NORM><NORM>]',
      );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
    await initializeDateFormatting('en_US');
  });

  const bank = TransferBankInfo(
    bankName: 'BCA',
    accountName: 'Ani Wijaya',
    accountNumber: '1234567890',
  );

  group('BillPdfExporter', () {
    test('build() produces valid PDF bytes starting with %PDF-', () async {
      final exporter = BillPdfExporter(
        state: _state(),
        currency: CurrencyFormatter.of('IDR'),
        dateFormat: AppFormat.longDate('en_US'),
        l10n: AppL10nEn(),
        bankInfo: bank,
      );

      final bytes = await exporter.build();
      expect(bytes.length, greaterThan(500));
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('buildAsync() matches build() for en_US with bank info', () async {
      final exporter = BillPdfExporter(
        state: _state(),
        currency: CurrencyFormatter.of('IDR'),
        dateFormat: AppFormat.longDate('en_US'),
        l10n: AppL10nEn(),
        bankInfo: bank,
      );

      final syncBytes = await exporter.build();
      final asyncBytes = await exporter.buildAsync();
      expect(ascii.decode(asyncBytes.sublist(0, 5)), '%PDF-');
      expect(asyncBytes.length, syncBytes.length);
      expect(
        _normalizePdfMetadata(asyncBytes),
        equals(_normalizePdfMetadata(syncBytes)),
      );
    });

    test(
      'buildAsync() matches build() for id_ID with empty participants and unnamed item',
      () async {
        final exporter = BillPdfExporter(
          state: _state(participants: const [], assignments: const []),
          currency: CurrencyFormatter.of('IDR'),
          dateFormat: AppFormat.longDate('id_ID'),
          l10n: AppL10nId(),
          bankInfo: bank,
        );

        final syncBytes = await exporter.build();
        final asyncBytes = await exporter.buildAsync();
        expect(ascii.decode(asyncBytes.sublist(0, 5)), '%PDF-');
        expect(asyncBytes.length, syncBytes.length);
        expect(
          _normalizePdfMetadata(asyncBytes),
          equals(_normalizePdfMetadata(syncBytes)),
        );
      },
    );
  });
}
