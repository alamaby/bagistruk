import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Best-effort local cache of the user's display preferences (language, theme,
/// default currency) so cold start renders with the last known choices instead
/// of flashing the OS default locale/theme while the Supabase profile loads.
class CachedUserPreferences {
  CachedUserPreferences._(
    this._prefs, {
    String? languagePref,
    String? themePref,
    String? defaultCurrency,
  }) : _languagePref = languagePref,
       _themePref = themePref,
       _defaultCurrency = defaultCurrency;

  static const String _languageKey = 'bagistruk.pref.language';
  static const String _themeKey = 'bagistruk.pref.theme';
  static const String _currencyKey = 'bagistruk.pref.currency';

  final SharedPreferences _prefs;
  String? _languagePref;
  String? _themePref;
  String? _defaultCurrency;

  String? get languagePref => _languagePref;
  String? get themePref => _themePref;
  String? get defaultCurrency => _defaultCurrency;

  static Future<CachedUserPreferences?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return CachedUserPreferences._(
        prefs,
        languagePref: prefs.getString(_languageKey),
        themePref: prefs.getString(_themeKey),
        defaultCurrency: prefs.getString(_currencyKey),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save({
    String? language,
    String? theme,
    String? currency,
  }) async {
    if (language != null) _languagePref = language;
    if (theme != null) _themePref = theme;
    if (currency != null) _defaultCurrency = currency;
    try {
      if (language != null) await _prefs.setString(_languageKey, language);
      if (theme != null) await _prefs.setString(_themeKey, theme);
      if (currency != null) await _prefs.setString(_currencyKey, currency);
    } catch (_) {
      // Cache persistence is best-effort; server profile remains source of truth.
    }
  }
}

/// Overridden in `main()` after [CachedUserPreferences.load]. Remains `null`
/// in unit/widget tests that do not care about cold-start preference caching.
final cachedUserPreferencesProvider = Provider<CachedUserPreferences?>(
  (ref) => null,
);
