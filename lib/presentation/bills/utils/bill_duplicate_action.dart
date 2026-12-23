import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/result.dart';
import '../../../core/router/routes.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';
import '../providers/bill_duplicator_provider.dart';

/// Duplicates [billId], surfaces localized snackbar feedback, invalidates
/// [historyListProvider] on success, and navigates to the new bill detail.
///
/// Callers manage their own in-flight busy state (`_busy` / `_duplicatingIds`)
/// around this call.
Future<void> duplicateBillWithFeedback(
  BuildContext context,
  WidgetRef ref,
  String billId,
) async {
  final l10n = AppL10n.of(context);
  final res = await ref.read(billDuplicatorProvider).duplicate(billId);
  if (!context.mounted) return;
  switch (res) {
    case ResultFailure():
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.billDuplicateFailed)));
    case Success(:final data):
      ref.invalidate(historyListProvider);
      ref.invalidate(monthlySpendingInsightProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.billDuplicateSuccess)));
      // Fire-and-forget: navigation owns its own lifecycle; awaiting it here
      // would only delay the caller's busy-flag reset in `finally`.
      unawaited(
        context.pushNamed(
          Routes.billDetailName,
          pathParameters: {'billId': data},
        ),
      );
  }
}
