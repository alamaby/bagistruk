import 'package:flutter/foundation.dart' show compute, Uint8List;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../domain/entities/transfer_bank_info.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../providers/bill_detail_notifier.dart';

/// Isolate-safe plain-data DTO for [encodeBillPdf].
///
/// Why pre-formatted strings instead of passing `AppL10n`, `NumberFormat`, or
/// `DateFormat`: `intl` locale tables may not be initialized in a spawned
/// background isolate, and `AppL10n` is tied to the UI locale layer.
class BillPdfExportPayload {
  const BillPdfExportPayload({
    required this.title,
    required this.formattedDate,
    required this.currencyLabel,
    required this.currencyCode,
    required this.totalLabel,
    required this.totalFormatted,
    required this.taxLabel,
    required this.taxFormatted,
    required this.serviceLabel,
    required this.serviceFormatted,
    required this.statusSummaryLine,
    required this.itemsSectionTitle,
    required this.participantsSectionTitle,
    required this.itemHeaders,
    required this.items,
    required this.participantHeaders,
    required this.participants,
    this.bankInfo,
  });

  final String title;
  final String formattedDate;
  final String currencyLabel;
  final String currencyCode;
  final String totalLabel;
  final String totalFormatted;
  final String taxLabel;
  final String taxFormatted;
  final String serviceLabel;
  final String serviceFormatted;
  final String statusSummaryLine;
  final String itemsSectionTitle;
  final String participantsSectionTitle;
  final List<String> itemHeaders;
  final List<BillPdfItemRow> items;
  final List<String> participantHeaders;
  final List<BillPdfParticipantRow> participants;
  final BillPdfBankInfo? bankInfo;
}

class BillPdfItemRow {
  const BillPdfItemRow({
    required this.name,
    required this.qtyText,
    required this.priceText,
    required this.subtotalText,
    required this.assignees,
  });

  final String name;
  final String qtyText;
  final String priceText;
  final String subtotalText;
  final String assignees;
}

class BillPdfParticipantRow {
  const BillPdfParticipantRow({
    required this.name,
    required this.subtotalText,
    required this.taxText,
    required this.serviceText,
    required this.totalText,
    required this.statusText,
  });

  final String name;
  final String subtotalText;
  final String taxText;
  final String serviceText;
  final String totalText;
  final String statusText;
}

class BillPdfBankInfo {
  const BillPdfBankInfo({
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

/// Top-level PDF encoder safe to dispatch via `compute()` on a background isolate.
Future<Uint8List> encodeBillPdf(BillPdfExportPayload payload) async {
  final doc = pw.Document(
    title: 'BagiStruk - ${payload.title}',
    author: 'BagiStruk',
  );

  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        margin: const pw.EdgeInsets.all(32),
        theme: pw.ThemeData.withFont(
          base: pw.Font.helvetica(),
          bold: pw.Font.helveticaBold(),
        ),
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'BagiStruk - ${context.pageNumber}/${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
        ),
      ),
      build: (context) => [
        pw.Text(
          'BagiStruk',
          style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          payload.title,
          style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.Text(
          payload.formattedDate,
          style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 20),
        _summaryBox(payload),
        pw.SizedBox(height: 20),
        _sectionTitle(payload.itemsSectionTitle),
        _itemsTable(payload),
        pw.SizedBox(height: 20),
        _sectionTitle(payload.participantsSectionTitle),
        _participantsTable(payload),
        if (payload.bankInfo != null) ...[
          pw.SizedBox(height: 20),
          _sectionTitle(payload.bankInfo!.sectionTitle),
          _bankInfoBox(payload.bankInfo!),
        ],
      ],
    ),
  );

  return doc.save();
}

pw.Widget _summaryBox(BillPdfExportPayload payload) {
  return pw.Container(
    padding: const pw.EdgeInsets.all(14),
    decoration: pw.BoxDecoration(
      color: PdfColors.grey100,
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _summaryTextRow(payload.currencyLabel, payload.currencyCode),
        _summaryTextRow(payload.totalLabel, payload.totalFormatted),
        _summaryTextRow(payload.taxLabel, payload.taxFormatted),
        _summaryTextRow(payload.serviceLabel, payload.serviceFormatted),
        pw.SizedBox(height: 6),
        pw.Text(
          payload.statusSummaryLine,
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        ),
      ],
    ),
  );
}

pw.Widget _summaryTextRow(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [pw.Text(label), pw.Text(value)],
    ),
  );
}

pw.Widget _sectionTitle(String text) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 8),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
    ),
  );
}

pw.Widget _itemsTable(BillPdfExportPayload payload) {
  return pw.TableHelper.fromTextArray(
    headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
    headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
    cellStyle: const pw.TextStyle(fontSize: 10),
    cellPadding: const pw.EdgeInsets.all(6),
    columnWidths: {
      0: const pw.FlexColumnWidth(2.5),
      1: const pw.FlexColumnWidth(0.8),
      2: const pw.FlexColumnWidth(1.3),
      3: const pw.FlexColumnWidth(1.3),
      4: const pw.FlexColumnWidth(2.5),
    },
    headers: payload.itemHeaders,
    data: [
      for (final row in payload.items)
        [
          row.name,
          row.qtyText,
          row.priceText,
          row.subtotalText,
          row.assignees,
        ],
    ],
  );
}

pw.Widget _participantsTable(BillPdfExportPayload payload) {
  return pw.TableHelper.fromTextArray(
    headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
    headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
    cellStyle: const pw.TextStyle(fontSize: 10),
    cellPadding: const pw.EdgeInsets.all(6),
    headers: payload.participantHeaders,
    data: [
      for (final row in payload.participants)
        [
          row.name,
          row.subtotalText,
          row.taxText,
          row.serviceText,
          row.totalText,
          row.statusText,
        ],
    ],
  );
}

pw.Widget _bankInfoBox(BillPdfBankInfo info) {
  return pw.Container(
    padding: const pw.EdgeInsets.all(12),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: PdfColors.grey400),
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('${info.bankNameLabel}: ${info.bankName}'),
        pw.Text('${info.accountNameLabel}: ${info.accountName}'),
        pw.Text('${info.accountNumberLabel}: ${info.accountNumber}'),
      ],
    ),
  );
}

class BillPdfExporter {
  const BillPdfExporter({
    required this.state,
    required this.currency,
    required this.dateFormat,
    required this.l10n,
    this.bankInfo,
  });

  final BillDetailState state;
  final NumberFormat currency;
  final DateFormat dateFormat;
  final AppL10n l10n;
  final TransferBankInfo? bankInfo;

  Future<Uint8List> build() => encodeBillPdf(_toPayload());

  Future<Uint8List> buildAsync() => compute(encodeBillPdf, _toPayload());

  BillPdfExportPayload _toPayload() {
    final totalsByParticipant = {
      for (final total in state.calculateTotals()) total.participantId: total,
    };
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

    final bank = bankInfo;
    return BillPdfExportPayload(
      title: state.bill.title,
      formattedDate: dateFormat.format(
        state.bill.receiptDate ?? state.bill.createdAt,
      ),
      currencyLabel: l10n.exportLabelCurrency,
      currencyCode: state.bill.currencyCode,
      totalLabel: l10n.settlementMessageGrandTotal,
      totalFormatted: currency.format(state.bill.totalAmount),
      taxLabel: l10n.splitSummaryTax,
      taxFormatted: currency.format(state.bill.tax),
      serviceLabel: l10n.splitSummaryService,
      serviceFormatted: currency.format(state.bill.service),
      statusSummaryLine:
          '${l10n.settlementMessageStatus}: ${state.bill.isSettled ? l10n.settlementMessagePaid : l10n.settlementMessageUnpaid}',
      itemsSectionTitle: l10n.exportLabelItems,
      participantsSectionTitle: l10n.exportLabelParticipants,
      itemHeaders: [
        l10n.exportLabelItems,
        l10n.exportLabelQty,
        l10n.exportLabelPrice,
        l10n.exportLabelSubtotal,
        l10n.exportLabelParticipants,
      ],
      items: [
        for (final item in state.items)
          BillPdfItemRow(
            name: item.name.isEmpty
                ? l10n.settlementMessageUnnamedItem
                : item.name,
            qtyText: item.qty.toString(),
            priceText: currency.format(item.price),
            subtotalText: currency.format(item.subtotal),
            assignees: (assigneeNamesByItemId[item.id] ?? const <String>[])
                .join(', '),
          ),
      ],
      participantHeaders: [
        l10n.exportLabelName,
        l10n.exportLabelSubtotal,
        l10n.exportLabelTax,
        l10n.exportLabelService,
        l10n.exportLabelTotal,
        l10n.exportLabelStatus,
      ],
      participants: [
        for (final participant in state.participants)
          BillPdfParticipantRow(
            name: participant.name,
            subtotalText: currency.format(
              totalsByParticipant[participant.id]?.subtotal ?? 0,
            ),
            taxText: currency.format(
              totalsByParticipant[participant.id]?.tax ?? 0,
            ),
            serviceText: currency.format(
              totalsByParticipant[participant.id]?.service ?? 0,
            ),
            totalText: currency.format(
              totalsByParticipant[participant.id]?.total ?? 0,
            ),
            statusText: participant.isPaid
                ? l10n.settlementMessagePaid
                : l10n.settlementMessageUnpaid,
          ),
      ],
      bankInfo: bank != null && bank.isComplete
          ? BillPdfBankInfo(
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
