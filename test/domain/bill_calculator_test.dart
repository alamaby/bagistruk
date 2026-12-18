import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/services/bill_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const calc = BillCalculator();

  group('BillCalculator.distributeProportionally (USD, 2-decimal)', () {
    test('equal split — two diners share one item, no extras', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Pizza', price: 100, qty: 1),
      ];
      final assignments = [
        const Assignment(id: 'a1', itemId: 'i1', participantId: 'alice'),
        const Assignment(id: 'a2', itemId: 'i1', participantId: 'bob'),
      ];

      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 0,
        service: 0,
        currencyCode: 'USD',
      );

      expect(owed, {'alice': 50.00, 'bob': 50.00});
    });

    test('uneven shareWeight — 2:1 split of a 90 item with no extras', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Steak', price: 90, qty: 1),
      ];
      final assignments = [
        const Assignment(
          id: 'a1',
          itemId: 'i1',
          participantId: 'alice',
          shareWeight: 2,
        ),
        const Assignment(id: 'a2', itemId: 'i1', participantId: 'bob'),
      ];

      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 0,
        service: 0,
        currencyCode: 'USD',
      );

      expect(owed['alice'], closeTo(60.00, 0.001));
      expect(owed['bob'], closeTo(30.00, 0.001));
    });

    test('proportional tax — heavier orderer pays more tax', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Wine', price: 80, qty: 1),
        const Item(id: 'i2', billId: 'b', name: 'Water', price: 20, qty: 1),
      ];
      final assignments = [
        const Assignment(id: 'a1', itemId: 'i1', participantId: 'alice'),
        const Assignment(id: 'a2', itemId: 'i2', participantId: 'bob'),
      ];

      // 10% tax + 5% service on a 100 subtotal = 15 extras.
      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 10,
        service: 5,
        currencyCode: 'USD',
      );

      // Alice: 80 + 80% of 15 = 92.00 ; Bob: 20 + 20% of 15 = 23.00
      expect(owed['alice'], closeTo(92.00, 0.001));
      expect(owed['bob'], closeTo(23.00, 0.001));
      // Reconciles exactly to the total.
      expect(
        owed.values.fold<double>(0, (a, b) => a + b),
        closeTo(115.00, 0.001),
      );
    });

    test('cent-residual reconciliation — 100 split 3 ways with tax', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Combo', price: 100, qty: 1),
      ];
      final assignments = [
        const Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
        const Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
        const Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
      ];

      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 10,
        service: 0,
        currencyCode: 'USD',
      );

      // Sum must equal 110.00 exactly even though 110/3 = 36.6666… cannot be
      // represented in cents.
      final total = owed.values.fold<double>(0, (a, b) => a + b);
      expect(total, closeTo(110.00, 0.0001));
      // Each share is within one cent of 36.67.
      for (final v in owed.values) {
        expect(v, anyOf(36.66, 36.67, 36.68));
      }
    });

    test('empty assignments returns empty map', () {
      final owed = calc.distributeProportionally(
        items: const [],
        assignments: const [],
        tax: 0,
        service: 0,
        currencyCode: 'USD',
      );
      expect(owed, isEmpty);
    });
  });

  group('BillCalculator.distributeProportionally (IDR, zero-decimal)', () {
    test('3-way split of Rp 100.000 with tax yields whole rupiah', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Paket', price: 100000, qty: 1),
      ];
      final assignments = [
        const Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
        const Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
        const Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
      ];

      // 10.000 tax on a 100.000 subtotal = 110.000 grand total.
      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 10000,
        service: 0,
        currencyCode: 'IDR',
      );

      // Every owed amount must be a whole rupiah — no fractional sub-unit.
      for (final v in owed.values) {
        expect(v, equals(v.roundToDouble()), reason: 'IDR must be integer');
      }
      // Sum reconciles exactly to 110.000.
      final total = owed.values.fold<double>(0, (a, b) => a + b);
      expect(total, equals(110000.0));
      // 110.000 / 3 = 36.666,67 → 36.667 / 36.667 / 36.666 (drift absorbed).
      for (final v in owed.values) {
        expect(v, anyOf(36666.0, 36667.0));
      }
    });

    test(
      'zero total weight — item cost falls back to equal split, not dropped',
      () {
        final items = [
          const Item(
            id: 'i1',
            billId: 'b',
            name: 'Combo',
            price: 30000,
            qty: 1,
          ),
        ];
        // Both assignees have shareWeight 0 → total weight 0 (degenerate).
        final assignments = [
          const Assignment(
            id: 'a1',
            itemId: 'i1',
            participantId: 'a',
            shareWeight: 0,
          ),
          const Assignment(
            id: 'a2',
            itemId: 'i1',
            participantId: 'b',
            shareWeight: 0,
          ),
        ];

        final owed = calc.distributeProportionally(
          items: items,
          assignments: assignments,
          tax: 0,
          service: 0,
          currencyCode: 'IDR',
        );

        // Cost must NOT vanish: 30.000 split equally = 15.000 each, sum intact.
        expect(owed.values.fold<double>(0, (a, b) => a + b), equals(30000.0));
        expect(owed['a'], equals(15000.0));
        expect(owed['b'], equals(15000.0));
      },
    );

    test(
      'non-positive grand subtotal returns empty map (no sign inversion)',
      () {
        final items = [
          const Item(
            id: 'i1',
            billId: 'b',
            name: 'Refund',
            price: -5000,
            qty: 1,
          ),
        ];
        final assignments = [
          const Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
        ];

        final owed = calc.distributeProportionally(
          items: items,
          assignments: assignments,
          tax: 1000,
          service: 0,
          currencyCode: 'IDR',
        );

        expect(owed, isEmpty);
      },
    );

    test('default currency is IDR (zero-decimal)', () {
      final items = [
        const Item(id: 'i1', billId: 'b', name: 'Kopi', price: 25000, qty: 1),
      ];
      final assignments = [
        const Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
        const Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
        const Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
      ];

      // No currencyCode passed → defaults to IDR.
      final owed = calc.distributeProportionally(
        items: items,
        assignments: assignments,
        tax: 0,
        service: 0,
      );

      for (final v in owed.values) {
        expect(v, equals(v.roundToDouble()), reason: 'IDR must be integer');
      }
      expect(owed.values.fold<double>(0, (a, b) => a + b), equals(25000.0));
    });
  });

  group('BillCalculator.calculateBreakdown', () {
    Participant participant(String id) =>
        Participant(id: id, billId: 'b', name: id);

    test('allocates extras proportionally to each participant', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Wine', price: 80, qty: 1),
          Item(id: 'i2', billId: 'b', name: 'Water', price: 20, qty: 1),
        ],
        assignments: const [
          Assignment(id: 'a1', itemId: 'i1', participantId: 'alice'),
          Assignment(id: 'a2', itemId: 'i2', participantId: 'bob'),
        ],
        participants: [participant('alice'), participant('bob')],
        tax: 10,
        service: 5,
        totalAmount: 115,
        currencyCode: 'USD',
      );

      expect(breakdown, hasLength(2));
      expect(breakdown[0].subtotal, 80);
      expect(breakdown[0].tax, 8);
      expect(breakdown[0].service, 4);
      expect(breakdown[0].total, 92);
      expect(breakdown[1].subtotal, 20);
      expect(breakdown[1].tax, 2);
      expect(breakdown[1].service, 1);
      expect(breakdown[1].total, 23);
    });

    test('honors shareWeight 2:1 for a shared item', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Steak', price: 90, qty: 1),
        ],
        assignments: const [
          Assignment(
            id: 'a1',
            itemId: 'i1',
            participantId: 'alice',
            shareWeight: 2,
          ),
          Assignment(id: 'a2', itemId: 'i1', participantId: 'bob'),
        ],
        participants: [participant('alice'), participant('bob')],
        tax: 0,
        service: 0,
        totalAmount: 90,
        currencyCode: 'USD',
      );

      expect(breakdown[0].subtotal, 60);
      expect(breakdown[1].subtotal, 30);
    });

    test('splits zero weights equally instead of dropping the item', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Combo', price: 30000, qty: 1),
        ],
        assignments: const [
          Assignment(
            id: 'a1',
            itemId: 'i1',
            participantId: 'a',
            shareWeight: 0,
          ),
          Assignment(
            id: 'a2',
            itemId: 'i1',
            participantId: 'b',
            shareWeight: 0,
          ),
        ],
        participants: [participant('a'), participant('b')],
        tax: 0,
        service: 0,
        totalAmount: 30000,
        currencyCode: 'IDR',
      );

      expect(breakdown[0].total, 15000);
      expect(breakdown[1].total, 15000);
    });

    test('absorbs rounding drift on the last positive participant', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Combo', price: 100, qty: 1),
        ],
        assignments: const [
          Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
          Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
          Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
        ],
        participants: [
          participant('a'),
          participant('b'),
          participant('c'),
        ],
        tax: 10,
        service: 0,
        totalAmount: 110,
        currencyCode: 'USD',
      );

      final summed = breakdown.fold<double>(0, (s, b) => s + b.total);
      expect(summed, closeTo(110, 0.0001));
      for (final b in breakdown) {
        expect(b.total, anyOf(36.66, 36.67, 36.68));
      }
    });

    test('keeps totals short of the bill when an item is unassigned', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'A', price: 100, qty: 1),
          Item(id: 'i2', billId: 'b', name: 'B', price: 25, qty: 1),
        ],
        assignments: const [
          Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
        ],
        participants: [participant('p1')],
        tax: 0,
        service: 0,
        totalAmount: 125,
        currencyCode: 'IDR',
      );

      expect(breakdown.single.subtotal, 100);
      expect(breakdown.single.total, 100);
    });

    test('IDR rounds every field to whole rupiah', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Paket', price: 100000, qty: 1),
        ],
        assignments: const [
          Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
          Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
          Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
        ],
        participants: [
          participant('a'),
          participant('b'),
          participant('c'),
        ],
        tax: 10000,
        service: 0,
        totalAmount: 110000,
        currencyCode: 'IDR',
      );

      for (final b in breakdown) {
        expect(b.subtotal, equals(b.subtotal.roundToDouble()));
        expect(b.tax, equals(b.tax.roundToDouble()));
        expect(b.total, equals(b.total.roundToDouble()));
      }
      expect(
        breakdown.fold<double>(0, (s, b) => s + b.total),
        equals(110000),
      );
    });

    test('USD 3-way split of 10.00 rounds cleanly without floating-point noise', () {
      final breakdown = calc.calculateBreakdown(
        items: const [
          Item(id: 'i1', billId: 'b', name: 'Snack', price: 10, qty: 1),
        ],
        assignments: const [
          Assignment(id: 'a1', itemId: 'i1', participantId: 'a'),
          Assignment(id: 'a2', itemId: 'i1', participantId: 'b'),
          Assignment(id: 'a3', itemId: 'i1', participantId: 'c'),
        ],
        participants: [
          participant('a'),
          participant('b'),
          participant('c'),
        ],
        tax: 0,
        service: 0,
        totalAmount: 10,
        currencyCode: 'USD',
      );

      // Without Money.roundToCurrency on drift + adjustment, 3.33 + (10 - 9.99)
      // produces 3.3399999999999999 in IEEE-754.
      expect(breakdown[0].total, equals(3.33));
      expect(breakdown[1].total, equals(3.33));
      expect(breakdown[2].total, equals(3.34));
    });
  });
}
