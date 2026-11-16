import 'package:bagistruk/core/error/global_error_handler.dart';
import 'package:bagistruk/l10n/generated/app_l10n_en.dart';
import 'package:bagistruk/l10n/generated/app_l10n_id.dart';
import 'package:bagistruk/l10n/startup_l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldSwallowUncaughtError', () {
    test('swallows in release so background failures never kill the app', () {
      expect(shouldSwallowUncaughtError(releaseMode: true), isTrue);
    });

    test('rethrows in debug/profile so failures stay visible', () {
      expect(shouldSwallowUncaughtError(releaseMode: false), isFalse);
    });
  });

  group('buildFallbackErrorWidget', () {
    testWidgets('renders title, body, and action without Material ancestors', (
      tester,
    ) async {
      final l10n = AppL10nEn();
      await tester.pumpWidget(buildFallbackErrorWidget(l10n));

      expect(find.text(l10n.appUnexpectedErrorTitle), findsOneWidget);
      expect(find.text(l10n.appUnexpectedErrorBody), findsOneWidget);
      expect(find.text(l10n.appUnexpectedErrorAction), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('localizes with the Indonesian strings', (tester) async {
      final l10n = AppL10nId();
      await tester.pumpWidget(buildFallbackErrorWidget(l10n));

      expect(find.text(l10n.appUnexpectedErrorTitle), findsOneWidget);
      expect(find.text(l10n.appUnexpectedErrorAction), findsOneWidget);
    });
  });

  group('buildGlobalErrorWidget', () {
    final details = FlutterErrorDetails(exception: Exception('boom'));

    testWidgets('release mode returns the readable fallback', (tester) async {
      final l10n = AppL10nEn();
      await tester.pumpWidget(
        buildGlobalErrorWidget(details, releaseMode: true),
      );

      expect(find.text(l10n.appUnexpectedErrorTitle), findsOneWidget);
    });

    test('debug mode keeps the default ErrorWidget for loud failures', () {
      final widget = buildGlobalErrorWidget(details, releaseMode: false);

      expect(widget, isA<ErrorWidget>());
    });
  });

  group('resolveStartupL10n', () {
    test('falls back to English for unknown or empty locales', () {
      expect(resolveStartupL10n(localeCode: 'en_US'), isA<AppL10nEn>());
      expect(resolveStartupL10n(localeCode: ''), isA<AppL10nEn>());
    });

    test('returns Indonesian for id locales', () {
      expect(resolveStartupL10n(localeCode: 'id'), isA<AppL10nId>());
      expect(resolveStartupL10n(localeCode: 'ID_id'), isA<AppL10nId>());
    });
  });
}
