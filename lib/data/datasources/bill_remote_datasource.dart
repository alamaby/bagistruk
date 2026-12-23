import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error/failure.dart';
import '../../core/error/result.dart';
import '../dtos/assignment_dto.dart';
import '../dtos/bill_dto.dart';
import '../dtos/history_bill_dto.dart';
import '../dtos/history_bill_page_dto.dart';
import '../dtos/history_cursor_dto.dart';
import '../dtos/history_summary_dto.dart';
import '../dtos/item_dto.dart';
import '../dtos/participant_dto.dart';

class DeletedBillDto {
  const DeletedBillDto({
    required this.id,
    required this.title,
    required this.totalAmount,
    required this.currencyCode,
    required this.isSettled,
    required this.createdAt,
    required this.deletedAt,
    required this.deleteExpiresAt,
  });

  final String id;
  final String title;
  final double totalAmount;
  final String currencyCode;
  final bool isSettled;
  final DateTime createdAt;
  final DateTime deletedAt;
  final DateTime deleteExpiresAt;

  factory DeletedBillDto.fromJson(Map<String, dynamic> json) => DeletedBillDto(
    id: json['id'].toString(),
    title: json['title'].toString(),
    totalAmount: _readDouble(json['total_amount']),
    currencyCode: json['currency_code']?.toString() ?? 'IDR',
    isSettled: json['is_settled'] == true,
    createdAt: DateTime.parse(json['created_at'].toString()),
    deletedAt: DateTime.parse(json['deleted_at'].toString()),
    deleteExpiresAt: DateTime.parse(json['delete_expires_at'].toString()),
  );

  static double _readDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }
}

/// Thin wrapper around PostgREST. No error handling here — exceptions bubble
/// up to be translated centrally by [guardAsync] in the repository layer.
class BillRemoteDataSource {
  BillRemoteDataSource(this._client);
  final SupabaseClient _client;

  static const _bills = 'bills';
  static const _items = 'items';
  static const _participants = 'participants';
  static const _assignments = 'item_assignments';
  static const _templates = 'bill_templates';

  static String _sortParam(String sort) => switch (sort) {
    'newest' => 'newest',
    'oldest' => 'oldest',
    'titleAsc' => 'title_asc',
    'amountDesc' => 'amount_desc',
    'amountAsc' => 'amount_asc',
    _ => 'newest',
  };

  static String? _statusParam(String? status) => switch (status) {
    'unassigned' => 'unassigned',
    'unpaid' => 'unpaid',
    'partial' => 'partial',
    'settled' => 'settled',
    _ => null,
  };

  static String _cursorSortValue(HistoryBillDto bill, String sort) =>
      switch (sort) {
        'newest' || 'oldest' => bill.createdAt.toUtc().toIso8601String(),
        'titleAsc' => bill.title,
        'amountDesc' || 'amountAsc' => bill.totalAmount.toString(),
        _ => bill.createdAt.toUtc().toIso8601String(),
      };

  /// Idempotent session guard. Returns the current user id if a session is
  /// attached, or signs in anonymously otherwise. Callers (notably
  /// [BillRepositoryImpl.createBill]) use this to prevent RLS 42501 on the
  /// first PostgREST request after a cold start where the in-memory session
  /// was lost but the local persisted session hasn't been re-attached yet.
  Future<Result<String>> authEnsureSignedIn() async {
    try {
      // Cek currentSession + accessToken, bukan hanya currentUser. Di beberapa
      // race condition (mis. sesi baru saja berakhir di background, atau
      // Supabase client emit `AuthStateChange` null session) `currentUser`
      // masih bisa berisi value non-null tapi JWT sudah tidak valid lagi.
      // PostgREST hanya percaya `Authorization: Bearer <access_token>` di
      // header — kalau tidak ada token valid, RLS menilai `auth.uid()` = NULL
      // dan menolak INSERT/UPDATE. Cek session + accessToken memastikan kita
      // selalu sign-in ulang sebelum request pertama setelah cold start.
      final session = _client.auth.currentSession;
      final existingToken = session?.accessToken;
      final existingUserId = session?.user.id;
      if (existingToken != null &&
          existingToken.isNotEmpty &&
          existingUserId != null) {
        return Result.success(existingUserId);
      }
      final res = await _client.auth.signInAnonymously();
      final user = res.user;
      if (user == null) {
        return const Result.failure(
          Failure.auth('Anonymous sign-in returned no user'),
        );
      }
      return Result.success(user.id);
    } on AuthException catch (e) {
      return Result.failure(Failure.auth(e.message));
    } catch (e, st) {
      return Result.failure(Failure.unknown(e, st));
    }
  }

  Future<List<BillDto>> listBills({DateTime? createdAfter}) async {
    var query = _client
        .from(_bills)
        .select('*, $_participants(is_paid)')
        .isFilter('deleted_at', null);
    if (createdAfter != null) {
      query = query.gte('created_at', createdAfter.toUtc().toIso8601String());
    }

    final rows = await query.order('created_at', ascending: false);
    return rows.map((r) => BillDto.fromJsonWithParticipants(r)).toList(growable: false);
  }

  Future<HistoryBillPageDto> listHistoryBillsPage({
    required DateTime createdAfter,
    required int limit,
    required String sort,
    String? currencyCode,
    String? paymentStatus,
    String? cursorSortValue,
    DateTime? cursorCreatedAt,
    String? cursorId,
    String? query,
    String? category,
  }) async {
    final trimmedQuery = query?.trim();
    final rows = await _client.rpc<List<dynamic>>('list_history_bills_page', params: {
      'p_created_after': createdAfter.toUtc().toIso8601String(),
      'p_limit': limit,
      'p_sort': _sortParam(sort),
      if (currencyCode != null) 'p_currency_code': currencyCode,
      if (paymentStatus != null) 'p_payment_status': _statusParam(paymentStatus),
      if (cursorSortValue != null) 'p_cursor_sort_value': cursorSortValue,
      if (cursorCreatedAt != null)
        'p_cursor_created_at': cursorCreatedAt.toUtc().toIso8601String(),
      if (cursorId != null) 'p_cursor_id': cursorId,
      if (trimmedQuery != null && trimmedQuery.isNotEmpty)
        'p_query': trimmedQuery,
      if (category != null) 'p_category': category,
    });
    final rawList = rows;
    final hasMore = rawList.length > limit;
    final billRows = hasMore ? rawList.sublist(0, limit) : rawList;
    final bills = billRows
        .map((r) => HistoryBillDto.fromJson(r as Map<String, dynamic>))
        .toList(growable: false);

    HistoryCursorDto? cursor;
    if (hasMore && bills.isNotEmpty) {
      final last = bills.last;
      cursor = HistoryCursorDto(
        sortValue: _cursorSortValue(last, sort),
        createdAt: last.createdAt,
        id: last.id,
      );
    }

    return HistoryBillPageDto(
      bills: bills,
      cursor: cursor,
      hasMore: hasMore,
    );
  }

  Future<HistorySummaryDto> getHistorySummary({
    required DateTime createdAfter,
    String? query,
    String? category,
  }) async {
    final trimmedQuery = query?.trim();
    final json = await _client.rpc<Map<String, dynamic>>(
      'get_history_page_summary',
      params: {
        'p_created_after': createdAfter.toUtc().toIso8601String(),
        if (trimmedQuery != null && trimmedQuery.isNotEmpty)
          'p_query': trimmedQuery,
        if (category != null) 'p_category': category,
      },
    );
    return HistorySummaryDto.fromJson(json);
  }

  Future<BillDto> getBill(String id) async {
    final row = await _client.from(_bills).select().eq('id', id).single();
    return BillDto.fromJson(row);
  }

  /// Manual-bill daily quota pre-check. Returns remaining quota; the RPC
  /// raises `manual_bill_limit` (P0001) when exhausted.
  Future<int> checkManualBillLimit() async {
    final Object? res = await _client.rpc('check_manual_bill_limit');
    if (res == null) throw const FormatException('empty limit response');
    return int.parse(res.toString());
  }

  Future<BillDto> upsertBill(BillDto dto) async {
    final row = await _client
        .from(_bills)
        .upsert(dto.toJson())
        .select()
        .single();
    return BillDto.fromJson(row);
  }

  /// Atomically creates a bill header and all of its items in one DB
  /// transaction via `public.create_bill_with_items`.
  Future<String> createBillWithItems(BillDto bill, List<ItemDto> items) async {
    final Object? res = await _client.rpc(
      'create_bill_with_items',
      params: {
        'p_bill': bill.toJson(),
        'p_items': items.map((i) => i.toJson()).toList(),
      },
    );
    if (res == null) throw const FormatException('empty create bill response');
    return res.toString();
  }

  /// Atomically clones an owned bill graph (bill, items, participants with
  /// reset settlement, and remapped assignments) in 1 RTT via
  /// `public.duplicate_bill`.
  Future<String> duplicateBill(String billId) async {
    final Object? res = await _client.rpc(
      'duplicate_bill',
      params: {'p_bill_id': billId},
    );
    if (res == null) {
      throw const FormatException('empty duplicate bill response');
    }
    return res.toString();
  }

  Future<void> deleteBill(String id) =>
      _client.rpc('soft_delete_bill', params: {'p_bill_id': id});

  Future<void> restoreDeletedBill(String id) =>
      _client.rpc('restore_deleted_bill', params: {'p_bill_id': id});

  Future<List<DeletedBillDto>> listDeletedBills() async {
    final rows = await _client
        .from(_bills)
        .select(
          'id,title,total_amount,currency_code,is_settled,created_at,deleted_at,delete_expires_at',
        )
        .not('deleted_at', 'is', null)
        .order('deleted_at', ascending: false);
    return rows.map((r) => DeletedBillDto.fromJson(r)).toList(growable: false);
  }

  Future<List<ItemDto>> listItems(String billId) async {
    final rows = await _client.from(_items).select().eq('bill_id', billId);
    return rows.map((r) => ItemDto.fromJson(r)).toList(growable: false);
  }

  Future<List<ItemDto>> upsertItems(List<ItemDto> items) async {
    if (items.isEmpty) return const [];
    final rows = await _client
        .from(_items)
        .upsert(items.map((i) => i.toJson()).toList())
        .select();
    return rows.map((r) => ItemDto.fromJson(r)).toList(growable: false);
  }

  Future<List<ParticipantDto>> listParticipants(String billId) async {
    final rows = await _client
        .from(_participants)
        .select()
        .eq('bill_id', billId);
    return rows.map((r) => ParticipantDto.fromJson(r)).toList(growable: false);
  }

  Future<ParticipantDto> upsertParticipant(ParticipantDto dto) async {
    final row = await _client
        .from(_participants)
        .upsert(dto.toJson())
        .select()
        .single();
    return ParticipantDto.fromJson(row);
  }

  Future<void> deleteParticipant(String participantId) =>
      _client.from(_participants).delete().eq('id', participantId);

  /// Creates (or rotates, for Plus) a share-link token. Only the SHA-256 of
  /// the opaque [tokenHash] is sent — the raw token never leaves the device
  /// except via the deep link the owner shares.
  Future<Map<String, dynamic>> createShareToken({
    required String billId,
    required String tokenHash,
  }) async {
    // `create_bill_share_token` is RETURNS TABLE → PostgREST returns a JSON
    // array with 1 row. Request List so _parseResponse never casts List→Map.
    final rows = await _client.rpc<List<dynamic>>(
      'create_bill_share_token',
      params: {'p_bill_id': billId, 'p_token_hash': tokenHash},
    );
    if (rows.isEmpty) throw const FormatException('empty create response');
    return Map<String, dynamic>.from(rows.first as Map);
  }

  Future<void> revokeShareToken(String tokenId) => _client.rpc(
    'revoke_bill_share_token',
    params: {'p_token_id': tokenId},
  );

  /// Returns the newest active (non-revoked, non-expired) share token row for
  /// [billId], or `null` when none exists.
  Future<Map<String, dynamic>?> getActiveShareToken(String billId) async {
    final rows = await _client
        .from('bill_share_tokens')
        .select('id,expires_at')
        .eq('bill_id', billId)
        .isFilter('revoked_at', null)
        .gt('expires_at', DateTime.now().toUtc().toIso8601String())
        .order('created_at', ascending: false)
        .limit(1);
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  /// Global quota for pre-create warnings (`my_share_token_quota`).
  /// Returns null only on an empty response; errors propagate to the caller
  /// so the UI can fall back to generic warnings.
  Future<Map<String, dynamic>?> getShareQuota() async {
    // ignore: inference_failure_on_function_invocation
    final dynamic res = await _client.rpc('my_share_token_quota');
    if (res == null) return null;
    if (res is Map<String, dynamic>) return res;
    if (res is Map) return Map<String, dynamic>.from(res);
    return null;
  }

  /// Public resolve (no login required). Returns null when the token is
  /// invalid, expired, revoked, or the bill was deleted.
  Future<Map<String, dynamic>?> resolveShareToken(String tokenHash) async {
    // ignore: inference_failure_on_function_invocation
    final dynamic res = await _client.rpc(
      'resolve_share_token',
      params: {'p_token_hash': tokenHash},
    );
    if (res == null) return null;
    if (res is Map<String, dynamic>) return res;
    if (res is Map) return Map<String, dynamic>.from(res);
    return null;
  }

  /// M4/F12 templates. List goes straight through PostgREST (RLS
  /// owner-only); writes go through SECURITY DEFINER RPCs that enforce the
  /// Free 5-template cap and snapshot validation server-side.
  Future<List<Map<String, dynamic>>> listTemplates() async {
    final rows = await _client
        .from(_templates)
        .select('id, name, use_count, created_at')
        .order('created_at', ascending: false);
    return rows.map(Map<String, dynamic>.from).toList(growable: false);
  }

  Future<String> createTemplateFromBill({
    required String billId,
    required String name,
  }) async {
    // `Object?` context gives the generic `rpc` call an inference target
    // (silences inference_failure_on_function_invocation); `.toString()`
    // tolerates scalar-or-singleton shapes without a hard cast.
    final Object? res = await _client.rpc(
      'create_template_from_bill',
      params: {'p_bill_id': billId, 'p_name': name},
    );
    if (res == null) throw const FormatException('empty create response');
    return res.toString();
  }

  Future<String> instantiateTemplate(String templateId) async {
    final Object? res = await _client.rpc(
      'instantiate_template',
      params: {'p_template_id': templateId},
    );
    if (res == null) throw const FormatException('empty create response');
    return res.toString();
  }

  Future<void> deleteTemplate(String templateId) => _client.rpc(
    'delete_template',
    params: {'p_template_id': templateId},
  );

  Future<List<AssignmentDto>> listAssignments(String billId) async {
    // Assignments are joined via items.bill_id; assumes a SQL view or a
    // nested select policy is in place. Fallback: per-item fetch from caller.
    final rows = await _client
        .from(_assignments)
        .select('*, items!inner(bill_id)')
        .eq('items.bill_id', billId);
    return rows.map((r) => AssignmentDto.fromJson(r)).toList(growable: false);
  }

  /// Atomically replaces all assignments for [billId] inside a single DB
  /// transaction via `public.replace_bill_assignments`.
  Future<List<AssignmentDto>> replaceAssignments(
    String billId,
    List<AssignmentDto> next,
  ) async {
    final rows = await _client.rpc<List<dynamic>>(
      'replace_bill_assignments',
      params: {
        'p_bill_id': billId,
        'p_assignments': next.map((a) => a.toJson()).toList(),
      },
    );
    return rows
        .map((r) => AssignmentDto.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
  }
}
