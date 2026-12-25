import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/config/app_constants.dart';
import '../../../core/format/app_format.dart';
import '../../../core/format/currency_formatter.dart';
import '../../../core/router/routes.dart';
import '../../../core/utils/app_logger.dart';
import '../../../domain/entities/auth_snapshot.dart';
import '../../../domain/entities/participant.dart';
import '../../../domain/entities/transfer_bank_info.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../auth/providers/auth_providers.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../settings/providers/transfer_bank_info_provider.dart';
import '../../shared/widgets/failure_view.dart';
import '../../shared/widgets/loading_view.dart';
import '../../shared/widgets/plus_info_icon.dart';
import '../export/bill_csv_exporter.dart';
import '../export/bill_pdf_exporter.dart';
import '../export/bill_xlsx_exporter.dart';
import '../export/export_filenames.dart';
import '../providers/bill_detail_notifier.dart';
import '../providers/split_notifier.dart' show ParticipantTotal, SplitState;
import '../utils/bill_reminder_sync.dart';
import '../utils/settlement_share_launcher.dart';
import '../utils/settlement_message_builder.dart';
import '../widgets/bill_detail_menu.dart';
import '../widgets/bill_share_link_section.dart';
import '../widgets/participant_avatar.dart';

/// Settlement loop screen. Shows the bill header (merchant, total, settled
/// badge) and a list of participants with a `Switch` to toggle `is_paid`.
/// Auto-flips `bills.is_settled` when all participants are paid (handled in
/// the notifier).
class BillDetailScreen extends ConsumerWidget {
  const BillDetailScreen({super.key, required this.billId});

  final String billId;

  /// Settlement is the end of the flow — reset the nav stack instead of
  /// popping, so the device back button does not land the user back on
  /// review/split screens. Anon users have no history tab; send them to scan.
  void _goHome(BuildContext context, WidgetRef ref) {
    // Clear any transient snackbar (e.g. share-link copied) so it cannot
    // linger over bottom CTAs on Scan/History after leaving bill detail.
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    final snap = switch (ref.read(authStateProvider)) {
      AsyncData<AuthSnapshot>(:final value) => value,
      _ => null,
    };
    final isSignedIn = snap?.userId != null && !(snap?.isAnonymous ?? true);
    context.go(isSignedIn ? Routes.history : Routes.scan);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(billDetailFamily(billId));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goHome(context, ref);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(AppL10n.of(context).billDetailTitle),
          leading: IconButton(
            icon: const Icon(Icons.home_outlined),
            tooltip: AppL10n.of(context).billDetailHomeTooltip,
            onPressed: () => _goHome(context, ref),
          ),
          actions: [
            BillDetailMenu(billId: billId),
            IconButton(
              icon: const Icon(Icons.document_scanner_outlined),
              tooltip: AppL10n.of(context).billDetailScanAnotherTooltip,
              onPressed: () {
                ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
                context.go(Routes.scan);
              },
            ),
          ],
        ),
        body: SafeArea(
          child: async.when(
            loading: () =>
                LoadingView(message: AppL10n.of(context).billDetailLoading),
            error: (e, _) => FailureView.message(
              message: e.toString(),
              onRetry: () => ref.invalidate(billDetailFamily(billId)),
            ),
            data: (state) => _Body(
              state: state,
              billId: billId,
              currency: CurrencyFormatter.of(state.bill.currencyCode),
            ),
          ),
        ),
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({
    required this.state,
    required this.billId,
    required this.currency,
  });

  final BillDetailState state;
  final String billId;
  final NumberFormat currency;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  // Prevents double-taps from launching concurrent heavy exports or duplicate
  // share sheets.
  bool _exporting = false;

  BillDetailState get state => widget.state;
  String get billId => widget.billId;
  NumberFormat get currency => widget.currency;

  Future<void> _toggle(BuildContext context, String pid) async {
    final err = await ref
        .read(billDetailFamily(billId).notifier)
        .toggleParticipantPaymentStatus(pid);
    // Keep local reminders in sync (best-effort, never throws): settled →
    // cancel; otherwise (re)schedule — idempotent overwrite, so un-toggling a
    // participant back to unpaid restores the nudges.
    final bill = ref.read(billDetailFamily(billId)).value?.bill;
    if (bill != null) {
      final l10n = AppL10n.of(context);
      if (bill.isSettled) {
        cancelBillReminder(
          ref,
          billId: billId,
          logTag: 'BillDetailScreen.reminderSync failed',
        );
      } else {
        scheduleBillReminder(
          ref,
          billId: billId,
          notificationTitle: l10n.reminderNotificationTitle,
          notificationBody: l10n.reminderNotificationBody(
            bill.title,
            currency.format(bill.totalAmount),
          ),
          createdAt: bill.createdAt,
          logTag: 'BillDetailScreen.reminderSync failed',
        );
      }
    }
    if (err != null && context.mounted) {
      final l10n = AppL10n.of(context);
      final msg = switch (err.kind) {
        BillDetailActionErrorKind.notFound =>
          l10n.billDetailParticipantNotFound,
        BillDetailActionErrorKind.saveStatusFailed =>
          l10n.billDetailSaveStatusFailed(err.message ?? ''),
        BillDetailActionErrorKind.stateNotReady => l10n.billDetailStateNotReady,
      };
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _shareParticipant(
    BuildContext context,
    Participant participant,
  ) async {
    final l10n = AppL10n.of(context);
    // Bank transfer info is included for all signed-in users (Free & Plus) so
    // shared settlement messages remain useful to recipients. Degrade
    // gracefully when fetching fails because far more users hit this path now.
    TransferBankInfo? bankInfo;
    try {
      // Riverpod keeps `.future` pending while it auto-retries a failed fetch
      // (~38s in total), so cap the wait: sending the bill matters more than
      // attaching the account.
      bankInfo = await ref
          .read(transferBankInfoProvider.future)
          .timeout(const Duration(seconds: 3));
    } catch (e, st) {
      AppLogger.warn(
        'BillDetailScreen._shareParticipant bankInfo failed',
        e,
        st,
      );
    }
    if (!context.mounted) return;
    final splitState = SplitState(
      bill: state.bill,
      items: state.items,
      participants: state.participants,
      assignments: state.assignments,
    );
    await launchSettlementShare(
      context: context,
      participant: participant,
      state: splitState,
      currency: currency,
      l10n: l10n,
      template: SettlementMessageTemplate.basic,
      subject: '${l10n.settlementMessageBillPrefix} ${state.bill.title}',
      bankInfo: bankInfo,
    );
  }

  Future<void> _exportCsv(BuildContext context) async {
    if (_exporting) return;
    final l10n = AppL10n.of(context);
    final isPlus = switch (ref.read(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value?.isPlus ?? false,
      _ => false,
    };
    if (!isPlus) {
      context.goNamed(Routes.settingsName);
      return;
    }

    setState(() => _exporting = true);
    try {
      final bankInfo = await ref.read(transferBankInfoProvider.future);
      if (!context.mounted) return;
      final csv = BillCsvExporter(
        state,
        l10n: l10n,
        bankInfo: bankInfo,
      ).build();
      final filename = ExportFilenames.unique(
        state.bill.title,
        state.bill.id,
        'csv',
      );
      await Share.shareXFiles(
        [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(csv)),
            mimeType: 'text/csv',
          ),
        ],
        subject: l10n.exportCsvSubject(state.bill.title),
        text: l10n.exportCsvShareText(state.bill.title),
        fileNameOverrides: [filename],
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportPdf(BuildContext context) async {
    if (_exporting) return;
    final l10n = AppL10n.of(context);
    final isPlus = switch (ref.read(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value?.isPlus ?? false,
      _ => false,
    };
    if (!isPlus) {
      context.goNamed(Routes.settingsName);
      return;
    }

    setState(() => _exporting = true);
    try {
      final bankInfo = await ref.read(transferBankInfoProvider.future);
      if (!context.mounted) return;
      final bytes = await BillPdfExporter(
        state: state,
        currency: currency,
        dateFormat: AppFormat.longDate(
          AppFormat.intlLocaleOf(Localizations.localeOf(context)),
        ),
        l10n: l10n,
        bankInfo: bankInfo,
      ).buildAsync();
      final filename = ExportFilenames.unique(
        state.bill.title,
        state.bill.id,
        'pdf',
      );
      await Share.shareXFiles(
        [XFile.fromData(bytes, mimeType: 'application/pdf')],
        subject: l10n.exportPdfSubject(state.bill.title),
        text: l10n.exportPdfShareText(state.bill.title),
        fileNameOverrides: [filename],
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportXlsx(BuildContext context) async {
    if (_exporting) return;
    final l10n = AppL10n.of(context);
    final isPlus = switch (ref.read(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value?.isPlus ?? false,
      _ => false,
    };
    if (!isPlus) {
      context.goNamed(Routes.settingsName);
      return;
    }

    setState(() => _exporting = true);
    try {
      final bankInfo = await ref.read(transferBankInfoProvider.future);
      if (!context.mounted) return;
      final bytes = await BillXlsxExporter(
        state,
        l10n: l10n,
        bankInfo: bankInfo,
      ).buildAsync();
      final filename = ExportFilenames.unique(
        state.bill.title,
        state.bill.id,
        'xlsx',
      );
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
        subject: l10n.exportXlsxSubject(state.bill.title),
        text: l10n.exportXlsxShareText(state.bill.title),
        fileNameOverrides: [filename],
      );
    } catch (e, st) {
      AppLogger.error('BillDetailScreen._exportXlsx failed', e, st);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.exportFailed)));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = state.calculateTotals();
    final byId = {for (final t in totals) t.participantId: t};
    final isPlus = switch (ref.watch(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value?.isPlus ?? false,
      _ => false,
    };
    final l10n = AppL10n.of(context);

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 24.h),
      children: [
        _HeaderCard(
          title: state.bill.title,
          totalAmount: state.bill.totalAmount,
          isSettled: state.bill.isSettled,
          paidCount: state.paidCount,
          totalCount: state.participants.length,
          receiptDate: state.bill.receiptDate ?? state.bill.createdAt,
          currency: currency,
          l10n: l10n,
        ),
        SizedBox(height: 12.h),
        _ExportActions(
          isPlus: isPlus,
          onExportPdf: () => _exportPdf(context),
          onExportCsv: () => _exportCsv(context),
          onExportXlsx: () => _exportXlsx(context),
          l10n: l10n,
        ),
        SizedBox(height: 12.h),
        if (AppConstants.shareLinksEnabled) ...[
          BillShareLinkSection(billId: billId),
          SizedBox(height: 20.h),
        ] else
          SizedBox(height: 20.h),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4.w),
          child: Text(
            l10n.billDetailParticipants,
            style: TextStyle(
              fontSize: 14.sp,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(height: 8.h),
        if (state.participants.isEmpty)
          _EmptyParticipants(billId: billId, l10n: l10n)
        else
          for (final p in state.participants)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: _ParticipantTile(
                participant: p,
                total: byId[p.id],
                currency: currency,
                onChanged: () => _toggle(context, p.id),
                onShare: () => _shareParticipant(context, p),
              ),
            ),
      ],
    );
  }
}

class _ExportActions extends StatelessWidget {
  const _ExportActions({
    required this.isPlus,
    required this.onExportPdf,
    required this.onExportCsv,
    required this.onExportXlsx,
    required this.l10n,
  });

  final bool isPlus;
  final VoidCallback onExportPdf;
  final VoidCallback onExportCsv;
  final VoidCallback onExportXlsx;
  final AppL10n l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget chip({
      required String format,
      required String tooltip,
      required VoidCallback onTap,
    }) {
      // Text-only chips: "Export" + PDF/CSV/XLSX must fit one row even on
      // narrow screens, so no per-chip icons — the lock state is conveyed
      // by the trailing Plus badge and the "(Plus)" tooltip copy.
      return Tooltip(
        message: tooltip,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: 6.w),
            minimumSize: Size(0, 32.h),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
          ),
          child: Text(
            format,
            style: TextStyle(
              fontSize: 13.sp,
              fontWeight: FontWeight.w700,
              color: isPlus ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    // Single compact row: "Export" + one chip per format. Locked (Free)
    // chips route to Settings via the existing onExport* handlers.
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(
            Icons.file_download_outlined,
            size: 18.r,
            color: scheme.onSurfaceVariant,
          ),
          SizedBox(width: 8.w),
          Text(
            'Export',
            style: TextStyle(
              fontSize: 14.sp,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          const Spacer(),
          chip(
            format: 'PDF',
            tooltip: isPlus ? l10n.exportPdf : l10n.exportPdfPlusLocked,
            onTap: onExportPdf,
          ),
          chip(
            format: 'CSV',
            tooltip: isPlus ? l10n.exportCsv : l10n.exportCsvPlusLocked,
            onTap: onExportCsv,
          ),
          chip(
            format: 'XLSX',
            tooltip: isPlus ? l10n.exportXlsx : l10n.exportXlsxPlusLocked,
            onTap: onExportXlsx,
          ),
          if (!isPlus) ...[
            SizedBox(width: 4.w),
            PlusInfoIcon(
              title: l10n.exportPdfPlusLocked,
              message: l10n.exportPlusDetail,
              iconColor: scheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.title,
    required this.totalAmount,
    required this.isSettled,
    required this.paidCount,
    required this.totalCount,
    required this.receiptDate,
    required this.currency,
    required this.l10n,
  });

  final String title;
  final double totalAmount;
  final bool isSettled;
  final int paidCount;
  final int totalCount;
  final DateTime receiptDate;
  final NumberFormat currency;
  final AppL10n l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 18.sp,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              SizedBox(width: 8.w),
              _StatusBadge(isSettled: isSettled, l10n: l10n),
            ],
          ),
          SizedBox(height: 4.h),
          Row(
            children: [
              Icon(
                Icons.event_outlined,
                size: 14.r,
                color: scheme.onSurfaceVariant,
              ),
              SizedBox(width: 4.w),
              Text(
                AppFormat.longDate(
                  AppFormat.intlLocaleOf(Localizations.localeOf(context)),
                ).format(receiptDate),
                style: TextStyle(
                  fontSize: 12.sp,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          SizedBox(height: 12.h),
          Text(
            l10n.billDetailTotalBill,
            style: TextStyle(fontSize: 12.sp, color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: 2.h),
          Text(
            currency.format(totalAmount),
            style: TextStyle(
              fontSize: 24.sp,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          if (totalCount > 0) ...[
            SizedBox(height: 12.h),
            Row(
              children: [
                Icon(
                  Icons.people_alt_outlined,
                  size: 16.r,
                  color: scheme.onSurfaceVariant,
                ),
                SizedBox(width: 6.w),
                Expanded(
                  child: Text(
                    l10n.billDetailPaidProgress(paidCount, totalCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.sp,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8.h),
            ClipRRect(
              borderRadius: BorderRadius.circular(4.r),
              child: LinearProgressIndicator(
                value: totalCount == 0 ? 0 : paidCount / totalCount,
                minHeight: 6.h,
                backgroundColor: scheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(
                  isSettled ? scheme.primary : scheme.tertiary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.isSettled, required this.l10n});

  final bool isSettled;
  final AppL10n l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = isSettled ? scheme.primaryContainer : scheme.secondaryContainer;
    final fg = isSettled
        ? scheme.onPrimaryContainer
        : scheme.onSecondaryContainer;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999.r),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isSettled ? Icons.check_circle : Icons.schedule,
            size: 14.r,
            color: fg,
          ),
          SizedBox(width: 4.w),
          Text(
            isSettled ? l10n.billDetailSettled : l10n.billDetailUnsettled,
            style: TextStyle(
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({
    required this.participant,
    required this.total,
    required this.currency,
    required this.onChanged,
    required this.onShare,
  });

  final Participant participant;
  final ParticipantTotal? total;
  final NumberFormat currency;
  final VoidCallback onChanged;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final paid = participant.isPaid;
    final amount = total?.total ?? 0;

    return Container(
          padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14.r),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  ParticipantAvatar(
                    id: participant.id,
                    name: participant.name,
                    size: 40,
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                          style: TextStyle(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w600,
                            color: paid
                                ? scheme.onSurface.withValues(alpha: 0.55)
                                : scheme.onSurface,
                            decoration: paid
                                ? TextDecoration.lineThrough
                                : TextDecoration.none,
                            decorationColor: scheme.onSurfaceVariant,
                          ),
                          child: Text(participant.name),
                        ),
                        SizedBox(height: 2.h),
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                          style: TextStyle(
                            fontSize: 13.sp,
                            fontWeight: FontWeight.w500,
                            color: paid
                                ? scheme.primary.withValues(alpha: 0.6)
                                : scheme.primary,
                            decoration: paid
                                ? TextDecoration.lineThrough
                                : TextDecoration.none,
                            decorationColor: scheme.onSurfaceVariant,
                          ),
                          child: Text(currency.format(amount)),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.outlined(
                        tooltip: AppL10n.of(context).participantShareAgain,
                        onPressed: onShare,
                        icon: const Icon(Icons.share_outlined),
                      ),
                      SizedBox(width: 4.w),
                      Switch.adaptive(
                        value: paid,
                        onChanged: (_) => onChanged(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        )
        .animate(target: paid ? 1 : 0)
        .fade(begin: 1.0, end: 0.7, duration: 220.ms);
  }
}

class _EmptyParticipants extends StatelessWidget {
  const _EmptyParticipants({required this.billId, required this.l10n});

  final String billId;
  final AppL10n l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(20.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(
            Icons.group_outlined,
            size: 40.r,
            color: scheme.onSurfaceVariant,
          ),
          SizedBox(height: 8.h),
          Text(
            l10n.billDetailEmptyParticipants,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.sp, color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: 12.h),
          FilledButton.tonalIcon(
            onPressed: () => context.pushNamed(
              Routes.billSplitName,
              pathParameters: {'billId': billId},
            ),
            icon: const Icon(Icons.call_split),
            label: Text(l10n.billDetailGoToSplit),
          ),
        ],
      ),
    );
  }
}
