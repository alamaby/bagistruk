import 'dart:ui';

import 'package:intl/intl.dart';

/// App-wide formatters.
class AppFormat {
  const AppFormat._();

  static const String locale = 'en_US';

  static String intlLocaleOf(Locale locale) {
    final country = locale.countryCode;
    return country == null || country.isEmpty
        ? locale.languageCode
        : '${locale.languageCode}_$country';
  }

  // Cached read-only formatters keyed by resolved locale; callers must never
  // mutate properties on returned instances.
  static final Map<String, NumberFormat> _currencyCache =
      <String, NumberFormat>{};
  static final Map<String, DateFormat> _longDateCache = <String, DateFormat>{};
  static final Map<String, DateFormat> _shortDateCache = <String, DateFormat>{};

  static NumberFormat currency([String? localeName]) {
    final key = localeName ?? locale;
    return _currencyCache.putIfAbsent(
      key,
      () => NumberFormat.currency(
        locale: key,
        symbol: 'Rp ',
        decimalDigits: 0,
      ),
    );
  }

  static DateFormat longDate([String? localeName]) {
    final key = localeName ?? locale;
    return _longDateCache.putIfAbsent(key, () => DateFormat.yMMMMd(key));
  }

  static DateFormat shortDate([String? localeName]) {
    final key = localeName ?? locale;
    return _shortDateCache.putIfAbsent(
      key,
      () => DateFormat('dd/MM/yyyy', key),
    );
  }
}
