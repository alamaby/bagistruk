import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/billing/google_play_billing_catalog.dart';
import '../../core/error/exception_mapper.dart';
import '../../core/error/result.dart';
import '../../core/network/supabase_client_provider.dart';
import '../../core/utils/app_logger.dart';

enum VerifyPurchaseOutcome { verified, skipped, alreadyClaimed }

class GooglePlayBillingService {
  GooglePlayBillingService(
    this._client, {
    InAppPurchase? inAppPurchase,
    Future<void> Function(PurchaseDetails)? consumeFallback,
  }) : _iap = inAppPurchase ?? InAppPurchase.instance,
       _consumeFallback = consumeFallback;

  final SupabaseClient _client;
  final InAppPurchase _iap;
  final Future<void> Function(PurchaseDetails)? _consumeFallback;

  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  Future<bool> isAvailable() => _iap.isAvailable();

  Future<ProductDetailsResponse> loadProducts() =>
      _iap.queryProductDetails(GooglePlayBillingCatalog.productIds);

  Future<bool> buy(ProductDetails details) async {
    final catalogProduct = GooglePlayBillingCatalog.byId(details.id);
    if (catalogProduct == null) {
      throw ArgumentError.value(details.id, 'details.id', 'Unknown product');
    }
    final purchaseParam = PurchaseParam(productDetails: details);
    return switch (catalogProduct.type) {
      GooglePlayBillingProductType.subscription =>
        await _iap.buyNonConsumable(purchaseParam: purchaseParam),
      GooglePlayBillingProductType.inapp =>
        await _iap.buyConsumable(
          purchaseParam: purchaseParam,
          autoConsume: false,
        ),
    };
  }

  Future<void> restorePurchases() => _iap.restorePurchases();

  Future<Result<VerifyPurchaseOutcome>> verifyAndFinish(
    PurchaseDetails purchase,
  ) {
    return guardAsync(() async {
      final catalogProduct = GooglePlayBillingCatalog.byId(purchase.productID);
      if (catalogProduct == null) return VerifyPurchaseOutcome.skipped;
      if (purchase.status != PurchaseStatus.purchased &&
          purchase.status != PurchaseStatus.restored) {
        return VerifyPurchaseOutcome.skipped;
      }

      final FunctionResponse response;
      try {
        response = await _client.functions.invoke(
          'verify-google-play-purchase',
          body: {
            'productId': purchase.productID,
            'productType': GooglePlayBillingCatalog.apiTypeFor(
              catalogProduct.type,
            ),
            'purchaseToken': purchase.verificationData.serverVerificationData,
          },
        );
      } on FunctionException catch (e) {
        if (_isAlreadyClaimedError(status: e.status, data: e.details)) {
          // Do not completePurchase when another account already owns this
          // purchase token so Play state remains intact for the original owner.
          return VerifyPurchaseOutcome.alreadyClaimed;
        }
        rethrow;
      }

      if (_isAlreadyClaimedError(
        status: response.status,
        data: response.data,
      )) {
        return VerifyPurchaseOutcome.alreadyClaimed;
      }

      if (response.status >= 400) {
        throw FunctionException(
          status: response.status,
          details: response.data,
        );
      }

      final data = response.data;
      final serverConsumed =
          data is Map<Object?, Object?> && data['consumed'] == true;

      switch (catalogProduct.type) {
        case GooglePlayBillingProductType.subscription:
          if (purchase.pendingCompletePurchase) {
            await _iap.completePurchase(purchase);
          }
        case GooglePlayBillingProductType.inapp:
          // Consumable credit packs are bought with `autoConsume: false` and
          // consumed server-side via Google Play `:consume`. On Android,
          // `_iap.completePurchase` only acknowledges without consuming; if we
          // permanently acknowledged an unconsumed pack, the SKU would stay
          // owned-and-unconsumed and could never be repurchased. We therefore
          // skip `completePurchase` when `serverConsumed` is true, and only
          // invoke the fallback completion when server consumption failed so
          // the purchase does not auto-refund after Google Play's 3-day window.
          if (!serverConsumed && purchase.pendingCompletePurchase) {
            AppLogger.warn(
              'GooglePlayBillingService: server did not consume inapp '
              'purchase ${purchase.productID}; invoking fallback completion.',
            );
            await (_consumeFallback ?? _iap.completePurchase)(purchase);
          }
      }

      return VerifyPurchaseOutcome.verified;
    });
  }

  static bool _isAlreadyClaimedError({
    required int status,
    required Object? data,
  }) {
    if (status == 409) return true;
    if (data is Map<Object?, Object?> &&
        data['error'] == 'purchase_token_already_claimed') {
      return true;
    }
    return false;
  }
}

final googlePlayBillingServiceProvider = Provider<GooglePlayBillingService>(
  (ref) => GooglePlayBillingService(ref.watch(supabaseClientProvider)),
);
