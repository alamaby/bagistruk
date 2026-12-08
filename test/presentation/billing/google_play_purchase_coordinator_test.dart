import 'dart:async';

import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/data/services/google_play_billing_service.dart';
import 'package:bagistruk/domain/entities/auth_snapshot.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/repositories/i_auth_repository.dart';
import 'package:bagistruk/domain/repositories/i_profile_repository.dart';
import 'package:bagistruk/presentation/billing/providers/google_play_purchase_coordinator.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

class _FakeGooglePlayBillingService extends Fake
    implements GooglePlayBillingService {
  final StreamController<List<PurchaseDetails>> controller =
      StreamController<List<PurchaseDetails>>.broadcast();

  bool throwMissingPluginOnStream = false;
  bool buyReturnValue = true;
  int restoreCalls = 0;
  final List<PurchaseDetails> verifiedPurchases = [];
  Future<Result<VerifyPurchaseOutcome>> Function(PurchaseDetails purchase)?
  onVerifyAndFinish;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream {
    if (throwMissingPluginOnStream) {
      throw MissingPluginException('No billing channel');
    }
    return controller.stream;
  }

  @override
  Future<bool> buy(ProductDetails details) async => buyReturnValue;

  @override
  Future<void> restorePurchases() async {
    restoreCalls += 1;
  }

  @override
  Future<Result<VerifyPurchaseOutcome>> verifyAndFinish(
    PurchaseDetails purchase,
  ) async {
    verifiedPurchases.add(purchase);
    final handler = onVerifyAndFinish;
    if (handler != null) {
      return handler(purchase);
    }
    return const Result.success(VerifyPurchaseOutcome.verified);
  }
}

class _FakeAuthRepository extends Fake implements IAuthRepository {
  String? userId = 'user-1';
  bool anon = false;

  @override
  String? get currentUserId => userId;

  @override
  bool get isAnonymous => anon;

  @override
  bool get isEmailConfirmed => !anon && userId != null;

  @override
  bool get isPasswordRecovery => false;

  @override
  Stream<AuthSnapshot> watchAuthState() => const Stream<AuthSnapshot>.empty();
}

class _FakeProfileRepository extends Fake implements IProfileRepository {
  int getOcrCreditStatusCalls = 0;

  @override
  Future<Result<OcrCreditStatus>> getOcrCreditStatus() async {
    getOcrCreditStatusCalls += 1;
    return const Result.success(
      OcrCreditStatus(
        planCode: 'plus',
        balance: 60,
        monthlyAllowance: 60,
        adsEnabled: false,
        plusFeaturesEnabled: true,
      ),
    );
  }
}

ProductDetails _makeProduct(String id) {
  return ProductDetails(
    id: id,
    title: id,
    description: 'desc',
    price: 'Rp 19.000',
    rawPrice: 19000,
    currencyCode: 'IDR',
  );
}

PurchaseDetails _makePurchase({
  required String productId,
  required PurchaseStatus status,
  String token = 'tok_abc',
  String? purchaseId = 'gpa_1',
}) {
  return PurchaseDetails(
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
}

Future<void> _pumpMicrotasks() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeGooglePlayBillingService fakeBilling;
  late _FakeAuthRepository fakeAuth;
  late _FakeProfileRepository fakeProfile;
  late ProviderContainer container;

  setUp(() {
    fakeBilling = _FakeGooglePlayBillingService();
    fakeAuth = _FakeAuthRepository();
    fakeProfile = _FakeProfileRepository();
    container = ProviderContainer(
      overrides: [
        googlePlayBillingServiceProvider.overrideWithValue(fakeBilling),
        authRepositoryProvider.overrideWithValue(fakeAuth),
        profileRepositoryProvider.overrideWithValue(fakeProfile),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await fakeBilling.controller.close();
  });

  test(
    'regression: restorePurchases followed by PurchaseStatus.restored with '
    'processingProductId == null verifies purchase and invalidates credits',
    () async {
      // Keep coordinator and ocrCreditStatusProvider active.
      container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});
      container.listen(ocrCreditStatusProvider, (_, _) {});
      await _pumpMicrotasks();
      await container.read(ocrCreditStatusProvider.future);
      final callsBefore = fakeProfile.getOcrCreditStatusCalls;

      final notifier = container.read(
        googlePlayPurchaseCoordinatorProvider.notifier,
      );
      await notifier.restorePurchases();
      expect(fakeBilling.restoreCalls, 1);
      expect(
        container.read(googlePlayPurchaseCoordinatorProvider).processingProductId,
        isNull,
      );

      fakeBilling.controller.add([
        _makePurchase(
          productId: 'bagistruk_plus_monthly',
          status: PurchaseStatus.restored,
        ),
      ]);
      await _pumpMicrotasks();
      await container.read(ocrCreditStatusProvider.future);

      expect(fakeBilling.verifiedPurchases, hasLength(1));
      expect(fakeProfile.getOcrCreditStatusCalls, callsBefore + 1);
      final state = container.read(googlePlayPurchaseCoordinatorProvider);
      expect(state.globalFeedback, BillingFeedback.purchaseSuccess);
      expect(state.restoring, isFalse);
      expect(state.processingProductId, isNull);
    },
  );

  test(
    'regression: background/delayed PurchaseStatus.purchased with '
    'processingProductId == null still verifies and finishes purchase',
    () async {
      container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});

      fakeBilling.controller.add([
        _makePurchase(
          productId: 'ocr_pack_50',
          status: PurchaseStatus.purchased,
          token: 'delayed_tok_1',
        ),
      ]);
      await _pumpMicrotasks();

      expect(fakeBilling.verifiedPurchases, hasLength(1));
      expect(
        fakeBilling.verifiedPurchases.single.verificationData
            .serverVerificationData,
        'delayed_tok_1',
      );
      expect(
        container.read(googlePlayPurchaseCoordinatorProvider).globalFeedback,
        BillingFeedback.purchaseSuccess,
      );
    },
  );

  test(
    'deduplicates concurrent PurchaseStatus.purchased emissions with same token',
    () async {
      final completer = Completer<Result<VerifyPurchaseOutcome>>();
      fakeBilling.onVerifyAndFinish = (_) => completer.future;
      container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});

      final purchase = _makePurchase(
        productId: 'ocr_pack_50',
        status: PurchaseStatus.purchased,
        token: 'dup_token',
      );

      fakeBilling.controller.add([purchase]);
      fakeBilling.controller.add([purchase]);
      await _pumpMicrotasks();

      expect(fakeBilling.verifiedPurchases, hasLength(1));

      completer.complete(const Result.success(VerifyPurchaseOutcome.verified));
      await _pumpMicrotasks();

      expect(
        container.read(googlePlayPurchaseCoordinatorProvider).globalFeedback,
        BillingFeedback.purchaseSuccess,
      );
    },
  );

  test(
    'does not verify PurchaseStatus.purchased while user is anonymous',
    () async {
      fakeAuth.anon = true;
      container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});

      fakeBilling.controller.add([
        _makePurchase(
          productId: 'bagistruk_plus_monthly',
          status: PurchaseStatus.purchased,
        ),
      ]);
      await _pumpMicrotasks();

      expect(fakeBilling.verifiedPurchases, isEmpty);
      expect(
        container.read(googlePlayPurchaseCoordinatorProvider).globalFeedback,
        isNull,
      );
    },
  );

  test('sets globalFeedback to alreadyClaimed on 409 outcome', () async {
    fakeBilling.onVerifyAndFinish = (_) async =>
        const Result.success(VerifyPurchaseOutcome.alreadyClaimed);
    container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});

    final notifier = container.read(
      googlePlayPurchaseCoordinatorProvider.notifier,
    );
    await notifier.startPurchase(_makeProduct('bagistruk_plus_monthly'));

    fakeBilling.controller.add([
      _makePurchase(
        productId: 'bagistruk_plus_monthly',
        status: PurchaseStatus.purchased,
      ),
    ]);
    await _pumpMicrotasks();

    final state = container.read(googlePlayPurchaseCoordinatorProvider);
    expect(state.globalFeedback, BillingFeedback.alreadyClaimed);
    expect(state.processingProductId, isNull);
    expect(state.rowFeedback, isEmpty);
  });

  test('handles pending, canceled, and error purchase statuses', () async {
    container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});
    final notifier = container.read(
      googlePlayPurchaseCoordinatorProvider.notifier,
    );
    final pack = _makeProduct('ocr_pack_50');

    // Pending
    await notifier.startPurchase(pack);
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).processingProductId,
      'ocr_pack_50',
    );
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).rowFeedback['ocr_pack_50'],
      BillingFeedback.openingPlay,
    );

    fakeBilling.controller.add([
      _makePurchase(productId: 'ocr_pack_50', status: PurchaseStatus.pending),
    ]);
    await _pumpMicrotasks();
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).rowFeedback['ocr_pack_50'],
      BillingFeedback.paymentPending,
    );
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).processingProductId,
      'ocr_pack_50',
    );

    // Canceled (with empty productID fallback to processingProductId)
    fakeBilling.controller.add([
      _makePurchase(productId: '', status: PurchaseStatus.canceled),
    ]);
    await _pumpMicrotasks();
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).processingProductId,
      isNull,
    );
    expect(
      container.read(googlePlayPurchaseCoordinatorProvider).rowFeedback,
      isEmpty,
    );

    // Error
    await notifier.startPurchase(pack);
    fakeBilling.controller.add([
      _makePurchase(productId: 'ocr_pack_50', status: PurchaseStatus.error),
    ]);
    await _pumpMicrotasks();
    final afterError = container.read(googlePlayPurchaseCoordinatorProvider);
    expect(afterError.processingProductId, isNull);
    expect(afterError.rowFeedback['ocr_pack_50'], BillingFeedback.purchaseFailed);
  });

  test('sets verifyFailed rowFeedback on ResultFailure', () async {
    fakeBilling.onVerifyAndFinish = (_) async =>
        const Result.failure(Failure.server(code: 500, message: 'err'));
    container.listen(googlePlayPurchaseCoordinatorProvider, (_, _) {});
    final notifier = container.read(
      googlePlayPurchaseCoordinatorProvider.notifier,
    );
    await notifier.startPurchase(_makeProduct('ocr_pack_150'));

    fakeBilling.controller.add([
      _makePurchase(productId: 'ocr_pack_150', status: PurchaseStatus.purchased),
    ]);
    await _pumpMicrotasks();

    final state = container.read(googlePlayPurchaseCoordinatorProvider);
    expect(state.processingProductId, isNull);
    expect(state.rowFeedback['ocr_pack_150'], BillingFeedback.verifyFailed);
  });

  test('handles MissingPluginException gracefully during build', () {
    fakeBilling.throwMissingPluginOnStream = true;

    final state = container.read(googlePlayPurchaseCoordinatorProvider);
    expect(state, const BillingUiState());
  });
}
