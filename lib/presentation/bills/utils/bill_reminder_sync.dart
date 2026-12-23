import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/app_logger.dart';
import '../../../data/services/settlement_reminder_service.dart';

/// Fire-and-forget best-effort scheduling of local T+3/T+7 settlement
/// reminders. Never throws and never blocks callers.
void scheduleBillReminder(
  WidgetRef ref, {
  required String billId,
  required String notificationTitle,
  required String notificationBody,
  required DateTime createdAt,
  required String logTag,
}) {
  unawaited(() async {
    try {
      final svc = await ref.read(settlementReminderServiceProvider.future);
      await svc.scheduleForBill(
        billId: billId,
        notificationTitle: notificationTitle,
        notificationBody: notificationBody,
        createdAt: createdAt,
      );
    } catch (e) {
      AppLogger.error(logTag, e);
    }
  }());
}

/// Fire-and-forget best-effort cancellation of local settlement reminders
/// when a bill is settled or deleted. Never throws and never blocks callers.
void cancelBillReminder(
  WidgetRef ref, {
  required String billId,
  required String logTag,
}) {
  unawaited(() async {
    try {
      final svc = await ref.read(settlementReminderServiceProvider.future);
      await svc.cancelForBill(billId);
    } catch (e) {
      AppLogger.error(logTag, e);
    }
  }());
}
