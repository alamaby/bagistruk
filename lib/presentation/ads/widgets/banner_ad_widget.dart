import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../core/ads/ad_config.dart';
import '../../../core/ads/ad_service.dart';
import '../../../core/ads/banner_ad_controller.dart';
import '../../../domain/entities/user_profile.dart';
import '../../../presentation/settings/providers/profile_notifier.dart';
import '../../credits/providers/ocr_credit_status_provider.dart';

class BannerAdWidget extends ConsumerStatefulWidget {
  const BannerAdWidget({
    super.key,
    required this.placement,
    @visibleForTesting this.adSource,
  });

  final BannerAdPlacement placement;

  /// Optional test seam for injecting a fake [BannerAdSource] so widget tests
  /// can assert whether ad loads are issued or suppressed.
  @visibleForTesting
  final BannerAdSource? adSource;

  @override
  ConsumerState<BannerAdWidget> createState() => _BannerAdWidgetState();
}

class _BannerAdWidgetState extends ConsumerState<BannerAdWidget>
    with WidgetsBindingObserver {
  static const double _placeholderHeight = 58;

  BannerAd? _ad;
  late final BannerAdController _controller;
  bool _hasBuilt = false;
  bool _isBuilding = false;
  bool _adsActive = false;
  // Set before `_controller.dispose()` because disposing the ad source can
  // invoke `onAdChanged(null)` synchronously while `mounted` is still true,
  // throwing on `setState()` during `finalizeTree()` and leaving zombie nodes.
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = BannerAdController(
      source:
          widget.adSource ??
          _SdkBannerAdSource(
            placement: widget.placement,
            onAdChanged: _onAdChanged,
          ),
      tag: widget.placement.name,
      onStatusChanged: (status) {
        // Status changes before the first build or synchronously during build
        // are already reflected by the direct `status` read in build(); only
        // schedule a rebuild for asynchronous status transitions afterwards.
        if (!_disposed && _hasBuilt && !_isBuilding && mounted) {
          setState(() {});
        }
      },
    );
  }

  void _syncAdsEntitlement(bool? adsEnabled) {
    // Plus users (adsEnabled == false) and unresolved loading states must not
    // issue AdMob requests; start only after free-tier entitlement is confirmed
    // and stop immediately when entitlement disables ads.
    if (adsEnabled == true && !_adsActive) {
      _adsActive = true;
      _controller.start();
    } else if (adsEnabled == false && _adsActive) {
      _adsActive = false;
      _controller.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _adsActive) {
      _controller.appResumed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  void _onAdChanged(BannerAd? ad) {
    if (_disposed || !mounted || identical(_ad, ad)) return;
    if (_isBuilding) {
      _ad = ad;
      return;
    }
    setState(() => _ad = ad);
  }

  @override
  Widget build(BuildContext context) {
    _isBuilding = true;
    try {
      final creditStatusAsync = ref.watch(ocrCreditStatusProvider);
      final creditStatus = switch (creditStatusAsync) {
        AsyncData(:final value) => value,
        _ => null,
      };
      _syncAdsEntitlement(creditStatus?.adsEnabled);

      ref.listen<UserProfile?>(
        profileProvider.select(
          (s) => switch (s) {
            AsyncData(:final value) => value,
            _ => null,
          },
        ),
        (prev, next) {
          final wasMinor = !(prev?.isAdult ?? false);
          final isMinor = !(next?.isAdult ?? false);
          if (wasMinor != isMinor && _adsActive) _controller.reset();
        },
      );

      if (creditStatus?.adsEnabled == false) {
        return const SizedBox.shrink();
      }

      final ad = _ad;
      switch (_controller.status) {
        case BannerAdStatus.loaded:
          if (ad == null) {
            return const SizedBox(height: _placeholderHeight);
          }
          return SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 8.h),
              child: Center(
                child: SizedBox(
                  width: ad.size.width.toDouble(),
                  height: ad.size.height.toDouble(),
                  child: AdWidget(ad: ad),
                ),
              ),
            ),
          );
        case BannerAdStatus.hidden:
          return const SizedBox.shrink();
        case BannerAdStatus.waiting:
        case BannerAdStatus.loading:
          return const SizedBox(height: _placeholderHeight);
      }
    } finally {
      _isBuilding = false;
      _hasBuilt = true;
    }
  }
}

/// Production [BannerAdSource] backed by the google_mobile_ads SDK. Kept
/// out of [BannerAdController] so the state machine stays pure Dart.
class _SdkBannerAdSource implements BannerAdSource {
  _SdkBannerAdSource({required this.placement, required this.onAdChanged});

  final BannerAdPlacement placement;
  final void Function(BannerAd?) onAdChanged;

  BannerAd? _ad;

  @override
  Future<bool> canRequestAds() async {
    if (!AdConfig.adsEnabled) return false;
    if (AdConfig.bannerAdUnitId(placement) == null) return false;
    return AdService.canRequestAds();
  }

  @override
  Future<void> waitForSdkReady() => AdService.ready;

  @override
  void load(BannerAdCallbacks callbacks) {
    final unitId = AdConfig.bannerAdUnitId(placement);
    if (unitId == null) return;
    final ad = BannerAd(
      adUnitId: unitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (loaded) {
          callbacks.onLoaded();
        },
        onAdFailedToLoad: (failed, error) {
          failed.dispose();
          _ad = null;
          onAdChanged(null);
          callbacks.onFailed(error.code, error.message);
        },
      ),
    );
    _ad = ad;
    onAdChanged(ad);
    unawaited(ad.load());
  }

  @override
  void disposeCurrent() {
    if (_ad == null) return;
    _ad?.dispose();
    _ad = null;
    onAdChanged(null);
  }
}
