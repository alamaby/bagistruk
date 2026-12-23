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

import '../../../core/billing/share_link_token.dart';
import '../../../core/config/app_constants.dart';
import '../../../core/error/result.dart';
import '../../../core/format/app_format.dart';
import '../../../core/format/currency_formatter.dart';
import '../../../core/router/routes.dart';
import '../../../core/utils/app_logger.dart';
import '../../../data/services/settlement_reminder_service.dart';
import '../../../domain/entities/auth_snapshot.dart';
import '../../../domain/entities/participant.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../auth/providers/auth_providers.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../settings/providers/transfer_bank_info_provider.dart';
import '../../shared/widgets/loading_view.dart';
import '../../shared/widgets/plus_info_icon.dart';
import '../export/bill_csv_exporter.dart';
import '../export/bill_pdf_exporter.dart';
import '../export/bill_xlsx_exporter.dart';
import '../export/export_filenames.dart';
import '../providers/bill_detail_notifier.dart';
import '../providers/bill_duplicator_provider.dart';
import '../providers/bill_share_link_notifier.dart';
import '../providers/bill_templates_notifier.dart';
import '../providers/split_notifier.dart' show ParticipantTotal, SplitState;
import '../utils/settlement_share_launcher.dart';
import '../utils/settlement_message_builder.dart';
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
            _DetailMenu(billId: billId),
            IconButton(
              icon: const Icon(Icons.document_scanner_outlined),
              tooltip: AppL10n.of(context).billDetailScanAnotherTooltip,
              onPressed: () => context.go(Routes.scan),
            ),
          ],
        ),
        body: SafeArea(
          child: async.when(
            loading: () =>
                LoadingView(message: AppL10n.of(context).billDetailLoading),
            error: (e, _) => _ErrorView(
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
      final title = bill.title;
      final totalLabel = currency.format(bill.totalAmount);
      final settled = bill.isSettled;
      unawaited(() async {
        try {
          final svc = await ref.read(
            settlementReminderServiceProvider.future,
          );
          if (settled) {
            await svc.cancelForBill(billId);
          } else {
            await svc.scheduleForBill(
              billId: billId,
              notificationTitle: l10n.reminderNotificationTitle,
              notificationBody: l10n.reminderNotificationBody(
                title,
                totalLabel,
              ),
              createdAt: bill.createdAt,
            );
          }
        } catch (e) {
          AppLogger.error('BillDetailScreen.reminderSync failed', e);
        }
      }());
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
    final creditStatus = await ref.read(ocrCreditStatusProvider.future);
    final isPlus = creditStatus?.isPlus ?? false;
    final bankInfo = isPlus
        ? await ref.read(transferBankInfoProvider.future)
        : null;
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
          _ShareLinkSection(billId: billId),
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
                Text(
                  l10n.billDetailPaidProgress(paidCount, totalCount),
                  style: TextStyle(
                    fontSize: 12.sp,
                    color: scheme.onSurfaceVariant,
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

/// Owner-side share-link controls (M2/F5): create/copy a 7-day read-only
/// link, show its expiry while active, revoke it. The raw token lives only
/// in the creating session (clipboard + in-memory `lastLink`); reopening the
/// screen shows expiry + revoke for the active row resolved by hash lookup.
class _ShareLinkSection extends ConsumerStatefulWidget {
  const _ShareLinkSection({required this.billId});

  final String billId;

  @override
  ConsumerState<_ShareLinkSection> createState() => _ShareLinkSectionState();
}

class _ShareLinkSectionState extends ConsumerState<_ShareLinkSection> {
  /// Guards the create button while an RPC is in flight. A rapid double-tap
  /// would otherwise fire two creates — the second one bouncing off the
  /// Free 1-active cap with a confusing limit/upgrade snackbar.
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(billShareLinkFamily(widget.billId).notifier).load(widget.billId),
    );
  }

  /// Two-line share text: tappable link first, then a localized fallback
  /// line for recipients without the app (custom-scheme links are dead
  /// text there). See plan 2026-09-08-share-link-deferred.
  String _shareText(AppL10n l10n, String link) =>
      ShareLinkToken.shareText(
        link: link,
        fallbackLine: l10n.shareLinkWebFallback(AppConstants.websiteUrl),
      );

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    if (_creating) return;
    final proceed = await _confirmIfExpiring(context, ref, isRotate: false);
    if (!proceed || !context.mounted) return;
    setState(() => _creating = true);
    try {
      final result = await ref
          .read(billShareLinkFamily(widget.billId).notifier)
          .createAndCopy(widget.billId);
      if (!context.mounted) return;
      await _afterCreate(context, ref, result);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  /// Pre-create warning: creating a link can kill older link(s) (Free global
  /// 1-active, Plus FIFO at 5). Returns true when nothing will die or the
  /// user confirmed. Fail-safe: an unknown quota still warns Free users
  /// (assume the worst) but never blocks creation.
  Future<bool> _confirmIfExpiring(
    BuildContext context,
    WidgetRef ref, {
    required bool isRotate,
  }) async {
    final l10n = AppL10n.of(context);
    final quota = ref.read(shareQuotaProvider).value;
    final isPlus =
        quota?.isPlus ??
        switch (ref.read(ocrCreditStatusProvider)) {
          AsyncData(:final value) => value?.isPlus ?? false,
          _ => false,
        };
    String? title;
    String? body;
    if (isRotate) {
      title = l10n.shareLinkWarnRotateTitle;
      body = l10n.shareLinkWarnRotateBody;
    } else if (quota != null) {
      if (!quota.willExpireOld) return true;
      if (quota.isPlus) {
        title = l10n.shareLinkWarnPlusTitle;
        body = l10n.shareLinkWarnPlusBody;
      } else {
        title = l10n.shareLinkWarnFreeTitle;
        body = l10n.shareLinkWarnFreeBody;
      }
    } else if (!isPlus) {
      title = l10n.shareLinkWarnFreeTitle;
      body = l10n.shareLinkWarnFreeBody;
    } else {
      return true;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title!),
        content: Text(body!),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancelAction),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.shareLinkWarnContinue),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Shows the snackbar for a create outcome, then reconciles the panel
  /// against the server: a failed/limited create must not leave a stale
  /// "no link" button when a live link actually exists (e.g. the token was
  /// created server-side but the response was lost, or the state predates
  /// a link made on another device).
  Future<void> _afterCreate(
    BuildContext context,
    WidgetRef ref,
    ShareLinkResult result,
  ) async {
    final notifier = ref.read(billShareLinkFamily(widget.billId).notifier);
    // Quota counts changed server-side — refresh the note + future warnings.
    ref.invalidate(shareQuotaProvider);
    if (result.link == null) {
      await notifier.load(widget.billId);
      if (!context.mounted) return;
    }
    final l10n = AppL10n.of(context);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (result.link != null) {
      // Tell the truth about auto-revoked older links (global quota).
      final quota = ref.read(shareQuotaProvider).value;
      final isPlus =
          quota?.isPlus ??
          switch (ref.read(ocrCreditStatusProvider)) {
            AsyncData(:final value) => value?.isPlus ?? false,
            _ => false,
          };
      final message = result.revokedCount > 0
          ? (isPlus
                ? l10n.shareLinkRevokedOldPlus
                : l10n.shareLinkRevokedOldFree)
          : l10n.shareLinkCopied;
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: l10n.splitSummaryShare,
            onPressed: () {
              final link = ref
                  .read(billShareLinkFamily(widget.billId))
                  .value
                  ?.lastLink;
              if (link != null) Share.share(_shareText(l10n, link));
            },
          ),
        ),
      );
      return;
    }
    if (ref.read(billShareLinkFamily(widget.billId)).value != null) {
      return; // load() found the live link — panel now shows it, no error UI.
    }
    if (result.rateLimited) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.shareLinkRateLimited)),
      );
    } else if (result.limited) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.shareLinkFreeLimit),
          action: SnackBarAction(
            label: l10n.billingUpgradePlus,
            onPressed: () => context.pushNamed(Routes.settingsName),
          ),
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.shareLinkCreateFailed)),
      );
    }
  }

  /// Active-link body with skew-tolerant countdown. Server `expires_at` is
  /// the sole source of truth: once remaining hits zero we render the
  /// expired state (revoking a dead token would be a pointless no-op) and
  /// offer a fresh create instead.
  Widget _activeLinkBody(
    BuildContext context,
    WidgetRef ref,
    AppL10n l10n,
    ColorScheme scheme,
    BillShareState? value,
  ) {
    final expiresAt = value!.expiresAt;
    final remaining = ShareLinkCountdown.remaining(
      expiresAt: expiresAt,
      now: DateTime.now(),
    );
    if (remaining == Duration.zero) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.shareLinkExpired,
            style: TextStyle(fontSize: 13.sp, color: scheme.error),
          ),
          SizedBox(height: 8.h),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _creating ? null : () => _create(context, ref),
              icon: const Icon(Icons.content_copy_outlined),
              label: Text(l10n.shareLinkCreate),
            ),
          ),
        ],
      );
    }
    final countdown = remaining.inHours >= 24
        ? l10n.shareLinkCountdownDays(remaining.inHours ~/ 24)
        : remaining.inHours >= 1
        ? l10n.shareLinkCountdownHours(remaining.inHours)
        : l10n.shareLinkCountdownMinutes(
            ShareLinkCountdown.wholeMinutes(remaining),
          );
    // One compact row: countdown text on the left, icon-only actions on
    // the right (re-share when this session holds the raw link, revoke).
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                countdown,
                style: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              SizedBox(height: 2.h),
              Text(
                l10n.shareLinkExpiresIn(
                  DateFormat.yMMMd(
                    AppFormat.intlLocaleOf(Localizations.localeOf(context)),
                  ).format(expiresAt.toLocal()),
                ),
                style: TextStyle(
                  fontSize: 13.sp,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (value.lastLink != null)
          IconButton(
            tooltip: l10n.splitSummaryShare,
            visualDensity: VisualDensity.compact,
            onPressed: _creating
                ? null
                : () => Share.share(_shareText(l10n, value.lastLink!)),
            icon: const Icon(Icons.share_outlined),
          ),
        // Always available while a link is active: re-copies the known raw
        // link, or rotates (revoke + fresh create) when this session never
        // saw the raw token.
        IconButton(
          tooltip: l10n.shareLinkCreate,
          visualDensity: VisualDensity.compact,
          onPressed: _creating ? null : () => _recopy(context, ref),
          icon: const Icon(Icons.content_copy_outlined),
        ),
        IconButton(
          tooltip: l10n.shareLinkRevoke,
          visualDensity: VisualDensity.compact,
          onPressed: _creating ? null : () => _revoke(context, ref, value.tokenId),
          icon: const Icon(Icons.link_off_outlined),
        ),
      ],
    );
  }

  Future<void> _recopy(BuildContext context, WidgetRef ref) async {
    if (_creating) return;
    // Rotating (this session never saw the raw token) kills the current
    // link — warn first. A plain re-copy kills nothing.
    final current = ref.read(billShareLinkFamily(widget.billId)).value;
    final wasRotate = current != null && current.lastLink == null;
    if (wasRotate) {
      final proceed = await _confirmIfExpiring(context, ref, isRotate: true);
      if (!proceed || !context.mounted) return;
    }
    setState(() => _creating = true);
    try {
      final result = await ref
          .read(billShareLinkFamily(widget.billId).notifier)
          .recopyOrRotate(widget.billId);
      if (!context.mounted) return;
      ref.invalidate(shareQuotaProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              result.link == null
                  ? AppL10n.of(context).shareLinkCreateFailed
                  : wasRotate
                  ? AppL10n.of(context).shareLinkRotated
                  : AppL10n.of(context).shareLinkCopied,
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    String tokenId,
  ) async {
    final ok = await ref
        .read(billShareLinkFamily(widget.billId).notifier)
        .revoke(tokenId);
    if (!context.mounted) return;
    if (ok) ref.invalidate(shareQuotaProvider);
    final l10n = AppL10n.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(ok ? l10n.shareLinkRevoked : l10n.shareLinkCreateFailed),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final async = ref.watch(billShareLinkFamily(widget.billId));
    final quota = ref.watch(shareQuotaProvider).value;
    final isPlus =
        quota?.isPlus ??
        switch (ref.watch(ocrCreditStatusProvider)) {
          AsyncData(:final value) => value?.isPlus ?? false,
          _ => false,
        };

    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.link_outlined,
                size: 18.r,
                color: scheme.onSurfaceVariant,
              ),
              SizedBox(width: 8.w),
              Text(
                l10n.shareLinkSectionTitle,
                style: TextStyle(
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          // Permanent quota note so the limit is known before intent forms
          // (the dialog alone only fires at tap time).
          Text(
            quota == null
                ? (isPlus
                      ? l10n.shareLinkQuotaPlusNote
                      : l10n.shareLinkQuotaFreeNote)
                : (quota.isPlus
                      ? l10n.shareLinkQuotaPlusUsed(
                          quota.activeCount,
                          quota.maxAllowed,
                        )
                      : l10n.shareLinkQuotaFreeNote),
            style: TextStyle(fontSize: 12.sp, color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: 8.h),
          switch (async) {
            AsyncLoading() => const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: CircularProgressIndicator(),
              ),
            ),
            AsyncError() => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.shareLinkCreateFailed,
                  style: TextStyle(fontSize: 13.sp, color: scheme.error),
                ),
                SizedBox(height: 8.h),
                OutlinedButton.icon(
                  onPressed: () => ref
                      .read(
                        billShareLinkFamily(widget.billId).notifier,
                      )
                      .load(widget.billId),
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(l10n.retry),
                ),
              ],
            ),
            AsyncData(:final value) when value == null => SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _creating ? null : () => _create(context, ref),
                icon: const Icon(Icons.content_copy_outlined),
                label: Text(l10n.shareLinkCreate),
              ),
            ),
            AsyncData(:final value) =>
              _activeLinkBody(context, ref, l10n, scheme, value),
          },
        ],
      ),
    );
  }
}

/// M4/F12 overflow menu: one-tap duplicate + save-as-template. Stateful to
/// hold the in-flight busy flag; results surface as SnackBars and duplicate
/// navigates to the fresh bill's detail screen.
class _DetailMenu extends ConsumerStatefulWidget {
  const _DetailMenu({required this.billId});

  final String billId;

  @override
  ConsumerState<_DetailMenu> createState() => _DetailMenuState();
}

enum _DetailMenuAction { rename, duplicate, saveAsTemplate }

class _DetailMenuState extends ConsumerState<_DetailMenu> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return PopupMenuButton<_DetailMenuAction>(
      tooltip: MaterialLocalizations.of(context).showMenuTooltip,
      icon: _busy
          ? SizedBox(
              width: 20.w,
              height: 20.w,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.more_vert),
      onSelected: _busy ? null : _onSelected,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _DetailMenuAction.rename,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.edit_outlined),
            title: Text(l10n.billRename),
          ),
        ),
        PopupMenuItem(
          value: _DetailMenuAction.duplicate,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.copy_outlined),
            title: Text(l10n.billDuplicate),
          ),
        ),
        PopupMenuItem(
          value: _DetailMenuAction.saveAsTemplate,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bookmark_add_outlined),
            title: Text(l10n.billSaveAsTemplate),
          ),
        ),
      ],
    );
  }

  Future<void> _onSelected(_DetailMenuAction action) async {
    switch (action) {
      case _DetailMenuAction.rename:
        await _rename();
      case _DetailMenuAction.duplicate:
        await _duplicate();
      case _DetailMenuAction.saveAsTemplate:
        await _saveAsTemplate();
    }
  }

  /// Rename dialog prefilled with the current title — the way to fix up a
  /// duplicated bill's name (or any bill's). Empty input is rejected with a
  /// validation snackbar; unchanged titles skip the network call.
  Future<void> _rename() async {
    final l10n = AppL10n.of(context);
    final currentTitle =
        ref.read(billDetailFamily(widget.billId)).value?.bill.title ?? '';
    final controller = TextEditingController(text: currentTitle);
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.billRenameTitle),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 60,
            maxLines: 1,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(hintText: l10n.billRenameHint),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(l10n.billRename),
            ),
          ],
        ),
      );
      if (name == null || !context.mounted) return;
      if (name.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.billRenameEmpty)));
        return;
      }
      setState(() => _busy = true);
      try {
        final err = await ref
            .read(billDetailFamily(widget.billId).notifier)
            .renameBill(name);
        if (!context.mounted) return;
        if (err != null) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(l10n.billRenameFailed)));
          return;
        }
        ref.invalidate(historyListProvider);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.billRenameSuccess)));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _duplicate() async {
    final l10n = AppL10n.of(context);
    setState(() => _busy = true);
    try {
      final res = await ref
          .read(billDuplicatorProvider)
          .duplicate(widget.billId);
      if (!context.mounted) return;
      switch (res) {
        case ResultFailure():
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(l10n.billDuplicateFailed)),
            );
        case Success(:final data):
          ref.invalidate(historyListProvider);
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(l10n.billDuplicateSuccess)),
            );
          // Fire-and-forget: navigation owns its own lifecycle; awaiting
          // it here would only delay the busy-flag reset in `finally`.
          unawaited(
            context.pushNamed(
              Routes.billDetailName,
              pathParameters: {'billId': data},
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAsTemplate() async {
    final l10n = AppL10n.of(context);
    final controller = TextEditingController();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.billTemplateNameTitle),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 60,
            maxLines: 1,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: l10n.billTemplateNameHint,
            ),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(l10n.billSaveAsTemplate),
            ),
          ],
        ),
      );
      if (name == null || !context.mounted) return;
      if (name.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(l10n.billTemplateNameEmpty)),
          );
        return;
      }
      setState(() => _busy = true);
      try {
        final result = await ref
            .read(billTemplatesProvider.notifier)
            .createFromBill(billId: widget.billId, name: name);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                result.ok
                    ? l10n.billTemplateSaved
                    : result.limited
                    ? l10n.billTemplateLimitReached
                    : l10n.billTemplateFailed,
              ),
            ),
          );
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    } finally {
      controller.dispose();
    }
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(24.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: scheme.error, size: 48.r),
            SizedBox(height: 12.h),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14.sp),
            ),
            SizedBox(height: 16.h),
            FilledButton.tonal(
              onPressed: onRetry,
              child: Text(AppL10n.of(context).retry),
            ),
          ],
        ),
      ),
    );
  }
}
