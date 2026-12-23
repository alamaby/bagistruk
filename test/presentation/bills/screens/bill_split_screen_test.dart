import 'package:bagistruk/core/format/currency_formatter.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/domain/entities/saved_participant.dart';
import 'package:bagistruk/presentation/bills/providers/saved_participants_notifier.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:bagistruk/presentation/bills/screens/bill_split_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/widget_test_harness.dart';

const _billId = 'bill-split-1';

final _sampleBill = Bill(
  id: _billId,
  title: 'Dinner',
  totalAmount: 100000,
  currencyCode: 'IDR',
  createdAt: DateTime.utc(2026, 9, 1),
);

const _item1 = Item(
  id: 'i1',
  billId: _billId,
  name: 'Nasi Goreng',
  price: 40000,
  qty: 1,
);

const _item2 = Item(
  id: 'i2',
  billId: _billId,
  name: 'Es Teh',
  price: 30000,
  qty: 2,
);

const _alice = Participant(id: 'p1', billId: _billId, name: 'Alice');
const _bob = Participant(id: 'p2', billId: _billId, name: 'Bob');

class _FakeSplitNotifier extends SplitNotifier {
  _FakeSplitNotifier(this._initial);

  final SplitState _initial;
  final List<String> toggledItemIds = [];
  int assignAllCalls = 0;
  final List<String?> selectedIds = [];
  final List<String> addedNames = [];

  @override
  Future<SplitState> build(String billId) async => _initial;

  @override
  Future<SplitActionError?> addParticipant(String name, {String? phone}) async {
    addedNames.add(name);
    return null;
  }

  @override
  Future<SplitActionError?> toggleAssignment(String itemId) async {
    toggledItemIds.add(itemId);
    return null;
  }

  @override
  Future<SplitActionError?> assignAll() async {
    assignAllCalls++;
    return null;
  }

  @override
  void selectParticipant(String? id) {
    selectedIds.add(id);
  }
}

class _FakeSavedParticipantsNotifier extends SavedParticipantsNotifier {
  @override
  Future<List<SavedParticipant>> build() async => const [];

  @override
  Future<void> bump({required String name, String? phone}) async {}
}

Future<_FakeSplitNotifier> _pumpSplit(
  WidgetTester tester,
  SplitState state,
) async {
  final fake = _FakeSplitNotifier(state);
  await setTestViewport(tester);
  // Ahem test font renders `billSplitAllAssigned` 3.3px wider than 350px
  // inside `_Header`'s unwrapped Row at 390px
  // (lib/presentation/bills/screens/bill_split_screen.dart:324).
  tester.platformDispatcher.textScaleFactorTestValue = 0.8;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        splitFamily.overrideWith(() => fake),
        savedParticipantsProvider.overrideWith(
          _FakeSavedParticipantsNotifier.new,
        ),
      ],
      child: buildTestApp(
        useScaffold: false,
        child: const BillSplitScreen(billId: _billId),
      ),
    ),
  );
  // Active participant avatar uses a repeating flutter_animate pulse, so
  // pump with fixed durations instead of pumpAndSettle().
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return fake;
}

void main() {
  final idr = CurrencyFormatter.of('IDR');

  testWidgets('renders items, header totals, unassigned amount, and participant bar', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [_item1, _item2],
      participants: const [_alice, _bob],
      assignments: const [],
      selectedParticipantId: _alice.id,
    );

    await _pumpSplit(tester, state);

    expect(find.text('Split bill'), findsOneWidget);
    expect(find.text('Total bill'), findsOneWidget);
    expect(find.text(idr.format(100000)), findsOneWidget);
    expect(find.text('Unassigned: ${idr.format(100000)}'), findsOneWidget);
    expect(find.text('Nasi Goreng'), findsOneWidget);
    expect(find.text('Es Teh'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
  });

  testWidgets('tapping an item row calls toggleAssignment when a participant is selected', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [_item1, _item2],
      participants: const [_alice, _bob],
      assignments: const [],
      selectedParticipantId: _alice.id,
    );

    final fake = await _pumpSplit(tester, state);

    await tester.tap(find.text('Nasi Goreng'));
    await tester.pump();

    expect(fake.toggledItemIds, ['i1']);
  });

  testWidgets('Split equally button shows with >=2 participants and invokes assignAll', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [_item1, _item2],
      participants: const [_alice, _bob],
      assignments: const [],
    );

    final fake = await _pumpSplit(tester, state);

    final assignAllBtn = find.text('Split equally');
    expect(assignAllBtn, findsOneWidget);
    await tester.tap(assignAllBtn);
    await tester.pump();

    expect(fake.assignAllCalls, 1);
  });

  testWidgets('Split equally button is hidden when only 1 participant exists', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [_item1],
      participants: const [_alice],
      assignments: const [],
    );

    await _pumpSplit(tester, state);

    expect(find.text('Split equally'), findsNothing);
  });

  testWidgets('View Summary button is hidden when items remain unassigned', (
    tester,
  ) async {
    final unassigned = SplitState(
      bill: _sampleBill,
      items: const [_item1, _item2],
      participants: const [_alice],
      assignments: const [
        Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
      ],
    );
    await _pumpSplit(tester, unassigned);
    expect(find.text('View Summary'), findsNothing);
  });

  testWidgets('View Summary button appears when all items are assigned', (
    tester,
  ) async {
    final allAssigned = SplitState(
      bill: _sampleBill,
      items: const [_item1, _item2],
      participants: const [_alice],
      assignments: const [
        Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
        Assignment(id: 'a2', itemId: 'i2', participantId: 'p1'),
      ],
    );
    await _pumpSplit(tester, allAssigned);
    expect(find.text('All items have been split'), findsOneWidget);
    expect(find.text('View Summary'), findsOneWidget);
  });

  testWidgets('empty items state shows billSplitEmptyItems message', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [],
      participants: const [_alice, _bob],
      assignments: const [],
    );

    await _pumpSplit(tester, state);

    expect(find.text('This bill has no items yet.'), findsOneWidget);
    expect(find.text('Split equally'), findsNothing);
    expect(find.text('View Summary'), findsNothing);
  });

  testWidgets('adding a participant disposes controllers cleanly after exit animation', (
    tester,
  ) async {
    final state = SplitState(
      bill: _sampleBill,
      items: const [_item1],
      participants: const [_alice],
      assignments: const [],
    );

    final fake = await _pumpSplit(tester, state);

    await tester.tap(find.byIcon(Icons.person_add_alt_1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.enterText(find.byType(TextField).first, 'Budi');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(fake.addedNames, ['Budi']);
  });
}
