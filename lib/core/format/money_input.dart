import '../../domain/services/money.dart';

/// Parses a money amount typed by the user under [currencyCode]'s conventions.
///
/// Returns `null` when the input has no digits (or is negative) so callers can
/// show an inline validation error instead of silently persisting `0`.
///
/// Rules:
/// - Zero-decimal currencies (IDR, JPY, VND, …) have no subunit, so `.` and
///   `,` are always thousands grouping: `12.500` → 12500, `1.234.567` →
///   1234567. This matches how receipts are printed and fixes the 1000×
///   misread where `double.tryParse('12.500')` returned 12.5.
/// - Decimal currencies use the last separator with 1–2 trailing digits as
///   the decimal point: `12.500,50` and `12,500.50` both → 12500.5. Any other
///   separator is grouping (`12,500` → 12500).
/// - Currency symbols, spaces, and other noise are ignored.
double? parseMoneyInput(String raw, {required String currencyCode}) {
  if (raw.contains('-')) return null;

  final cleaned = raw.replaceAll(RegExp(r'[^0-9.,]'), '');
  final digitsOnly = cleaned.replaceAll(RegExp(r'[^0-9]'), '');
  if (digitsOnly.isEmpty) return null;

  if (Money.minorUnitDigits(currencyCode) == 0) {
    return double.tryParse(digitsOnly);
  }

  final lastSeparator = _lastSeparatorIndex(cleaned);
  if (lastSeparator >= 0) {
    final fraction = cleaned.substring(lastSeparator + 1);
    final fractionDigits = fraction.replaceAll(RegExp(r'[^0-9]'), '');
    if (fractionDigits.isNotEmpty &&
        fractionDigits.length <= 2 &&
        RegExp(r'^\d+$').hasMatch(fraction)) {
      final integerPart = cleaned
          .substring(0, lastSeparator)
          .replaceAll(RegExp(r'[^0-9]'), '');
      return double.tryParse(
        '${integerPart.isEmpty ? '0' : integerPart}.$fractionDigits',
      );
    }
  }

  return double.tryParse(digitsOnly);
}

int _lastSeparatorIndex(String value) {
  final dot = value.lastIndexOf('.');
  final comma = value.lastIndexOf(',');
  return dot > comma ? dot : comma;
}
