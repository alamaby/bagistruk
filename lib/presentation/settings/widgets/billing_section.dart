import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/billing/google_play_billing_catalog.dart';
import '../../../core/config/app_constants.dart';
import '../../../core/router/routes.dart';
import '../../../data/services/google_play_billing_service.dart';
import '../../../l10n/generated/app_l10n.dart';
import '../../billing/providers/google_play_purchase_coordinator.dart';

class BillingSection extends ConsumerStatefulWidget {
  const BillingSection({
    super.key,
    required this.isAnonymous,
    required this.isPlus,
  });

  final bool isAnonymous;
  final bool isPlus;

  @override
  ConsumerState<BillingSection> createState() => _BillingSectionState();
}

class _BillingSectionState extends ConsumerState<BillingSection> {
  List<ProductDetails> _products = const [];
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadProducts());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);

    if (widget.isAnonymous) {
      return ListTile(
        leading: const Icon(Icons.workspace_premium_outlined),
        title: Text(l10n.billingTitle),
        subtitle: Text(l10n.billingAnonSubtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.pushNamed(Routes.registerName),
      );
    }

    final billingState = ref.watch(googlePlayPurchaseCoordinatorProvider);
    final coordinatorFeedback = billingState.globalFeedback;
    final globalMessage = coordinatorFeedback != null
        ? _feedbackText(l10n, coordinatorFeedback)
        : _loadError;
    final rowMessages = <String, String>{
      for (final entry in billingState.rowFeedback.entries)
        entry.key: _feedbackText(l10n, entry.value),
    };

    final plus = _product(GooglePlayBillingCatalog.plusMonthly.id);
    final packs = _purchasableCreditPacks();

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 8.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PlusSubscriptionCard(
            product: plus,
            isPlus: widget.isPlus,
            loading: _loading,
            busy: billingState.processingProductId != null,
            message: plus == null ? globalMessage : rowMessages[plus.id],
            onSubscribe: plus == null || widget.isPlus
                ? null
                : () => _buy(plus),
            onManage: widget.isPlus ? _openPlaySubscriptions : null,
          ),
          if (packs.isNotEmpty) ...[
            SizedBox(height: 12.h),
            _CreditTopUpCard(
              products: packs,
              loading: _loading,
              processingId: billingState.processingProductId,
              rowMessage: rowMessages,
              onBuy: _buy,
            ),
          ] else if (!_loading && globalMessage == null)
            const SizedBox.shrink(),
          SizedBox(height: 8.h),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Icons.restore_outlined),
              onPressed: billingState.restoring ? null : _restore,
              label: Text(l10n.billingRestorePurchases),
            ),
          ),
          if (globalMessage != null &&
              billingState.processingProductId == null) ...[
            SizedBox(height: 4.h),
            Text(globalMessage, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
    );
  }

  String _feedbackText(AppL10n l10n, BillingFeedback feedback) =>
      switch (feedback) {
        BillingFeedback.openingPlay => l10n.billingOpeningPlay,
        BillingFeedback.purchaseStartFailed => l10n.billingPurchaseStartFailed,
        BillingFeedback.restoringPurchases => l10n.billingRestoringPurchases,
        BillingFeedback.restoreFailed => l10n.billingRestoreFailed,
        BillingFeedback.paymentPending => l10n.billingPaymentPending,
        BillingFeedback.purchaseFailed => l10n.billingPurchaseFailed,
        BillingFeedback.purchaseSuccess => l10n.billingPurchaseSuccess,
        BillingFeedback.verifyFailed => l10n.billingPurchaseVerifyFailed,
        BillingFeedback.alreadyClaimed => l10n.billingPurchaseAlreadyClaimed,
      };

  List<ProductDetails> _purchasableCreditPacks() {
    final ids = GooglePlayBillingCatalog.creditPacks.map((p) => p.id).toSet();
    return _products.where((p) => ids.contains(p.id)).toList();
  }

  ProductDetails? _product(String id) {
    for (final product in _products) {
      if (product.id == id) return product;
    }
    return null;
  }

  Future<void> _loadProducts() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final billing = ref.read(googlePlayBillingServiceProvider);
      final available = await billing.isAvailable();
      if (!available) {
        if (!mounted) return;
        setState(() {
          _products = const [];
          _loadError = AppL10n.of(context).billingUnavailable;
        });
        return;
      }
      final response = await billing.loadProducts();
      if (!mounted) return;
      setState(() {
        _products = response.productDetails;
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _loadError = AppL10n.of(context).billingProductsLoadFailed,
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buy(ProductDetails product) {
    return ref
        .read(googlePlayPurchaseCoordinatorProvider.notifier)
        .startPurchase(product);
  }

  Future<void> _restore() {
    return ref
        .read(googlePlayPurchaseCoordinatorProvider.notifier)
        .restorePurchases();
  }

  Future<void> _openPlaySubscriptions() async {
    final url = Uri.parse(
      'https://play.google.com/store/account/subscriptions?package='
      '${Uri.encodeComponent(AppConstants.androidPackageName)}',
    );
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppL10n.of(context);
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.billingManageOpenFailed)),
      );
    }
  }
}

class _PlusSubscriptionCard extends StatelessWidget {
  const _PlusSubscriptionCard({
    required this.product,
    required this.isPlus,
    required this.loading,
    required this.busy,
    required this.message,
    required this.onSubscribe,
    required this.onManage,
  });

  final ProductDetails? product;
  final bool isPlus;
  final bool loading;
  final bool busy;
  final String? message;
  final VoidCallback? onSubscribe;
  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canBuy = product != null && !isPlus && !loading && !busy;
    return _BillingCard(
      title: l10n.billingPlusCardTitle,
      badge: isPlus ? l10n.billingPlusActive : l10n.billingPlanFree,
      badgeTone: isPlus ? _BadgeTone.active : _BadgeTone.neutral,
      benefits: [
        l10n.billingPlusBenefitCredits,
        l10n.billingPlusBenefitNoAds,
        l10n.billingPlusBenefitFeatures,
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isPlus && onManage != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.open_in_new),
              onPressed: onManage,
              label: Text(l10n.billingManageSubscription),
            )
          else
            FilledButton.icon(
              icon: const Icon(Icons.workspace_premium_outlined),
              onPressed: canBuy ? onSubscribe : null,
              label: Text(
                loading && product == null
                    ? l10n.billingLoading
                    : l10n.billingUpgradePlusWithPrice(product?.price ?? ''),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
              ),
            ),
          if (message != null) ...[
            SizedBox(height: 8.h),
            Text(
              message!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CreditTopUpCard extends StatelessWidget {
  const _CreditTopUpCard({
    required this.products,
    required this.loading,
    required this.processingId,
    required this.rowMessage,
    required this.onBuy,
  });

  final List<ProductDetails> products;
  final bool loading;
  final String? processingId;
  final Map<String, String> rowMessage;
  final void Function(ProductDetails) onBuy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return _BillingCard(
      title: l10n.billingTopUpCardTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final product in products) ...[
            _CreditPackRow(
              product: product,
              busy: processingId != null,
              message: rowMessage[product.id],
              onBuy: () => onBuy(product),
            ),
            if (product != products.last) Divider(height: 24.h),
          ],
          if (loading)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 8.h),
              child: Center(
                child: Text(
                  l10n.billingLoading,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CreditPackRow extends StatelessWidget {
  const _CreditPackRow({
    required this.product,
    required this.busy,
    required this.message,
    required this.onBuy,
  });

  final ProductDetails product;
  final bool busy;
  final String? message;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catalog = GooglePlayBillingCatalog.byId(product.id);
    final credits = catalog?.credits ?? 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.billingCreditPackTitle(credits),
                style: theme.textTheme.titleSmall,
              ),
              if (message != null) ...[
                SizedBox(height: 2.h),
                Text(
                  message!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(width: 12.w),
        Text(product.price, style: theme.textTheme.titleSmall),
        SizedBox(width: 12.w),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.add_card_outlined),
          onPressed: busy ? null : onBuy,
          label: Text(l10n.billingBuyAction),
        ),
      ],
    );
  }
}

enum _BadgeTone { active, neutral }

class _BillingCard extends StatelessWidget {
  const _BillingCard({
    required this.title,
    required this.child,
    this.badge,
    this.badgeTone = _BadgeTone.neutral,
    this.benefits = const [],
  });

  final String title;
  final String? badge;
  final _BadgeTone badgeTone;
  final List<String> benefits;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isActive = badgeTone == _BadgeTone.active;
    final badgeColor = isActive ? scheme.primary : scheme.surfaceContainerHigh;
    final badgeFg = isActive ? scheme.onPrimary : scheme.onSurfaceVariant;
    return Container(
      padding: EdgeInsets.all(16.w),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (badge != null) ...[
                SizedBox(width: 8.w),
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10.w,
                    vertical: 4.h,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(999.r),
                  ),
                  child: Text(
                    badge!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: badgeFg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (benefits.isNotEmpty) ...[
            SizedBox(height: 10.h),
            for (final benefit in benefits) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 4.h),
                    child: Icon(
                      Icons.check_circle_outline,
                      size: 16.r,
                      color: scheme.primary,
                    ),
                  ),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: Text(benefit, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
              SizedBox(height: 4.h),
            ],
          ],
          SizedBox(height: 12.h),
          child,
        ],
      ),
    );
  }
}
