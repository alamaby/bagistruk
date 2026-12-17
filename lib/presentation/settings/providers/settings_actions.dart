import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/result.dart';
import '../../../data/providers.dart';
import '../../bills/providers/bill_list_notifier.dart';
import '../../bills/providers/saved_participants_notifier.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';
import '../../history/providers/history_list_notifier.dart';
import '../../insights/providers/monthly_spending_insight_provider.dart';
import 'profile_notifier.dart';

/// Drops the previous user's participant-library cache so suggestions never
/// leak across user boundaries (the notifier rebuilds on auth change, but the
/// SharedPreferences JSON would linger otherwise).
Future<void> clearSavedParticipantsCache(WidgetRef ref, String? userId) async {
  if (userId == null || userId.isEmpty) return;
  try {
    final cache = await ref.read(savedParticipantsCacheProvider.future);
    await cache.clear(userId);
  } catch (_) {
    // Best-effort: a stale cache is a privacy nit, never a logout blocker.
  }
  ref.invalidate(savedParticipantsProvider);
}

/// Invalidates every user-scoped Riverpod provider so the next session (or
/// anonymous fallback) never sees stale data from the previous account.
void _invalidateUserScopedProviders(WidgetRef ref) {
  ref.invalidate(profileProvider);
  ref.invalidate(historyListProvider);
  ref.invalidate(deletedBillListProvider);
  ref.invalidate(monthlySpendingInsightProvider);
  ref.invalidate(ocrCreditStatusProvider);
}

/// Signs the user out, invalidates every user-scoped Riverpod cache, then
/// re-establishes a fresh anonymous session so the app keeps working without
/// a forced login. The router redirect listens to `authStateProvider` and
/// will route the user back to `/scan` when the new snapshot fires.
Future<Result<void>> performLogout(WidgetRef ref) async {
  final auth = ref.read(authRepositoryProvider);
  final previousUserId = auth.currentUserId;
  final res = await auth.signOut();

  // Drop user-scoped state so a different account (or fresh anon) cannot see
  // the previous user's data flash on screen.
  await clearSavedParticipantsCache(ref, previousUserId);
  _invalidateUserScopedProviders(ref);

  // Business rule: re-establishing a fresh anonymous session is best-effort
  // so offline logout still completes cleanly instead of throwing an unhandled
  // network exception; a new anonymous session will be created lazily when
  // connectivity returns.
  try {
    await ref.read(authRemoteDataSourceProvider).ensureSignedIn();
  } catch (_) {}

  return res;
}

/// Deletes the active account on the server and drops all user-scoped client
/// caches. A fresh anonymous session is created lazily by the next gated flow.
Future<Result<void>> performDeleteAccount(WidgetRef ref) async {
  final auth = ref.read(authRepositoryProvider);
  final previousUserId = auth.currentUserId;
  final res = await auth.deleteAccount();

  // Business rule: only wipe local caches and invalidate user-scoped
  // providers when the server actually confirmed account deletion; if deletion
  // failed, the user remains signed in and must not lose their local state.
  if (res is Success<void>) {
    await clearSavedParticipantsCache(ref, previousUserId);
    _invalidateUserScopedProviders(ref);
  }

  return res;
}
