import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../../../core/billing/google_play_billing_catalog.dart';
import '../../../core/error/result.dart';
import '../../../core/utils/app_logger.dart';
import '../../../data/providers.dart';
import '../../../data/services/google_play_billing_service.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';

enum BillingFeedback {
  openingPlay,
  purchaseStartFailed,
  restoringPurchases,
  restoreFailed,
  paymentPending,
  purchaseFailed,
  purchaseSuccess,
  verifyFailed,
  alreadyClaimed,
}

@immutable
class BillingUiState {
  const BillingUiState({
    this.processingProductId,
    this.restoring = false,
    this.globalFeedback,
    this.rowFeedback = const {},
  });

  final String? processingProductId;
  final bool restoring;
  final BillingFeedback? globalFeedback;
  final Map<String, BillingFeedback> rowFeedback;

  BillingUiState copyWith({
    String? processingProductId,
    bool clearProcessingProductId = false,
    bool? restoring,
    BillingFeedback? globalFeedback,
    bool clearGlobalFeedback = false,
    Map<String, BillingFeedback>? rowFeedback,
  }) {
    return BillingUiState(
      processingProductId: clearProcessingProductId
          ? null
          : (processingProductId ?? this.processingProductId),
      restoring: restoring ?? this.restoring,
      globalFeedback: clearGlobalFeedback
          ? null
          : (globalFeedback ?? this.globalFeedback),
      rowFeedback: rowFeedback ?? this.rowFeedback,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is BillingUiState &&
            other.processingProductId == processingProductId &&
            other.restoring == restoring &&
            other.globalFeedback == globalFeedback &&
            mapEquals(other.rowFeedback, rowFeedback);
  }

  @override
  int get hashCode => Object.hash(
    processingProductId,
    restoring,
    globalFeedback,
    Object.hashAllUnordered(
      rowFeedback.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

class GooglePlayPurchaseCoordinator extends Notifier<BillingUiState> {
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  final Set<String> _inFlightTokens = <String>{};

  @override
  BillingUiState build() {
    _inFlightTokens.clear();
    _subscribeToPurchaseStream();
    ref.onDispose(() {
      unawaited(_purchaseSub?.cancel());
      _purchaseSub = null;
      _inFlightTokens.clear();
    });
    return const BillingUiState();
  }

  void _subscribeToPurchaseStream() {
    try {
      final billing = ref.read(googlePlayBillingServiceProvider);
      _purchaseSub = billing.purchaseStream.listen(
        _handlePurchases,
        onError: (Object error, StackTrace stackTrace) {
          AppLogger.warn(
            'GooglePlayPurchaseCoordinator: purchaseStream error',
            error,
            stackTrace,
          );
        },
      );
    } on MissingPluginException catch (e, st) {
      AppLogger.warn(
        'GooglePlayPurchaseCoordinator: billing plugin unavailable',
        e,
        st,
      );
    } on PlatformException catch (e, st) {
      AppLogger.warn(
        'GooglePlayPurchaseCoordinator: billing platform error',
        e,
        st,
      );
    } on StateError catch (e, st) {
      AppLogger.warn(
        'GooglePlayPurchaseCoordinator: billing stream state error',
        e,
        st,
      );
    }
  }

  Future<void> startPurchase(ProductDetails product) async {
    final updatedRows = Map<String, BillingFeedback>.from(state.rowFeedback)
      ..[product.id] = BillingFeedback.openingPlay;
    state = state.copyWith(
      processingProductId: product.id,
      clearGlobalFeedback: true,
      rowFeedback: Map.unmodifiable(updatedRows),
    );
    try {
      final ok = await ref.read(googlePlayBillingServiceProvider).buy(product);
      if (!ref.mounted) return;
      if (!ok) {
        _clearActivePurchase(
          product.id,
          feedback: BillingFeedback.purchaseStartFailed,
        );
      }
    } catch (e, st) {
      AppLogger.warn('GooglePlayPurchaseCoordinator: buy failed', e, st);
      if (!ref.mounted) return;
      _clearActivePurchase(
        product.id,
        feedback: BillingFeedback.purchaseStartFailed,
      );
    }
  }

  Future<void> restorePurchases() async {
    state = state.copyWith(
      restoring: true,
      globalFeedback: BillingFeedback.restoringPurchases,
    );
    try {
      await ref.read(googlePlayBillingServiceProvider).restorePurchases();
    } catch (e, st) {
      AppLogger.warn(
        'GooglePlayPurchaseCoordinator: restorePurchases failed',
        e,
        st,
      );
      if (!ref.mounted) return;
      state = state.copyWith(globalFeedback: BillingFeedback.restoreFailed);
    } finally {
      if (ref.mounted) {
        state = state.copyWith(restoring: false);
      }
    }
  }

  void clearFeedback() {
    state = state.copyWith(
      clearGlobalFeedback: true,
      rowFeedback: const {},
    );
  }

  /// Resolves the product ID for a purchase event.
  /// Android billing may emit cancel/error events with an empty `productID`,
  /// in which case we fall back to the active `processingProductId`.
  String? _eventProductId(PurchaseDetails purchase) {
    if (purchase.productID.isNotEmpty) return purchase.productID;
    return state.processingProductId;
  }

  void _clearActivePurchase(String? productId, {BillingFeedback? feedback}) {
    if (productId == null || productId != state.processingProductId) return;
    final updatedRows = Map<String, BillingFeedback>.from(state.rowFeedback);
    if (feedback != null) {
      updatedRows[productId] = feedback;
    } else {
      updatedRows.remove(productId);
    }
    state = state.copyWith(
      clearProcessingProductId: true,
      rowFeedback: Map.unmodifiable(updatedRows),
    );
  }

  Future<void> _handlePurchases(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (!ref.mounted) return;

      final productId = _eventProductId(purchase);

      switch (purchase.status) {
        case PurchaseStatus.pending:
          if (productId != null && productId == state.processingProductId) {
            final updatedRows = Map<String, BillingFeedback>.from(
              state.rowFeedback,
            )..[productId] = BillingFeedback.paymentPending;
            state = state.copyWith(rowFeedback: Map.unmodifiable(updatedRows));
          }
          continue;

        case PurchaseStatus.canceled:
          _clearActivePurchase(productId);
          continue;

        case PurchaseStatus.error:
          _clearActivePurchase(
            productId,
            feedback: BillingFeedback.purchaseFailed,
          );
          continue;

        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (GooglePlayBillingCatalog.byId(purchase.productID) == null) {
            continue;
          }

          final auth = ref.read(authRepositoryProvider);
          // Anonymous sessions only hold an ephemeral UID that cannot be
          // recovered across reinstalls or devices. Allowing an anonymous
          // session to claim a Play purchase token would bind the receipt and
          // credits to that temporary account and trigger 409 alreadyClaimed
          // when the user signs into their real account.
          if (auth.currentUserId == null || auth.isAnonymous) {
            continue;
          }

          final serverToken = purchase.verificationData.serverVerificationData;
          final dedupKey = serverToken.isNotEmpty
              ? serverToken
              : (purchase.purchaseID ?? purchase.productID);
          if (!_inFlightTokens.add(dedupKey)) {
            continue;
          }

          final Result<VerifyPurchaseOutcome> result;
          try {
            result = await ref
                .read(googlePlayBillingServiceProvider)
                .verifyAndFinish(purchase);
          } finally {
            _inFlightTokens.remove(dedupKey);
          }
          if (!ref.mounted) return;

          switch (result) {
            case Success(data: VerifyPurchaseOutcome.verified):
              ref.invalidate(ocrCreditStatusProvider);
              final updatedRows = Map<String, BillingFeedback>.from(
                state.rowFeedback,
              )..remove(purchase.productID);
              state = state.copyWith(
                clearProcessingProductId:
                    state.processingProductId == purchase.productID,
                rowFeedback: Map.unmodifiable(updatedRows),
                globalFeedback: BillingFeedback.purchaseSuccess,
              );

            case Success(data: VerifyPurchaseOutcome.alreadyClaimed):
              final updatedRows = Map<String, BillingFeedback>.from(
                state.rowFeedback,
              )..remove(purchase.productID);
              state = state.copyWith(
                clearProcessingProductId:
                    state.processingProductId == purchase.productID,
                rowFeedback: Map.unmodifiable(updatedRows),
                globalFeedback: BillingFeedback.alreadyClaimed,
              );

            case Success(data: VerifyPurchaseOutcome.skipped):
              break;

            case ResultFailure():
              final updatedRows = Map<String, BillingFeedback>.from(
                state.rowFeedback,
              );
              if (productId != null) {
                updatedRows[productId] = BillingFeedback.verifyFailed;
              }
              state = state.copyWith(
                clearProcessingProductId:
                    productId != null && state.processingProductId == productId,
                rowFeedback: Map.unmodifiable(updatedRows),
                globalFeedback: productId == null
                    ? BillingFeedback.verifyFailed
                    : state.globalFeedback,
              );
          }
      }
    }
  }
}

final googlePlayPurchaseCoordinatorProvider =
    NotifierProvider<GooglePlayPurchaseCoordinator, BillingUiState>(
      GooglePlayPurchaseCoordinator.new,
    );
