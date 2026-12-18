import 'package:bagistruk/core/error/failure.dart';
import 'package:bagistruk/core/error/result.dart';
import 'package:bagistruk/domain/repositories/i_bill_repository.dart';
import 'package:bagistruk/domain/services/bill_duplicator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'bill_duplicator_test.mocks.dart';

/// M4/F12: atomic server-side duplication via `IBillRepository.duplicateBill`
/// (single RPC call returning the cloned bill id, preserving `empty_bill`
/// mapping when the server rejects an empty source bill).
@GenerateMocks([IBillRepository])
void main() {
  setUpAll(() {
    provideDummy<Result<String>>(const Result.success(''));
    provideDummy<String>('');
  });

  group('BillDuplicator', () {
    late MockIBillRepository repo;
    late BillDuplicator duplicator;

    setUp(() {
      repo = MockIBillRepository();
      duplicator = BillDuplicator(repo);
    });

    test('delegates atomically to repo.duplicateBill in 1 RPC', () async {
      when(
        repo.duplicateBill('bill-src'),
      ).thenAnswer((_) async => const Result.success('bill-copy'));

      final res = await duplicator.duplicate('bill-src');

      expect(res, const Result<String>.success('bill-copy'));
      verify(repo.duplicateBill('bill-src')).called(1);
      verifyNoMoreInteractions(repo);
    });

    test('maps server empty_bill error to empty_bill sentinel failure', () async {
      when(repo.duplicateBill('bill-src')).thenAnswer(
        (_) async => const Result.failure(
          Failure.server(code: null, message: 'empty_bill'),
        ),
      );

      final res = await duplicator.duplicate('bill-src');

      expect(res.isFailure, isTrue);
      expect(res.failureOrNull, const Failure.unknown('empty_bill', null));
      verify(repo.duplicateBill('bill-src')).called(1);
      verifyNoMoreInteractions(repo);
    });

    test('propagates non-empty_bill failures unchanged', () async {
      const failure = Failure.auth('stub');
      when(
        repo.duplicateBill('bill-src'),
      ).thenAnswer((_) async => const Result.failure(failure));

      final res = await duplicator.duplicate('bill-src');

      expect(res.failureOrNull, same(failure));
      verify(repo.duplicateBill('bill-src')).called(1);
      verifyNoMoreInteractions(repo);
    });
  });
}
