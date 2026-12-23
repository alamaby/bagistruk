import 'dart:async';

import 'package:bagistruk/data/datasources/bill_remote_datasource.dart';
import 'package:bagistruk/data/dtos/assignment_dto.dart';
import 'package:bagistruk/data/dtos/bill_dto.dart';
import 'package:bagistruk/data/dtos/item_dto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRpcResult<T> extends Fake implements PostgrestFilterBuilder<T> {
  _FakeRpcResult(this._value);

  final T _value;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) {
    return Future<T>.value(_value).then(onValue, onError: onError);
  }

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) {
    return Future<T>.value(_value).catchError(onError, test: test);
  }

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) {
    return Future<T>.value(_value).timeout(timeLimit, onTimeout: onTimeout);
  }

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) {
    return Future<T>.value(_value).whenComplete(action);
  }

  @override
  Stream<T> asStream() => Stream<T>.value(_value);
}

class _FakeSupabaseClient extends Fake implements SupabaseClient {
  _FakeSupabaseClient({required this.respond});

  final Object? Function(String fn, Map<String, dynamic>? params) respond;

  String? lastFn;
  Map<String, dynamic>? lastParams;

  @override
  PostgrestFilterBuilder<T> rpc<T>(
    String fn, {
    Map<String, dynamic>? params,
    dynamic get = false,
  }) {
    lastFn = fn;
    lastParams = params;
    return _FakeRpcResult<T>(respond(fn, params) as T);
  }
}

Map<String, dynamic> _historyRow({
  required String id,
  required String title,
  required double totalAmount,
  required DateTime createdAt,
  String paymentStatus = 'unpaid',
}) => <String, dynamic>{
  'id': id,
  'title': title,
  'total_amount': totalAmount,
  'currency_code': 'IDR',
  'tax_amount': 0,
  'service_charge': 0,
  'is_settled': false,
  'created_at': createdAt.toUtc().toIso8601String(),
  'category': 'makan',
  'bill_tags': <String>[],
  'participant_count': 2,
  'paid_participant_count': 0,
  'payment_status': paymentStatus,
};

void main() {
  final createdAfter = DateTime.utc(2026, 1, 1);
  final t1 = DateTime.utc(2026, 5, 1, 10, 0);
  final t2 = DateTime.utc(2026, 5, 2, 11, 30);
  final t3 = DateTime.utc(2026, 5, 3, 12, 45);

  group('listHistoryBillsPage', () {
    final cases = <({
      String inputSort,
      String expectedSortParam,
      String expectedCursorValue,
    })>[
      (
        inputSort: 'newest',
        expectedSortParam: 'newest',
        expectedCursorValue: t2.toUtc().toIso8601String(),
      ),
      (
        inputSort: 'oldest',
        expectedSortParam: 'oldest',
        expectedCursorValue: t2.toUtc().toIso8601String(),
      ),
      (
        inputSort: 'titleAsc',
        expectedSortParam: 'title_asc',
        expectedCursorValue: 'Beta Cafe',
      ),
      (
        inputSort: 'amountDesc',
        expectedSortParam: 'amount_desc',
        expectedCursorValue: '250000.0',
      ),
      (
        inputSort: 'amountAsc',
        expectedSortParam: 'amount_asc',
        expectedCursorValue: '250000.0',
      ),
      (
        inputSort: 'unknown_mode',
        expectedSortParam: 'newest',
        expectedCursorValue: t2.toUtc().toIso8601String(),
      ),
    ];

    for (final c in cases) {
      test('sort "${c.inputSort}" maps to "${c.expectedSortParam}" and encodes cursor when limit+1 rows returned', () async {
        final client = _FakeSupabaseClient(
          respond: (fn, params) => <dynamic>[
            _historyRow(id: 'b1', title: 'Alpha Resto', totalAmount: 100000, createdAt: t1),
            _historyRow(id: 'b2', title: 'Beta Cafe', totalAmount: 250000, createdAt: t2),
            _historyRow(id: 'b3', title: 'Gamma Deli', totalAmount: 300000, createdAt: t3),
          ],
        );
        final ds = BillRemoteDataSource(client);

        final page = await ds.listHistoryBillsPage(
          createdAfter: createdAfter,
          limit: 2,
          sort: c.inputSort,
        );

        expect(client.lastFn, 'list_history_bills_page');
        expect(client.lastParams?['p_sort'], c.expectedSortParam);
        expect(client.lastParams?['p_limit'], 2);
        expect(
          client.lastParams?['p_created_after'],
          createdAfter.toUtc().toIso8601String(),
        );
        expect(page.hasMore, isTrue);
        expect(page.bills.map((b) => b.id).toList(), ['b1', 'b2']);
        expect(page.cursor, isNotNull);
        expect(page.cursor!.id, 'b2');
        expect(page.cursor!.createdAt, t2);
        expect(page.cursor!.sortValue, c.expectedCursorValue);
      });
    }

    test('returns hasMore=false and null cursor when row count <= limit', () async {
      final client = _FakeSupabaseClient(
        respond: (_, _) => <dynamic>[
          _historyRow(id: 'b1', title: 'Alpha', totalAmount: 50000, createdAt: t1),
          _historyRow(id: 'b2', title: 'Beta', totalAmount: 75000, createdAt: t2),
        ],
      );
      final ds = BillRemoteDataSource(client);

      final page = await ds.listHistoryBillsPage(
        createdAfter: createdAfter,
        limit: 2,
        sort: 'newest',
      );

      expect(page.hasMore, isFalse);
      expect(page.cursor, isNull);
      expect(page.bills, hasLength(2));
    });

    test('trims non-empty query, omits blank query, and maps unknown paymentStatus to null', () async {
      final client = _FakeSupabaseClient(respond: (_, _) => <dynamic>[]);
      final ds = BillRemoteDataSource(client);

      await ds.listHistoryBillsPage(
        createdAfter: createdAfter,
        limit: 10,
        sort: 'newest',
        query: '   kopi susu   ',
        paymentStatus: 'partial',
        currencyCode: 'IDR',
        category: 'makan',
        cursorSortValue: '2026-05-01T10:00:00.000Z',
        cursorCreatedAt: t1,
        cursorId: 'cursor-1',
      );

      expect(client.lastParams?['p_query'], 'kopi susu');
      expect(client.lastParams?['p_payment_status'], 'partial');
      expect(client.lastParams?['p_currency_code'], 'IDR');
      expect(client.lastParams?['p_category'], 'makan');
      expect(client.lastParams?['p_cursor_sort_value'], '2026-05-01T10:00:00.000Z');
      expect(client.lastParams?['p_cursor_created_at'], t1.toUtc().toIso8601String());
      expect(client.lastParams?['p_cursor_id'], 'cursor-1');

      await ds.listHistoryBillsPage(
        createdAfter: createdAfter,
        limit: 10,
        sort: 'newest',
        query: '   ',
        paymentStatus: 'unknown_status',
      );

      expect(client.lastParams!.containsKey('p_query'), isFalse);
      // Actual datasource maps unknown non-null paymentStatus through _statusParam() -> null.
      expect(client.lastParams?['p_payment_status'], isNull);
    });
  });

  group('createBillWithItems', () {
    final bill = BillDto(
      id: 'bill-new',
      title: 'Lunch',
      totalAmount: 100000,
      createdAt: t1,
    );
    final items = <ItemDto>[
      const ItemDto(id: 'i1', billId: 'bill-new', name: 'Ramen', price: 50000, qty: 2),
    ];

    test('sends p_bill and p_items JSON payloads and returns string id', () async {
      final client = _FakeSupabaseClient(respond: (_, _) => 'bill-new');
      final ds = BillRemoteDataSource(client);

      final id = await ds.createBillWithItems(bill, items);

      expect(id, 'bill-new');
      expect(client.lastFn, 'create_bill_with_items');
      expect(client.lastParams, <String, dynamic>{
        'p_bill': bill.toJson(),
        'p_items': items.map((i) => i.toJson()).toList(),
      });
    });

    test('throws FormatException on null response', () async {
      final client = _FakeSupabaseClient(respond: (_, _) => null);
      final ds = BillRemoteDataSource(client);

      expect(
        () => ds.createBillWithItems(bill, items),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('duplicateBill', () {
    test('sends p_bill_id and returns cloned id', () async {
      final client = _FakeSupabaseClient(respond: (_, _) => 'bill-clone');
      final ds = BillRemoteDataSource(client);

      final clonedId = await ds.duplicateBill('bill-src');

      expect(clonedId, 'bill-clone');
      expect(client.lastFn, 'duplicate_bill');
      expect(client.lastParams, <String, dynamic>{'p_bill_id': 'bill-src'});
    });

    test('throws FormatException on null response', () async {
      final client = _FakeSupabaseClient(respond: (_, _) => null);
      final ds = BillRemoteDataSource(client);

      expect(
        () => ds.duplicateBill('bill-src'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('replaceAssignments', () {
    test('sends p_bill_id and p_assignments and parses returned AssignmentDto rows', () async {
      final next = <AssignmentDto>[
        const AssignmentDto(
          id: 'a1',
          itemId: 'i1',
          participantId: 'p1',
          shareWeight: 1.5,
        ),
      ];
      final client = _FakeSupabaseClient(
        respond: (_, _) => <dynamic>[
          <String, dynamic>{
            'id': 'a1',
            'item_id': 'i1',
            'participant_id': 'p1',
            'share_weight': 1.5,
          },
        ],
      );
      final ds = BillRemoteDataSource(client);

      final result = await ds.replaceAssignments('bill-1', next);

      expect(client.lastFn, 'replace_bill_assignments');
      expect(client.lastParams, <String, dynamic>{
        'p_bill_id': 'bill-1',
        'p_assignments': next.map((a) => a.toJson()).toList(),
      });
      expect(result, hasLength(1));
      expect(result.single.id, 'a1');
      expect(result.single.itemId, 'i1');
      expect(result.single.participantId, 'p1');
      expect(result.single.shareWeight, 1.5);
    });
  });
}
