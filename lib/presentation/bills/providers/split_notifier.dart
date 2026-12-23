import 'dart:async';

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/error/failure.dart';
import '../../../core/error/result.dart';
import '../../../core/format/phone_formatter.dart';
import '../../../data/providers.dart';
import '../../../domain/entities/assignment.dart';
import '../../../domain/entities/bill.dart';
import '../../../domain/entities/item.dart';
import '../../../domain/entities/participant.dart';
import '../../../domain/services/bill_calculator.dart';
import '../../settings/providers/profile_notifier.dart';
import 'saved_participants_notifier.dart';

part 'split_notifier.freezed.dart';
part 'split_notifier.g.dart';

/// Per-participant breakdown produced by [SplitState.calculateTotals].
@freezed
abstract class ParticipantTotal with _$ParticipantTotal {
  const factory ParticipantTotal({
    required String participantId,
    required double subtotal,
    required double tax,
    required double service,
    required double total,
  }) = _ParticipantTotal;
}

@freezed
abstract class SplitState with _$SplitState {
  const factory SplitState({
    required Bill bill,
    required List<Item> items,
    required List<Participant> participants,
    required List<Assignment> assignments,
    String? selectedParticipantId,
  }) = _SplitState;

  const SplitState._();

  double get itemsSubtotal =>
      items.fold<double>(0, (s, i) => s + i.price * i.qty);

  /// Subtotal of items that nobody is assigned to.
  double get unassignedSubtotal {
    var sum = 0.0;
    for (final it in items) {
      final hasAny = assignments.any((a) => a.itemId == it.id);
      if (!hasAny) sum += it.price * it.qty;
    }
    return sum;
  }

  /// Items a given participant is on, with the per-share subtotal weighted by
  /// [Assignment.shareWeight] (falling back to an equal split when total
  /// weight is non-positive, matching [BillCalculator.calculateBreakdown]).
  List<ParticipantItemShare> itemsForParticipant(String participantId) {
    final out = <ParticipantItemShare>[];
    for (final it in items) {
      final weights = <String, double>{};
      for (final a in assignments) {
        if (a.itemId != it.id) continue;
        weights.update(
          a.participantId,
          (w) => w + a.shareWeight,
          ifAbsent: () => a.shareWeight,
        );
      }
      final participantWeight = weights[participantId];
      if (participantWeight == null) continue;
      final totalWeight = weights.values.fold<double>(0, (s, w) => s + w);
      // Match BillCalculator.calculateBreakdown: honor shareWeight when
      // positive and fall back to equal shares for degenerate weights so an
      // item's cost never disappears from the breakdown.
      final ratio = totalWeight > 0
          ? participantWeight / totalWeight
          : 1 / weights.length;
      final share = (it.price * it.qty) * ratio;
      out.add(
        ParticipantItemShare(
          item: it,
          sharedWith: weights.length,
          share: share,
        ),
      );
    }
    return out;
  }

  /// Proportional share: tax & service split based on each participant's
  /// share of the items' subtotal, honoring [Assignment.shareWeight].
  ///
  /// Delegates to [BillCalculator.calculateBreakdown] — the single source of
  /// split math shared with the bill-detail screen. Rounding drift is absorbed
  /// by the last participant so the sum of participant totals exactly matches
  /// [Bill.totalAmount] when every item is assigned.
  List<ParticipantTotal> calculateTotals() {
    final breakdown = const BillCalculator().calculateBreakdown(
      items: items,
      assignments: assignments,
      participants: participants,
      tax: bill.tax,
      service: bill.service,
      totalAmount: bill.totalAmount,
      currencyCode: bill.currencyCode,
    );
    return [
      for (final b in breakdown)
        ParticipantTotal(
          participantId: b.participantId,
          subtotal: b.subtotal,
          tax: b.tax,
          service: b.service,
          total: b.total,
        ),
    ];
  }
}

@freezed
abstract class ParticipantItemShare with _$ParticipantItemShare {
  const factory ParticipantItemShare({
    required Item item,
    required int sharedWith,
    required double share,
  }) = _ParticipantItemShare;
}

/// Stateful controller for the split screen. Loads the bill graph from the
/// repository and lets the UI mutate participants/assignments live.
///
/// Persistence strategy: participants are upserted on creation (so they have
/// stable IDs), assignments are persisted via [replaceAssignments] on every
/// toggle — the bill graph is small enough that one round-trip per toggle is
/// fine, and it removes the need for an explicit save button.
@riverpod
class SplitNotifier extends _$SplitNotifier {
  static const _uuid = Uuid();

  /// Serializes assignment persists. Rapid toggles enqueue behind the
  /// in-flight request instead of racing it: the queued persist always sends
  /// the *latest* optimistic state, so two quick taps can no longer compute
  /// from the same snapshot and collide on `item_assignments_pkey` (23505).
  /// The chain never throws (persist returns errors, never raises), so one
  /// failure cannot stall later toggles.
  Future<void> _assignPersistChain = Future.value();

  @override
  Future<SplitState> build(String billId) async {
    final repo = ref.watch(billRepositoryProvider);

    // Fetch the 4 independent bill-graph tables concurrently to cut
    // screen-open latency from 4 sequential RTTs to 1.
    final (billRes, itemsRes, partsRes, assignsRes) = await (
      repo.getBill(billId),
      repo.listItems(billId),
      repo.listParticipants(billId),
      repo.listAssignments(billId),
    ).wait;

    final bill = _unwrap(billRes);
    final items = _unwrap(itemsRes);
    final participants = _unwrap(partsRes);
    final assignments = _unwrap(assignsRes);

    var effectiveParticipants = participants;
    String? autoSelectedId;
    if (participants.isEmpty) {
      try {
        final profile = await ref.read(profileProvider.future);
        final trimmed = profile.displayName?.trim();
        final String? name;
        if (profile.isAnonymous) {
          // Anon tidak bisa mengubah nama; gunakan label generik terlokalisasi.
          name = profile.languagePref == 'id' ? 'Saya' : 'Me';
        } else if (trimmed != null && trimmed.isNotEmpty) {
          name = trimmed;
        } else {
          name = null;
        }
        if (name != null && name.isNotEmpty) {
          final p = Participant(id: _uuid.v4(), billId: bill.id, name: name);
          final res = await repo.upsertParticipant(p);
          if (res is Success<Participant>) {
            effectiveParticipants = [res.data];
            autoSelectedId = res.data.id;
            if (!profile.isAnonymous) {
              unawaited(
                ref
                    .read(savedParticipantsProvider.notifier)
                    .bump(name: name, phone: null),
              );
            }
          }
        }
      } catch (_) {
        // Profil belum siap / gagal load — fallback diam: user pakai dialog manual.
      }
    }

    return SplitState(
      bill: bill,
      items: items,
      participants: effectiveParticipants,
      assignments: assignments,
      selectedParticipantId: autoSelectedId,
    );
  }

  void selectParticipant(String? id) {
    final s = state.value;
    if (s == null) return;
    final next = s.selectedParticipantId == id ? null : id;
    state = AsyncData(s.copyWith(selectedParticipantId: next));
  }

  Future<SplitActionError?> addParticipant(String name, {String? phone}) async {
    final s = state.value;
    if (s == null) return const SplitActionError(SplitActionErrorKind.notReady);
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return const SplitActionError(SplitActionErrorKind.nameRequired);
    }
    final lowered = trimmed.toLowerCase();
    if (s.participants.any((p) => p.name.trim().toLowerCase() == lowered)) {
      return const SplitActionError(SplitActionErrorKind.duplicateName);
    }

    final rawPhone = phone?.trim();
    final normalizedPhone = PhoneFormatter.normalize(rawPhone);
    final participant = Participant(
      id: _uuid.v4(),
      billId: s.bill.id,
      name: trimmed,
      // Collapse missing/short numbers to null — the `participants.phone`
      // CHECK constraint requires at least 6 digits when present.
      phone: normalizedPhone == null || normalizedPhone.length < 6
          ? null
          : normalizedPhone,
    );
    final repo = ref.read(billRepositoryProvider);
    final res = await repo.upsertParticipant(participant);
    if (!ref.mounted) return null;
    if (res is ResultFailure<Participant>) {
      final message = res.failure.toString();
      // Double-tap / multi-device race slipped past the in-memory check and
      // hit `participants_bill_name_unique` — surface as duplicate, not a
      // generic failure.
      if (message.contains('23505') || message.contains('duplicate key')) {
        return const SplitActionError(SplitActionErrorKind.duplicateName);
      }
      return SplitActionError(
        SplitActionErrorKind.addPersonFailed,
        res.failure.toString(),
      );
    }
    final saved = (res as Success<Participant>).data;
    // Re-read live state after the network call so concurrent assignment
    // toggles or participant edits are preserved rather than overwritten.
    final cur = state.value;
    if (cur == null) return null;
    final nextParticipants = cur.participants.any((p) => p.id == saved.id)
        ? cur.participants.map((p) => p.id == saved.id ? saved : p).toList()
        : [...cur.participants, saved];
    state = AsyncData(
      cur.copyWith(
        participants: nextParticipants,
        selectedParticipantId: saved.id,
      ),
    );
    return null;
  }

  Future<SplitActionError?> removeParticipant(String participantId) async {
    final s = state.value;
    if (s == null) return const SplitActionError(SplitActionErrorKind.notReady);

    final repo = ref.read(billRepositoryProvider);
    final res = await repo.deleteParticipant(participantId);
    if (!ref.mounted) return null;
    if (res is ResultFailure) {
      return SplitActionError(
        SplitActionErrorKind.removeParticipantFailed,
        res.failure.toString(),
      );
    }

    // Re-read live state after the network call so concurrent edits to other
    // participants or assignments are not lost on removal.
    final cur = state.value;
    if (cur == null) return null;
    state = AsyncData(
      cur.copyWith(
        participants: cur.participants
            .where((p) => p.id != participantId)
            .toList(),
        assignments: cur.assignments
            .where((a) => a.participantId != participantId)
            .toList(),
        selectedParticipantId: cur.selectedParticipantId == participantId
            ? null
            : cur.selectedParticipantId,
      ),
    );
    return null;
  }

  /// Toggles the selected participant's assignment on [itemId]. Returns an
  /// error message if no participant is selected; null on success.
  Future<SplitActionError?> toggleAssignment(String itemId) async {
    final s = state.value;
    if (s == null) return null;
    final pid = s.selectedParticipantId;
    if (pid == null) {
      return const SplitActionError(SplitActionErrorKind.selectPersonFirst);
    }

    final existing = s.assignments
        .where((a) => a.itemId == itemId && a.participantId == pid)
        .toList(growable: false);

    final List<Assignment> next;
    if (existing.isNotEmpty) {
      next = s.assignments
          .where((a) => !(a.itemId == itemId && a.participantId == pid))
          .toList();
    } else {
      next = [
        ...s.assignments,
        Assignment(id: _uuid.v4(), itemId: itemId, participantId: pid),
      ];
    }

    state = AsyncData(s.copyWith(assignments: next));

    return _enqueueAssignPersist();
  }

  /// Runs a persist after all previously enqueued assignment persists.
  Future<SplitActionError?> _enqueueAssignPersist() {
    final pending = _assignPersistChain.then((_) => _persistAssignments());
    // Detach: the chain itself stays alive even if a waiter drops it.
    _assignPersistChain = pending.then((_) {});
    return pending;
  }

  /// Persists the current optimistic assignments. On failure the UI is
  /// reconciled with server truth instead of blindly rolling back (a blind
  /// rollback would clobber newer optimistic toggles queued behind this one):
  /// - 23505 / duplicate-key (a concurrent writer won) → adopt the fresh
  ///   list silently; no bogus "could not save" toast for a race the user
  ///   never caused.
  /// - any other failure → adopt the fresh list when readable and still
  ///   report [SplitActionErrorKind.saveAssignmentFailed] so a real persist
  ///   problem stays visible; keep the optimistic state only when even the
  ///   re-fetch fails (offline).
  Future<SplitActionError?> _persistAssignments() async {
    // The screen may be gone (autoDispose) by the time a queued persist
    // runs — the in-flight RPC still lands server-side; there is just no
    // live state left to reconcile.
    if (!ref.mounted) return null;
    final s = state.value;
    if (s == null) return const SplitActionError(SplitActionErrorKind.notReady);
    final repo = ref.read(billRepositoryProvider);
    final res = await repo.replaceAssignments(s.bill.id, s.assignments);
    if (!ref.mounted) return null;
    if (res is! ResultFailure<List<Assignment>>) return null;

    final message = res.failure.toString();
    final isRace =
        message.contains('23505') || message.contains('duplicate key');
    final fresh = await repo.listAssignments(s.bill.id);
    if (!ref.mounted) return null;
    if (fresh is Success<List<Assignment>>) {
      final cur = state.value;
      if (cur != null) {
        state = AsyncData(cur.copyWith(assignments: fresh.data));
      }
      if (isRace) return null;
    }
    return SplitActionError(
      SplitActionErrorKind.saveAssignmentFailed,
      res.failure.toString(),
    );
  }

  /// Assigns every participant to every item ("bagi rata") in a single
  /// [replaceAssignments] round-trip. Already-assigned pairs are kept, so the
  /// call is idempotent. Rolls back local state on persistence failure.
  Future<SplitActionError?> assignAll() async {
    final s = state.value;
    if (s == null) return const SplitActionError(SplitActionErrorKind.notReady);
    if (s.participants.isEmpty || s.items.isEmpty) return null;

    final existing = <String>{for (final a in s.assignments) '${a.itemId}|${a.participantId}'};
    final next = [
      ...s.assignments,
      for (final it in s.items)
        for (final p in s.participants)
          if (!existing.contains('${it.id}|${p.id}'))
            Assignment(id: _uuid.v4(), itemId: it.id, participantId: p.id),
    ];
    if (next.length == s.assignments.length) return null;

    state = AsyncData(s.copyWith(assignments: next));

    return _enqueueAssignPersist();
  }

  static T _unwrap<T>(Result<T> r) => switch (r) {
    Success(:final data) => data,
    ResultFailure(:final failure) => throw _FailureException(failure),
  };
}

class _FailureException implements Exception {
  _FailureException(this.failure);
  final Failure failure;
  @override
  String toString() => failure.toString();
}

class SplitActionError {
  const SplitActionError(this.kind, [this.message]);
  final SplitActionErrorKind kind;
  final String? message;
}

enum SplitActionErrorKind {
  notReady,
  nameRequired,
  duplicateName,
  addPersonFailed,
  selectPersonFirst,
  saveAssignmentFailed,
  removeParticipantFailed,
}
