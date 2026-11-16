import 'package:bagistruk/core/format/money_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseMoneyInput — zero-decimal currencies', () {
    test('treats every separator as grouping', () {
      expect(parseMoneyInput('12.500', currencyCode: 'IDR'), 12500);
      expect(parseMoneyInput('12,500', currencyCode: 'IDR'), 12500);
      expect(parseMoneyInput('1.234.567', currencyCode: 'IDR'), 1234567);
      expect(parseMoneyInput('Rp 12.500', currencyCode: 'IDR'), 12500);
    });

    test('a trailing separator is grouping, not a fraction', () {
      // double.tryParse('125.5') used to yield 125.5 — the 1000x misread.
      expect(parseMoneyInput('125.5', currencyCode: 'IDR'), 1255);
      expect(parseMoneyInput('125.', currencyCode: 'IDR'), 125);
    });
  });

  group('parseMoneyInput — decimal currencies', () {
    test('uses the last separator with 1-2 digits as the decimal point', () {
      expect(parseMoneyInput('12,500.50', currencyCode: 'USD'), 12500.50);
      expect(parseMoneyInput('12.500,50', currencyCode: 'EUR'), 12500.50);
      expect(parseMoneyInput('12500.5', currencyCode: 'USD'), 12500.5);
    });

    test('separators without a 1-2 digit tail are grouping', () {
      expect(parseMoneyInput('12,500', currencyCode: 'USD'), 12500);
      expect(parseMoneyInput('1,234,567', currencyCode: 'USD'), 1234567);
      expect(parseMoneyInput('12,500.505', currencyCode: 'USD'), 12500505);
    });

    test('handles a leading decimal separator', () {
      expect(parseMoneyInput('.50', currencyCode: 'USD'), 0.5);
    });
  });

  group('parseMoneyInput — invalid input', () {
    test('returns null when there are no digits', () {
      expect(parseMoneyInput('', currencyCode: 'IDR'), isNull);
      expect(parseMoneyInput('   ', currencyCode: 'IDR'), isNull);
      expect(parseMoneyInput('abc', currencyCode: 'USD'), isNull);
      expect(parseMoneyInput('.', currencyCode: 'USD'), isNull);
    });

    test('rejects negative amounts', () {
      expect(parseMoneyInput('-5', currencyCode: 'IDR'), isNull);
      expect(parseMoneyInput('-1,000.00', currencyCode: 'USD'), isNull);
    });

    test('ignores symbols and whitespace', () {
      expect(parseMoneyInput(r'$ 1,234.50', currencyCode: 'USD'), 1234.5);
      expect(parseMoneyInput('Rp12.500', currencyCode: 'IDR'), 12500);
    });
  });
}
