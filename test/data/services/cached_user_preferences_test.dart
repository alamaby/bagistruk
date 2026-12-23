import 'package:bagistruk/data/services/cached_user_preferences.dart';
import 'package:bagistruk/presentation/settings/providers/preferences_providers.dart';
import 'package:bagistruk/presentation/settings/providers/profile_notifier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoadingProfileNotifier extends ProfileNotifier {
  @override
  Future<Never> build() async {
    await Future<void>.delayed(const Duration(seconds: 5));
    throw UnimplementedError();
  }
}

void main() {
  test('CachedUserPreferences persists and reloads preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final initial = await CachedUserPreferences.load();
    expect(initial, isNotNull);
    expect(initial!.languagePref, isNull);
    expect(initial.themePref, isNull);
    expect(initial.defaultCurrency, isNull);

    await initial.save(language: 'id', theme: 'light', currency: 'IDR');
    expect(initial.languagePref, 'id');
    expect(initial.themePref, 'light');
    expect(initial.defaultCurrency, 'IDR');

    final reloaded = await CachedUserPreferences.load();
    expect(reloaded!.languagePref, 'id');
    expect(reloaded.themePref, 'light');
    expect(reloaded.defaultCurrency, 'IDR');
  });

  test('preference providers fall back to cached preferences while profile loads', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = await CachedUserPreferences.load();
    await cache!.save(language: 'id', theme: 'light', currency: 'IDR');

    final container = ProviderContainer(
      overrides: [
        cachedUserPreferencesProvider.overrideWithValue(cache),
        profileProvider.overrideWith(_LoadingProfileNotifier.new),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(localePrefProvider), const Locale('id'));
    expect(container.read(themeModePrefProvider), ThemeMode.light);
    expect(container.read(currencyPrefProvider), 'IDR');
  });
}
