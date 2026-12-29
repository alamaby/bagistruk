import 'package:bagistruk/core/billing/google_play_billing_catalog.dart';
import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/data/services/google_play_billing_service.dart';
import 'package:bagistruk/domain/entities/auth_snapshot.dart';
import 'package:bagistruk/domain/entities/ocr_credit_status.dart';
import 'package:bagistruk/domain/entities/user_profile.dart';
import 'package:bagistruk/domain/repositories/i_auth_repository.dart';
import 'package:bagistruk/presentation/auth/providers/auth_providers.dart';
import 'package:bagistruk/presentation/billing/providers/google_play_purchase_coordinator.dart';
import 'package:bagistruk/presentation/credits/providers/ocr_credit_status_provider.dart';
import 'package:bagistruk/presentation/settings/providers/ad_privacy_options_provider.dart';
import 'package:bagistruk/presentation/settings/providers/profile_notifier.dart';
import 'package:bagistruk/presentation/settings/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/widget_test_harness.dart';

class _FakeProfileNotifier extends ProfileNotifier {
  _FakeProfileNotifier(this._profile);

  final UserProfile _profile;

  @override
  Future<UserProfile> build() async => _profile;
}

class _FakeCoordinator extends GooglePlayPurchaseCoordinator {
  @override
  BillingUiState build() => const BillingUiState();
}

class _FakeBillingService extends Fake implements GooglePlayBillingService {
  _FakeBillingService({this.products = const []});

  final List<ProductDetails> products;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<ProductDetailsResponse> loadProducts() async =>
      ProductDetailsResponse(productDetails: products, notFoundIDs: const []);
}

class _FakeAuthRepository extends Fake implements IAuthRepository {
  _FakeAuthRepository({required this.ensureSignedInResult});

  final Result<String> ensureSignedInResult;
  int ensureSignedInCalls = 0;

  @override
  Future<Result<String>> ensureSignedIn() async {
    ensureSignedInCalls++;
    return ensureSignedInResult;
  }
}

ProductDetails _plusProduct() => ProductDetails(
  id: GooglePlayBillingCatalog.plusMonthly.id,
  title: 'BagiStruk Plus',
  description: 'Monthly Plus subscription',
  price: 'Rp 29.000',
  rawPrice: 29000,
  currencyCode: 'IDR',
);

Future<void> _pumpSettings(
  WidgetTester tester, {
  required AuthSnapshot authSnapshot,
  required UserProfile profile,
  required OcrCreditStatus creditStatus,
  IAuthRepository? authRepo,
  GooglePlayBillingService? billingService,
}) async {
  await setTestViewport(tester, size: const Size(390, 1200));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(authSnapshot)),
        profileProvider.overrideWith(() => _FakeProfileNotifier(profile)),
        ocrCreditStatusProvider.overrideWithValue(AsyncData(creditStatus)),
        googlePlayPurchaseCoordinatorProvider.overrideWith(
          _FakeCoordinator.new,
        ),
        googlePlayBillingServiceProvider.overrideWithValue(
          billingService ?? _FakeBillingService(products: [_plusProduct()]),
        ),
        adPrivacyOptionsRequiredProvider.overrideWith((ref) async => false),
        authRepositoryProvider.overrideWithValue(
          authRepo ??
              _FakeAuthRepository(
                ensureSignedInResult: Result.success(authSnapshot.userId ?? ''),
              ),
        ),
      ],
      child: buildTestApp(useScaffold: false, child: const SettingsScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(
      mergeWith: {
        'ADS_ENABLED': 'false',
        'SUPABASE_URL': 'http://test',
        'SUPABASE_PUBLISHABLE_KEY': 'test',
        'SUPABASE_ANON_KEY': 'test',
        'GOOGLE_WEB_CLIENT_ID': 'test',
      },
    );
  });

  testWidgets(
    'anonymous guest displays anon label, credits, and hides signed-in-only tiles',
    (tester) async {
      await _pumpSettings(
        tester,
        authSnapshot: const AuthSnapshot(userId: 'anon-1', isAnonymous: true),
        profile: const UserProfile(id: 'anon-1', isAnonymous: true),
        creditStatus: const OcrCreditStatus(
          planCode: 'anonymous',
          balance: 3,
          monthlyAllowance: 5,
          adsEnabled: true,
          plusFeaturesEnabled: false,
        ),
      );

      expect(find.text('Me'), findsOneWidget);
      expect(find.text('Guest Account'), findsOneWidget);
      expect(find.text('3/5 remaining (anonymous)'), findsOneWidget);
      expect(
        find.text('Create an account first to buy Plus or top up credits.'),
        findsOneWidget,
      );
      expect(find.text('Bank transfer info'), findsNothing);
      expect(find.text('Log Out'), findsNothing);
      // Characterization: Delete Account is currently visible even for guests
      // (not gated by `if (!isAnon)` in settings_screen.dart:290-303).
      expect(find.text('Delete Account'), findsOneWidget);
      expect(find.text('Create Permanent Account'), findsOneWidget);
    },
  );

  testWidgets(
    'signed-in Free user shows profile, unlocked Bank transfer info, and upgrade CTA',
    (tester) async {
      await _pumpSettings(
        tester,
        authSnapshot: const AuthSnapshot(
          userId: 'user-free',
          isAnonymous: false,
          emailConfirmed: true,
        ),
        profile: const UserProfile(
          id: 'user-free',
          displayName: 'Budi Santoso',
          email: 'budi@example.com',
          isAnonymous: false,
        ),
        creditStatus: const OcrCreditStatus(
          planCode: 'free',
          balance: 8,
          monthlyAllowance: 10,
          adsEnabled: true,
          plusFeaturesEnabled: false,
        ),
      );

      expect(find.text('Budi Santoso'), findsOneWidget);
      expect(find.text('budi@example.com'), findsOneWidget);
      expect(find.text('8/10 remaining (free)'), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      expect(find.text('Subscribe monthly • Rp 29.000'), findsOneWidget);
      expect(find.text('Bank transfer info'), findsOneWidget);
      expect(
        find.text('Add an account for WhatsApp settlement messages.'),
        findsOneWidget,
      );
      expect(find.text('Plus only.'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Log Out'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Log Out'), findsOneWidget);
    },
  );

  testWidgets(
    'signed-in Plus user shows active Plus status, expiry date, and unlocked Bank transfer info',
    (tester) async {
      await _pumpSettings(
        tester,
        authSnapshot: const AuthSnapshot(
          userId: 'user-plus',
          isAnonymous: false,
          emailConfirmed: true,
        ),
        profile: const UserProfile(
          id: 'user-plus',
          displayName: 'Siti Aminah',
          email: 'siti@example.com',
          isAnonymous: false,
        ),
        creditStatus: OcrCreditStatus(
          planCode: 'plus',
          balance: 95,
          monthlyAllowance: 100,
          adsEnabled: false,
          plusFeaturesEnabled: true,
          entitlementSource: 'google_play_subscription',
          subscriptionExpiresAt: DateTime.utc(2027, 1, 15, 12, 0),
        ),
      );

      expect(find.text('Siti Aminah'), findsOneWidget);
      expect(find.text('Plus active'), findsOneWidget);
      expect(find.textContaining('Plus expires:'), findsOneWidget);
      expect(find.text('Bank transfer info'), findsOneWidget);
      expect(
        find.text('Add an account for WhatsApp settlement messages.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'when userId is null and ensureSignedIn fails, shows error view with Retry',
    (tester) async {
      final authRepo = _FakeAuthRepository(
        ensureSignedInResult: const ResultFailure(Failure.network('offline')),
      );

      await _pumpSettings(
        tester,
        authSnapshot: const AuthSnapshot(userId: null, isAnonymous: true),
        profile: const UserProfile(id: '', isAnonymous: true),
        creditStatus: const OcrCreditStatus(
          planCode: 'free',
          balance: 0,
          monthlyAllowance: 10,
          adsEnabled: true,
          plusFeaturesEnabled: false,
        ),
        authRepo: authRepo,
      );

      expect(authRepo.ensureSignedInCalls, 1);
      expect(
        find.text('Something went wrong. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(authRepo.ensureSignedInCalls, 2);
    },
  );
}
