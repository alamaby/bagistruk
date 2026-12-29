import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/result.dart';
import '../../../core/utils/app_logger.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/transfer_bank_info.dart';
import '../../auth/providers/auth_providers.dart';

const _shareBankInfoTimeout = Duration(seconds: 3);

final transferBankInfoProvider = FutureProvider<TransferBankInfo?>((ref) async {
  final authSnap = await ref.watch(authStateProvider.future);
  if (authSnap.userId == null || authSnap.isAnonymous) return null;

  final result = await ref
      .watch(profileRepositoryProvider)
      .getTransferBankInfo();
  return switch (result) {
    Success(:final data) => data,
    ResultFailure(:final failure) => throw Exception(failure.toString()),
  };
});

/// Reads the user's transfer bank info for settlement sharing, degrading to
/// `null` on error or timeout.
///
/// Sending the bill matters more than attaching bank details, so a slow or
/// failing profile fetch must never block sharing. Riverpod keeps `.future`
/// pending while auto-retrying a failed fetch (~38s total), so we cap the wait
/// at 3 seconds. A fetch that outlives the cap keeps running, so the next share
/// can use its result.
Future<TransferBankInfo?> readTransferBankInfoForShare(WidgetRef ref) async {
  // Once auto-retry gives up, this non-autoDispose provider caches the error.
  // Refetch then, so the account returns to messages after the network recovers.
  final cached = ref.read(transferBankInfoProvider);
  if (cached.hasError && !cached.isLoading) {
    ref.invalidate(transferBankInfoProvider);
  }
  try {
    return await ref
        .read(transferBankInfoProvider.future)
        .timeout(_shareBankInfoTimeout);
  } catch (e, st) {
    // Never log bank details or account numbers; only failure metadata.
    AppLogger.warn(
      'readTransferBankInfoForShare failed; continuing without bank info',
      e,
      st,
    );
    return null;
  }
}
