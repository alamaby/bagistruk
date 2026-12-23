import 'dart:async';

import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../bill_review_notifier_save_test.mocks.dart';

void main() {
  const billId = 'bill-1';
  final bill = Bill(
    id: billId,
    title: 'Makan Siang',
    totalAmount: 100000,
    createdAt: DateTime.utc(2026, 9, 1),
  );
  const item1 = Item(
    id: 'item-1',
    billId: billId,
    name: 'Nasi Goreng',
    price: 50000,
    qty: 1,
  );
  const participant1 = Participant(
    id: 'p1',
    billId: billId,
    name: 'Andi',
  );
  const participant2 = Participant(
    id: 'p2',
    billId: billId,
    name: 'Siti',
  );

  setUpAll(() {
    provideDummy<Result<Bill>>(Result.success(bill));
    provideDummy<Result<List<Item>>>(const Result.success([]));
    provideDummy<Result<List<Participant>>>(const Result.success([]));
    provideDummy<Result<List<Assignment>>>(const Result.success([]));
    provideDummy<Result<Participant>>(const Result.success(participant1));
    provideDummy<Result<void>>(const Result.success(null));
  });

  MockIBillRepository createMockRepo({
    List<Participant> participants = const [participant1],
    List<Assignment> assignments = const [],
  }) {
    final mockRepo = MockIBillRepository();
    when(mockRepo.getBill(any)).thenAnswer((_) async => Result.success(bill));
    when(
      mockRepo.listItems(any),
    ).thenAnswer((_) async => const Result.success([item1]));
    when(
      mockRepo.listParticipants(any),
    ).thenAnswer((_) async => Result.success(participants));
    when(
      mockRepo.listAssignments(any),
    ).thenAnswer((_) async => Result.success(assignments));
    when(mockRepo.replaceAssignments(any, any)).thenAnswer(
      (inv) async =>
          Result.success(inv.positionalArguments[1] as List<Assignment>),
    );
    return mockRepo;
  }

  group('SplitNotifier async safety', () {
    test(
      'build() issues all 4 bill-graph queries concurrently before getBill completes',
      () async {
        final mockRepo = MockIBillRepository();
        final billGate = Completer<Result<Bill>>();
        var itemsCalled = false;
        var participantsCalled = false;
        var assignmentsCalled = false;

        when(mockRepo.getBill(any)).thenAnswer((_) => billGate.future);
        when(mockRepo.listItems(any)).thenAnswer((_) async {
          itemsCalled = true;
          return const Result.success([item1]);
        });
        when(mockRepo.listParticipants(any)).thenAnswer((_) async {
          participantsCalled = true;
          return const Result.success([participant1]);
        });
        when(mockRepo.listAssignments(any)).thenAnswer((_) async {
          assignmentsCalled = true;
          return const Result.success([]);
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(splitFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await Future<void>.delayed(Duration.zero);
        expect(itemsCalled, isTrue);
        expect(participantsCalled, isTrue);
        expect(assignmentsCalled, isTrue);

        billGate.complete(Result.success(bill));
        final loaded = await container.read(splitFamily(billId).future);
        expect(loaded.bill.id, billId);
        expect(loaded.participants, hasLength(1));
      },
    );

    test(
      'concurrent addParticipant and toggleAssignment preserves the assignment',
      () async {
        final mockRepo = createMockRepo();
        final upsertGate = Completer<Result<Participant>>();
        Participant? captured;
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          captured = inv.positionalArguments.single as Participant;
          return upsertGate.future;
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(splitFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(splitFamily(billId).future);
        final notifier = container.read(splitFamily(billId).notifier);
        notifier.selectParticipant(participant1.id);

        final addFuture = notifier.addParticipant('Budi');
        // Concurrent assignment toggle while addParticipant is awaiting RPC.
        final toggleErr = await notifier.toggleAssignment(item1.id);
        expect(toggleErr, isNull);
        expect(
          container.read(splitFamily(billId)).value?.assignments,
          hasLength(1),
        );

        upsertGate.complete(Result.success(captured!));
        final addErr = await addFuture;
        expect(addErr, isNull);

        final state = container.read(splitFamily(billId)).value!;
        expect(state.participants.map((p) => p.name), ['Andi', 'Budi']);
        expect(state.selectedParticipantId, captured!.id);
        expect(state.assignments, hasLength(1));
        expect(state.assignments.single.itemId, item1.id);
        expect(state.assignments.single.participantId, participant1.id);
      },
    );

    test(
      'overlapping addParticipant calls preserve both participants',
      () async {
        final mockRepo = createMockRepo();
        final gates = <String, Completer<Result<Participant>>>{};
        final captured = <String, Participant>{};
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          final p = inv.positionalArguments.single as Participant;
          captured[p.name] = p;
          final c = Completer<Result<Participant>>();
          gates[p.name] = c;
          return c.future;
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(splitFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(splitFamily(billId).future);
        final notifier = container.read(splitFamily(billId).notifier);

        final firstAdd = notifier.addParticipant('Budi');
        final secondAdd = notifier.addParticipant('Citra');

        // Resolve second before first to simulate out-of-order network replies.
        gates['Citra']!.complete(Result.success(captured['Citra']!));
        expect(await secondAdd, isNull);
        gates['Budi']!.complete(Result.success(captured['Budi']!));
        expect(await firstAdd, isNull);

        final state = container.read(splitFamily(billId)).value!;
        expect(
          state.participants.map((p) => p.name).toSet(),
          {'Andi', 'Budi', 'Citra'},
        );
      },
    );

    test(
      'concurrent removeParticipant and toggleAssignment preserves live assignment',
      () async {
        final mockRepo = createMockRepo(
          participants: const [participant1, participant2],
        );
        final deleteGate = Completer<Result<void>>();
        when(
          mockRepo.deleteParticipant(participant2.id),
        ).thenAnswer((_) => deleteGate.future);

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(splitFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(splitFamily(billId).future);
        final notifier = container.read(splitFamily(billId).notifier);
        notifier.selectParticipant(participant1.id);

        final removeFuture = notifier.removeParticipant(participant2.id);
        final toggleErr = await notifier.toggleAssignment(item1.id);
        expect(toggleErr, isNull);

        deleteGate.complete(const Result.success(null));
        expect(await removeFuture, isNull);

        final state = container.read(splitFamily(billId)).value!;
        expect(state.participants.map((p) => p.id), [participant1.id]);
        expect(state.selectedParticipantId, participant1.id);
        expect(state.assignments, hasLength(1));
        expect(state.assignments.single.participantId, participant1.id);
      },
    );

    test(
      'disposing container mid-addParticipant completes cleanly with no exception',
      () async {
        final mockRepo = createMockRepo();
        final upsertGate = Completer<Result<Participant>>();
        Participant? captured;
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          captured = inv.positionalArguments.single as Participant;
          return upsertGate.future;
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        final sub = container.listen(splitFamily(billId), (_, _) {});

        await container.read(splitFamily(billId).future);
        final notifier = container.read(splitFamily(billId).notifier);

        final addFuture = notifier.addParticipant('Budi');
        sub.close();
        container.dispose();

        upsertGate.complete(Result.success(captured!));
        expect(await addFuture, isNull);
      },
    );

    test(
      'disposing container mid-removeParticipant completes cleanly with no exception',
      () async {
        final mockRepo = createMockRepo(
          participants: const [participant1, participant2],
        );
        final deleteGate = Completer<Result<void>>();
        when(
          mockRepo.deleteParticipant(participant2.id),
        ).thenAnswer((_) => deleteGate.future);

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        final sub = container.listen(splitFamily(billId), (_, _) {});

        await container.read(splitFamily(billId).future);
        final notifier = container.read(splitFamily(billId).notifier);

        final removeFuture = notifier.removeParticipant(participant2.id);
        sub.close();
        container.dispose();

        deleteGate.complete(const Result.success(null));
        expect(await removeFuture, isNull);
      },
    );
  });
}
