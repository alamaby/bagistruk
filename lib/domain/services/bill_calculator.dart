import '../entities/assignment.dart';
import '../entities/item.dart';
import '../entities/participant.dart';
import 'money.dart';

/// One participant's slice of a bill: item subtotal, proportional tax and
/// service, and the rounded total.
///
/// Plain domain type (not Freezed) so the calculator stays dependency-free;
/// the presentation layer maps it to its own `ParticipantTotal`.
class ParticipantBreakdown {
  const ParticipantBreakdown({
    required this.participantId,
    required this.subtotal,
    required this.tax,
    required this.service,
    required this.total,
  });

  final String participantId;
  final double subtotal;
  final double tax;
  final double service;
  final double total;

  ParticipantBreakdown copyWith({double? total}) => ParticipantBreakdown(
    participantId: participantId,
    subtotal: subtotal,
    tax: tax,
    service: service,
    total: total ?? this.total,
  );
}

/// Pure domain service. No Flutter, no Supabase, no Riverpod imports — so it
/// stays trivially unit-testable and can be reused on a server (e.g. inside an
/// Edge Function audit) without modification.
///
/// Two entry points, both intentionally in this class so split math lives in
/// exactly one place:
/// - [calculateBreakdown] is the presentation contract (Split + Bill Detail):
///   tax/service are allocated over *all* items, drift is absorbed by the last
///   positive participant, and `shareWeight` is honored.
/// - [distributeProportionally] is the receipt-reconciliation variant: extras
///   are allocated over assigned items only and the residual goes to the
///   largest payer. Kept for callers that need the strict receipt invariant.
class BillCalculator {
  const BillCalculator();

  /// Per-participant breakdown for the split and bill-detail screens.
  ///
  /// Tax/service are allocated by each participant's share of the *grand*
  /// subtotal ([totalSubtotal]) rather than equally, matching the receipt. The
  /// [totalAmount] is the bill's stored total; when every item is assigned,
  /// rounding drift is pushed onto the last positive participant so the
  /// displayed totals sum exactly to the bill total.
  ///
  /// Item subtotals honor [Assignment.shareWeight] (2:1 → 66.7/33.3). When an
  /// item's total weight is zero or negative, its cost falls back to an equal
  /// split among its assignees rather than vanishing.
  List<ParticipantBreakdown> calculateBreakdown({
    required List<Item> items,
    required List<Assignment> assignments,
    required List<Participant> participants,
    required double tax,
    required double service,
    required double totalAmount,
    String currencyCode = 'IDR',
  }) {
    final itemsById = {for (final i in items) i.id: i};

    // itemId -> participantId -> accumulated weight. Accumulating per
    // participant keeps a duplicate assignment row from double-counting the
    // same diner while still letting distinct diners split unevenly.
    final weightsByItem = <String, Map<String, double>>{};
    for (final a in assignments) {
      if (!itemsById.containsKey(a.itemId)) continue;
      final byParticipant = weightsByItem.putIfAbsent(a.itemId, () => {});
      byParticipant.update(
        a.participantId,
        (w) => w + a.shareWeight,
        ifAbsent: () => a.shareWeight,
      );
    }

    final totalSubtotal = items.fold<double>(0, (s, i) => s + i.subtotal);
    final unassignedSubtotal = items
        .where((i) => !weightsByItem.containsKey(i.id))
        .fold<double>(0, (s, i) => s + i.subtotal);

    final result = <ParticipantBreakdown>[];
    for (final p in participants) {
      var pSub = 0.0;
      for (final it in items) {
        final weights = weightsByItem[it.id];
        if (weights == null) continue;
        final weight = weights[p.id];
        if (weight == null) continue;
        final totalWeight = weights.values.fold<double>(0, (s, w) => s + w);
        final itemShare = totalWeight > 0
            ? weight / totalWeight
            : 1 / weights.length;
        pSub += it.subtotal * itemShare;
      }

      final share = totalSubtotal == 0 ? 0.0 : pSub / totalSubtotal;
      final rawTax = tax * share;
      final rawService = service * share;
      result.add(
        ParticipantBreakdown(
          participantId: p.id,
          subtotal: Money.roundToCurrency(pSub, currencyCode),
          tax: Money.roundToCurrency(rawTax, currencyCode),
          service: Money.roundToCurrency(rawService, currencyCode),
          total: Money.roundToCurrency(
            pSub + rawTax + rawService,
            currencyCode,
          ),
        ),
      );
    }

    // Only reconcile when every item is assigned; otherwise the leftover
    // unassigned subtotal intentionally keeps the totals short of the bill.
    if (result.isNotEmpty && unassignedSubtotal <= 0.0001) {
      final summed = result.fold<double>(0, (s, r) => s + r.total);
      // Round both drift and the adjusted total to currency minor units so
      // 2-decimal currencies (e.g. USD 10.00 / 3) do not leak IEEE-754 noise.
      final drift = Money.roundToCurrency(
        Money.roundToCurrency(totalAmount, currencyCode) - summed,
        currencyCode,
      );
      if (drift != 0) {
        for (var i = result.length - 1; i >= 0; i--) {
          if (result[i].total > 0) {
            result[i] = result[i].copyWith(
              total: Money.roundToCurrency(
                result[i].total + drift,
                currencyCode,
              ),
            );
            break;
          }
        }
      }
    }

    return result;
  }

  /// Returns `participantId -> amountOwed`, rounded to [currencyCode]'s
  /// smallest payable unit (whole rupiah for IDR, cents for USD).
  ///
  /// Algorithm — proportional distribution of tax+service:
  ///   1. Split each item's [Item.subtotal] across its [Assignment]s by weight.
  ///   2. Sum into a per-participant subtotal.
  ///   3. Allocate (tax+service) by each participant's share of the grand
  ///      subtotal, NOT equally. Why: if Alice spent \$50 and Bob spent \$10,
  ///      splitting a \$6 service charge 50/50 would make Bob pay 30% service
  ///      on his order while Alice pays 6%. Proportional keeps the percentage
  ///      uniform across diners.
  ///   4. Round to the currency's minor unit and reconcile any residual to the
  ///      largest payer so Σ(owed) == subtotal + tax + service exactly.
  Map<String, double> distributeProportionally({
    required List<Item> items,
    required List<Assignment> assignments,
    required double tax,
    required double service,
    String currencyCode = 'IDR',
  }) {
    if (assignments.isEmpty) return const {};

    final itemsById = {for (final i in items) i.id: i};
    final weightByItem = <String, double>{};
    final assigneeCountByItem = <String, int>{};
    for (final a in assignments) {
      weightByItem.update(
        a.itemId,
        (w) => w + a.shareWeight,
        ifAbsent: () => a.shareWeight,
      );
      assigneeCountByItem.update(a.itemId, (c) => c + 1, ifAbsent: () => 1);
    }

    final subtotalByParticipant = <String, double>{};
    for (final a in assignments) {
      final item = itemsById[a.itemId];
      if (item == null) continue;
      final totalWeight = weightByItem[a.itemId]!;
      final double share;
      if (totalWeight <= 0) {
        // Degenerate weights (all zero, or negatives that cancel out): weight
        // ratios are undefined. Fall back to an equal split among the item's
        // assignees so the item's cost is never silently dropped from the bill.
        share = item.subtotal / assigneeCountByItem[a.itemId]!;
      } else {
        share = item.subtotal * (a.shareWeight / totalWeight);
      }
      subtotalByParticipant.update(
        a.participantId,
        (v) => v + share,
        ifAbsent: () => share,
      );
    }

    final grandSubtotal = subtotalByParticipant.values.fold<double>(
      0,
      (a, b) => a + b,
    );
    // Bail on a non-positive grand subtotal: a negative total (from negative
    // prices/weights) would invert the sign of every participant's extras
    // allocation via `sub / grandSubtotal`, distributing charges backwards.
    if (grandSubtotal <= 0) return const {};

    final extras = tax + service;
    final owed = <String, double>{};
    subtotalByParticipant.forEach((pid, sub) {
      final raw = sub + (sub / grandSubtotal) * extras;
      owed[pid] = Money.roundToCurrency(raw, currencyCode);
    });

    _reconcileResidual(
      owed,
      Money.roundToCurrency(grandSubtotal + extras, currencyCode),
      currencyCode,
    );
    return owed;
  }

  /// Push the rounding residual onto the largest payer. Keeps the receipt
  /// math reconciled to the currency's minor unit without distorting smaller
  /// balances.
  static void _reconcileResidual(
    Map<String, double> owed,
    double expected,
    String currencyCode,
  ) {
    final actual = owed.values.fold<double>(0, (a, b) => a + b);
    final residual = Money.roundToCurrency(expected - actual, currencyCode);
    if (residual == 0 || owed.isEmpty) return;
    final topPayer = owed.entries
        .reduce((a, b) => a.value >= b.value ? a : b)
        .key;
    owed[topPayer] = Money.roundToCurrency(
      owed[topPayer]! + residual,
      currencyCode,
    );
  }
}
