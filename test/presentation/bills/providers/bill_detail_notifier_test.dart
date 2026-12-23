import 'dart:async';

import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/data/providers.dart';
import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/presentation/bills/providers/bill_detail_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../bill_review_notifier_save_test.mocks.dart';

void main() {
  const billId = 'bill-1';
  final initialBill = Bill(
    id: billId,
    title: 'Lama',
    totalAmount: 100000,
    isSettled: false,
    createdAt: DateTime.utc(2026, 9, 1),
  );
  const p1 = Participant(
    id: 'p1',
    billId: billId,
    name: 'Andi',
    isPaid: false,
  );
  const p2 = Participant(
    id: 'p2',
    billId: billId,
    name: 'Budi',
    isPaid: false,
  );

  setUpAll(() {
    provideDummy<Result<Bill>>(Result.success(initialBill));
    provideDummy<Result<List<Item>>>(const Result.success([]));
    provideDummy<Result<List<Participant>>>(const Result.success([]));
    provideDummy<Result<List<Assignment>>>(const Result.success([]));
    provideDummy<Result<Participant>>(const Result.success(p1));
  });

  MockIBillRepository createMockRepo({
    Bill? bill,
    List<Participant> participants = const [p1, p2],
  }) {
    final mockRepo = MockIBillRepository();
    when(
      mockRepo.getBill(any),
    ).thenAnswer((_) async => Result.success(bill ?? initialBill));
    when(
      mockRepo.listItems(any),
    ).thenAnswer((_) async => const Result.success([]));
    when(
      mockRepo.listParticipants(any),
    ).thenAnswer((_) async => Result.success(participants));
    when(
      mockRepo.listAssignments(any),
    ).thenAnswer((_) async => const Result.success([]));
    return mockRepo;
  }

  group('BillDetailNotifier async safety', () {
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
          return const Result.success([]);
        });
        when(mockRepo.listParticipants(any)).thenAnswer((_) async {
          participantsCalled = true;
          return const Result.success([p1, p2]);
        });
        when(mockRepo.listAssignments(any)).thenAnswer((_) async {
          assignmentsCalled = true;
          return const Result.success([]);
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(billDetailFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await Future<void>.delayed(Duration.zero);
        expect(itemsCalled, isTrue);
        expect(participantsCalled, isTrue);
        expect(assignmentsCalled, isTrue);

        billGate.complete(Result.success(initialBill));
        final loaded = await container.read(billDetailFamily(billId).future);
        expect(loaded.bill.id, billId);
        expect(loaded.participants, hasLength(2));
      },
    );

    test(
      'rapid concurrent toggleParticipantPaymentStatus on P1 & P2 marks both paid and settles bill',
      () async {
        final mockRepo = createMockRepo();
        final gates = <String, Completer<Result<Participant>>>{};
        final captured = <String, Participant>{};
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          final updated = inv.positionalArguments.single as Participant;
          captured[updated.id] = updated;
          final gate = Completer<Result<Participant>>();
          gates[updated.id] = gate;
          return gate.future;
        });
        when(mockRepo.updateBill(any)).thenAnswer(
          (inv) async =>
              Result.success(inv.positionalArguments.single as Bill),
        );

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(billDetailFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(billDetailFamily(billId).future);
        final notifier = container.read(billDetailFamily(billId).notifier);

        final f1 = notifier.toggleParticipantPaymentStatus(p1.id);
        final f2 = notifier.toggleParticipantPaymentStatus(p2.id);

        gates[p1.id]!.complete(Result.success(captured[p1.id]!));
        gates[p2.id]!.complete(Result.success(captured[p2.id]!));

        final results = await Future.wait([f1, f2]);
        expect(results, [isNull, isNull]);

        final state = container.read(billDetailFamily(billId)).value!;
        expect(state.participants.every((p) => p.isPaid), isTrue);
        expect(state.bill.isSettled, isTrue);
      },
    );

    test(
      'toggleParticipantPaymentStatus failure for P1 does not roll back concurrent toggle on P2',
      () async {
        final mockRepo = createMockRepo();
        final gates = <String, Completer<Result<Participant>>>{};
        final captured = <String, Participant>{};
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          final updated = inv.positionalArguments.single as Participant;
          captured[updated.id] = updated;
          final gate = Completer<Result<Participant>>();
          gates[updated.id] = gate;
          return gate.future;
        });
        when(mockRepo.updateBill(any)).thenAnswer(
          (inv) async =>
              Result.success(inv.positionalArguments.single as Bill),
        );

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(billDetailFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(billDetailFamily(billId).future);
        final notifier = container.read(billDetailFamily(billId).notifier);

        final f1 = notifier.toggleParticipantPaymentStatus(p1.id);
        final f2 = notifier.toggleParticipantPaymentStatus(p2.id);

        gates[p1.id]!.complete(
          const Result.failure(Failure.server(code: 500, message: 'p1 failed')),
        );
        gates[p2.id]!.complete(Result.success(captured[p2.id]!));

        final err1 = await f1;
        final err2 = await f2;
        expect(err1?.kind, BillDetailActionErrorKind.saveStatusFailed);
        expect(err2, isNull);

        final state = container.read(billDetailFamily(billId)).value!;
        final p1State = state.participants.singleWhere((p) => p.id == p1.id);
        final p2State = state.participants.singleWhere((p) => p.id == p2.id);
        expect(p1State.isPaid, isFalse);
        expect(p2State.isPaid, isTrue);
        expect(state.bill.isSettled, isFalse);
      },
    );

    test(
      'renameBill failure rolls back title without losing a concurrent payment toggle',
      () async {
        final mockRepo = createMockRepo();
        final renameGate = Completer<Result<Bill>>();
        when(mockRepo.updateBill(any)).thenAnswer((_) => renameGate.future);
        when(mockRepo.upsertParticipant(any)).thenAnswer(
          (inv) async =>
              Result.success(inv.positionalArguments.single as Participant),
        );

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        addTearDown(container.dispose);
        final sub = container.listen(billDetailFamily(billId), (_, _) {});
        addTearDown(sub.close);

        await container.read(billDetailFamily(billId).future);
        final notifier = container.read(billDetailFamily(billId).notifier);

        final renameFuture = notifier.renameBill('Baru');
        // Concurrent payment toggle completes while renameBill is still awaiting.
        final toggleErr = await notifier.toggleParticipantPaymentStatus(p1.id);
        expect(toggleErr, isNull);

        renameGate.complete(
          const Result.failure(
            Failure.server(code: 500, message: 'rename failed'),
          ),
        );
        final renameErr = await renameFuture;
        expect(renameErr?.kind, BillDetailActionErrorKind.saveStatusFailed);

        final state = container.read(billDetailFamily(billId)).value!;
        expect(state.bill.title, 'Lama');
        expect(
          state.participants.singleWhere((p) => p.id == p1.id).isPaid,
          isTrue,
        );
      },
    );

    test(
      'disposing container mid-renameBill completes cleanly with no exception',
      () async {
        final mockRepo = createMockRepo();
        final renameGate = Completer<Result<Bill>>();
        when(mockRepo.updateBill(any)).thenAnswer((_) => renameGate.future);

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        final sub = container.listen(billDetailFamily(billId), (_, _) {});

        await container.read(billDetailFamily(billId).future);
        final notifier = container.read(billDetailFamily(billId).notifier);

        final renameFuture = notifier.renameBill('Baru');
        sub.close();
        container.dispose();

        renameGate.complete(Result.success(initialBill.copyWith(title: 'Baru')));
        expect(await renameFuture, isNull);
      },
    );

    test(
      'disposing container mid-toggleParticipantPaymentStatus completes cleanly with no exception',
      () async {
        final mockRepo = createMockRepo(participants: const [p1]);
        final upsertGate = Completer<Result<Participant>>();
        Participant? captured;
        when(mockRepo.upsertParticipant(any)).thenAnswer((inv) {
          captured = inv.positionalArguments.single as Participant;
          return upsertGate.future;
        });

        final container = ProviderContainer(
          overrides: [billRepositoryProvider.overrideWithValue(mockRepo)],
        );
        final sub = container.listen(billDetailFamily(billId), (_, _) {});

        await container.read(billDetailFamily(billId).future);
        final notifier = container.read(billDetailFamily(billId).notifier);

        final toggleFuture = notifier.toggleParticipantPaymentStatus(p1.id);
        sub.close();
        container.dispose();

        upsertGate.complete(Result.success(captured!));
        expect(await toggleFuture, isNull);
      },
    );
  });
}
