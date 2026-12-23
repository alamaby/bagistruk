import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../domain/entities/bill_payment_status.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../providers/history_filter_notifier.dart';
import '../utils/bill_category.dart';
import '../utils/bill_category_labels.dart';

class HistorySearchField extends StatelessWidget {
  const HistorySearchField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 8.h),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          controller: controller,
          focusNode: focusNode,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            hintText: l10n.historySearchHint,
            border: const OutlineInputBorder(),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).deleteButtonTooltip,
                    icon: const Icon(Icons.clear),
                    onPressed: onClear,
                  ),
          ),
        ),
      ),
    );
  }
}

class HistoryActiveFilterChips extends StatelessWidget {
  const HistoryActiveFilterChips({
    super.key,
    required this.filter,
    required this.currencies,
    required this.onRemoveStatus,
    required this.onRemoveCurrency,
    required this.onRemoveCategory,
    required this.onRemoveQuery,
    required this.onReset,
  });

  final HistoryFilterState filter;
  final List<String> currencies;
  final VoidCallback onRemoveStatus;
  final VoidCallback onRemoveCurrency;
  final VoidCallback onRemoveCategory;
  final VoidCallback onRemoveQuery;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final chips = <Widget>[];

    if (filter.paymentStatus != null) {
      chips.add(
        _FilterChip(
          label: _statusLabel(l10n, filter.paymentStatus!),
          onRemoved: onRemoveStatus,
        ),
      );
    }

    if (filter.currencyCode != null) {
      chips.add(
        _FilterChip(label: filter.currencyCode!, onRemoved: onRemoveCurrency),
      );
    }

    if (filter.category != null) {
      chips.add(
        _FilterChip(
          label: categoryLabel(filter.category!, l10n),
          onRemoved: onRemoveCategory,
        ),
      );
    }

    final q = filter.effectiveQuery;
    if (q != null) {
      chips.add(_FilterChip(label: '“$q”', onRemoved: onRemoveQuery));
    }

    if (chips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 0),
      child: Row(
        children: [
          Wrap(spacing: 8.w, runSpacing: 4.h, children: chips),
          SizedBox(width: 8.w),
          TextButton.icon(
            icon: Icon(Icons.close, size: 16.r),
            label: Text(
              l10n.historyFilterReset,
              style: TextStyle(fontSize: 12.sp),
            ),
            onPressed: onReset,
            style: TextButton.styleFrom(
              padding: EdgeInsets.symmetric(horizontal: 4.w),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: scheme.error,
            ),
          ),
        ],
      ),
    );
  }

  static String _statusLabel(AppL10n l10n, BillPaymentStatus status) =>
      switch (status) {
        BillPaymentStatus.unassigned => l10n.historyStatusUnassigned,
        BillPaymentStatus.unpaid => l10n.historyStatusUnpaid,
        BillPaymentStatus.partial => l10n.historyStatusPartial,
        BillPaymentStatus.settled => l10n.historyStatusSettled,
      };
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.onRemoved});

  final String label;
  final VoidCallback onRemoved;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 4.h),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(999.r),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.sp,
              color: scheme.onSecondaryContainer,
            ),
          ),
          SizedBox(width: 4.w),
          GestureDetector(
            onTap: onRemoved,
            child: Icon(
              Icons.close,
              size: 14.r,
              color: scheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}

class HistoryFilterSheet extends StatefulWidget {
  const HistoryFilterSheet({
    super.key,
    required this.initialFilter,
    required this.currencies,
    required this.onApply,
  });

  final HistoryFilterState initialFilter;
  final List<String> currencies;
  final ValueChanged<HistoryFilterState> onApply;

  @override
  State<HistoryFilterSheet> createState() => _HistoryFilterSheetState();
}

class _HistoryFilterSheetState extends State<HistoryFilterSheet> {
  late HistoryFilterState _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialFilter;
  }

  bool get _isNominalAvailable =>
      _draft.currencyCode != null || widget.currencies.length == 1;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: 16.w,
            right: 16.w,
            top: 12.h,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16.h,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 32.w,
                    height: 4.h,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2.r),
                    ),
                  ),
                ),
                SizedBox(height: 16.h),
                Text(
                  l10n.historyFilterTitle,
                  style: TextStyle(
                    fontSize: 18.sp,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 16.h),
                _SectionLabel(l10n.historyFilterSort),
                SizedBox(height: 8.h),
                Wrap(
                  spacing: 8.w,
                  runSpacing: 8.h,
                  children: [
                    _SortChip(
                      label: l10n.historySortNewest,
                      selected: _draft.sort == HistorySort.newest,
                      onSelected: () => setState(
                        () =>
                            _draft = _draft.copyWith(sort: HistorySort.newest),
                      ),
                    ),
                    _SortChip(
                      label: l10n.historySortOldest,
                      selected: _draft.sort == HistorySort.oldest,
                      onSelected: () => setState(
                        () =>
                            _draft = _draft.copyWith(sort: HistorySort.oldest),
                      ),
                    ),
                    _SortChip(
                      label: l10n.historySortTitle,
                      selected: _draft.sort == HistorySort.titleAsc,
                      onSelected: () => setState(
                        () => _draft = _draft.copyWith(
                          sort: HistorySort.titleAsc,
                        ),
                      ),
                    ),
                    _SortChip(
                      label: l10n.historySortAmountDesc,
                      selected: _draft.sort == HistorySort.amountDesc,
                      enabled: _isNominalAvailable,
                      onSelected: () => setState(
                        () => _draft = _draft.copyWith(
                          sort: HistorySort.amountDesc,
                        ),
                      ),
                    ),
                    _SortChip(
                      label: l10n.historySortAmountAsc,
                      selected: _draft.sort == HistorySort.amountAsc,
                      enabled: _isNominalAvailable,
                      onSelected: () => setState(
                        () => _draft = _draft.copyWith(
                          sort: HistorySort.amountAsc,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!_isNominalAvailable) ...[
                  SizedBox(height: 4.h),
                  Text(
                    l10n.historySortNominalDisabled,
                    style: TextStyle(
                      fontSize: 11.sp,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                SizedBox(height: 16.h),
                _SectionLabel(l10n.historyFilterStatus),
                SizedBox(height: 8.h),
                Wrap(
                  spacing: 8.w,
                  runSpacing: 8.h,
                  children: [
                    _StatusChoiceChip(
                      label: l10n.historyStatusAll,
                      selected: _draft.paymentStatus == null,
                      onSelected: () => setState(
                        () => _draft = _draft.copyWith(paymentStatus: null),
                      ),
                    ),
                    ...BillPaymentStatus.values.map(
                      (s) => _StatusChoiceChip(
                        label: _statusLabel(l10n, s),
                        selected: _draft.paymentStatus == s,
                        onSelected: () => setState(
                          () => _draft = _draft.copyWith(paymentStatus: s),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 16.h),
                _SectionLabel(l10n.historyFilterCategory),
                SizedBox(height: 8.h),
                Wrap(
                  spacing: 8.w,
                  runSpacing: 8.h,
                  children: [
                    _StatusChoiceChip(
                      label: l10n.historyStatusAll,
                      selected: _draft.category == null,
                      onSelected: () => setState(
                        () => _draft = _draft.copyWith(category: null),
                      ),
                    ),
                    ...BillCategory.presets.map(
                      (c) => _StatusChoiceChip(
                        label: categoryLabel(c, l10n),
                        selected: _draft.category == c,
                        onSelected: () => setState(
                          () => _draft = _draft.copyWith(category: c),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 16.h),
                _SectionLabel(l10n.historyFilterCurrency),
                SizedBox(height: 8.h),
                Wrap(
                  spacing: 8.w,
                  runSpacing: 8.h,
                  children: [
                    _StatusChoiceChip(
                      label: l10n.historyStatusAll,
                      selected: _draft.currencyCode == null,
                      onSelected: () => setState(() {
                        _draft = normalizeHistoryFilter(
                          _draft.copyWith(currencyCode: null),
                          widget.currencies,
                        );
                      }),
                    ),
                    ...widget.currencies.map(
                      (c) => _StatusChoiceChip(
                        label: c,
                        selected: _draft.currencyCode == c,
                        onSelected: () => setState(
                          () => _draft = _draft.copyWith(currencyCode: c),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 20.h),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            setState(() => _draft = const HistoryFilterState()),
                        child: Text(l10n.historyFilterReset),
                      ),
                    ),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          widget.onApply(_draft);
                          Navigator.of(context).pop();
                        },
                        child: Text(l10n.applyAction),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _statusLabel(AppL10n l10n, BillPaymentStatus status) =>
      switch (status) {
        BillPaymentStatus.unassigned => l10n.historyStatusUnassigned,
        BillPaymentStatus.unpaid => l10n.historyStatusUnpaid,
        BillPaymentStatus.partial => l10n.historyStatusPartial,
        BillPaymentStatus.settled => l10n.historyStatusSettled,
      };
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      label,
      style: TextStyle(
        fontSize: 13.sp,
        fontWeight: FontWeight.w700,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    this.enabled = true,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: enabled ? (_) => onSelected() : null,
      showCheckmark: false,
      selectedColor: scheme.primaryContainer,
      disabledColor: scheme.surfaceContainerHighest,
      labelStyle: TextStyle(
        color: selected
            ? scheme.onPrimaryContainer
            : enabled
            ? null
            : scheme.onSurfaceVariant.withValues(alpha: 0.4),
      ),
    );
  }
}

class _StatusChoiceChip extends StatelessWidget {
  const _StatusChoiceChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
      showCheckmark: false,
      selectedColor: scheme.secondaryContainer,
    );
  }
}
