// Performance baseline tests with CI-safe regression budgets.
//
// Run: flutter test --tags perf test/performance_baselines.dart
//
// Local baseline recorded on Windows (2026-12-23); each budget is set to at
// least max(baseline * 10, 500 ms) so shared CI runners tolerate normal jitter
// while still failing on catastrophic algorithmic regressions:
//   - normalize_x_10k:        53 ms -> budget 1000 ms
//   - matchesQuery_x_22k:     27 ms -> budget 1000 ms
//   - definitionOf_x_10k:     14 ms -> budget 1000 ms
//   - resolveLocale_x_100k:  380 ms -> budget 5000 ms
//   - validators_x_10k:       27 ms -> budget 1000 ms
//   - guardAsync_x_100k:    2517 ms -> budget 30000 ms
//   - fromProfileRow_x_100k:  41 ms -> budget 1000 ms

// ignore_for_file: avoid_print

import 'dart:ui';

import 'package:bagistruk/core/error/exception_mapper.dart';
import 'package:bagistruk/core/format/currency_formatter.dart';
import 'package:bagistruk/core/format/device_locale_defaults.dart';
import 'package:bagistruk/core/format/phone_formatter.dart';
import 'package:bagistruk/domain/entities/transfer_bank_info.dart';
import 'package:bagistruk/l10n/generated/app_l10n_en.dart';
import 'package:bagistruk/presentation/auth/widgets/auth_validators.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final l10n = AppL10nEn();
  group('Performance baselines', () {
    test('PhoneFormatter.normalize throughput', () {
      final sw = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        PhoneFormatter.normalize('+62 812-3456-789$i');
      }
      sw.stop();
      print('normalize_x_10k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    }, tags: ['perf']);

    test('CurrencyFormatter.matchesQuery throughput', () {
      final defs = CurrencyFormatter.definitions;
      final sw = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        for (final def in defs) {
          CurrencyFormatter.matchesQuery(def, 'Dollar');
        }
      }
      sw.stop();
      print('matchesQuery_x_22k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    }, tags: ['perf']);

    test('CurrencyFormatter.definitionOf throughput', () {
      final sw = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        CurrencyFormatter.definitionOf('XYZ');
      }
      sw.stop();
      print('definitionOf_x_10k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    }, tags: ['perf']);

    test('DeviceLocaleDefaults.resolveLanguage + resolveCurrency throughput', () {
      final locales = [
        const Locale('id', 'ID'),
        const Locale('en', 'US'),
        const Locale('en', 'FR'),
      ];
      final sw = Stopwatch()..start();
      for (var i = 0; i < 100000; i++) {
        DeviceLocaleDefaults.resolveLanguage(locales);
        DeviceLocaleDefaults.resolveCurrency(locales);
      }
      sw.stop();
      print('resolveLocale_x_100k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    }, tags: ['perf']);

    test('validateEmail + validatePassword throughput', () {
      final sw = Stopwatch()..start();
      for (var i = 0; i < 10000; i++) {
        validateEmail('user$i@example.com', l10n);
        validatePassword('password$i', l10n);
      }
      sw.stop();
      print('validators_x_10k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    }, tags: ['perf']);

    test('guardAsync success path throughput', () async {
      final sw = Stopwatch()..start();
      for (var i = 0; i < 100000; i++) {
        await guardAsync(() async => i);
      }
      sw.stop();
      print('guardAsync_x_100k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 30)));
    }, tags: ['perf']);

    test('TransferBankInfo.fromProfileRow throughput', () {
      final row = {
        'transfer_bank_name': 'BCA',
        'transfer_account_name': 'Andi',
        'transfer_account_number': '123456',
      };
      final sw = Stopwatch()..start();
      for (var i = 0; i < 100000; i++) {
        TransferBankInfo.fromProfileRow(row);
      }
      sw.stop();
      print('fromProfileRow_x_100k: ${sw.elapsedMilliseconds} ms');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    }, tags: ['perf']);
  });
}
