import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/config/app_constants.dart';
import '../../../core/format/app_format.dart';
import '../../../core/format/currency_formatter.dart';
import '../../../core/format/money_input.dart';
import '../../../core/router/routes.dart';
import '../../../core/utils/app_logger.dart';
import '../../../data/services/settlement_reminder_service.dart';
import '../../../domain/entities/ocr_result.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../history/utils/bill_category.dart';
import '../../history/utils/bill_category_labels.dart';
import '../../settings/widgets/currency_picker_sheet.dart';
import '../../shared/widgets/app_scaffold.dart';
import '../../shared/widgets/plus_info_icon.dart';
import '../providers/bill_review_notifier.dart';

/// Mandatory verification gate between OCR success and DB persistence.
///
/// Why a manual review step: LLMs return null tax/service when the receipt
/// hides them in a footer, and qty can be fractional (Bandeng Juwana's 0.58 kg).
/// Persisting blindly risks bills with wrong totals — so the user must confirm
/// numbers and fill the gaps before save.
class BillReviewScreen extends ConsumerStatefulWidget {
  const BillReviewScreen({super.key, required this.ocr});

  final OcrResult ocr;

  @override
  ConsumerState<BillReviewScreen> createState() => _BillReviewScreenState();
}

class _BillReviewScreenState extends ConsumerState<BillReviewScreen> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _taxCtrl;
  late final TextEditingController _serviceCtrl;
  late final TextEditingController _tagsCtrl;
  final FocusNode _taxFocus = FocusNode();
  final FocusNode _serviceFocus = FocusNode();
  final Map<String, _ItemControllers> _itemCtrls = {};

  /// Amount fields whose current text cannot be parsed. The last valid value
  /// stays in the notifier, but save is blocked until the text is fixed so an
  /// invalid entry can never be persisted as a silent 0.
  final Set<String> _invalidAmounts = {};

  /// Local id of the item added most recently via "Tambah item", awaiting a
  /// post-frame focus on its name field. Consumed once in [build].
  String? _pendingNameFocusId;

  BillReviewNotifier get _notifier =>
      ref.read(billReviewFamily(widget.ocr).notifier);

  @override
  void initState() {
    super.initState();
    final initial = ref.read(billReviewFamily(widget.ocr));
    _titleCtrl = TextEditingController(text: initial.title);
    _taxCtrl = TextEditingController(
      text: initial.tax > 0 ? _fmtNum(initial.tax) : '',
    );
    _serviceCtrl = TextEditingController(
      text: initial.service > 0 ? _fmtNum(initial.service) : '',
    );
    _tagsCtrl = TextEditingController(text: initial.tags.join(', '));
    _taxFocus.addListener(() => _selectAllOnFocus(_taxCtrl, _taxFocus));
    _serviceFocus.addListener(
      () => _selectAllOnFocus(_serviceCtrl, _serviceFocus),
    );
    // Rebuild ketika fokus Pajak/Service berubah, agar _StickyBottom dapat
    // tampil/sembunyi sesuai aturan "hide sticky saat keyboard terbuka dan
    // fokus bukan di Pajak/Service".
    _taxFocus.addListener(_onSummaryFocusChange);
    _serviceFocus.addListener(_onSummaryFocusChange);
    for (final it in initial.items) {
      _itemCtrls[it.localId] = _ItemControllers.fromItem(it);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _taxCtrl.dispose();
    _serviceCtrl.dispose();
    _tagsCtrl.dispose();
    _taxFocus.dispose();
    _serviceFocus.dispose();
    for (final c in _itemCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onSummaryFocusChange() {
    if (mounted) setState(() {});
  }

  void _syncItemControllers(BillReviewState state) {
    final nextIds = state.items.map((e) => e.localId).toSet();
    _itemCtrls.removeWhere((id, ctrls) {
      if (nextIds.contains(id)) return false;
      ctrls.dispose();
      return true;
    });
    // Drop validation flags for items that no longer exist so a recycled
    // localId can never inherit a stale error.
    const pricePrefix = 'price:';
    _invalidAmounts.removeWhere(
      (key) =>
          key.startsWith(pricePrefix) &&
          !nextIds.contains(key.substring(pricePrefix.length)),
    );
    for (final it in state.items) {
      _itemCtrls.putIfAbsent(it.localId, () => _ItemControllers.fromItem(it));
    }
  }

  /// Applies a money field edit under the bill currency's grouping rules.
  ///
  /// Empty text means "no amount" (0). Anything else must parse — otherwise
  /// the field is flagged invalid and save is blocked, so a half-typed value
  /// (`12.`) or a paste that survives the formatter can never be persisted as
  /// a silent 0.
  void _updateMoney(
    String key,
    String text,
    String currencyCode,
    ValueChanged<double> apply,
  ) {
    final trimmed = text.trim();
    final parsed = trimmed.isEmpty
        ? 0.0
        : parseMoneyInput(trimmed, currencyCode: currencyCode);
    setState(() {
      if (parsed == null) {
        _invalidAmounts.add(key);
      } else {
        _invalidAmounts.remove(key);
      }
    });
    if (parsed != null) apply(parsed);
  }

  Future<void> _onSave() async {
    if (_invalidAmounts.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppL10n.of(context).billReviewInvalidAmount)),
      );
      return;
    }
    final result = await _notifier.save();
    if (!mounted) return;
    switch (result) {
      case SaveInProgress():
        // A save is already running (duplicate tap) — ignore silently.
        break;
      case SaveError():
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_saveErrorMessage(result))));
      case SaveSuccess(:final billId, :final createdAt):
        _scheduleSettlementReminder(billId, createdAt);
        // The history tab may already hold a cached first page (or be
        // showing a stale summary): force a refetch so the new bill appears
        // without the user pulling to refresh.
        ref.invalidate(historyListProvider);
        unawaited(
          context.pushNamed(
            Routes.billSplitName,
            pathParameters: {'billId': billId},
          ),
        );
    }
  }

  /// Best-effort T+3/T+7 local reminder for the new bill. Never blocks
  /// navigation and never throws: provider creation itself (e.g.
  /// SharedPreferences failure) is guarded here, everything downstream is
  /// swallowed inside the service.
  void _scheduleSettlementReminder(String billId, DateTime createdAt) {
    final state = ref.read(billReviewFamily(widget.ocr));
    final l10n = AppL10n.of(context);
    final currency = CurrencyFormatter.of(state.currency);
    final title = state.title;
    final totalLabel = currency.format(state.grandTotal);
    unawaited(() async {
      try {
        final svc = await ref.read(
          settlementReminderServiceProvider.future,
        );
        await svc.scheduleForBill(
          billId: billId,
          notificationTitle: l10n.reminderNotificationTitle,
          notificationBody: l10n.reminderNotificationBody(title, totalLabel),
          createdAt: createdAt,
        );
      } catch (e) {
        AppLogger.error(
          'BillReviewScreen.scheduleReminder failed',
          e,
        );
      }
    }());
  }

  String _saveErrorMessage(SaveError error) {
    final l10n = AppL10n.of(context);
    return switch (error.kind) {
      SaveErrorKind.titleRequired => l10n.billReviewTitleRequired,
      SaveErrorKind.itemsRequired => l10n.billReviewItemsRequired,
      SaveErrorKind.invalidItem => l10n.billReviewInvalidItem,
      SaveErrorKind.manualBillLimit => l10n.manualBillLimitReached,
      SaveErrorKind.saveBillFailed => l10n.billReviewSaveBillFailed(
        error.message ?? '',
      ),
      SaveErrorKind.saveItemsFailed => l10n.billReviewSaveItemsFailed(
        error.message ?? '',
      ),
    };
  }

  Future<void> _onPickCurrency(String current) async {
    final code = await showCurrencyPickerSheet(context, current);
    if (code == null) return;
    _notifier.setCurrency(code);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(billReviewFamily(widget.ocr));
    _syncItemControllers(state);

    // Focus the name field of a freshly added item (post-frame, once).
    final pendingFocusId = _pendingNameFocusId;
    if (pendingFocusId != null) {
      _pendingNameFocusId = null;
      final ctrls = _itemCtrls[pendingFocusId];
      if (ctrls != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ctrls.nameFocus.requestFocus();
        });
      }
    }

    final currency = CurrencyFormatter.of(state.currency);
    final isPlus = switch (ref.watch(ocrCreditStatusProvider)) {
      AsyncData(:final value) => value?.isPlus ?? false,
      _ => false,
    };
    // Manual bills (0 credit, no OCR) never show the low-confidence warning —
    // there is no AI output to double-check.
    final lowConfidence =
        !widget.ocr.isManual &&
        state.confidence < AppConstants.ocrLowConfidenceThreshold;

    // Saat keyboard terbuka dan user TIDAK sedang mengedit Pajak/Service,
    // sembunyikan _StickyBottom agar ListView item dapat ruang penuh.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final summaryFocused = _taxFocus.hasFocus || _serviceFocus.hasFocus;
    final showSticky = !keyboardOpen || summaryFocused;

    final l10n = AppL10n.of(context);

    return AppScaffold(
      // Manual bills are created from scratch, not verified from a scan —
      // give the form its own title so it can't be confused with OCR review.
      title: widget.ocr.isManual
          ? l10n.billManualTitle
          : l10n.billReviewTitle,
      body: AbsorbPointer(
        absorbing: state.saving,
        child: Column(
          children: [
            _Header(
              titleCtrl: _titleCtrl,
              receiptDate: state.receiptDate,
              currencyCode: state.currency,
              isPlus: isPlus,
              lowConfidence: lowConfidence,
              confidence: state.confidence,
              onTitleChanged: _notifier.setTitle,
              onCurrencyChanged: () => _onPickCurrency(state.currency),
              category: state.category,
              tagsCtrl: _tagsCtrl,
              onCategoryChanged: _notifier.setCategory,
              onTagsChanged: (v) => _notifier.setTagsField(v, isPlus: isPlus),
            ),
            if (state.suspectThousandsBug)
              Padding(
                padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 8.h),
                child: const _SuspectThousandsBanner(),
              ),
            if (state.hasMismatch && state.detectedTotal != null)
              Padding(
                padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 12.h),
                child: _MismatchBanner(
                  computed: state.grandTotal,
                  detected: state.detectedTotal!,
                  currency: currency,
                ),
              ),
            if (widget.ocr.isManual)
              Padding(
                padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 4.h),
                child: state.items.isEmpty
                    ? Text(
                        l10n.manualBillEmptyHint,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.sp,
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurfaceVariant,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.swipe_left_outlined,
                            size: 15.r,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                          SizedBox(width: 6.w),
                          Flexible(
                            child: Text(
                              l10n.billReviewSwipeHint,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.sp,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.only(bottom: 8.h),
                itemCount: state.items.length + 1,
                itemBuilder: (context, index) {
                  if (index == state.items.length) {
                    return Padding(
                      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 8.h),
                      child: OutlinedButton.icon(
                        // Jump straight into the new row's name field: the
                        // first thing a manual entry needs is the item name.
                        onPressed: () {
                          final before = state.items
                              .map((e) => e.localId)
                              .toSet();
                          _notifier.addItem();
                          for (final it
                              in ref
                                  .read(billReviewFamily(widget.ocr))
                                  .items) {
                            if (!before.contains(it.localId)) {
                              _pendingNameFocusId = it.localId;
                              break;
                            }
                          }
                        },
                        icon: const Icon(Icons.add),
                        label: Text(l10n.billReviewAddItem),
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size.fromHeight(44.h),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12.r),
                          ),
                        ),
                      ),
                    );
                  }
                  final item = state.items[index];
                  final ctrls = _itemCtrls[item.localId]!;
                  return Dismissible(
                    key: ValueKey(item.localId),
                    direction: DismissDirection.endToStart,
                    background: _SwipeBackground(),
                    confirmDismiss: (_) async {
                      final hasContent =
                          item.name.trim().isNotEmpty || item.price > 0;
                      if (!hasContent) return true;
                      return await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: Text(l10n.billReviewDeleteItemTitle),
                              content: Text(
                                l10n.billReviewDeleteItemBody(
                                  item.name.isEmpty
                                      ? l10n.billReviewUnnamedItem
                                      : item.name,
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: Text(l10n.cancelAction),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: Text(l10n.deleteBillAction),
                                ),
                              ],
                            ),
                          ) ??
                          false;
                    },
                    onDismissed: (_) => _notifier.removeItem(item.localId),
                    child: _ItemCard(
                      item: item,
                      controllers: ctrls,
                      onNameChanged: (v) =>
                          _notifier.updateItem(item.localId, name: v),
                      onPriceChanged: (v) => _updateMoney(
                        'price:${item.localId}',
                        v,
                        state.currency,
                        (value) => _notifier.updateItem(
                          item.localId,
                          price: value,
                        ),
                      ),
                      priceError: _invalidAmounts.contains(
                        'price:${item.localId}',
                      )
                          ? l10n.billReviewInvalidAmount
                          : null,
                      onQtyChanged: (v) => _notifier.updateItem(
                        item.localId,
                        qty: double.tryParse(v.trim()) ?? 0,
                      ),
                    ),
                  );
                },
              ),
            ),
            if (showSticky)
              _StickyBottom(
                state: state,
                currency: currency,
                taxCtrl: _taxCtrl,
                serviceCtrl: _serviceCtrl,
                taxFocus: _taxFocus,
                serviceFocus: _serviceFocus,
                taxError: _invalidAmounts.contains('tax')
                    ? l10n.billReviewInvalidAmount
                    : null,
                serviceError: _invalidAmounts.contains('service')
                    ? l10n.billReviewInvalidAmount
                    : null,
                onTaxChanged: (v) => _updateMoney(
                  'tax',
                  v,
                  state.currency,
                  _notifier.setTax,
                ),
                onServiceChanged: (v) => _updateMoney(
                  'service',
                  v,
                  state.currency,
                  _notifier.setService,
                ),
                onSave: _onSave,
              ),
          ],
        ),
      ),
    );
  }
}

String _fmtNum(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

void _selectAllOnFocus(TextEditingController c, FocusNode node) {
  if (node.hasFocus && c.text.isNotEmpty) {
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
  }
}

class _ItemControllers {
  _ItemControllers({
    required this.name,
    required this.price,
    required this.qty,
  }) {
    nameFocus.addListener(() => _selectAll(name, nameFocus));
    priceFocus.addListener(() => _selectAll(price, priceFocus));
    qtyFocus.addListener(() => _selectAll(qty, qtyFocus));
  }

  factory _ItemControllers.fromItem(BillReviewItem it) => _ItemControllers(
    name: TextEditingController(text: it.name),
    price: TextEditingController(text: _fmtNum(it.price)),
    qty: TextEditingController(text: _fmtNum(it.qty)),
  );

  final TextEditingController name;
  final TextEditingController price;
  final TextEditingController qty;
  final FocusNode nameFocus = FocusNode();
  final FocusNode priceFocus = FocusNode();
  final FocusNode qtyFocus = FocusNode();

  static void _selectAll(TextEditingController c, FocusNode node) {
    if (node.hasFocus && c.text.isNotEmpty) {
      c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    }
  }

  void dispose() {
    name.dispose();
    price.dispose();
    qty.dispose();
    nameFocus.dispose();
    priceFocus.dispose();
    qtyFocus.dispose();
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.titleCtrl,
    required this.receiptDate,
    required this.currencyCode,
    required this.isPlus,
    required this.lowConfidence,
    required this.confidence,
    required this.onTitleChanged,
    required this.onCurrencyChanged,
    required this.category,
    required this.tagsCtrl,
    required this.onCategoryChanged,
    required this.onTagsChanged,
  });

  final TextEditingController titleCtrl;
  final DateTime? receiptDate;
  final String currencyCode;
  final bool isPlus;
  final bool lowConfidence;
  final double confidence;
  final ValueChanged<String> onTitleChanged;
  final VoidCallback onCurrencyChanged;
  final String category;
  final TextEditingController tagsCtrl;
  final ValueChanged<String> onCategoryChanged;
  final ValueChanged<String> onTagsChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 12.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storefront, size: 22.r, color: scheme.primary),
              SizedBox(width: 10.w),
              Expanded(
                child: TextField(
                  controller: titleCtrl,
                  onChanged: onTitleChanged,
                  style: TextStyle(
                    fontSize: 20.sp,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: AppL10n.of(context).billReviewMerchantHint,
                    hintStyle: TextStyle(
                      fontSize: 20.sp,
                      color: scheme.outline,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (receiptDate != null) ...[
            SizedBox(height: 6.h),
            Padding(
              padding: EdgeInsets.only(left: 32.w),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 14.r,
                    color: scheme.outline,
                  ),
                  SizedBox(width: 6.w),
                  Text(
                    AppFormat.longDate(
                      AppFormat.intlLocaleOf(Localizations.localeOf(context)),
                    ).format(receiptDate!),
                    style: TextStyle(fontSize: 12.sp, color: scheme.outline),
                  ),
                ],
              ),
            ),
          ],
          SizedBox(height: 8.h),
          Padding(
            padding: EdgeInsets.only(left: 32.w),
            child: Wrap(
              spacing: 8.w,
              runSpacing: 6.h,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  avatar: Icon(
                    isPlus ? Icons.payments_outlined : Icons.lock_outline,
                    size: 16.r,
                  ),
                  label: Text(
                    '$currencyCode · ${CurrencyFormatter.displayName(currencyCode)}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: isPlus ? onCurrencyChanged : null,
                  visualDensity: VisualDensity.compact,
                ),
                if (!isPlus)
                  PlusInfoIcon(
                    title: AppL10n.of(context).billReviewCurrencyPlusTitle,
                    message: AppL10n.of(context).billReviewCurrencyPlusDetail,
                    iconColor: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
          SizedBox(height: 8.h),
          _CategorySection(
            category: category,
            tagsCtrl: tagsCtrl,
            isPlus: isPlus,
            onCategoryChanged: onCategoryChanged,
            onTagsChanged: onTagsChanged,
          ),
          if (lowConfidence) ...[
            SizedBox(height: 10.h),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
              decoration: BoxDecoration(
                color: scheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(8.r),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 14.r,
                    color: scheme.onTertiaryContainer,
                  ),
                  SizedBox(width: 6.w),
                  Flexible(
                    child: Text(
                      AppL10n.of(context).billReviewAiLowConfidence(
                        (confidence * 100).toStringAsFixed(0),
                      ),
                      style: TextStyle(
                        fontSize: 11.sp,
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Category + tags block as a collapsed-by-default section. The header shows
/// the active category so the current value is visible without expanding.
class _CategorySection extends StatefulWidget {
  const _CategorySection({
    required this.category,
    required this.tagsCtrl,
    required this.isPlus,
    required this.onCategoryChanged,
    required this.onTagsChanged,
  });

  final String category;
  final TextEditingController tagsCtrl;
  final bool isPlus;
  final ValueChanged<String> onCategoryChanged;
  final ValueChanged<String> onTagsChanged;

  @override
  State<_CategorySection> createState() => _CategorySectionState();
}

class _CategorySectionState extends State<_CategorySection> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppL10n.of(context);
    return Padding(
      padding: EdgeInsets.only(left: 32.w),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          initiallyExpanded: false,
          title: Row(
            children: [
              Icon(
                Icons.label_outline,
                size: 14.r,
                color: scheme.outline,
              ),
              SizedBox(width: 6.w),
              Expanded(
                child: Text(
                  '${l10n.categoryLabel}: ${categoryLabel(widget.category, l10n)}',
                  style: TextStyle(fontSize: 12.sp, color: scheme.outline),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          children: [
            Wrap(
              spacing: 8.w,
              runSpacing: 6.h,
              children: [
                for (final preset in BillCategory.presets)
                  ChoiceChip(
                    label: Text(categoryLabel(preset, l10n)),
                    selected: widget.category == preset,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => widget.onCategoryChanged(preset),
                  ),
              ],
            ),
            SizedBox(height: 8.h),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final rawCount = BillCategory.parseTagsField(
                        widget.tagsCtrl.text,
                      ).length;
                      final keptCount = BillCategory.normalizeTags(
                        BillCategory.parseTagsField(widget.tagsCtrl.text),
                      ).length;
                      // Overflow = raw entries beyond the kept 5 (extra items
                      // or dupes/empties trimmed away): surface the cap error.
                      final overflow = widget.isPlus && rawCount > keptCount;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: widget.tagsCtrl,
                            enabled: widget.isPlus,
                            onChanged: (v) {
                              widget.onTagsChanged(v);
                              // Rebuild to refresh the n/5 counter + error.
                              (context as Element).markNeedsBuild();
                            },
                            style: TextStyle(fontSize: 13.sp),
                            decoration: InputDecoration(
                              isDense: true,
                              border: const OutlineInputBorder(),
                              labelText: l10n.tagLabel,
                              helperText: widget.isPlus ? '$keptCount/5' : null,
                              errorText: overflow ? l10n.tagLimitReached : null,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                if (!widget.isPlus) ...[
                  SizedBox(width: 4.w),
                  PlusInfoIcon(
                    title: l10n.tagLabel,
                    message: l10n.tagPlusLocked,
                    iconColor: scheme.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.item,
    required this.controllers,
    required this.onNameChanged,
    required this.onPriceChanged,
    required this.priceError,
    required this.onQtyChanged,
  });

  final BillReviewItem item;
  final _ItemControllers controllers;
  final ValueChanged<String> onNameChanged;
  final ValueChanged<String> onPriceChanged;
  final String? priceError;
  final ValueChanged<String> onQtyChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14.r),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14.w, 12.h, 14.w, 12.h),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controllers.name,
              focusNode: controllers.nameFocus,
              onChanged: onNameChanged,
              style: TextStyle(fontSize: 15.sp, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: AppL10n.of(context).billReviewItemNameHint,
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            SizedBox(height: 8.h),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: controllers.qty,
                    focusNode: controllers.qtyFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    onChanged: onQtyChanged,
                    decoration: InputDecoration(
                      labelText: AppL10n.of(context).billReviewQtyLabel,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10.r),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: 10.w),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: controllers.price,
                    focusNode: controllers.priceFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      // Grouping separators are part of how receipts print
                      // money in IDR/EUR (`12.500`, `12.500,50`), so they
                      // must survive the formatter and reach the parser.
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    onChanged: onPriceChanged,
                    decoration: InputDecoration(
                      labelText: AppL10n.of(context).billReviewUnitPriceLabel,
                      errorText: priceError,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10.r),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: 16.w, vertical: 6.h),
      padding: EdgeInsets.symmetric(horizontal: 20.w),
      alignment: Alignment.centerRight,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.error,
        borderRadius: BorderRadius.circular(14.r),
      ),
      child: Icon(
        Icons.delete_sweep,
        color: Theme.of(context).colorScheme.onError,
        size: 24.r,
      ),
    );
  }
}

class _StickyBottom extends StatelessWidget {
  const _StickyBottom({
    required this.state,
    required this.currency,
    required this.taxCtrl,
    required this.serviceCtrl,
    required this.taxFocus,
    required this.serviceFocus,
    required this.taxError,
    required this.serviceError,
    required this.onTaxChanged,
    required this.onServiceChanged,
    required this.onSave,
  });

  final BillReviewState state;
  final NumberFormat currency;
  final TextEditingController taxCtrl;
  final TextEditingController serviceCtrl;
  final FocusNode taxFocus;
  final FocusNode serviceFocus;
  final String? taxError;
  final String? serviceError;
  final ValueChanged<String> onTaxChanged;
  final ValueChanged<String> onServiceChanged;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppL10n.of(context);
    final totalColor = state.hasMismatch
        ? Colors.orange.shade700
        : scheme.onSurface;

    return Material(
      elevation: 8,
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 12.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Theme(
                data: Theme.of(
                  context,
                ).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.only(top: 10.h, bottom: 8.h),
                  title: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10n.billReviewSubtotalLabel, style: TextStyle(fontSize: 14.sp)),
                      Text(
                        currency.format(state.subtotal),
                        style: TextStyle(fontSize: 14.sp),
                      ),
                    ],
                  ),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: taxCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.,]'),
                              ),
                            ],
                            focusNode: taxFocus,
                            onChanged: onTaxChanged,
                            decoration: InputDecoration(
                              labelText: AppL10n.of(context).billReviewTaxLabel,
                              errorText: taxError,
                              isDense: true,
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.always,
                              labelStyle: TextStyle(fontSize: 12.sp),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10.r),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: 10.w),
                        Expanded(
                          child: TextField(
                            controller: serviceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.,]'),
                              ),
                            ],
                            focusNode: serviceFocus,
                            onChanged: onServiceChanged,
                            decoration: InputDecoration(
                              labelText: AppL10n.of(
                                context,
                              ).billReviewServiceLabel,
                              errorText: serviceError,
                              isDense: true,
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.always,
                              labelStyle: TextStyle(fontSize: 12.sp),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10.r),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(height: 4.h),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    l10n.billReviewTotalLabel,
                    style: TextStyle(
                      fontSize: 18.sp,
                      fontWeight: FontWeight.w700,
                      color: totalColor,
                    ),
                  ),
                  Text(
                    currency.format(state.grandTotal),
                    style: TextStyle(
                      fontSize: 20.sp,
                      fontWeight: FontWeight.w700,
                      color: totalColor,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12.h),
              _SaveButton(saving: state.saving, onTap: onSave),
            ],
          ),
        ),
      ),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.saving, required this.onTap});

  final bool saving;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 52.h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primary,
              Color.alphaBlend(
                Colors.black.withValues(alpha: 0.15),
                scheme.primary,
              ),
            ],
          ),
          borderRadius: BorderRadius.circular(14.r),
          boxShadow: [
            BoxShadow(
              color: scheme.primary.withValues(alpha: 0.30),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14.r),
            onTap: saving ? null : onTap,
            child: Center(
              child: saving
                  ? SizedBox(
                      width: 22.w,
                      height: 22.w,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation(scheme.onPrimary),
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle,
                          color: scheme.onPrimary,
                          size: 20.r,
                        ),
                        SizedBox(width: 8.w),
                        Text(
                          AppL10n.of(context).billReviewSaveBill,
                          style: TextStyle(
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w600,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuspectThousandsBanner extends StatelessWidget {
  const _SuspectThousandsBanner();

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return Container(
      padding: EdgeInsets.all(12.w),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(10.r),
        border: Border.all(color: Colors.red.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: Colors.red.shade700, size: 20.r),
          SizedBox(width: 8.w),
          Expanded(
            child: Text(
              l10n.reviewSuspectThousandsBug,
              style: TextStyle(fontSize: 12.sp, color: Colors.red.shade900),
            ),
          ),
        ],
      ),
    );
  }
}

class _MismatchBanner extends StatelessWidget {
  const _MismatchBanner({
    required this.computed,
    required this.detected,
    required this.currency,
  });

  final double computed;
  final double detected;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(12.w),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(10.r),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.orange.shade700,
            size: 20.r,
          ),
          SizedBox(width: 8.w),
          Expanded(
            child: Text(
              AppL10n.of(context).billReviewMismatch(
                currency.format(computed),
                currency.format(detected),
              ),
              style: TextStyle(fontSize: 12.sp, color: Colors.orange.shade900),
            ),
          ),
        ],
      ),
    );
  }
}
