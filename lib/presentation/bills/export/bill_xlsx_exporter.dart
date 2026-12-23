import 'package:excel/excel.dart';
import 'package:flutter/foundation.dart' show compute, Uint8List;

import '../../../domain/entities/transfer_bank_info.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../providers/bill_detail_notifier.dart';
import 'export_filenames.dart';

/// Isolate-safe plain-data DTO for [encodeBillXlsx].
///
/// Contains only primitive strings, doubles, and plain row DTOs so `AppL10n`
/// never crosses isolate boundaries when encoding via `compute()`.
class BillXlsxExportPayload {
  const BillXlsxExportPayload({
    required this.itemsSheetName,
    required this.participantsSheetName,
    required this.topTitle,
    required this.billTitleLabel,
    required this.billTitle,
    required this.currencyLabel,
    required this.currencyCode,
    required this.receiptDateLabel,
    required this.receiptDateIso,
    required this.createdAtLabel,
    required this.createdAtIso,
    required this.totalAmountLabel,
    required this.totalAmount,
    required this.taxLabel,
    required this.tax,
    required this.serviceLabel,
    required this.service,
    required this.statusLabel,
    required this.paidStatus,
    required this.itemsSectionLabel,
    required this.itemNameHeader,
    required this.itemQtyHeader,
    required this.itemPriceHeader,
    required this.itemSubtotalHeader,
    required this.itemAssignedHeader,
    required this.items,
    required this.participantNameHeader,
    required this.participantSubtotalHeader,
    required this.participantTaxHeader,
    required this.participantServiceHeader,
    required this.participantTotalHeader,
    required this.participantStatusHeader,
    required this.participants,
    this.bankInfo,
  });

  final String itemsSheetName;
  final String participantsSheetName;
  final String topTitle;
  final String billTitleLabel;
  final String billTitle;
  final String currencyLabel;
  final String currencyCode;
  final String receiptDateLabel;
  final String receiptDateIso;
  final String createdAtLabel;
  final String createdAtIso;
  final String totalAmountLabel;
  final double totalAmount;
  final String taxLabel;
  final double tax;
  final String serviceLabel;
  final double service;
  final String statusLabel;
  final String paidStatus;
  final String itemsSectionLabel;
  final String itemNameHeader;
  final String itemQtyHeader;
  final String itemPriceHeader;
  final String itemSubtotalHeader;
  final String itemAssignedHeader;
  final List<BillXlsxItemRow> items;
  final String participantNameHeader;
  final String participantSubtotalHeader;
  final String participantTaxHeader;
  final String participantServiceHeader;
  final String participantTotalHeader;
  final String participantStatusHeader;
  final List<BillXlsxParticipantRow> participants;
  final BillXlsxBankInfo? bankInfo;
}

class BillXlsxItemRow {
  const BillXlsxItemRow({
    required this.name,
    required this.qty,
    required this.price,
    required this.subtotal,
    required this.assignees,
  });

  final String name;
  final double qty;
  final double price;
  final double subtotal;
  final String assignees;
}

class BillXlsxParticipantRow {
  const BillXlsxParticipantRow({
    required this.name,
    required this.subtotal,
    required this.tax,
    required this.service,
    required this.total,
    required this.status,
  });

  final String name;
  final double subtotal;
  final double tax;
  final double service;
  final double total;
  final String status;
}

class BillXlsxBankInfo {
  const BillXlsxBankInfo({
    required this.sectionTitle,
    required this.bankNameLabel,
    required this.bankName,
    required this.accountNameLabel,
    required this.accountName,
    required this.accountNumberLabel,
    required this.accountNumber,
  });

  final String sectionTitle;
  final String bankNameLabel;
  final String bankName;
  final String accountNameLabel;
  final String accountName;
  final String accountNumberLabel;
  final String accountNumber;
}

/// Top-level XLSX encoder safe to dispatch via `compute()` on a background isolate.
Uint8List encodeBillXlsx(BillXlsxExportPayload payload) {
  final excel = Excel.createExcel();
  _buildItemsSheet(excel, payload);
  _buildParticipantsSheet(excel, payload);
  excel.delete('Sheet1');
  final bytes = excel.encode();
  if (bytes == null) throw StateError('XLSX encode failed');
  return Uint8List.fromList(bytes);
}

void _buildItemsSheet(Excel excel, BillXlsxExportPayload payload) {
  final sheet = excel[payload.itemsSheetName];
  sheet.appendRow([TextCellValue(BillXlsxExporter.safeText(payload.topTitle))]);
  sheet.appendRow([]);
  sheet.appendRow([
    TextCellValue(payload.billTitleLabel),
    TextCellValue(BillXlsxExporter.safeText(payload.billTitle)),
  ]);
  sheet.appendRow([
    TextCellValue(payload.currencyLabel),
    TextCellValue(payload.currencyCode),
  ]);
  sheet.appendRow([
    TextCellValue(payload.receiptDateLabel),
    TextCellValue(payload.receiptDateIso),
  ]);
  sheet.appendRow([
    TextCellValue(payload.createdAtLabel),
    TextCellValue(payload.createdAtIso),
  ]);
  sheet.appendRow([
    TextCellValue(payload.totalAmountLabel),
    DoubleCellValue(payload.totalAmount),
  ]);
  sheet.appendRow([
    TextCellValue(payload.taxLabel),
    DoubleCellValue(payload.tax),
  ]);
  sheet.appendRow([
    TextCellValue(payload.serviceLabel),
    DoubleCellValue(payload.service),
  ]);
  sheet.appendRow([
    TextCellValue(payload.statusLabel),
    TextCellValue(payload.paidStatus),
  ]);
  sheet.appendRow([]);
  sheet.appendRow([TextCellValue(payload.itemsSectionLabel)]);
  sheet.appendRow([
    TextCellValue(payload.itemNameHeader),
    TextCellValue(payload.itemQtyHeader),
    TextCellValue(payload.itemPriceHeader),
    TextCellValue(payload.itemSubtotalHeader),
    TextCellValue(payload.itemAssignedHeader),
  ]);

  for (final item in payload.items) {
    sheet.appendRow([
      TextCellValue(BillXlsxExporter.safeText(item.name)),
      DoubleCellValue(item.qty),
      DoubleCellValue(item.price),
      DoubleCellValue(item.subtotal),
      TextCellValue(BillXlsxExporter.safeText(item.assignees)),
    ]);
  }

  final bank = payload.bankInfo;
  if (bank != null) {
    sheet.appendRow([]);
    sheet.appendRow([TextCellValue(bank.sectionTitle)]);
    sheet.appendRow([
      TextCellValue(bank.bankNameLabel),
      TextCellValue(BillXlsxExporter.safeText(bank.bankName)),
    ]);
    sheet.appendRow([
      TextCellValue(bank.accountNameLabel),
      TextCellValue(BillXlsxExporter.safeText(bank.accountName)),
    ]);
    sheet.appendRow([
      TextCellValue(bank.accountNumberLabel),
      TextCellValue(BillXlsxExporter.safeText(bank.accountNumber)),
    ]);
  }
}

void _buildParticipantsSheet(Excel excel, BillXlsxExportPayload payload) {
  final sheet = excel[payload.participantsSheetName];
  sheet.appendRow([
    TextCellValue(payload.participantNameHeader),
    TextCellValue(payload.participantSubtotalHeader),
    TextCellValue(payload.participantTaxHeader),
    TextCellValue(payload.participantServiceHeader),
    TextCellValue(payload.participantTotalHeader),
    TextCellValue(payload.participantStatusHeader),
  ]);
  for (final participant in payload.participants) {
    sheet.appendRow([
      TextCellValue(BillXlsxExporter.safeText(participant.name)),
      DoubleCellValue(participant.subtotal),
      DoubleCellValue(participant.tax),
      DoubleCellValue(participant.service),
      DoubleCellValue(participant.total),
      TextCellValue(participant.status),
    ]);
  }
}

/// XLSX export (M2/F7, Plus-only — gated by the caller like PDF/CSV).
/// Mirrors [BillCsvExporter] row-for-row so numbers stay identical across
/// formats: amounts are written as numeric cells with raw doubles (parity
/// with CSV), never locale-formatted strings.
///
/// Safety:
/// - Sheet names are sanitized (31 chars, no `[]:*?/\`).
/// - Text cells starting with `=`, `+`, `-`, `@` get a `'` prefix so Excel
///   never interprets user input as a formula (formula-injection guard).
/// - Empty participants produce a header-only sheet (no throw).
class BillXlsxExporter {
  const BillXlsxExporter(this.state, {required this.l10n, this.bankInfo});

  final BillDetailState state;
  final AppL10n l10n;
  final TransferBankInfo? bankInfo;

  /// `bagistruk-<slug>-<billId8>.xlsx`. Delegates to [ExportFilenames] so
  /// all three export formats share one rule (kept for API compatibility).
  static String fileName(String title, String billId) =>
      ExportFilenames.unique(title, billId, 'xlsx');

  /// Excel sheet names: max 31 chars, none of `[]:*?/\`.
  static String sanitizeSheetName(String name) {
    var clean = name.replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ').trim();
    if (clean.isEmpty) clean = 'Sheet';
    return clean.length > 31 ? clean.substring(0, 31) : clean;
  }

  /// Prefixes formula-trigger characters so Excel treats the value as text.
  static String safeText(String value) {
    if (value.startsWith(RegExp(r'[=+\-@]'))) return "'$value";
    return value;
  }

  List<int> build() => encodeBillXlsx(_toPayload());

  Future<Uint8List> buildAsync() => compute(encodeBillXlsx, _toPayload());

  BillXlsxExportPayload _toPayload() {
    final participantById = {
      for (final participant in state.participants) participant.id: participant,
    };
    // Pre-index assignee names in O(A) so item row construction is O(I + A)
    // instead of scanning all assignments per item.
    final assigneeNamesByItemId = <String, List<String>>{};
    for (final assignment in state.assignments) {
      final name = participantById[assignment.participantId]?.name;
      if (name != null) {
        (assigneeNamesByItemId[assignment.itemId] ??= <String>[]).add(name);
      }
    }
    final totalsByParticipant = {
      for (final total in state.calculateTotals()) total.participantId: total,
    };
    final bank = bankInfo;

    return BillXlsxExportPayload(
      itemsSheetName: sanitizeSheetName(l10n.exportLabelItems),
      participantsSheetName: sanitizeSheetName(l10n.exportLabelParticipants),
      topTitle: l10n.exportCsvTopTitle(state.bill.title),
      billTitleLabel: l10n.exportLabelBillTitle,
      billTitle: state.bill.title,
      currencyLabel: l10n.exportLabelCurrency,
      currencyCode: state.bill.currencyCode,
      receiptDateLabel: l10n.exportLabelReceiptDate,
      receiptDateIso: state.bill.receiptDate?.toIso8601String() ?? '',
      createdAtLabel: l10n.exportLabelCreatedAt,
      createdAtIso: state.bill.createdAt.toIso8601String(),
      totalAmountLabel: l10n.exportLabelTotalAmount,
      totalAmount: state.bill.totalAmount,
      taxLabel: l10n.exportLabelTax,
      tax: state.bill.tax,
      serviceLabel: l10n.exportLabelService,
      service: state.bill.service,
      statusLabel: l10n.exportLabelStatus,
      paidStatus: state.bill.isSettled
          ? l10n.exportLabelSettledYes
          : l10n.exportLabelSettledNo,
      itemsSectionLabel: l10n.exportLabelItems,
      itemNameHeader: l10n.exportLabelName,
      itemQtyHeader: l10n.exportLabelQty,
      itemPriceHeader: l10n.exportLabelPrice,
      itemSubtotalHeader: l10n.exportLabelSubtotal,
      itemAssignedHeader: l10n.exportLabelAssignedParticipants,
      items: [
        for (final item in state.items)
          BillXlsxItemRow(
            name: item.name,
            qty: item.qty,
            price: item.price,
            subtotal: item.subtotal,
            assignees: (assigneeNamesByItemId[item.id] ?? const <String>[])
                .join(', '),
          ),
      ],
      participantNameHeader: l10n.exportLabelName,
      participantSubtotalHeader: l10n.exportLabelSubtotal,
      participantTaxHeader: l10n.exportLabelTax,
      participantServiceHeader: l10n.exportLabelService,
      participantTotalHeader: l10n.exportLabelTotal,
      participantStatusHeader: l10n.exportLabelStatus,
      participants: [
        for (final participant in state.participants)
          BillXlsxParticipantRow(
            name: participant.name,
            subtotal: totalsByParticipant[participant.id]?.subtotal ?? 0,
            tax: totalsByParticipant[participant.id]?.tax ?? 0,
            service: totalsByParticipant[participant.id]?.service ?? 0,
            total: totalsByParticipant[participant.id]?.total ?? 0,
            status: participant.isPaid
                ? l10n.exportLabelPaidStatus
                : l10n.exportLabelUnpaidStatus,
          ),
      ],
      bankInfo: bank != null && bank.isComplete
          ? BillXlsxBankInfo(
              sectionTitle: l10n.transferBankShareTitle,
              bankNameLabel: l10n.transferBankNameLabel,
              bankName: bank.bankName.trim(),
              accountNameLabel: l10n.transferAccountNameLabel,
              accountName: bank.accountName.trim(),
              accountNumberLabel: l10n.transferAccountNumberLabel,
              accountNumber: bank.accountNumber.trim(),
            )
          : null,
    );
  }
}
