import '../../domain/account/account_models.dart';
import 'dart:convert';
import 'package:decimal/decimal.dart';
import '../../domain/orders/broker_cost_statement.dart';
import '../../domain/orders/broker_cost_matching.dart';
import '../../domain/orders/broker_order_outcome.dart';
import '../../domain/orders/order_execution_policy.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import 'dongpa_day_settlement.dart';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../core/time.dart';
import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/dongpa/dongpa_holding_adjustment.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/order_account_scope.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../../domain/orders/broker_reservation.dart';
import '../orders/broker_observation_store.dart';
import '../orders/tracked_order_store.dart';
import 'dongpa_operating_plan.dart';
import 'dongpa_operating_evidence_schema.dart';

part 'dongpa_automatic_close.dart';
part 'dongpa_line_dispositions.dart';
part 'dongpa_cash_movements.dart';

String operatingDigest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Only material account facts; mark-to-market changes do not invalidate cash
/// and quantity, but any execution correction does (separate execution digest).
String operatingAccountDigest(
  BrokerObservation observation, {
  double? cashUsd,
}) {
  final positions =
      observation.balance.positions
          .map((p) => [p.symbol, p.exchange, p.currency, p.qty, p.avgPrice])
          .toList()
        ..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
  return operatingDigest([cashUsd ?? observation.balance.cashUsd, positions]);
}

DateTime lastCompletedOperatingDay(DateTime now) {
  var date = DateTime(now.year, now.month, now.day);
  if (date.year < 2024 || date.year > NyseCalendarStore.lastCoveredYear) {
    throw const BusinessError('거래소 달력 지원 범위를 벗어났습니다.');
  }
  if (now.hour * 60 + now.minute < NyseCalendarStore.closeMinute(date) ||
      !isTradingDay(date, NyseCalendarStore.holidays)) {
    date = prevTradingDay(date, NyseCalendarStore.holidays);
  }
  return date;
}

class DongpaOperatingCheckpoint {
  DongpaOperatingCheckpoint({required this.id, required this.payload});
  final String id;
  final Map<String, dynamic> payload;
  ({String date, String realized, String fees})? get settledReturn {
    final settlement =
        (payload['automaticClose'] as Map?)?['settlement'] as Map?;
    if (settlement == null) return null;
    return (
      date: state.asOf,
      realized: settlementMoney(
        settlement['realizedUsd'] as String,
        signed: true,
      ).toString(),
      fees: settlementMoney(settlement['feesUsd'] as String).toString(),
    );
  }

  DongpaOperatingState get state => DongpaOperatingState.fromJson(
    Map<String, dynamic>.from(payload['state'] as Map),
  );
}

class DongpaOperatingReviewBasis {
  const DongpaOperatingReviewBasis(
    this.observation,
    this.digest,
    this.revision, {
    required this.scope,
    required this.checkpoint,
  });
  final String scope;
  final DongpaOperatingCheckpoint? checkpoint;
  final BrokerObservation observation;
  final String digest;
  final int revision;
}

class DongpaOperatingStore {
  DongpaOperatingStore({
    required this.scope,
    required this.database,
    DateTime Function()? clock,
  }) : clock = clock ?? nowEt;
  final Future<OrderAccountScope?> Function() scope;
  final Future<Database> Function() database;
  final DateTime Function() clock;

  Future<String> _scope() async =>
      (await scope())?.key ?? (throw const BusinessError('연결된 계좌가 없습니다.'));
  Future<DongpaOperatingCheckpoint?> latest() async {
    final account = await scope();
    if (account == null) return null;
    return readOperatingCheckpoint(await database(), account.key);
  }

  /// The exact plan saved when this order was admitted, including older orders.
  Future<({DongpaOperatingLine line, double previousClose, DongpaMode mode})?>
  sourceForOrder(String orderId) async {
    final account = await scope();
    if (account == null) return null;
    final links = await (await database()).query(
      'dongpa_operating_order_links',
      columns: ['plan_payload', 'line_id'],
      where: 'scope = ? AND order_id = ?',
      whereArgs: [account.key, orderId],
    );
    if (links.isEmpty) return null;
    final link = links.single;
    final plan =
        jsonDecode(link['plan_payload'] as String) as Map<String, dynamic>;
    final line = (plan['lines'] as List)
        .map(
          (l) =>
              DongpaOperatingLine.fromJson(Map<String, dynamic>.from(l as Map)),
        )
        .singleWhere((line) => line.id == link['line_id']);
    return (
      line: line,
      previousClose: (plan['previousClose'] as num).toDouble(),
      mode: DongpaMode.values.byName(plan['mode'] as String),
    );
  }

  Future<DongpaOperatingReviewBasis> reviewBasis() async {
    final key = await _scope();
    return (await database()).transaction((txn) async {
      final row = await _latestObservation(txn, key);
      final observation = BrokerObservation.fromJson(
        jsonDecode(row['payload'] as String) as Map<String, dynamic>,
      );
      _fresh(observation, clock());
      return DongpaOperatingReviewBasis(
        observation,
        row['digest'] as String,
        await _revision(txn, key),
        scope: key,
        checkpoint: await readOperatingCheckpoint(txn, key),
      );
    });
  }

  /// Explicit attestation closes only receipted orders after the operator has
  /// verified their terminal status at the broker. Absence alone proves nothing.
  Future<void> confirm({
    required DongpaOperatingReviewBasis basis,
    required DongpaOperatingState state,
    required DongpaConfig config,
    required bool costsAndAllocationConfirmed,
    required bool terminalOrdersConfirmed,
  }) async {
    DongpaOperatingState.fromJson(state.toJson());
    if (!costsAndAllocationConfirmed || !terminalOrdersConfirmed) {
      throw const BusinessError('실제 비용·자산 배정과 주문 종료를 모두 확인하세요.');
    }
    final key = await _scope();
    final now = clock();
    if (state.asOf != dateCompact(lastCompletedOperatingDay(now)) ||
        config.seedSplit > DongpaOperatingState.maxRecordedLots ||
        config.seedSplit <= 0) {
      throw const BusinessError('마지막 완료 거래일과 회차 수를 확인하세요.');
    }
    await (await database()).transaction((txn) async {
      final row = await _latestObservation(txn, key);
      if (basis.scope != key ||
          (await readOperatingCheckpoint(txn, key))?.id !=
              basis.checkpoint?.id ||
          row['digest'] != basis.digest ||
          await _revision(txn, key) != basis.revision) {
        throw const BusinessError('확인 중 계좌 기록이 바뀌었습니다. 다시 대사하세요.');
      }
      final observation = BrokerObservation.fromJson(
        jsonDecode(row['payload'] as String) as Map<String, dynamic>,
      );
      _fresh(observation, now);
      requireResolvedOperatingReservations(observation);
      if (!observation.balance.cashUsdVerified) {
        throw const BusinessError(
          'USD 예수금이 미확인입니다. 한투 앱의 실제 잔액과 계좌 조회 상태를 확인하세요. RP 평가금액은 배정 현금으로 사용할 수 없습니다.',
        );
      }
      if (observation.pending.isNotEmpty ||
          observation.fills.any(
            (f) => f.tradingDate!.compareTo(state.asOf) > 0,
          )) {
        throw const BusinessError('미체결 또는 기준일 이후 체결이 있습니다. 거래 종료 후 확인하세요.');
      }
      final actualQty = confirmedSoxlShares(observation.balance);
      if (actualQty != state.holdingQty + state.outsideQty) {
        throw BusinessError(
          'SOXL 수량 불일치: 실제 계좌 $actualQty주 / 입력한 동파 ${state.holdingQty}주 + 동파 외 ${state.outsideQty}주. '
          '실제 체결·남은 회차를 대조하세요. 시뮬레이션 수량으로 되돌리거나 차이를 없애기 위한 주문을 하지 않습니다.',
        );
      }
      if (state.cash > observation.balance.cashUsd) {
        throw BusinessError(
          '현금 배정 초과: 동파 배정 USD ${state.cash.toStringAsFixed(2)} / 실제 계좌 USD ${observation.balance.cashUsd.toStringAsFixed(2)}. '
          'RP 평가금액은 현금이 아닙니다. RP 매도 완료·USD 잔액을 확인한 뒤 배정 금액을 대조하세요.',
        );
      }
      final orders = await _orders(txn, key);
      for (final order in orders.where(
        (o) =>
            o.phase == OrderPhase.submitted ||
            o.phase == OrderPhase.partiallyFilled,
      )) {
        if (order.orderNo == null || order.orderNo!.isEmpty) {
          throw const BusinessError('접수번호가 없는 결과불명 주문은 수동 확인으로 종결할 수 없습니다.');
        }
        // Do not relabel another strategy's unresolved order using a SOXL form.
        if (order.strategyId != 'dongpa_soxl' || order.symbol != 'SOXL') {
          throw const BusinessError('다른 전략의 미종결 주문을 먼저 확인하세요.');
        }
        final fill = observation.fills
            .where(
              (f) =>
                  f.orderNo == order.orderNo &&
                  f.tradingDate == order.tradingDate &&
                  f.symbol == order.symbol &&
                  f.exchange == order.exchange &&
                  f.side == order.side.name,
            )
            .singleOrNull;
        if (fill != null && !isKnownBrokerFill(orders, fill)) {
          throw const BusinessError(
            '체결 명세와 원주문의 수량 또는 소유권이 다릅니다. 주문 내역을 다시 대조하세요.',
          );
        }
        final filled =
            fill != null &&
            Decimal.parse(fill.filledQty) == Decimal.fromInt(order.qty);
        final closed = order.transition(
          filled ? OrderPhase.filled : OrderPhase.cancelled,
          now,
          note: filled
              ? '[운용확인] 증권사 명세에서 ${order.qty}주 전량 체결 확인. ${state.note}'
              : '[운용확인] ${fill == null ? "" : "누적 체결 ${fill.filledQty}주. "}사용자가 브로커 잔여 주문 종료를 확인함. 취소 요청을 전송한 기록이 아님. ${state.note}',
        );
        final payload = jsonEncode(trackedOrderToJson(closed));
        await txn.update(
          'order_journal',
          {'phase': closed.phase.name, 'payload': payload},
          where: 'scope = ? AND id = ?',
          whereArgs: [key, order.id],
        );
        await txn.insert('order_journal_events', {
          'scope': key,
          'order_id': order.id,
          'payload': payload,
        });
      }
      // The fresh balance and explicit terminal review replace old reservations.
      await txn.update(
        'order_cash_reservations',
        {'released': 1},
        where: 'scope = ?',
        whereArgs: [key],
      );
      await txn.insert('order_funding_state', {
        'scope': key,
        'revision': 0,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.rawUpdate(
        'UPDATE order_funding_state SET revision = revision + 1 WHERE scope = ?',
        [key],
      );
      final payload = <String, dynamic>{
        'state': state.toJson(),
        'configHash': operatingDigest(config.toJson()),
        'config': config.toJson(),
        'sourceDigest': basis.digest,
        'accountDigest': operatingAccountDigest(observation),
        'executionDigest': await _executionDigest(txn, key),
        'at': now.toUtc().toIso8601String(),
        'holdKeys': await _holdKeys(txn, key),
        'fillKeys': observation.fills.map(reconcileKeyForFill).toList(),
      };
      final id = operatingDigest(payload);
      await txn.insert(
        'dongpa_operating_checkpoints',
        {
          'scope': key,
          'id': id,
          'created_at': payload['at'],
          'payload': jsonEncode(payload),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await txn.insert('dongpa_operating_active', {
        'scope': key,
        'checkpoint_id': id,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      // A manually changed opening basis needs a fresh automatic order approval.
      await txn.delete(
        'order_execution_policy_active',
        where: 'scope = ?',
        whereArgs: [key],
      );
      await txn.delete(
        'dongpa_operating_plans',
        where: 'scope = ?',
        whereArgs: [key],
      );
    });
  }

  Future<bool> readyForReviewedBuy() async {
    final key = await _scope();
    return (await database()).transaction((txn) async {
      try {
        await requireCurrentOperatingCheckpoint(txn, key, clock());
        return true;
      } on BusinessError {
        return false;
      }
    });
  }

  Future<List<DongpaOperatingLine>> savePlan({
    required DongpaConfig config,
    required String tradingDate,
    required double previousClose,
    required DongpaMode mode,
    String? marketDataDigest,
  }) async {
    final key = await _scope();
    return (await database()).transaction((txn) async {
      final checkpoint = await requireCurrentOperatingCheckpoint(
        txn,
        key,
        clock(),
      );
      if (checkpoint.payload['configHash'] !=
          operatingDigest(config.toJson())) {
        throw const BusinessError('동파 설정이 변경되었습니다. 실제 운용 상태를 다시 확인하세요.');
      }
      final date = parseTradingDate(tradingDate);
      if (date.year < 2024 || date.year > NyseCalendarStore.lastCoveredYear) {
        throw const BusinessError('거래소 달력 지원 범위를 벗어났습니다.');
      }
      final lines = buildDongpaOperatingPlan(
        state: checkpoint.state,
        config: config,
        tradingDate: tradingDate,
        previousClose: previousClose,
        mode: mode,
        holidays: NyseCalendarStore.holidays,
      );
      final prior = await txn.query(
        'dongpa_operating_plans',
        where: 'scope = ?',
        whereArgs: [key],
      );
      Map? skips;
      if (prior.isNotEmpty && prior.single['checkpoint_id'] == checkpoint.id) {
        final saved = jsonDecode(prior.single['payload'] as String) as Map;
        final linked = await txn.query(
          'dongpa_operating_order_links',
          where: 'scope = ? AND checkpoint_id = ?',
          whereArgs: [key, checkpoint.id],
        );
        final dispositions = await txn.query(
          'dongpa_line_dispositions',
          where: 'scope = ? AND checkpoint_id = ?',
          whereArgs: [key, checkpoint.id],
        );
        if (linked.isNotEmpty || dispositions.isNotEmpty) {
          if (saved['date'] != tradingDate ||
              saved['previousClose'] != previousClose ||
              saved['mode'] != mode.name ||
              operatingDigest(saved['lines']) !=
                  operatingDigest(lines.map((l) => l.toJson()).toList())) {
            throw const BusinessError('이미 접수 또는 미매수 확인한 계획은 변경할 수 없습니다.');
          }
          await txn.update(
            'dongpa_operating_plans',
            {'created_at': clock().toUtc().toIso8601String()},
            where: 'scope = ?',
            whereArgs: [key],
          );
          return lines;
        }
        if (saved['skippedLines'] is Map) {
          if (saved['date'] != tradingDate ||
              saved['previousClose'] != previousClose ||
              saved['mode'] != mode.name ||
              operatingDigest(saved['lines']) !=
                  operatingDigest(lines.map((l) => l.toJson()).toList())) {
            throw const BusinessError('미집행 정책이 고정된 주문 계획이 변경되었습니다.');
          }
          skips = saved['skippedLines'] as Map;
        }
      }
      await txn.insert('dongpa_operating_plans', {
        'scope': key,
        'checkpoint_id': checkpoint.id,
        'created_at': clock().toUtc().toIso8601String(),
        'payload': jsonEncode({
          'date': tradingDate,
          'skippedLines': ?skips,
          'previousClose': previousClose,
          'mode': mode.name,
          'marketDataDigest': marketDataDigest,
          'lines': lines.map((l) => l.toJson()).toList(),
        }),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final row = (await txn.query(
        'dongpa_operating_plans',
        where: 'scope = ?',
        whereArgs: [key],
      )).single;
      await archiveOperatingPlan(
        txn,
        scope: key,
        checkpointId: checkpoint.id,
        payload: row['payload'] as String,
        createdAt: row['created_at'] as String,
      );
      return lines;
    });
  }
}

Future<DongpaOperatingCheckpoint?> readOperatingCheckpoint(
  DatabaseExecutor db,
  String scope,
) async {
  final rows = await db.query(
    'dongpa_operating_checkpoints',
    where: 'scope = ?',
    whereArgs: [scope],
    orderBy: 'created_at DESC, rowid DESC',
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final payload =
      jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
  if (operatingDigest(payload) != rows.single['id']) {
    throw const FormatException('운용 확인 원장 증거가 일치하지 않습니다.');
  }
  DongpaOperatingState.fromJson(
    Map<String, dynamic>.from(payload['state'] as Map),
  );
  return DongpaOperatingCheckpoint(
    id: rows.single['id'] as String,
    payload: payload,
  );
}

Future<Map<String, Object?>> _latestObservation(
  DatabaseExecutor db,
  String scope,
) async {
  final rows = await db.query(
    'broker_observations',
    where: 'scope = ?',
    whereArgs: [scope],
    orderBy: 'observed_at DESC, rowid DESC',
    limit: 1,
  );
  if (rows.isEmpty) throw const BusinessError('계좌를 먼저 대사하세요.');
  return rows.single;
}

void _fresh(BrokerObservation observation, DateTime now) {
  final age = now.difference(observation.observedAt);
  if (age.isNegative || age >= const Duration(minutes: 5)) {
    throw const BusinessError('계좌 조회가 만료되었습니다. 다시 대사하세요.');
  }
}

Future<int> _revision(DatabaseExecutor db, String scope) async {
  final rows = await db.query(
    'order_funding_state',
    where: 'scope = ?',
    whereArgs: [scope],
  );
  return rows.isEmpty ? 0 : rows.single['revision'] as int;
}

Future<List<TrackedOrder>> _orders(DatabaseExecutor db, String scope) async =>
    (await db.query('order_journal', where: 'scope = ?', whereArgs: [scope]))
        .map(
          (r) => trackedOrderFromJson(
            jsonDecode(r['payload'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
Future<List<String>> _holdKeys(DatabaseExecutor db, String scope) async =>
    (await db.query(
      'execution_review_holds',
      columns: ['evidence_key'],
      where: 'scope = ?',
      whereArgs: [scope],
      orderBy: 'evidence_key',
    )).map((r) => r['evidence_key'] as String).toList();
Future<String> _executionDigest(DatabaseExecutor db, String scope) async {
  // Source observations can be rebuilt on restore without granting permission.
  final rows = await db.rawQuery(
    'SELECT execution_key, cumulative_qty, cumulative_gross FROM actual_execution_events WHERE scope = ? AND seq IN (SELECT MAX(seq) FROM actual_execution_events WHERE scope = ? GROUP BY execution_key) ORDER BY execution_key',
    [scope, scope],
  );
  return operatingDigest(rows);
}

Future<DongpaOperatingCheckpoint> requireCurrentOperatingCheckpoint(
  DatabaseExecutor db,
  String scope,
  DateTime now,
) async {
  final checkpoint = await readOperatingCheckpoint(db, scope);
  final active = await db.query(
    'dongpa_operating_active',
    where: 'scope = ?',
    whereArgs: [scope],
  );
  if (checkpoint == null ||
      active.isEmpty ||
      active.single['checkpoint_id'] != checkpoint.id) {
    throw const BusinessError('실제 회차·잔액 확인이 필요합니다. 복원한 원장은 재확인해야 합니다.');
  }
  final row = await _latestObservation(db, scope);
  final observation = BrokerObservation.fromJson(
    jsonDecode(row['payload'] as String) as Map<String, dynamic>,
  );
  _fresh(observation, now);
  requireResolvedOperatingReservations(observation);
  if (!observation.balance.cashUsdVerified) {
    throw const BusinessError('USD 예수금이 미확인입니다. 계좌를 재조회하고 실제 잔액을 확인하세요.');
  }
  final orders = await _orders(db, scope);
  final links = await db.query(
    'dongpa_operating_order_links',
    where: 'scope = ? AND checkpoint_id = ?',
    whereArgs: [scope, checkpoint.id],
  );
  final linkedIds = links.map((r) => r['order_id']).toSet();
  bool knownPending(
    String no,
    String? date,
    String symbol,
    String exchange,
    String side,
    String qty,
    double price,
  ) => orders.any(
    (o) =>
        linkedIds.contains(o.id) &&
        o.orderNo == no &&
        o.tradingDate == date &&
        o.symbol == symbol &&
        o.exchange == exchange &&
        o.side.name == side &&
        o.qty == double.tryParse(qty) &&
        o.price == price &&
        o.phase == OrderPhase.submitted,
  );
  if (observation.pending.any(
    (p) =>
        double.parse(p.remainingQty) != double.parse(p.qty) ||
        !knownPending(
          p.orderNo,
          p.tradingDate,
          p.symbol,
          p.exchange,
          p.side,
          p.qty,
          p.price,
        ),
  )) {
    throw const BusinessError(
      '부분 체결 또는 현재 동파 주문표와 연결되지 않은 미체결 주문이 있습니다. 증권사에서 체결·잔여 주문 종료를 확인한 뒤 실제 회차·잔액을 다시 확인하세요. 자동 재주문하지 않습니다.',
    );
  }
  final cashBatch = await _cashMovementBatch(db, scope, checkpoint.id);
  double? normalizedCash;
  if (cashBatch != null) {
    final prior = (await db.query(
      'broker_observations',
      where: 'scope = ? AND digest = ?',
      whereArgs: [scope, checkpoint.payload['sourceDigest']],
    )).single;
    final opening = _observation(prior);
    final outside = _outsideAfterMovements(
      checkpoint,
      opening,
      observation,
      cashBatch,
    );
    normalizedCash =
        (settlementMoney(observation.balance.cashUsd.toString()) -
                outside +
                settlementMoney(opening.balance.cashUsd.toString()) -
                settlementMoney(checkpoint.state.cash.toString()))
            .toDouble();
  }
  if (operatingAccountDigest(observation, cashUsd: normalizedCash) !=
      checkpoint.payload['accountDigest']) {
    throw BusinessError(
      '확인 원장 이후 실제 계좌의 현금 또는 보유 내역이 바뀌었습니다. 현재 USD 예수금 ${observation.balance.cashUsd.toStringAsFixed(2)}. '
      'RP 매도·이자·입출금·외부 거래도 변경 원인이 될 수 있습니다. 원복으로 실제 거래를 취소할 수 없습니다. 실제 회차·잔액 확인에서 현재 내역과 동파 배정을 다시 대조하세요.',
    );
  }
  if (await _executionDigest(db, scope) !=
      checkpoint.payload['executionDigest']) {
    throw const BusinessError(
      '확인 원장 이후 새 체결 또는 체결 정정 기록이 있습니다. 실제 수량·취득원가·비용을 대조하고 실제 회차·잔액을 다시 확인하세요.',
    );
  }
  if (!(checkpoint.payload['holdKeys'] as List).toSet().containsAll(
    await _holdKeys(db, scope),
  )) {
    throw const BusinessError(
      '확인 원장 이후 새로운 거래 검토 보류가 생겼습니다. 미체결·외부/부분 체결 내역을 확인하고 실제 회차·잔액을 다시 확인하세요.',
    );
  }
  if (orders.any(
    (o) =>
        o.phase == OrderPhase.partiallyFilled ||
        (o.phase == OrderPhase.submitted &&
            (o.orderNo == null ||
                o.orderNo!.isEmpty ||
                !linkedIds.contains(o.id) ||
                !observation.pending.any(
                  (p) =>
                      p.orderNo == o.orderNo &&
                      p.tradingDate == o.tradingDate &&
                      p.symbol == o.symbol &&
                      p.exchange == o.exchange &&
                      p.side == o.side.name,
                ))),
  )) {
    throw const BusinessError('미종결 주문을 먼저 확인하세요.');
  }
  return checkpoint;
}

void requireResolvedOperatingReservations(BrokerObservation observation) {
  if (observation.reservations.any(
    (r) =>
        !const {
          ReservationMatchKind.observed,
          ReservationMatchKind.cancelledBeforeForwarding,
          ReservationMatchKind.actualOrderTerminated,
        }.contains(
          matchReservation(
            r,
            fills: observation.fills,
            pending: observation.pending,
            outcomes: observation.reservationOutcomes,
          ).kind,
        ),
  )) {
    throw const BusinessError(
      '미전달 또는 실제 주문·체결 연결이 미확인인 예약이 있습니다. 예약 내역을 재조회하고 사람의 확인을 거쳐야 합니다.',
    );
  }
}

/// Called inside the intent/approval/reservation transaction. Restoring or
/// replacing a checkpoint cannot reset a consumed daily line.
Future<void> linkOperatingOrder(
  DatabaseExecutor db,
  String scope,
  TrackedOrder order,
  ManualOrderApproval approval,
  DateTime now,
) async {
  if (order.strategyId != 'dongpa_soxl') return;
  if (await readOperatingCheckpoint(db, scope) == null) return;
  final checkpoint = await requireCurrentOperatingCheckpoint(db, scope, now);
  final rows = await db.query(
    'dongpa_operating_plans',
    where: 'scope = ?',
    whereArgs: [scope],
  );
  if (rows.isEmpty || rows.single['checkpoint_id'] != checkpoint.id) {
    throw const BusinessError('실제 운용 주문표를 새로 확인하세요.');
  }
  final age = now.difference(
    DateTime.parse(rows.single['created_at'] as String),
  );
  final payload =
      jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
  final lines = (payload['lines'] as List).map(
    (l) => DongpaOperatingLine.fromJson(Map<String, dynamic>.from(l as Map)),
  );
  final matches = lines
      .where(
        (l) =>
            l.side == order.side.name &&
            l.qty == order.qty &&
            l.price == order.price &&
            l.method == order.method &&
            (approval.operatingLineId == null ||
                approval.operatingLineId == l.id),
      )
      .toList();
  if (age.isNegative ||
      age >= const Duration(minutes: 2) ||
      payload['date'] != order.tradingDate ||
      order.symbol != 'SOXL' ||
      order.exchange != 'AMEX' ||
      matches.length != 1 ||
      (approval.operatingCheckpointId != null &&
          approval.operatingCheckpointId != checkpoint.id)) {
    throw const BusinessError('실제 원장의 다음 거래일 주문과 승인 조건이 다릅니다. 다시 확인하세요.');
  }
  if ((payload['skippedLines'] as Map? ?? {}).containsKey(matches.single.id)) {
    throw const BusinessError('정책으로 미집행한 매수 계획입니다. 같은 날 다시 전송하지 않습니다.');
  }
  if ((await db.query(
    'dongpa_line_dispositions',
    where: 'scope = ? AND trading_date = ? AND line_id = ?',
    whereArgs: [scope, order.tradingDate, matches.single.id],
  )).isNotEmpty) {
    throw const BusinessError('미제출로 확인한 매수입니다. 같은 날 다시 전송하지 않습니다.');
  }
  if (scope.startsWith('kis:')) {
    final opposite = await db.query(
      'actual_execution_events',
      where: 'scope = ? AND trading_date = ? AND symbol = ? AND side != ?',
      whereArgs: [scope, order.tradingDate, 'SOXL', order.side.name],
      limit: 1,
    );
    final prior = await _orders(db, scope);
    if (opposite.isNotEmpty ||
        prior.any(
          (o) =>
              o.tradingDate == order.tradingDate &&
              o.symbol == 'SOXL' &&
              o.side != order.side &&
              o.phase != OrderPhase.rejected &&
              o.phase != OrderPhase.expired,
        )) {
      throw const BusinessError('KIS 동일 거래일·종목 반대 방향 주문이 있어 전송을 중단합니다.');
    }
  }
  final used = await db.query(
    'dongpa_operating_order_links',
    where: 'scope = ? AND trading_date = ? AND line_id = ?',
    whereArgs: [scope, order.tradingDate, matches.single.id],
  );
  if (used.isNotEmpty) {
    throw const BusinessError('이미 제출한 거래일·회차 주문입니다. 자동 재주문하지 않습니다.');
  }
  await db.insert('dongpa_operating_order_links', {
    'scope': scope,
    'order_id': order.id,
    'checkpoint_id': checkpoint.id,
    'trading_date': order.tradingDate,
    'line_id': matches.single.id,
    'plan_payload': rows.single['payload'],
    'plan_created_at': rows.single['created_at'],
  });
}
