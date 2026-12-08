import 'dart:async';

import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/services/google_play_billing_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeInAppPurchase extends Fake implements InAppPurchase {
  final StreamController<List<PurchaseDetails>> controller =
      StreamController<List<PurchaseDetails>>.broadcast();

  final List<PurchaseParam> buyNonConsumableCalls = [];
  final List<({PurchaseParam param, bool autoConsume})> buyConsumableCalls = [];
  final List<PurchaseDetails> completedPurchases = [];
  bool buyResult = true;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    buyNonConsumableCalls.add(purchaseParam);
    return buyResult;
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    buyConsumableCalls.add((param: purchaseParam, autoConsume: autoConsume));
    return buyResult;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completedPurchases.add(purchase);
  }
}

class _FakeFunctionsClient extends Fake implements FunctionsClient {
  Future<FunctionResponse> Function(String functionName, Object? body)?
  onInvoke;
  final List<({String functionName, Object? body})> invocations = [];

  @override
  Future<FunctionResponse> invoke(
    String functionName, {
    Map<String, String>? headers,
    Object? body,
    Iterable<MultipartFile>? files,
    Map<String, dynamic>? queryParameters,
    HttpMethod method = HttpMethod.post,
    String? region,
    Future<void>? abortSignal,
  }) async {
    invocations.add((functionName: functionName, body: body));
    final handler = onInvoke;
    if (handler != null) {
      return handler(functionName, body);
    }
    return const FunctionResponse(status: 200, data: {'ok': true});
  }
}

class _FakeSupabaseClient extends Fake implements SupabaseClient {
  _FakeSupabaseClient(this._functions);

  final _FakeFunctionsClient _functions;

  @override
  FunctionsClient get functions => _functions;
}

ProductDetails _makeProduct(String id) {
  return ProductDetails(
    id: id,
    title: id,
    description: 'desc',
    price: 'Rp 10.000',
    rawPrice: 10000,
    currencyCode: 'IDR',
  );
}

PurchaseDetails _makePurchase({
  required String productId,
  required PurchaseStatus status,
  String token = 'tok_123',
  bool pendingCompletePurchase = true,
  String? purchaseId = 'gpa_123',
}) {
  final details = PurchaseDetails(
    purchaseID: purchaseId,
    productID: productId,
    verificationData: PurchaseVerificationData(
      localVerificationData: token,
      serverVerificationData: token,
      source: 'google_play',
    ),
    transactionDate: '1700000000000',
    status: status,
  );
  details.pendingCompletePurchase = pendingCompletePurchase;
  return details;
}

void main() {
  late _FakeInAppPurchase fakeIap;
  late _FakeFunctionsClient fakeFunctions;
  late _FakeSupabaseClient fakeClient;
  late List<PurchaseDetails> fallbackCalls;
  late GooglePlayBillingService service;

  setUp(() {
    fakeIap = _FakeInAppPurchase();
    fakeFunctions = _FakeFunctionsClient();
    fakeClient = _FakeSupabaseClient(fakeFunctions);
    fallbackCalls = <PurchaseDetails>[];
    service = GooglePlayBillingService(
      fakeClient,
      inAppPurchase: fakeIap,
      consumeFallback: (purchase) async {
        fallbackCalls.add(purchase);
      },
    );
  });

  tearDown(() async {
    await fakeIap.controller.close();
  });

  group('GooglePlayBillingService.buy', () {
    test('dispatches buyNonConsumable for bagistruk_plus_monthly', () async {
      final ok = await service.buy(_makeProduct('bagistruk_plus_monthly'));

      expect(ok, isTrue);
      expect(fakeIap.buyNonConsumableCalls, hasLength(1));
      expect(
        fakeIap.buyNonConsumableCalls.single.productDetails.id,
        'bagistruk_plus_monthly',
      );
      expect(fakeIap.buyConsumableCalls, isEmpty);
    });

    test(
      'dispatches buyConsumable(autoConsume: false) for ocr_pack_50',
      () async {
        final ok = await service.buy(_makeProduct('ocr_pack_50'));

        expect(ok, isTrue);
        expect(fakeIap.buyConsumableCalls, hasLength(1));
        expect(
          fakeIap.buyConsumableCalls.single.param.productDetails.id,
          'ocr_pack_50',
        );
        expect(fakeIap.buyConsumableCalls.single.autoConsume, isFalse);
        expect(fakeIap.buyNonConsumableCalls, isEmpty);
      },
    );

    test('throws ArgumentError for unknown product ID', () async {
      await expectLater(
        () => service.buy(_makeProduct('unknown_sku')),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('GooglePlayBillingService.verifyAndFinish', () {
    test(
      'returns skipped for unknown product without calling Edge Function',
      () async {
        final result = await service.verifyAndFinish(
          _makePurchase(
            productId: 'unknown_sku',
            status: PurchaseStatus.purchased,
          ),
        );

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.skipped,
          ),
        );
        expect(fakeFunctions.invocations, isEmpty);
        expect(fakeIap.completedPurchases, isEmpty);
        expect(fallbackCalls, isEmpty);
      },
    );

    for (final status in [
      PurchaseStatus.pending,
      PurchaseStatus.canceled,
      PurchaseStatus.error,
    ]) {
      test(
        'returns skipped for ${status.name} without calling Edge Function',
        () async {
          final result = await service.verifyAndFinish(
            _makePurchase(productId: 'ocr_pack_50', status: status),
          );

          expect(
            result,
            const Result<VerifyPurchaseOutcome>.success(
              VerifyPurchaseOutcome.skipped,
            ),
          );
          expect(fakeFunctions.invocations, isEmpty);
          expect(fakeIap.completedPurchases, isEmpty);
          expect(fallbackCalls, isEmpty);
        },
      );
    }

    test(
      'returns alreadyClaimed on HTTP 409 response without completePurchase',
      () async {
        fakeFunctions.onInvoke = (_, _) async => const FunctionResponse(
          status: 409,
          data: {'error': 'purchase_token_already_claimed'},
        );

        final result = await service.verifyAndFinish(
          _makePurchase(
            productId: 'bagistruk_plus_monthly',
            status: PurchaseStatus.restored,
          ),
        );

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.alreadyClaimed,
          ),
        );
        expect(fakeIap.completedPurchases, isEmpty);
        expect(fallbackCalls, isEmpty);
      },
    );

    test(
      'returns alreadyClaimed when FunctionException(status: 409) is thrown '
      'without completePurchase',
      () async {
        fakeFunctions.onInvoke = (_, _) async {
          throw const FunctionException(
            status: 409,
            details: {'error': 'purchase_token_already_claimed'},
          );
        };

        final result = await service.verifyAndFinish(
          _makePurchase(
            productId: 'ocr_pack_50',
            status: PurchaseStatus.purchased,
          ),
        );

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.alreadyClaimed,
          ),
        );
        expect(fakeIap.completedPurchases, isEmpty);
        expect(fallbackCalls, isEmpty);
      },
    );

    test(
      'skips completePurchase and consumeFallback for inapp when consumed: true',
      () async {
        fakeFunctions.onInvoke = (_, _) async => const FunctionResponse(
          status: 200,
          data: {'ok': true, 'consumed': true},
        );

        final result = await service.verifyAndFinish(
          _makePurchase(
            productId: 'ocr_pack_50',
            status: PurchaseStatus.purchased,
            pendingCompletePurchase: true,
          ),
        );

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.verified,
          ),
        );
        expect(fakeIap.completedPurchases, isEmpty);
        expect(fallbackCalls, isEmpty);
      },
    );

    test(
      'invokes consumeFallback for inapp when consumed: false and '
      'pendingCompletePurchase: true',
      () async {
        fakeFunctions.onInvoke = (_, _) async => const FunctionResponse(
          status: 200,
          data: {'ok': true, 'consumed': false},
        );
        final purchase = _makePurchase(
          productId: 'ocr_pack_50',
          status: PurchaseStatus.purchased,
          pendingCompletePurchase: true,
        );

        final result = await service.verifyAndFinish(purchase);

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.verified,
          ),
        );
        expect(fallbackCalls, [purchase]);
        expect(fakeIap.completedPurchases, isEmpty);
      },
    );

    test(
      'calls completePurchase for subscription when pendingCompletePurchase: true',
      () async {
        fakeFunctions.onInvoke = (_, _) async => const FunctionResponse(
          status: 200,
          data: {'ok': true},
        );
        final purchase = _makePurchase(
          productId: 'bagistruk_plus_monthly',
          status: PurchaseStatus.restored,
          pendingCompletePurchase: true,
        );

        final result = await service.verifyAndFinish(purchase);

        expect(
          result,
          const Result<VerifyPurchaseOutcome>.success(
            VerifyPurchaseOutcome.verified,
          ),
        );
        expect(fakeIap.completedPurchases, [purchase]);
        expect(fallbackCalls, isEmpty);
      },
    );

    test(
      'returns ResultFailure on HTTP 500 without calling completePurchase',
      () async {
        fakeFunctions.onInvoke = (_, _) async => const FunctionResponse(
          status: 500,
          data: {'error': 'internal_error'},
        );

        final result = await service.verifyAndFinish(
          _makePurchase(
            productId: 'bagistruk_plus_monthly',
            status: PurchaseStatus.purchased,
          ),
        );

        expect(result, isA<ResultFailure<VerifyPurchaseOutcome>>());
        final failure = (result as ResultFailure<VerifyPurchaseOutcome>).failure;
        expect(failure, isA<ServerFailure>());
        expect((failure as ServerFailure).code, 500);
        expect(fakeIap.completedPurchases, isEmpty);
        expect(fallbackCalls, isEmpty);
      },
    );
  });
}
