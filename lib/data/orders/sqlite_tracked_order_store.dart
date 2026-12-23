import 'live_capital_guard.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/error.dart';
import '../../domain/orders/order_account_scope.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/order_execution_policy.dart';
import 'order_execution_policy_store.dart';
import '../persistence/db/app_database.dart';
import '../persistence/paths.dart';
import 'tracked_order_store.dart';
import '../dongpa/dongpa_operating_store.dart';

/// Account/environment-scoped operational journal. No retention truncation.
/// The JSON store remains a read-only migration source, never a fallback.
class SqliteTrackedOrderStore extends TrackedOrderStore {
  SqliteTrackedOrderStore({
    required Future<OrderAccountScope?> Function() scope,
    Future<Database> Function()? database,
    Future<String> Function()? legacyPath,
    this.enforceLiveCapitalSafety = true,
  }) : _scope = scope,
       _database = database ?? (() => AppDatabase.instance),
       _legacyPath = legacyPath;

  /// Disable only for isolated journal primitive tests; all runtime gateways enforce it.
  final bool enforceLiveCapitalSafety;
  final Future<OrderAccountScope?> Function() _scope;
  final Future<Database> Function() _database;
  final Future<String> Function()? _legacyPath;

  Future<OrderAccountScope> _requiredScope() async {
    final scope = await _scope();
    if (scope == null) throw const StorageError('주문 기록의 계좌 설정이 필요합니다.');
    return scope;
  }

  Future<List<TrackedOrder>> _read(DatabaseExecutor db, String scope) async {
    final rows = await db.query(
      'order_journal',
      where: 'scope = ?',
      whereArgs: [scope],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows
        .map(
          (row) => trackedOrderFromJson(
            jsonDecode(row['payload']! as String) as Map<String, dynamic>,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<List<TrackedOrder>> load() async {
    final scope = await _scope();
    if (scope == null) return const [];
    return _read(await _database(), scope.key);
  }

  Future<void> _write(
    DatabaseExecutor db,
    String scope,
    TrackedOrder order, {
    required bool insert,
  }) async {
    final payload = jsonEncode(trackedOrderToJson(order));
    final row = <String, Object?>{
      'scope': scope,
      'id': order.id,
      'created_at': order.createdAt.toIso8601String(),
      'phase': order.phase.name,
      'order_no': order.orderNo,
      'payload': payload,
    };
    if (insert) {
      await db.insert('order_journal', row);
    } else {
      final changed = await db.update(
        'order_journal',
        row,
        where: 'scope = ? AND id = ?',
        whereArgs: [scope, order.id],
      );
      if (changed != 1) throw const StorageError('갱신할 주문 기록이 없습니다.');
    }
    await db.insert('order_journal_events', {
      'scope': scope,
      'order_id': order.id,
      'payload': payload,
    });
    await _advanceFunding(db, scope);
  }

  bool _preservesHistory(
    List<PhaseTransition> current,
    List<PhaseTransition> next,
  ) {
    if (next.length < current.length) return false;
    for (var i = 0; i < current.length; i++) {
      final a = current[i], b = next[i];
      if (a.from != b.from ||
          a.to != b.to ||
          a.note != b.note ||
          !a.at.isAtSameMomentAs(b.at)) {
        return false;
      }
    }
    return true;
  }

  Future<void> _advanceFunding(DatabaseExecutor db, String scope) async {
    await db.insert('order_funding_state', {
      'scope': scope,
      'revision': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.rawUpdate(
      'UPDATE order_funding_state SET revision = revision + 1 WHERE scope = ?',
      [scope],
    );
  }

  Future<int> _revision(DatabaseExecutor db, String scope) async {
    final rows = await db.query(
      'order_funding_state',
      where: 'scope = ?',
      whereArgs: [scope],
    );
    return rows.isEmpty ? 0 : rows.single['revision'] as int;
  }

  @override
  Future<int> fundingRevision() async =>
      _revision(await _database(), (await _requiredScope()).key);

  @override
  Future<Map<String, int>> heldCashReservations() async {
    final scope = await _scope();
    if (scope == null) return const {};
    final rows = await (await _database()).query(
      'order_cash_reservations',
      where: 'scope = ? AND released = 0',
      whereArgs: [scope.key],
    );
    return {
      for (final row in rows)
        row['order_id'] as String: row['amount_cents'] as int,
    };
  }

  @override
  Future<List<TrackedOrder>> append(
    TrackedOrder order, {
    int limit = 50,
  }) async {
    final scope = await _requiredScope();
    final db = await _database();
    return db.transaction((txn) async {
      await _write(txn, scope.key, order, insert: true);
      return _read(txn, scope.key);
    });
  }

  @override
  Future<List<TrackedOrder>> updateOrder(TrackedOrder updated) =>
      _update(updated.id, (_) => updated);

  @override
  Future<void> recordSubmissionOutcome(
    TrackedOrder intent,
    TrackedOrder Function(TrackedOrder) apply,
  ) async {
    await _update(intent.id, apply);
  }

  Future<List<TrackedOrder>> _update(
    String id,
    TrackedOrder Function(TrackedOrder) apply,
  ) async {
    final scope = await _requiredScope();
    final db = await _database();
    return db.transaction((txn) async {
      // A background reconciliation must not overwrite a newer broker receipt.
      final current = (await _read(
        txn,
        scope.key,
      )).where((order) => order.id == id).firstOrNull;
      if (current == null) throw const StorageError('갱신할 주문 기록이 없습니다.');
      final updated = apply(current);
      if (!_preservesHistory(current.history, updated.history) ||
          current.tradingDate != updated.tradingDate ||
          current.symbol != updated.symbol ||
          current.exchange != updated.exchange ||
          current.side != updated.side ||
          current.qty != updated.qty ||
          current.price != updated.price ||
          current.method != updated.method ||
          current.strategyId != updated.strategyId ||
          current.isReservation != updated.isReservation ||
          (current.reservationReceiptNo != null &&
              (current.reservationReceiptNo != updated.reservationReceiptNo ||
                  current.reservationReceiptDate !=
                      updated.reservationReceiptDate)) ||
          (current.orderNo != null && updated.orderNo != current.orderNo) ||
          (current.phase != updated.phase &&
              !allowedTransitions[current.phase]!.contains(updated.phase))) {
        throw const StorageError('주문 상태가 변경되었습니다. 최신 기록으로 다시 확인하세요.');
      }
      await _write(txn, scope.key, updated, insert: false);
      // Only explicit rejection proves no execution could consume these funds.
      // A cancel request or timeout must never release a reservation.
      if (updated.phase == OrderPhase.rejected) {
        await txn.update(
          'order_cash_reservations',
          {'released': 1},
          where: 'scope = ? AND order_id = ?',
          whereArgs: [scope.key, updated.id],
        );
      }
      return _read(txn, scope.key);
    });
  }

  @override
  Future<void> prepareApprovedSubmission(
    TrackedOrder order,
    ManualOrderApproval approval, {
    required DateTime now,
    OrderFundingEvidence? funding,
  }) async {
    approval.validate(order, now);
    if (order.isReservation && approval is PolicyOrderApproval) {
      throw const BusinessError('현재 자동 주문 정책은 예약 접수 승인을 포함하지 않습니다.');
    }
    if (order.strategyId == null ||
        order.strategyId!.isEmpty ||
        order.phase != OrderPhase.submitted) {
      throw const BusinessError('전략과 제출 상태가 명확한 주문만 승인할 수 있습니다.');
    }
    final scope = await _requiredScope();
    if (order.isReservation &&
        (scope.broker.name != 'kis' || scope.environment != 'live')) {
      throw const BusinessError('예약 전송 기록은 KIS 실전 계좌에만 저장합니다.');
    }
    final legacy = await _legacy(scope);
    final db = await _database();
    await db.transaction((txn) async {
      if (legacy != null &&
          !await _reviewed(txn, scope.key, legacy.sourceHash)) {
        throw const BusinessError('이전 주문 기록의 계좌를 운용 감사 화면에서 먼저 확인하세요.');
      }
      final existing = await _read(txn, scope.key);
      checkSubmissionJournal(existing, order);
      if (enforceLiveCapitalSafety && scope.environment == 'live') {
        await enforceLiveCapitalGuard(txn, scope.key, order, existing, now);
      }
      if (approval is PolicyOrderApproval) {
        await consumeExecutionPolicy(txn, scope.key, order, approval, now);
      }
      await linkOperatingOrder(txn, scope.key, order, approval, now);
      if (order.side == OrderSide.buy) {
        if (order.method == 'MOC' || order.price <= 0) {
          throw const BusinessError('가격 상한이 없는 매수는 자금 예약을 확정할 수 없습니다.');
        }
        if (funding == null ||
            funding.availableCents < 0 ||
            funding.maxQty < order.qty ||
            funding.revision != await _revision(txn, scope.key)) {
          throw const BusinessError(
            '주문 중 계좌 기록이 변경되었거나 주문가능 금액이 부족합니다. 다시 조회하고 승인하세요.',
          );
        }
        // A fresh broker cash query (after reconciliation) can replace the
        // reservation of a confirmed FULL execution. Partial/unknown/pending
        // orders remain held, even if the broker already deducted buying power.
        for (final previous in existing.where(
          (o) => o.phase == OrderPhase.filled || o.phase == OrderPhase.rejected,
        )) {
          await txn.update(
            'order_cash_reservations',
            {'released': 1},
            where: 'scope = ? AND order_id = ?',
            whereArgs: [scope.key, previous.id],
          );
        }
        final rows = await txn.rawQuery(
          'SELECT COALESCE(SUM(amount_cents), 0) AS held FROM order_cash_reservations WHERE scope = ? AND released = 0',
          [scope.key],
        );
        final held = rows.single['held'] as int;
        final amount = orderCashCents(approval.price, order.qty);
        if (amount != orderCashCents(order.price.toString(), order.qty)) {
          throw const BusinessError('주문 가격의 정밀도를 기록할 수 없습니다. 가격을 다시 확인하세요.');
        }
        if (amount <= 0 || amount > funding.availableCents - held) {
          throw const BusinessError(
            '다른 주문의 예약금을 제외한 USD 자금이 부족합니다. 체결·취소 상태를 먼저 확인하세요.',
          );
        }
        await txn.insert('order_cash_reservations', {
          'scope': scope.key,
          'order_id': order.id,
          'amount_cents': amount,
          'released': 0,
        });
      }
      await txn.insert('order_approvals', {
        'scope': scope.key,
        'id': approval.id,
        'order_id': order.id,
        'payload': jsonEncode({
          ...approval.toJson(),
          if (enforceLiveCapitalSafety && scope.environment == 'live')
            'capitalEvidenceDigest': await liveCapitalEvidenceDigest(
              txn,
              scope.key,
            ),
        }),
      });
      await _write(txn, scope.key, order, insert: true);
    });
  }

  @override
  Future<void> validatePreparedSubmission(
    TrackedOrder order, {
    required DateTime now,
  }) async {
    if (!enforceLiveCapitalSafety) return;
    final scope = await _requiredScope();
    if (scope.environment != 'live') return;
    await (await _database()).transaction((tx) async {
      final rows = await tx.query(
        'order_approvals',
        where: 'scope = ? AND order_id = ?',
        whereArgs: [scope.key, order.id],
      );
      if (rows.length != 1 ||
          (jsonDecode(rows.single['payload'] as String)
                  as Map)['capitalEvidenceDigest'] !=
              await liveCapitalEvidenceDigest(tx, scope.key, now: now)) {
        throw const BusinessError('승인 저장 이후 계좌 또는 자본 정책이 바뀌었습니다. 전송하지 않습니다.');
      }
      final approvedAt = DateTime.parse(
        (jsonDecode(rows.single['payload'] as String) as Map)['approvedAt']
            as String,
      );
      final age = now.difference(approvedAt);
      if (age.isNegative || age >= ManualOrderApproval.validity) {
        throw const BusinessError('주문 승인 증거가 만료되었습니다. 전송하지 않습니다.');
      }
    });
  }

  @override
  Future<void> prepareSubmission(TrackedOrder order) async {
    final scope = await _requiredScope();
    final legacy = await _legacy(scope);
    final db = await _database();
    await db.transaction((txn) async {
      if (legacy != null &&
          !await _reviewed(txn, scope.key, legacy.sourceHash)) {
        throw const BusinessError(
          '이전 주문 기록의 계좌가 확인되지 않았습니다. 운용 감사 화면에서 기록을 검토하세요.',
        );
      }
      checkSubmissionJournal(await _read(txn, scope.key), order);
      await _write(txn, scope.key, order, insert: true);
    });
  }

  Future<bool> _reviewed(
    DatabaseExecutor db,
    String scope,
    String hash,
  ) async => (await db.query(
    'legacy_order_reviews',
    columns: ['source_hash'],
    where: 'scope = ? AND source_hash = ?',
    whereArgs: [scope, hash],
  )).isNotEmpty;

  Future<LegacyOrderReview?> _legacy(OrderAccountScope scope) async {
    final path =
        await (_legacyPath?.call() ??
            AppPaths.trackedOrdersFile(brokerScope: scope.broker.name));
    final file = File(path);
    if (!await file.exists()) return null;
    final payload = await file.readAsString();
    final raw = jsonDecode(payload);
    if (raw is! List) {
      throw const StorageError('이전 주문 기록의 형식이 잘못되었습니다. 원본을 보존하고 확인이 필요합니다.');
    }
    if (raw.isEmpty) return null;
    final orders = raw
        .map(
          (entry) =>
              trackedOrderFromJson(Map<String, dynamic>.from(entry as Map)),
        )
        .toList();
    if (orders.any(
          (order) =>
              order.id.isEmpty ||
              order.qty <= 0 ||
              !order.price.isFinite ||
              order.price < 0 ||
              order.createdAt.year < 2000,
        ) ||
        orders.map((order) => order.id).toSet().length != orders.length) {
      throw const StorageError(
        '이전 주문 기록에 불명확한 값 또는 중복 ID가 있습니다. 자동 이관하지 않습니다.',
      );
    }
    return LegacyOrderReview(
      sourceHash: sha256.convert(utf8.encode(payload)).toString(),
      sourcePayload: payload,
      orders: orders,
    );
  }

  @override
  Future<LegacyOrderReview?> pendingLegacyReview() async {
    final scope = await _scope();
    if (scope == null) return null;
    final legacy = await _legacy(scope);
    if (legacy == null ||
        await _reviewed(await _database(), scope.key, legacy.sourceHash)) {
      return null;
    }
    return legacy;
  }

  @override
  Future<void> confirmLegacyReview(
    LegacyOrderReview review,
    Set<String> selectedIds,
  ) async {
    final scope = await _requiredScope();
    final current = await _legacy(scope);
    if (current?.sourceHash != review.sourceHash) {
      throw const StorageError('이전 기록이 변경되었습니다. 새로고침 후 다시 검토하세요.');
    }
    if (!current!.orders
        .map((order) => order.id)
        .toSet()
        .containsAll(selectedIds)) {
      throw const StorageError('선택한 주문이 이전 기록에 없습니다.');
    }
    final db = await _database();
    await db.transaction((txn) async {
      if (await _reviewed(txn, scope.key, review.sourceHash)) return;
      for (final order in current.orders.where(
        (order) => selectedIds.contains(order.id),
      )) {
        await _write(txn, scope.key, order, insert: true);
      }
      await txn.insert('legacy_order_reviews', {
        'scope': scope.key,
        'source_hash': review.sourceHash,
        'source_payload': current.sourcePayload,
        'selected_ids': jsonEncode(selectedIds.toList()..sort()),
        'reviewed_at': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }
}
