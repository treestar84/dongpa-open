import 'dart:convert';
import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../domain/orders/order_account_scope.dart';
import '../dongpa/dongpa_operating_store.dart';
import 'tracked_order_store.dart';

/// Local observed facts only. No account query or order submission capability.
class ExecutionCostCandidate {
  const ExecutionCostCandidate({
    required this.scope,
    required this.execution,
    required this.orderQty,
    required this.currentId,
    required this.costs,
    required this.historyCount,
    this.history = const [],
  });
  final String scope;
  final Map<String, Object?> execution;
  final int orderQty, historyCount;
  final String? currentId;
  final ExecutionCosts? costs;
  final List<(String, ExecutionCosts)> history;
  String get key => execution['execution_key'] as String;
  String get orderId => execution['order_id'] as String;
  String get orderNo => execution['order_no'] as String;
  String get date => execution['trading_date'] as String;
  String get side => execution['side'] as String;
  String get gross => execution['cumulative_gross'] as String;
  int get qty => execution['cumulative_qty'] as int;
  bool get complete => qty > 0 && qty == orderQty;
  String get fingerprint => operatingDigest({
    for (final k in [
      'execution_key',
      'source_digest',
      'order_id',
      'cumulative_qty',
      'cumulative_gross',
    ])
      k: execution[k],
  });
  String? get netUsd => costs == null
      ? null
      : (side == 'buy'
                ? settlementMoney(gross) + costs!.total
                : settlementMoney(gross) - costs!.total)
            .toString();
}

class ExecutionCostStore {
  ExecutionCostStore({
    required this.database,
    required this.scope,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final Future<Database> Function() database;
  final Future<OrderAccountScope?> Function() scope;
  final DateTime Function() clock;
  Future<String> _scope() async =>
      (await scope())?.key ??
      (throw const BusinessError('계좌 설정 후 저장된 체결을 확인하세요.'));
  Future<List<ExecutionCostCandidate>> load() async {
    final key = await _scope();
    return (await database()).transaction((tx) => _load(tx, key));
  }

  Future<List<ExecutionCostCandidate>> _load(
    DatabaseExecutor db,
    String scope,
  ) async {
    final rows = await db.rawQuery(
      'SELECT * FROM actual_execution_events WHERE scope = ? AND seq IN (SELECT MAX(seq) FROM actual_execution_events WHERE scope = ? GROUP BY execution_key) ORDER BY trading_date DESC, seq DESC',
      [scope, scope],
    );
    final result = <ExecutionCostCandidate>[];
    for (final row in rows) {
      if (row['strategy_id'] != 'dongpa_soxl' ||
          row['symbol'] != 'SOXL' ||
          row['exchange'] != 'AMEX' ||
          row['order_id'] == null) {
        continue;
      }
      final orders = await db.query(
        'order_journal',
        where: 'scope = ? AND id = ?',
        whereArgs: [scope, row['order_id']],
      );
      if (orders.length != 1) continue;
      final order = trackedOrderFromJson(
        jsonDecode(orders.single['payload'] as String) as Map<String, dynamic>,
      );
      if (order.strategyId != 'dongpa_soxl' ||
          order.symbol != row['symbol'] ||
          order.exchange != row['exchange'] ||
          order.orderNo != row['order_no'] ||
          order.tradingDate != row['trading_date'] ||
          order.side.name != row['side']) {
        continue;
      }
      final qty = order.qty;
      if (qty <= 0) continue;
      final active = await db.rawQuery(
        'SELECT e.id, e.payload FROM execution_cost_active a JOIN execution_cost_evidence e ON e.scope = a.scope AND e.id = a.evidence_id WHERE a.scope = ? AND a.execution_key = ?',
        [scope, row['execution_key']],
      );
      final history = <(String, ExecutionCosts)>[];
      for (final record in await db.query(
        'execution_cost_evidence',
        where: 'scope = ? AND execution_key = ?',
        whereArgs: [scope, row['execution_key']],
        orderBy: 'rowid DESC',
      )) {
        final payload =
            jsonDecode(record['payload'] as String) as Map<String, dynamic>;
        if (operatingDigest(payload) != record['id']) {
          throw const StorageError('비용 수정 이력이 손상되었습니다.');
        }
        history.add((
          payload['recordedAt'] as String,
          ExecutionCosts.fromJson(
            Map<String, dynamic>.from(payload['costs'] as Map),
          ),
        ));
      }
      ExecutionCosts? costs;
      if (active.isNotEmpty) {
        final p =
            jsonDecode(active.single['payload'] as String)
                as Map<String, dynamic>;
        if (operatingDigest(p) != active.single['id']) {
          throw const StorageError('비용 증거가 손상되었습니다.');
        }
        final c = ExecutionCosts.fromJson(
          Map<String, dynamic>.from(p['costs'] as Map),
        );
        if (p['sourceDigest'] == row['source_digest'] &&
            c.orderId == row['order_id'] &&
            c.filledQty == row['cumulative_qty'] &&
            settlementMoney(c.grossUsd) ==
                settlementMoney(row['cumulative_gross'] as String)) {
          costs = c;
        }
      }
      result.add(
        ExecutionCostCandidate(
          scope: scope,
          execution: Map.unmodifiable(row),
          orderQty: qty,
          currentId: active.isEmpty ? null : active.single['id'] as String,
          costs: costs,
          historyCount: history.length,
          history: List.unmodifiable(history),
        ),
      );
    }
    return result;
  }

  Future<void> save({
    required ExecutionCostCandidate basis,
    required String grossUsd,
    required String commissionUsd,
    required String secUsd,
    required String otherUsd,
    required String evidence,
    required bool confirmed,
  }) async {
    final key = await _scope();
    if (!confirmed || key != basis.scope || !basis.complete) {
      throw const BusinessError('계좌·전량 체결·실제 명세 확인이 필요합니다.');
    }
    final costs = ExecutionCosts(
      orderId: basis.orderId,
      date: basis.date,
      filledQty: basis.qty,
      grossUsd: settlementMoney(grossUsd).toString(),
      commissionUsd: settlementMoney(commissionUsd).toString(),
      secUsd: settlementMoney(secUsd).toString(),
      otherUsd: settlementMoney(otherUsd).toString(),
      source: ExecutionCostSource.brokerStatement,
      evidence: evidence.trim(),
    );
    if (costs.evidence.isEmpty ||
        costs.evidence.length > 200 ||
        costs.evidence.contains(RegExp(r'[\r\n]')) ||
        settlementMoney(costs.grossUsd) != settlementMoney(basis.gross) ||
        settlementMoney(costs.grossUsd) <= Decimal.zero ||
        costs.total > settlementMoney(costs.grossUsd)) {
      throw const BusinessError(
        '명세 총대금·비용·증빙 참조를 확인하세요. 관측 대금과 다르면 자동 연결할 수 없습니다.',
      );
    }
    await (await database()).transaction((tx) async {
      final candidates = await _load(tx, key);
      final current = candidates.where((c) => c.key == basis.key).firstOrNull;
      if (current == null ||
          !current.complete ||
          current.fingerprint != basis.fingerprint) {
        throw const BusinessError('체결 증거가 변경되었습니다. 다시 읽고 확인하세요.');
      }
      if (current.costs != null &&
          operatingDigest(current.costs!.toJson()) ==
              operatingDigest(costs.toJson())) {
        return;
      }
      if (current.currentId != basis.currentId) {
        throw const BusinessError('다른 비용 확인이 먼저 저장되었습니다. 다시 읽으세요.');
      }
      final payload = {
        'entryMethod': 'manualStatementReview',
        'executionKey': basis.key,
        'sourceDigest': basis.execution['source_digest'],
        'orderNo': basis.orderNo,
        'side': basis.side,
        'costs': costs.toJson(),
        'recordedAt': clock().toUtc().toIso8601String(),
        'parentId': current.currentId,
      };
      final id = operatingDigest(payload);
      await tx.insert('execution_cost_evidence', {
        'scope': key,
        'id': id,
        'execution_key': basis.key,
        'payload': jsonEncode(payload),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await tx.insert('execution_cost_active', {
        'scope': key,
        'execution_key': basis.key,
        'evidence_id': id,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}
