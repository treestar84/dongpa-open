import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/dongpa/dongpa_rehearsal.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import 'dongpa_operating_plan.dart';
import 'dongpa_day_settlement.dart';
import 'dongpa_rehearsal_store.dart';

/// Used only by fault-injection tests to model loss of the process between
/// durable steps. Ordinary failures remain visible and stop this session.
class RehearsalProcessInterrupted implements Exception {
  const RehearsalProcessInterrupted();
}

/// No BrokerAccountRepository, HTTP client, credentials or live submission
/// callback exists here. The only broker is the private local implementation.
class DongpaDailyRunner {
  DongpaDailyRunner(this.store, {this.checkpoint});
  final DongpaRehearsalStore store;
  final Future<void> Function(String stage)? checkpoint;
  Future<void>? _running;
  Future<void> tick(
    String id,
    String token,
    DateTime instant, {
    required bool active,
  }) {
    if (!active) return store.pause(id, token: token);
    if (_running != null) return _running!;
    final work = _tick(id, token, instant);
    _running = work;
    return work.whenComplete(() => _running = null);
  }

  Future<void> _tick(String id, String token, DateTime instant) async {
    final db = await store.database();
    try {
      final session = await db.transaction((txn) async {
        await requireRehearsalPermit(txn, id, token);
        final s = await readRehearsal(txn, id);
        final last = s.row['last_tick'] as String?;
        if (last != null && instant.isBefore(DateTime.parse(last))) {
          throw const SettlementReviewRequired('시계가 과거로 이동했습니다. 실행 시각을 확인하세요.');
        }
        await txn.update(
          'dongpa_rehearsal_sessions',
          {'last_tick': instant.toUtc().toIso8601String()},
          where: 'id = ?',
          whereArgs: [id],
        );
        return s;
      });
      final definition = session.definition;
      if (session.cursor >= definition.days.length) return;
      final day = definition.days[session.cursor];
      final et = toEt(instant);
      final today = dateCompact(et);
      if (today.compareTo(day.date) < 0) return;
      final minute = et.hour * 60 + et.minute;
      var jobs = await db.query(
        'dongpa_rehearsal_days',
        where: 'session_id = ? AND trading_date = ?',
        whereArgs: [id, day.date],
      );
      if (jobs.isEmpty) {
        if (today != day.date || minute >= day.closeMinute - 15) {
          throw const SettlementReviewRequired(
            '제출 시간 또는 거래일을 놓쳤습니다. 과거 주문을 소급 제출하지 않습니다.',
          );
        }
        if (minute < 570) return;
        var lines = buildDongpaOperatingPlan(
          state: session.ledger.state,
          config: definition.config,
          tradingDate: day.date,
          previousClose: session.cursor == 0
              ? definition.previousClose
              : definition.days[session.cursor - 1].close,
          mode: day.mode,
          holidays: NyseCalendarStore.holidays,
        );
        final suppressed =
            definition.sellPriority && lines.any((l) => l.side == 'sell');
        if (suppressed) lines = lines.where((l) => l.side != 'buy').toList();
        _checkLimits(definition, lines);
        final payload = jsonEncode({
          'lines': lines.map((l) => l.toJson()).toList(),
          'configHash': rehearsalDigest(definition.config.toJson()),
          'buySuppressed': suppressed,
          'source': 'synthetic-offline-fixture',
        });
        await db.transaction((txn) async {
          await requireRehearsalPermit(txn, id, token);
          await txn.insert('dongpa_rehearsal_days', {
            'session_id': id,
            'trading_date': day.date,
            'phase': 'planned',
            'payload': payload,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          await rehearsalEvent(txn, id, 'plan', {
            'date': day.date,
            'buySuppressed': suppressed,
          });
        });
        jobs = await db.query(
          'dongpa_rehearsal_days',
          where: 'session_id = ? AND trading_date = ?',
          whereArgs: [id, day.date],
        );
      }
      var job = jobs.single;
      var payload =
          jsonDecode(job['payload'] as String) as Map<String, dynamic>;
      final lines = (payload['lines'] as List)
          .map(
            (l) => DongpaOperatingLine.fromJson(
              Map<String, dynamic>.from(l as Map),
            ),
          )
          .toList();
      if (job['phase'] == 'review' || job['phase'] == 'completed') return;
      if (job['phase'] == 'planned') {
        for (final line in lines) {
          final receipt = await _LocalRehearsalBroker(
            db,
          ).receipt(id, day.date, line.id);
          if (receipt != null) {
            continue; // Accepted fact survives response/process loss.
          }
          final intents = await db.query(
            'dongpa_rehearsal_intents',
            where: 'session_id = ? AND trading_date = ? AND line_id = ?',
            whereArgs: [id, day.date, line.id],
          );
          if (intents.isNotEmpty) {
            throw const SettlementReviewRequired(
              '제출 의도는 있지만 접수 증거가 없습니다. 재전송하지 않습니다.',
            );
          }
          if (today != day.date || minute >= day.closeMinute - 15) {
            throw const SettlementReviewRequired('남은 주문의 제출 마감이 지났습니다.');
          }
          await db.transaction((txn) async {
            await requireRehearsalPermit(txn, id, token);
            await txn.insert('dongpa_rehearsal_intents', {
              'session_id': id,
              'trading_date': day.date,
              'line_id': line.id,
              'payload': jsonEncode({
                'line': line.toJson(),
                'date': day.date,
                'source': 'offline-only',
              }),
            });
          });
          await checkpoint?.call('intent');
          if (definition.scenario == RehearsalScenario.unknownReceipt &&
              session.cursor == 0) {
            throw const SettlementReviewRequired('가상 접수 응답 유실: 접수 불명으로 중단합니다.');
          }
          await _LocalRehearsalBroker(
            db,
          ).submit(id, token, day.date, line, instant);
          await checkpoint?.call('receipt');
        }
        await db.transaction((txn) async {
          await requireRehearsalPermit(txn, id, token);
          await txn.update(
            'dongpa_rehearsal_days',
            {'phase': 'accepted'},
            where: "session_id = ? AND trading_date = ? AND phase = 'planned'",
            whereArgs: [id, day.date],
          );
          await rehearsalEvent(txn, id, 'accepted', {
            'date': day.date,
            'count': lines.length,
          });
        });
      }
      if (today == day.date && minute < day.closeMinute + 5) return;
      // The market close is consumed ONLY after the supplied calendar closes.
      jobs = await db.query(
        'dongpa_rehearsal_days',
        where: 'session_id = ? AND trading_date = ?',
        whereArgs: [id, day.date],
      );
      job = jobs.single;
      payload = jsonDecode(job['payload'] as String) as Map<String, dynamic>;
      var closing = payload['closing'] as Map<String, dynamic>?;
      if (closing == null) {
        closing = await _LocalRehearsalBroker(db).closing(session, day, lines);
        payload = {...payload, 'closing': closing};
        await db.transaction((txn) async {
          await requireRehearsalPermit(txn, id, token);
          await txn.update(
            'dongpa_rehearsal_days',
            {'payload': jsonEncode(payload)},
            where: 'session_id = ? AND trading_date = ?',
            whereArgs: [id, day.date],
          );
        });
      }
      final statements = (closing['statements'] as List)
          .map(
            (r) => ExecutionStatement.fromJson(
              Map<String, dynamic>.from(r as Map),
            ),
          )
          .toList();
      final settlement = settleDongpaDay(
        opening: session.ledger,
        config: definition.config,
        date: day.date,
        mode: day.mode,
        lines: lines,
        statements: statements,
        closingCashUsd: closing['cashUsd'] as String,
        closingQty: closing['qty'] as int,
        paper: true,
      );
      await checkpoint?.call('settlement');
      await db.transaction((txn) async {
        await requireRehearsalPermit(txn, id, token);
        final current = await readRehearsal(txn, id);
        if (current.cursor != session.cursor) {
          return; // Another worker already committed this day.
        }
        final next = session.cursor + 1;
        await txn.update(
          'dongpa_rehearsal_sessions',
          {
            'ledger': jsonEncode(settlement.ledger.toJson()),
            'cursor': next,
            'status': next == definition.days.length ? 'completed' : 'running',
            'run_token': next == definition.days.length ? null : token,
            'revision': (current.row['revision'] as int) + 1,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await txn.update(
          'dongpa_rehearsal_days',
          {
            'phase': 'completed',
            'payload': jsonEncode({
              ...payload,
              'settlement': settlement.toJson(),
            }),
          },
          where: 'session_id = ? AND trading_date = ?',
          whereArgs: [id, day.date],
        );
        await rehearsalEvent(txn, id, 'settled', {
          'date': day.date,
          ...settlement.toJson(),
        });
      });
    } on RehearsalStopped {
      return;
    } on RehearsalProcessInterrupted {
      rethrow;
    } catch (e) {
      await db.transaction((txn) async {
        final changed = await txn.update(
          'dongpa_rehearsal_sessions',
          {
            'status': 'review',
            'run_token': null,
            'message': e is SettlementReviewRequired
                ? e.reason
                : '로컬 실행/저장 오류로 중단했습니다. 원장과 실행 내역을 확인하세요.',
          },
          where: "id = ? AND run_token = ? AND status = 'running'",
          whereArgs: [id, token],
        );
        if (changed > 0) {
          await rehearsalEvent(txn, id, 'review', {
            'reason': e is SettlementReviewRequired
                ? e.reason
                : e.runtimeType.toString(),
          });
        }
      });
    }
  }

  void _checkLimits(
    DongpaRehearsalDefinition definition,
    List<DongpaOperatingLine> lines,
  ) {
    if (lines.length > definition.maxDailyOrders) {
      throw const SettlementReviewRequired('사전 설정한 일일 주문 건수 한도를 넘었습니다.');
    }
    var buys = Decimal.zero;
    for (final line in lines) {
      if (line.side != 'buy') {
        continue; // Buy budgets must not block risk-reducing sales.
      }
      final value =
          Decimal.parse(line.price.toString()) * Decimal.fromInt(line.qty);
      if (value > settlementMoney(definition.maxOrderUsd)) {
        throw const SettlementReviewRequired('사전 설정한 건별 원금 한도를 넘었습니다.');
      }
      if (line.side == 'buy') buys += value;
    }
    if (buys > settlementMoney(definition.maxDailyBuyUsd)) {
      throw const SettlementReviewRequired('사전 설정한 일일 매수 원금 한도를 넘었습니다.');
    }
  }
}

/// Private concrete class deliberately incapable of reaching a broker API.
final class _LocalRehearsalBroker {
  const _LocalRehearsalBroker(this.db);
  final Database db;
  Future<Map<String, dynamic>?> receipt(
    String id,
    String date,
    String line,
  ) async {
    final rows = await db.query(
      'dongpa_rehearsal_receipts',
      where: 'session_id = ? AND trading_date = ? AND line_id = ?',
      whereArgs: [id, date, line],
    );
    return rows.isEmpty
        ? null
        : jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
  }

  Future<void> submit(
    String id,
    String token,
    String date,
    DongpaOperatingLine line,
    DateTime now,
  ) async {
    await db.transaction((txn) async {
      await requireRehearsalPermit(txn, id, token);
      await txn.insert('dongpa_rehearsal_receipts', {
        'session_id': id,
        'trading_date': date,
        'line_id': line.id,
        'payload': jsonEncode({
          'orderId': 'paper-$id-$date-${line.id}',
          'line': line.toJson(),
          'date': date,
          'acceptedAt': now.toUtc().toIso8601String(),
          'source': 'offline-only',
        }),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
  }

  Future<Map<String, dynamic>> closing(
    DongpaRehearsalSnapshot session,
    RehearsalDay day,
    List<DongpaOperatingLine> lines,
  ) async {
    final definition = session.definition;
    var cash = Decimal.parse(session.ledger.state.cash.toString());
    var qty = session.ledger.state.holdingQty + session.ledger.state.outsideQty;
    final statements = <ExecutionStatement>[];
    for (final line in lines) {
      final fact = await receipt(session.id, day.date, line.id);
      if (fact == null ||
          rehearsalDigest(fact['line']) != rehearsalDigest(line.toJson())) {
        throw const SettlementReviewRequired('로컬 접수 증거가 일치하지 않습니다.');
      }
      final matches =
          line.method == 'MOC' ||
          (line.side == 'buy'
              ? line.price >= day.close
              : line.price <= day.close);
      var filled = matches ? line.qty : 0;
      if (filled > 1 &&
          definition.scenario == RehearsalScenario.partialFill &&
          session.cursor == 0) {
        filled = (filled * 0.6).floor();
      }
      var gross = Decimal.parse(day.close.toString()) * Decimal.fromInt(filled);
      var commission =
          gross * Decimal.parse(definition.config.commissionRate.toString());
      var sec = line.side == 'sell'
          ? gross * Decimal.parse(definition.config.secFeeRate.toString())
          : Decimal.zero;
      var rejected = false;
      if (line.side == 'buy' && gross + commission > cash) {
        filled = 0;
        gross = Decimal.zero;
        commission = Decimal.zero;
        sec = Decimal.zero;
        rejected = true;
      }
      final cost = ExecutionCosts(
        orderId: fact['orderId'] as String,
        date: day.date,
        filledQty: filled,
        grossUsd: gross.toString(),
        commissionUsd: commission.toString(),
        secUsd: sec.toString(),
        otherUsd: '0',
        source: ExecutionCostSource.paperAssumption,
        evidence: '합성 종가·고정 설정 수수료율. 실제 브로커 비용 아님',
      );
      statements.add(
        ExecutionStatement(
          orderId: cost.orderId,
          lineId: line.id,
          date: day.date,
          side: line.side,
          orderedQty: line.qty,
          filledQty: filled,
          grossUsd: gross.toString(),
          status: rejected
              ? ExecutionStatus.rejected
              : filled == 0
              ? ExecutionStatus.expired
              : ExecutionStatus.filled,
          costs:
              definition.scenario == RehearsalScenario.missingCosts &&
                  session.cursor == 0
              ? null
              : cost,
        ),
      );
      cash += line.side == 'buy'
          ? -(gross + commission)
          : (gross - commission - sec);
      qty += line.side == 'buy' ? filled : -filled;
    }
    cash = cash.round(scale: 2);
    if (definition.scenario == RehearsalScenario.balanceMismatch &&
        session.cursor == 0) {
      cash += Decimal.parse('0.01');
    }
    return {
      'statements': statements.map((s) => s.toJson()).toList(),
      'cashUsd': cash.toString(),
      'qty': qty,
      'source': 'synthetic-offline-fixture',
    };
  }
}
