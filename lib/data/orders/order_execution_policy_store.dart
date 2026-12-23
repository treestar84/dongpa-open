import 'dart:convert';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../domain/orders/order_execution_policy.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../dongpa/dongpa_operating_store.dart';

String newExecutionSessionId() => List.generate(
  32,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

class OrderExecutionPolicyStore {
  const OrderExecutionPolicyStore(this.database);
  final Future<Database> Function() database;
  Future<String> approve(OrderExecutionPolicy policy, String sessionId) async {
    final payload = policy.toJson(), id = operatingDigest(payload);
    await (await database()).transaction((tx) async {
      final checkpoint = await readOperatingCheckpoint(tx, policy.scope);
      final active = await tx.query(
        'dongpa_operating_active',
        where: 'scope = ?',
        whereArgs: [policy.scope],
      );
      if (checkpoint == null ||
          checkpoint.payload['configHash'] != policy.configHash ||
          active.singleOrNull?['checkpoint_id'] != checkpoint.id) {
        throw const BusinessError('실제 원장·설정을 먼저 확인하세요.');
      }
      await tx.insert('order_execution_policies', {
        'scope': policy.scope,
        'id': id,
        'payload': jsonEncode(payload),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await tx.insert(
        'order_execution_policy_active',
        {'scope': policy.scope, 'policy_id': id, 'session_id': sessionId},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    return id;
  }

  Future<void> revoke(String scope, {required String sessionId}) async {
    await (await database()).delete(
      'order_execution_policy_active',
      where: 'scope = ? AND session_id = ?',
      whereArgs: [scope, sessionId],
    );
  }

  Future<void> checkActive(String scope, String id, String session) async {
    final rows = await (await database()).query(
      'order_execution_policy_active',
      where: 'scope = ? AND policy_id = ? AND session_id = ?',
      whereArgs: [scope, id, session],
    );
    if (rows.length != 1) {
      throw const BusinessError('자동 주문 승인이 해제되었거나 복원되었습니다.');
    }
  }
}

/// Called within the same transaction as intent + cash reservation + approval.
Future<void> consumeExecutionPolicy(
  DatabaseExecutor tx,
  String scope,
  TrackedOrder order,
  PolicyOrderApproval approval,
  DateTime now,
) async {
  final active = await tx.query(
    'order_execution_policy_active',
    where: 'scope = ? AND policy_id = ? AND session_id = ?',
    whereArgs: [scope, approval.policyId, approval.sessionId],
  );
  final rows = await tx.query(
    'order_execution_policies',
    where: 'scope = ? AND id = ?',
    whereArgs: [scope, approval.policyId],
  );
  if (active.length != 1 || rows.length != 1) {
    throw const BusinessError('활성 자동 주문 승인이 없습니다.');
  }
  final payload =
      jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
  if (operatingDigest(payload) != approval.policyId) {
    throw const BusinessError('자동 주문 정책 증거가 손상되었습니다.');
  }
  final policy = OrderExecutionPolicy.fromJson(payload);
  policy.validateOrder(order, now);
  final checkpoint = await readOperatingCheckpoint(tx, scope);
  if (policy.scope != scope ||
      checkpoint == null ||
      policy.configHash != checkpoint.payload['configHash'] ||
      approval.operatingCheckpointId != checkpoint.id) {
    throw const BusinessError('자동 주문의 계좌·원장·설정이 달라졌습니다.');
  }
  final usage = await readDailyOrderUsage(tx, scope, order.tradingDate);
  final next = order.side == OrderSide.buy
      ? orderCashCents(approval.price, order.qty)
      : 0;
  if (usage.count >= policy.dailyOrders ||
      usage.buyCents + next > policy.dailyBuyCents) {
    throw const BusinessError('계좌의 일일 주문 건수 또는 매수 원금 한도를 초과합니다.');
  }
}

typedef DailyOrderUsage = ({int count, int buyCents});

Future<DailyOrderUsage> readDailyOrderUsage(
  DatabaseExecutor tx,
  String scope,
  String tradingDate,
) async {
  // Count ALL strategies/manual attempts on this account/day. Re-approving a
  // policy or a failed request never refunds the same day's risk budget.
  final existing = await tx.query(
    'order_journal',
    where: 'scope = ?',
    whereArgs: [scope],
  );
  var count = 0, buyCents = 0;
  for (final row in existing) {
    final j = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    if (j['tradingDate'] != tradingDate) continue;
    count++;
    if (j['side'] == 'buy') {
      buyCents += orderCashCents(
        (j['price'] as num).toString(),
        j['qty'] as int,
      );
    }
  }
  return (count: count, buyCents: buyCents);
}
