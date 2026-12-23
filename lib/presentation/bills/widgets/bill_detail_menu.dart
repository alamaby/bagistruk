import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../l10n/generated/app_l10n.dart';
import '../../history/providers/history_list_notifier.dart';
import '../providers/bill_detail_notifier.dart';
import '../providers/bill_templates_notifier.dart';
import '../utils/bill_duplicate_action.dart';

/// M4/F12 overflow menu: one-tap duplicate + save-as-template. Stateful to
/// hold the in-flight busy flag; results surface as SnackBars and duplicate
/// navigates to the fresh bill's detail screen.
class BillDetailMenu extends ConsumerStatefulWidget {
  const BillDetailMenu({super.key, required this.billId});

  final String billId;

  @override
  ConsumerState<BillDetailMenu> createState() => _BillDetailMenuState();
}

enum _DetailMenuAction { rename, duplicate, saveAsTemplate }

class _BillDetailMenuState extends ConsumerState<BillDetailMenu> {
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
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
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
    setState(() => _busy = true);
    try {
      await duplicateBillWithFeedback(context, ref, widget.billId);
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
            decoration: InputDecoration(hintText: l10n.billTemplateNameHint),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(l10n.billSaveAsTemplate),
            ),
          ],
        ),
      );
      if (name == null || !context.mounted) return;
      if (name.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.billTemplateNameEmpty)));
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
