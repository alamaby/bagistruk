import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/presentation/bills/providers/bill_detail_notifier.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Bill bill({
    double totalAmount = 0,
    double tax = 0,
    double service = 0,
    String currencyCode = 'IDR',
  }) => Bill(
    id: 'b',
    title: 'Parity',
    totalAmount: totalAmount,
    currencyCode: currencyCode,
    tax: tax,
    service: service,
    createdAt: DateTime(2026),
  );

  Participant participant(String id) =>
      Participant(id: id, billId: 'b', name: id);

  test('split screen and detail screen produce identical totals', () {
    final b = bill(totalAmount: 160000, tax: 10000);
    const items = [
      Item(id: 'i1', billId: 'b', name: 'Nasi', price: 50000, qty: 1),
      Item(id: 'i2', billId: 'b', name: 'Ayam', price: 80000, qty: 1),
      Item(id: 'i3', billId: 'b', name: 'Teh', price: 20000, qty: 1),
    ];
    // Mixed sharing, including a 2:1 weight, so parity is not trivially
    // satisfied by equal-split math.
    const assignments = [
      Assignment(
        id: 'a1',
        itemId: 'i1',
        participantId: 'p1',
        shareWeight: 2,
      ),
      Assignment(id: 'a2', itemId: 'i1', participantId: 'p2'),
      Assignment(id: 'a3', itemId: 'i2', participantId: 'p1'),
      Assignment(id: 'a4', itemId: 'i3', participantId: 'p3'),
    ];
    final participants = [
      participant('p1'),
      participant('p2'),
      participant('p3'),
    ];

    final splitTotals = SplitState(
      bill: b,
      items: items,
      participants: participants,
      assignments: assignments,
    ).calculateTotals();
    final detailTotals = BillDetailState(
      bill: b,
      items: items,
      participants: participants,
      assignments: assignments,
    ).calculateTotals();

    expect(splitTotals.length, detailTotals.length);
    for (var i = 0; i < splitTotals.length; i++) {
      expect(splitTotals[i].participantId, detailTotals[i].participantId);
      expect(splitTotals[i].subtotal, detailTotals[i].subtotal);
      expect(splitTotals[i].tax, detailTotals[i].tax);
      expect(splitTotals[i].service, detailTotals[i].service);
      expect(splitTotals[i].total, detailTotals[i].total);
    }
    // Every item is assigned, so the totals reconcile to the bill exactly.
    expect(
      splitTotals.fold<double>(0, (s, t) => s + t.total),
      b.totalAmount,
    );
  });

  test('SplitState honors a 2:1 shareWeight instead of splitting evenly', () {
    final state = SplitState(
      bill: bill(totalAmount: 100, currencyCode: 'USD'),
      items: const [
        Item(id: 'i1', billId: 'b', name: 'Steak', price: 100, qty: 1),
      ],
      participants: [participant('p1'), participant('p2')],
      assignments: const [
        Assignment(
          id: 'a1',
          itemId: 'i1',
          participantId: 'p1',
          shareWeight: 2,
        ),
        Assignment(id: 'a2', itemId: 'i1', participantId: 'p2'),
      ],
    );

    final totals = state.calculateTotals();

    expect(totals[0].subtotal, 66.67);
    expect(totals[1].subtotal, 33.33);
    expect(
      totals.fold<double>(0, (s, t) => s + t.total),
      closeTo(100, 0.0001),
    );
  });
}
