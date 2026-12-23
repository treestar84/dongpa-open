import '../policy/account_policy_backup.dart';
import 'cancellation_journal.dart';
import '../../core/trading_date.dart';
import 'execution_cost_backup.dart';
import '../../domain/orders/order_execution_policy.dart';
import 'dart:convert';
import '../dongpa/dongpa_rehearsal_store.dart';

import 'package:sqflite/sqflite.dart';
import 'package:crypto/crypto.dart';

import '../../core/error.dart';
import 'tracked_order_store.dart';
import 'broker_observation_store.dart';
import '../../domain/orders/manual_order_approval.dart';
import 'execution_review_migration.dart';
import 'actual_execution_ledger.dart';
import '../dongpa/dongpa_operating_store.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/orders/broker_reservation.dart';
import '../dongpa/dongpa_operating_evidence_schema.dart';

/// Logical transaction snapshot, including unassigned migration evidence.
/// Never copy a live WAL database file by itself.
class OrderJournalBackup {
  static Future<Map<String, Object?>> export(Database db) => db.transaction(
    (txn) async => {
      'version': 13,
      'cancellations': await txn.query(CancellationJournal.table),
      'accountPolicies': await txn.query('account_policy_documents'),
      'planArchive': await txn.query('dongpa_plan_archive'),
      'lineDispositions': await txn.query('dongpa_line_dispositions'),
      'cashMovementBatches': await txn.query(
        'dongpa_cash_movement_batches',
        orderBy: 'rowid ASC',
      ),
      'executionPolicies': await txn.query('order_execution_policies'),
      'costBatches': await txn.query('broker_cost_batches'),
      'executionCosts': await txn.query('execution_cost_evidence'),
      'rehearsals': await exportRehearsals(txn),
      'orders': await txn.query('order_journal'),
      'events': await txn.query(
        'order_journal_events',
        columns: ['scope', 'order_id', 'payload'],
      ),
      'reviews': await txn.query('legacy_order_reviews'),
      'observations': await txn.query('broker_observations'),
      'approvals': await txn.query('order_approvals'),
      'reservations': await txn.query('order_cash_reservations'),
      'executionReviews': await txn.query('execution_review_holds'),
      'operatingCheckpoints': await txn.query('dongpa_operating_checkpoints'),
      'operatingLinks': await txn.query('dongpa_operating_order_links'),
    },
  );

  static void validate(Map<String, dynamic> snapshot) {
    if (!const [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
    ].contains(snapshot['version'])) {
      throw const StorageError('지원하지 않는 주문 DB 백업 버전입니다.');
    }
    if (snapshot['version'] != 13 &&
        (snapshot['cancellations'] as List? ?? []).isNotEmpty) {
      throw const StorageError('취소 기록은 버전 13 백업이 필요합니다.');
    }
    validateAccountPolicyBackup(snapshot);
    if ((snapshot['version'] as int) < 11 &&
        ['orders', 'events'].any(
          (key) => (snapshot[key] as List? ?? []).any((r) {
            final j = jsonDecode(r['payload'] as String) as Map;
            return j.containsKey('isReservation') ||
                j.containsKey('reservationReceiptDate') ||
                j.containsKey('reservationReceiptNo');
          }),
        )) {
      throw const StorageError('예약 전송 기록에는 version11 백업이 필요합니다.');
    }
    if ((snapshot['version'] as int) < 10 &&
        ((snapshot['observations'] as List? ?? []).any((r) {
              final j = jsonDecode(r['payload'] as String) as Map;
              return j['reservationsChecked'] == true ||
                  (j['reservations'] as List? ?? []).isNotEmpty ||
                  (j['reservationOutcomes'] as List? ?? []).isNotEmpty;
            }) ||
            (snapshot['lineDispositions'] as List? ?? []).any(
              (r) => (r['line_id'] as String).startsWith('sell:'),
            ))) {
      throw const StorageError('예약·매도 미제출 증거에는 version10 백업이 필요합니다.');
    }
    if ((snapshot['version'] as int) >= 9) {
      validateOperatingEvidenceBackup(snapshot);
      validateCashMovementBackup(snapshot);
    } else if ((snapshot['lineDispositions'] as List? ?? []).isNotEmpty ||
        (snapshot['cashMovementBatches'] as List? ?? []).isNotEmpty ||
        (snapshot['operatingCheckpoints'] as List? ?? []).any(
          (r) =>
              ((jsonDecode(r['payload'] as String) as Map)['automaticClose']
                          as Map? ??
                      {})
                  .keys
                  .any(
                    const {'dispositionIds', 'cashMovementBatchId'}.contains,
                  ),
        )) {
      throw const StorageError('실제 미제출 증거에는 version9 백업이 필요합니다.');
    }
    if ((snapshot['version'] as int) >= 8) {
      for (final r in snapshot['executionPolicies'] as List) {
        final j = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
        final policy = OrderExecutionPolicy.fromJson(j);
        if (policy.scope != r['scope'] || operatingDigest(j) != r['id']) {
          throw const StorageError('자동 주문 정책 범위 오류');
        }
      }
    }
    if ((snapshot['version'] as int) >= 5) {
      validateRehearsals(
        Map<String, dynamic>.from(snapshot['rehearsals'] as Map),
      );
    }
    for (final key in [
      'orders',
      'events',
      'reviews',
      if (snapshot['version'] == 13) 'cancellations',
      if (snapshot['version'] != 1) 'observations',
      if ((snapshot['version'] as int) >= 4) ...[
        'operatingCheckpoints',
        'operatingLinks',
      ],
      if ((snapshot['version'] as int) >= 3) ...[
        'approvals',
        'reservations',
        'executionReviews',
      ],
    ]) {
      if (snapshot[key] is! List) {
        throw const StorageError('주문 DB 백업 목록이 손상되었습니다.');
      }
      for (final raw in snapshot[key] as List) {
        if (raw is! Map ||
            raw['scope'] is! String ||
            !RegExp(
              r'^(kis|kiwoom):(live|mock|paper):[a-f0-9]{64}$',
            ).hasMatch(raw['scope'] as String)) {
          throw const StorageError('주문 DB 백업의 계좌 범위가 잘못되었습니다.');
        }
        if (key == 'cancellations') {
          final qty = raw['quantity'], receipt = raw['receipt'];
          if (!(raw['scope'] as String).contains(':live:') ||
              !['trade_date', 'exchange', 'symbol', 'order_no', 'at'].every(
                (k) => raw[k] is String && (raw[k] as String).trim().isNotEmpty,
              ) ||
              qty is! int ||
              qty <= 0 ||
              DateTime.tryParse(raw['at']) == null ||
              (receipt != null &&
                  (receipt is! String || receipt.trim().isEmpty))) {
            throw const StorageError('취소 요청 기록이 손상되었습니다.');
          }
          parseTradingDate(raw['trade_date']);
          continue;
        }
        if (key == 'operatingCheckpoints') {
          final payload =
              jsonDecode(raw['payload'] as String) as Map<String, dynamic>;
          if (payload['automaticClose'] != null &&
              (snapshot['version'] as int) < 7) {
            throw const StorageError('자동 정산 증거는 비용 API 백업을 포함해야 합니다.');
          }
          if (payload['automaticClose'] is Map &&
              ((payload['automaticClose'] as Map)['plan']
                      as Map)['skippedLines'] !=
                  null &&
              (snapshot['version'] as int) < 8) {
            throw const StorageError('미집행 정책 증거는 정책 백업이 필요합니다.');
          }
          DongpaOperatingState.fromJson(
            Map<String, dynamic>.from(payload['state'] as Map),
          );
          if (operatingDigest(payload) != raw['id'] ||
              payload['at'] != raw['created_at'] ||
              DateTime.tryParse(raw['created_at'] as String) == null ||
              operatingDigest(payload['config']) != payload['configHash'] ||
              !RegExp(
                r'^[a-f0-9]{64}$',
              ).hasMatch(payload['accountDigest'] as String) ||
              !RegExp(
                r'^[a-f0-9]{64}$',
              ).hasMatch(payload['executionDigest'] as String) ||
              (payload['holdKeys'] as List).any(
                (k) => k is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(k),
              ) ||
              (payload['fillKeys'] as List).any((k) => k is! String) ||
              !(snapshot['observations'] as List).any(
                (o) =>
                    o['scope'] == raw['scope'] &&
                    o['digest'] == payload['sourceDigest'],
              )) {
            throw const StorageError('실제 운용 확인 증거가 일치하지 않습니다.');
          }
        } else if (key == 'operatingLinks') {
          final orders = (snapshot['orders'] as List).where(
            (o) => o['scope'] == raw['scope'] && o['id'] == raw['order_id'],
          );
          if (orders.length != 1 ||
              !(snapshot['operatingCheckpoints'] as List).any(
                (c) =>
                    c['scope'] == raw['scope'] &&
                    c['id'] == raw['checkpoint_id'],
              )) {
            throw const StorageError('운용 주문의 원장 참조가 없습니다.');
          }
          final order = trackedOrderFromJson(
            jsonDecode(orders.single['payload'] as String)
                as Map<String, dynamic>,
          );
          final plan =
              jsonDecode(raw['plan_payload'] as String) as Map<String, dynamic>;
          final matching = (plan['lines'] as List)
              .map(
                (r) => DongpaOperatingLine.fromJson(
                  Map<String, dynamic>.from(r as Map),
                ),
              )
              .where(
                (l) =>
                    l.id == raw['line_id'] &&
                    l.qty == order.qty &&
                    l.side == order.side.name &&
                    l.price == order.price &&
                    l.method == order.method,
              );
          if (plan['date'] != order.tradingDate ||
              matching.length != 1 ||
              DateTime.tryParse(raw['plan_created_at'] as String) == null ||
              order.strategyId != 'dongpa_soxl' ||
              raw['trading_date'] != order.tradingDate ||
              raw['line_id'] is! String ||
              !RegExp(
                r'^(buy|sell):[0-9]{8}$',
              ).hasMatch(raw['line_id'] as String)) {
            throw const StorageError('운용 주문 연결 증거가 잘못되었습니다.');
          }
        } else if (key == 'executionReviews') {
          if (raw['evidence_key'] is! String ||
              !RegExp(
                r'^[a-f0-9]{64}$',
              ).hasMatch(raw['evidence_key'] as String) ||
              raw['detail'] is! String ||
              (raw['detail'] as String).isEmpty ||
              raw['first_seen_at'] is! String ||
              DateTime.tryParse(raw['first_seen_at'] as String) == null) {
            throw const StorageError('회차·잔액 검토 기록이 손상되었습니다.');
          }
        } else if (key == 'approvals' || key == 'reservations') {
          final orders = (snapshot['orders'] as List).where(
            (o) => o['scope'] == raw['scope'] && o['id'] == raw['order_id'],
          );
          if (orders.length != 1) {
            throw const StorageError('승인·예약에 대응하는 주문 기록이 없습니다.');
          }
          final order = trackedOrderFromJson(
            jsonDecode(orders.single['payload'] as String)
                as Map<String, dynamic>,
          );
          if (key == 'approvals') {
            final payload =
                jsonDecode(raw['payload'] as String) as Map<String, dynamic>;
            final at = DateTime.parse(payload['approvedAt'] as String);
            if (raw['id'] != payload['id'] ||
                !{'manual', 'standingPolicy'}.contains(payload['source']) ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(raw['id'] as String)) {
              throw const StorageError('수동 승인 증거가 일치하지 않습니다.');
            }
            if (payload['source'] == 'standingPolicy') {
              if ((snapshot['version'] as int) < 8 ||
                  !RegExp(
                    r'^[a-f0-9]{64}$',
                  ).hasMatch(payload['sessionId'] as String)) {
                throw const StorageError('자동 주문 정책 증거 누락');
              }
              final rows = (snapshot['executionPolicies'] as List).where(
                (r) =>
                    r['scope'] == raw['scope'] &&
                    r['id'] == payload['policyId'],
              );
              if (rows.length != 1) {
                throw const StorageError('자동 주문 정책을 찾을 수 없습니다.');
              }
              final j =
                  jsonDecode(rows.single['payload'] as String)
                      as Map<String, dynamic>;
              if (operatingDigest(j) != payload['policyId']) {
                throw const StorageError('자동 주문 정책 변조');
              }
              OrderExecutionPolicy.fromJson(j).validateOrder(order, at);
            }
            ManualOrderApproval(
              symbol: payload['symbol'],
              exchange: payload['exchange'],
              side: payload['side'],
              qty: payload['qty'],
              price: payload['price'],
              method: payload['method'],
              reservationTradingDate:
                  payload['reservationTradingDate'] as String?,
              approvedAt: at,
            ).validate(order, at);
          } else if (raw['amount_cents'] is! int ||
              raw['amount_cents'] !=
                  orderCashCents(order.price.toString(), order.qty) ||
              (raw['amount_cents'] as int) <= 0 ||
              order.side.name != 'buy' ||
              !const [0, 1].contains(raw['released'])) {
            throw const StorageError('매수 자금 예약 증거가 일치하지 않습니다.');
          }
        } else if (key == 'observations') {
          final payload = raw['payload'] as String;
          final observation = BrokerObservation.fromJson(
            jsonDecode(payload) as Map<String, dynamic>,
          );
          if (sha256.convert(utf8.encode(payload)).toString() !=
                  raw['digest'] ||
              (observation.reservationsChecked &&
                  !(raw['scope'] as String).startsWith('kis:live:')) ||
              observation.observedAt.toUtc().toIso8601String() !=
                  raw['observed_at']) {
            throw const StorageError('브로커 관측 백업 증거가 일치하지 않습니다.');
          }
        } else if (key != 'reviews') {
          final order = trackedOrderFromJson(
            jsonDecode(raw['payload'] as String) as Map<String, dynamic>,
          );
          if (order.id.isEmpty ||
              (order.isReservation &&
                  !(raw['scope'] as String).startsWith('kis:live:')) ||
              order.qty <= 0 ||
              order.price < 0 ||
              !order.price.isFinite ||
              (key == 'orders' &&
                  (raw['id'] != order.id ||
                      raw['phase'] != order.phase.name ||
                      raw['order_no'] != order.orderNo ||
                      !DateTime.parse(
                        raw['created_at'] as String,
                      ).isAtSameMomentAs(order.createdAt))) ||
              (key == 'events' && raw['order_id'] != order.id)) {
            throw const StorageError('주문 DB 백업 내용이 일치하지 않습니다.');
          }
        } else {
          if (raw['source_hash'] is! String ||
              raw['source_payload'] is! String ||
              raw['selected_ids'] is! String ||
              raw['reviewed_at'] is! String ||
              jsonDecode(raw['selected_ids'] as String) is! List ||
              jsonDecode(raw['source_payload'] as String) is! List) {
            throw const StorageError('이전 주문 검토 기록이 손상되었습니다.');
          }
          final source = raw['source_payload'] as String;
          final ids = (jsonDecode(source) as List)
              .map(
                (item) => trackedOrderFromJson(
                  Map<String, dynamic>.from(item as Map),
                ).id,
              )
              .toSet();
          final selected = jsonDecode(raw['selected_ids'] as String) as List;
          if (sha256.convert(utf8.encode(source)).toString() !=
                  raw['source_hash'] ||
              selected.any((id) => id is! String || !ids.contains(id)) ||
              DateTime.tryParse(raw['reviewed_at'] as String) == null) {
            throw const StorageError('이전 주문 검토 증거가 일치하지 않습니다.');
          }
        }
      }
    }
    if ((snapshot['version'] as int) >= 3) {
      final receiptKeys = <String>{};
      for (final raw in snapshot['orders'] as List) {
        final order = trackedOrderFromJson(
          jsonDecode(raw['payload'] as String) as Map<String, dynamic>,
        );
        if (!order.isReservation) continue;
        if (!(snapshot['approvals'] as List).any(
          (a) => a['scope'] == raw['scope'] && a['order_id'] == order.id,
        )) {
          throw const StorageError('예약 전송의 승인 기록이 없습니다.');
        }
        if (order.reservationReceiptNo != null &&
            !receiptKeys.add(
              '${raw['scope']}:${order.reservationReceiptDate}:${order.reservationReceiptNo}',
            )) {
          throw const StorageError('여러 주문이 동일한 예약 접수번호를 참조합니다.');
        }
        if (order.orderNo != null &&
            !(snapshot['observations'] as List).any((o) {
              if (o['scope'] != raw['scope']) return false;
              final obs = BrokerObservation.fromJson(
                jsonDecode(o['payload'] as String) as Map<String, dynamic>,
              );
              return obs.reservations.any(
                (r) =>
                    r.receiptDate == order.reservationReceiptDate &&
                    r.receiptNo == order.reservationReceiptNo &&
                    r.actualOrderDate == order.tradingDate &&
                    r.actualOrderNo == order.orderNo &&
                    r.symbol == order.symbol &&
                    r.exchange == order.exchange &&
                    r.side == order.side.name &&
                    r.qty == order.qty &&
                    r.price == order.price &&
                    matchReservation(
                          r,
                          fills: obs.fills,
                          pending: obs.pending,
                        ).kind ==
                        ReservationMatchKind.observed,
              );
            })) {
          throw const StorageError('예약의 실제 주문 연결 증거가 없습니다.');
        }
      }
      for (final key in ['approvals', 'reservations']) {
        final rows = snapshot[key] as List;
        if (rows.map((r) => '${r['scope']}:${r['order_id']}').toSet().length !=
            rows.length) {
          throw const StorageError('중복 승인·자금 예약입니다.');
        }
      }
      for (final reservation in snapshot['reservations'] as List) {
        if (!(snapshot['approvals'] as List).any(
          (a) =>
              a['scope'] == reservation['scope'] &&
              a['order_id'] == reservation['order_id'],
        )) {
          throw const StorageError('자금 예약의 승인 증거가 없습니다.');
        }
      }
    }
    if ((snapshot['version'] as int) >= 7) {
      validateAutomaticCloseBackup(snapshot);
    }
    if ((snapshot['version'] as int) >= 6) {
      validateExecutionCostBackup(snapshot);
    }
  }

  /// Merge only missing orders; an older backup must never overwrite a newer
  /// receipt or terminal state. Conflicting snapshots remain in the event log.
  static Future<void> restore(
    Database db,
    Map<String, dynamic> snapshot,
  ) async {
    validate(snapshot);
    await db.transaction((txn) async {
      for (final raw in snapshot['orders'] as List) {
        final row = Map<String, Object?>.from(raw as Map);
        await txn.insert('order_journal', {
          for (final key in [
            'scope',
            'id',
            'created_at',
            'phase',
            'order_no',
            'payload',
          ])
            key: row[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final raw in [
        ...snapshot['events'] as List,
        ...snapshot['orders'] as List,
      ]) {
        final row = Map<String, Object?>.from(raw as Map);
        final id = row['order_id'] ?? row['id'];
        final existing = await txn.query(
          'order_journal_events',
          columns: ['seq'],
          where: 'scope = ? AND order_id = ? AND payload = ?',
          whereArgs: [row['scope'], id, row['payload']],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert('order_journal_events', {
            'scope': row['scope'],
            'order_id': id,
            'payload': row['payload'],
          });
        }
      }
      for (final raw in (snapshot['observations'] as List? ?? const [])) {
        final row = Map<String, Object?>.from(raw as Map);
        await txn.insert('broker_observations', {
          for (final key in ['scope', 'digest', 'observed_at', 'payload'])
            key: row[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final r in snapshot['cancellations'] as List? ?? const []) {
        await txn.insert(CancellationJournal.table, {
          for (final k in CancellationJournal.fields) k: r[k],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await restoreAccountPolicies(txn, snapshot);
      // A restored snapshot is evidence, never a fresh reconciliation permit.
      await txn.delete('reconciliation_checkpoints');
      await txn.delete('dongpa_operating_active');
      await txn.delete('order_execution_policy_active');
      if ((snapshot['version'] as int) >= 8) {
        for (final r in snapshot['executionPolicies'] as List) {
          await txn.insert(
            'order_execution_policies',
            Map<String, Object?>.from(r as Map),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
      await txn.delete('execution_cost_active');
      if ((snapshot['version'] as int) >= 7) {
        for (final raw in snapshot['costBatches'] as List) {
          await txn.insert('broker_cost_batches', {
            for (final k in [
              'scope',
              'id',
              'trading_date',
              'fetched_at',
              'payload',
            ])
              k: raw[k],
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      for (final raw
          in ((snapshot['version'] as int) >= 6
              ? snapshot['executionCosts'] as List
              : const [])) {
        await txn.insert('execution_cost_evidence', {
          for (final key in ['scope', 'id', 'execution_key', 'payload'])
            key: raw[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await restoreRehearsals(
        txn,
        snapshot['rehearsals'] == null
            ? null
            : Map<String, dynamic>.from(snapshot['rehearsals'] as Map),
      );
      await txn.delete('dongpa_operating_plans');
      for (final raw
          in (snapshot['operatingCheckpoints'] as List? ?? const [])) {
        await txn.insert(
          'dongpa_operating_checkpoints',
          {
            for (final key in ['scope', 'id', 'created_at', 'payload'])
              key: raw[key],
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final raw in (snapshot['operatingLinks'] as List? ?? const [])) {
        await txn.insert(
          'dongpa_operating_order_links',
          {
            for (final key in [
              'scope',
              'order_id',
              'checkpoint_id',
              'trading_date',
              'line_id',
              'plan_payload',
              'plan_created_at',
            ])
              key: raw[key],
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      if ((snapshot['version'] as int) >= 9) {
        for (final raw in snapshot['cashMovementBatches'] as List) {
          await txn.insert(
            'dongpa_cash_movement_batches',
            Map<String, Object?>.from(raw as Map),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        for (final raw in snapshot['planArchive'] as List) {
          await txn.insert(
            'dongpa_plan_archive',
            Map<String, Object?>.from(raw as Map),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        for (final raw in snapshot['lineDispositions'] as List) {
          final prior = await txn.query(
            'dongpa_line_dispositions',
            where: 'scope = ? AND trading_date = ? AND line_id = ?',
            whereArgs: [raw['scope'], raw['trading_date'], raw['line_id']],
          );
          if (prior.isNotEmpty && prior.single['id'] != raw['id']) {
            throw const StorageError('기존 미제출 증거와 복원 백업이 충돌합니다.');
          }
          await txn.insert(
            'dongpa_line_dispositions',
            Map<String, Object?>.from(raw as Map),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } else {
        for (final raw in snapshot['operatingLinks'] as List? ?? []) {
          await archiveOperatingPlan(
            txn,
            scope: raw['scope'] as String,
            checkpointId: raw['checkpoint_id'] as String,
            payload: raw['plan_payload'] as String,
            createdAt: raw['plan_created_at'] as String,
          );
        }
      }
      await rebuildActualExecutions(txn);
      for (final raw in (snapshot['approvals'] as List? ?? const [])) {
        await txn.insert('order_approvals', {
          for (final key in ['scope', 'id', 'order_id', 'payload'])
            key: raw[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final raw in (snapshot['executionReviews'] as List? ?? const [])) {
        await txn.insert('execution_review_holds', {
          for (final key in [
            'scope',
            'evidence_key',
            'first_seen_at',
            'detail',
          ])
            key: raw[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await backfillExecutionReviews(txn);
      for (final raw in (snapshot['reservations'] as List? ?? const [])) {
        await txn.insert('order_cash_reservations', {
          for (final key in ['scope', 'order_id', 'amount_cents'])
            key: raw[key],
          // Restore evidence, never a permission to reuse money. Confirmed
          // full fills/rejections are released by the next fresh cash check.
          'released': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      final scopes = await txn.rawQuery(
        'SELECT DISTINCT scope FROM order_journal',
      );
      for (final row in scopes) {
        await txn.insert('order_funding_state', {
          'scope': row['scope'],
          'revision': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.rawUpdate(
          'UPDATE order_funding_state SET revision = revision + 1 WHERE scope = ?',
          [row['scope']],
        );
      }
      for (final raw in snapshot['reviews'] as List) {
        final row = Map<String, Object?>.from(raw as Map);
        await txn.insert('legacy_order_reviews', {
          for (final key in [
            'scope',
            'source_hash',
            'source_payload',
            'selected_ids',
            'reviewed_at',
          ])
            key: row[key],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }
}
