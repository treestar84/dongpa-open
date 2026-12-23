import 'dart:convert';
import 'actual_execution_ledger.dart';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/account/account_models.dart';
import '../../domain/orders/order_account_scope.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../../domain/orders/broker_reservation.dart';
import '../../domain/orders/broker_order_outcome.dart';

/// Broker facts, not simulated fills or a strategy lot allocation. Cumulative
/// quantities are stored as snapshots and must never be summed across runs.
class BrokerObservation {
  const BrokerObservation({
    required this.fromDate,
    required this.toDate,
    required this.observedAt,
    required this.balance,
    required this.fills,
    required this.pending,
    this.reservations = const [],
    this.reservationsChecked = false,
    this.reservationOutcomes = const [],
  });
  final String fromDate;
  final String toDate;
  final DateTime observedAt;
  final AccountBalance balance;
  final List<FilledOrder> fills;
  final List<PendingOrder> pending;
  final List<BrokerReservation> reservations;
  final bool reservationsChecked;
  final List<BrokerOrderOutcome> reservationOutcomes;

  Map<String, dynamic> toJson() => {
    'from': fromDate,
    'to': toDate,
    'at': observedAt.toUtc().toIso8601String(),
    if (reservationsChecked) 'reservationsChecked': true,
    if (reservationOutcomes.isNotEmpty)
      'reservationOutcomes': [for (final o in reservationOutcomes) o.toJson()],
    if (reservations.isNotEmpty)
      'reservations': [for (final r in reservations) r.toJson()],
    'cashUsd': balance.cashUsd,
    if (!balance.cashUsdVerified) 'cashUsdVerified': false,
    if (balance.rpAmountKrw != null) 'rpAmountKrw': balance.rpAmountKrw,
    if (balance.foreignRpAmountKrw != null)
      'foreignRpAmountKrw': balance.foreignRpAmountKrw,
    if (balance.cmaAmountKrw != null) 'cmaAmountKrw': balance.cmaAmountKrw,
    if (balance.accountTotalAssetsKrw != null)
      'accountTotalAssetsKrw': balance.accountTotalAssetsKrw,
    if (balance.rpIncludesPromissoryNotes) 'rpIncludesPromissoryNotes': true,
    if (balance.notices.isNotEmpty) 'balanceNotices': balance.notices,
    'totalEvalUsd': balance.totalEvalUsd,
    'unrealizedPnlUsd': balance.unrealizedPnlUsd,
    'positions': [
      for (final p in balance.positions)
        {
          'symbol': p.symbol,
          'exchange': p.exchange,
          'currency': p.currency,
          'qty': p.qty,
          'avgPrice': p.avgPrice,
          'evalUsd': p.evalUsd,
          'pnlUsd': p.pnlUsd,
        },
    ],
    'fills': [
      for (final f in fills)
        {
          'orderNo': f.orderNo,
          'date': f.tradingDate,
          'symbol': f.symbol,
          'exchange': f.exchange,
          'side': f.side,
          'qty': f.ordQty,
          'filledQty': f.filledQty,
          'price': f.filledPrice,
          'time': f.orderTime,
        },
    ],
    'pending': [
      for (final p in pending)
        {
          'orderNo': p.orderNo,
          'date': p.tradingDate,
          'symbol': p.symbol,
          'exchange': p.exchange,
          'side': p.side,
          'qty': p.qty,
          'remainingQty': p.remainingQty,
          'price': p.price,
          'time': p.orderTime,
        },
    ],
  };

  factory BrokerObservation.fromJson(Map<String, dynamic> j) {
    final from = j['from'] as String;
    final to = j['to'] as String;
    if (parseTradingDate(from).isAfter(parseTradingDate(to))) {
      throw const FormatException('잘못된 대사 조회 범위');
    }
    double number(Object? value, {bool nonNegative = false}) {
      if (value is! num || !value.isFinite || (nonNegative && value < 0)) {
        throw const FormatException('잘못된 브로커 금액');
      }
      return value.toDouble();
    }

    int quantity(Object? value, {bool positive = false}) {
      final n = value is String ? double.tryParse(value) : null;
      if (n == null ||
          !n.isFinite ||
          n < 0 ||
          n != n.roundToDouble() ||
          (positive && n == 0)) {
        throw const FormatException('잘못된 브로커 수량');
      }
      return n.toInt();
    }

    void identity(Map r, {required bool requireDate}) {
      for (final key in ['orderNo', 'symbol', 'exchange']) {
        if (r[key] is! String || (r[key] as String).trim().isEmpty) {
          throw const FormatException('브로커 주문 식별자 누락');
        }
      }
      if (!const {'buy', 'sell'}.contains(r['side'])) {
        throw const FormatException('브로커 매매 방향 누락');
      }
      if (requireDate || r['date'] != null) {
        final date = r['date'] as String;
        parseTradingDate(date);
        if (requireDate &&
            (date.compareTo(from) < 0 || date.compareTo(to) > 0)) {
          throw const FormatException('조회 범위 밖의 브로커 거래일');
        }
      }
    }

    final fills = <FilledOrder>[];
    final seen = <String>{};
    for (final r in j['fills'] as List) {
      identity(r as Map, requireDate: true);
      final qty = quantity(r['qty'], positive: true);
      final filled = quantity(r['filledQty'], positive: true);
      if (filled > qty || number(r['price'], nonNegative: true) == 0) {
        throw const FormatException('체결 수량/가격 오류');
      }
      final key = jsonEncode([
        r['date'],
        r['orderNo'],
        r['symbol'],
        r['exchange'],
        r['side'],
      ]);
      if (!seen.add(key)) throw const FormatException('중복 브로커 체결 행');
      fills.add(
        FilledOrder(
          orderNo: r['orderNo'],
          symbol: r['symbol'],
          exchange: r['exchange'],
          side: r['side'],
          ordQty: r['qty'],
          filledQty: r['filledQty'],
          filledPrice: number(r['price']),
          orderTime: r['time'],
          tradingDate: r['date'],
        ),
      );
    }
    final pending = <PendingOrder>[];
    for (final r in j['pending'] as List) {
      identity(r as Map, requireDate: false);
      if (quantity(r['remainingQty']) > quantity(r['qty'], positive: true)) {
        throw const FormatException('미체결 수량 오류');
      }
      pending.add(
        PendingOrder(
          orderNo: r['orderNo'],
          symbol: r['symbol'],
          exchange: r['exchange'],
          side: r['side'],
          qty: r['qty'],
          remainingQty: r['remainingQty'],
          price: number(r['price'], nonNegative: true),
          orderTime: r['time'],
          tradingDate: r['date'],
        ),
      );
    }
    final positions = <Position>[];
    final positionKeys = <String>{};
    for (final r in j['positions'] as List) {
      quantity(r['qty']);
      if (!positionKeys.add(jsonEncode([r['symbol'], r['exchange']]))) {
        throw const FormatException('중복 브로커 보유종목');
      }
      if (r['currency'] != 'USD' ||
          (r['symbol'] as String).isEmpty ||
          (r['exchange'] as String).isEmpty) {
        throw const FormatException('포지션 통화/식별자 오류');
      }
      positions.add(
        Position(
          symbol: r['symbol'],
          exchange: r['exchange'],
          qty: r['qty'],
          avgPrice: number(r['avgPrice'], nonNegative: true),
          evalUsd: number(r['evalUsd'], nonNegative: true),
          pnlUsd: number(r['pnlUsd']),
        ),
      );
    }
    return BrokerObservation(
      fromDate: from,
      toDate: to,
      observedAt: DateTime.parse(j['at'] as String),
      balance: AccountBalance(
        cashUsd: number(j['cashUsd']),
        cashUsdVerified: j['cashUsdVerified'] == null
            ? true
            : j['cashUsdVerified'] as bool,
        rpAmountKrw: j['rpAmountKrw'] == null
            ? null
            : number(j['rpAmountKrw'], nonNegative: true),
        foreignRpAmountKrw: j['foreignRpAmountKrw'] == null
            ? null
            : number(j['foreignRpAmountKrw'], nonNegative: true),
        cmaAmountKrw: j['cmaAmountKrw'] == null
            ? null
            : number(j['cmaAmountKrw'], nonNegative: true),
        accountTotalAssetsKrw: j['accountTotalAssetsKrw'] == null
            ? null
            : number(j['accountTotalAssetsKrw'], nonNegative: true),
        rpIncludesPromissoryNotes: j['rpIncludesPromissoryNotes'] == null
            ? false
            : j['rpIncludesPromissoryNotes'] as bool,
        notices: j['balanceNotices'] == null
            ? const []
            : (j['balanceNotices'] as List).cast<String>(),
        totalEvalUsd: number(j['totalEvalUsd'], nonNegative: true),
        unrealizedPnlUsd: number(j['unrealizedPnlUsd']),
        positions: positions,
      ),
      fills: fills,
      pending: pending,
      reservationsChecked: j['reservationsChecked'] == null
          ? false
          : j['reservationsChecked'] as bool,
      reservations: _parseReservations(j),
      reservationOutcomes: (j['reservationOutcomes'] as List? ?? [])
          .map(
            (o) => BrokerOrderOutcome.fromJson(
              Map<String, dynamic>.from(o as Map),
            ),
          )
          .toList(),
    );
  }
}

List<BrokerReservation> _parseReservations(Map<String, dynamic> j) {
  final result = (j['reservations'] as List? ?? [])
      .map(
        (r) => BrokerReservation.fromJson(Map<String, dynamic>.from(r as Map)),
      )
      .toList();
  if ((result.isNotEmpty ||
          (j['reservationOutcomes'] as List? ?? []).isNotEmpty) &&
      j['reservationsChecked'] != true) {
    throw const FormatException('예약 전체 조회 근거가 없습니다.');
  }
  requireReservationContinuity([], result);
  final outcomes = (j['reservationOutcomes'] as List? ?? [])
      .map(
        (o) => BrokerOrderOutcome.fromJson(Map<String, dynamic>.from(o as Map)),
      )
      .toList();
  final keys = <String>{};
  for (final o in outcomes) {
    if (!keys.add('${o.date}:${o.orderNo}:${o.side}') ||
        !result.any(
          (r) =>
              r.symbol == 'SOXL' &&
              r.exchange == 'AMEX' &&
              r.actualOrderDate == o.date &&
              r.actualOrderNo == o.orderNo &&
              r.side == o.side &&
              r.qty == o.qty &&
              r.price == double.tryParse(o.price) &&
              o.api == 'TTTS3035R',
        )) {
      throw const FormatException('예약에 대응하지 않는 중복·외부 종료 증거');
    }
  }
  return result;
}

class BrokerObservationStore {
  BrokerObservationStore({required this.scope, required this.database});
  final Future<OrderAccountScope?> Function() scope;
  final Future<Database> Function() database;
  Future<String> _key() async =>
      (await scope())?.key ?? (throw const StorageError('대사 계좌 설정이 필요합니다.'));

  Future<String?> checkpoint() async {
    final key = await _key();
    final rows = await (await database()).query(
      'reconciliation_checkpoints',
      where: 'scope = ?',
      whereArgs: [key],
    );
    final value = rows.firstOrNull?['through_date'] as String?;
    if (value != null) parseTradingDate(value);
    return value;
  }

  Future<BrokerObservation?> latest() async {
    final account = await scope();
    if (account == null) return null;
    final rows = await (await database()).query(
      'broker_observations',
      where: 'scope = ?',
      whereArgs: [account.key],
      orderBy: 'observed_at DESC, rowid DESC',
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : BrokerObservation.fromJson(
            jsonDecode(rows.single['payload'] as String)
                as Map<String, dynamic>,
          );
  }

  Future<String?> operatingReviewDate() async {
    final rows = await (await database()).rawQuery(
      'SELECT c.payload FROM dongpa_operating_active a JOIN dongpa_operating_checkpoints c ON c.scope = a.scope AND c.id = a.checkpoint_id WHERE a.scope = ?',
      [await _key()],
    );
    if (rows.isEmpty) return null;
    final date =
        jsonDecode(rows.single['payload'] as String)['state']['asOf'] as String;
    parseTradingDate(date);
    return date;
  }

  Future<Set<String>> reviewedOperatingFillKeys() async {
    final rows = await (await database()).query(
      'dongpa_operating_checkpoints',
      where: 'scope = ?',
      whereArgs: [await _key()],
    );
    return rows
        .expand(
          (r) => (jsonDecode(r['payload'] as String)['fillKeys'] as List)
              .cast<String>(),
        )
        .toSet();
  }

  Future<List<ReconcileFinding>> reviewHolds() async {
    final rows = await (await database()).query(
      'execution_review_holds',
      where: 'scope = ?',
      whereArgs: [await _key()],
      orderBy: 'first_seen_at ASC',
    );
    return rows
        .map(
          (r) => ReconcileFinding(
            type: ReconcileDeltaType.operationalReview,
            detail:
                '${r['detail']} — 회차·실제 잔액 확인 대기. 내역 확인·HALT 해제만으로 매수를 재개하지 않습니다.',
          ),
        )
        .toList();
  }

  /// Retain broker linkage evidence before attaching an actual order number.
  /// This does not advance the reconciliation checkpoint or execution ledger.
  Future<void> saveEvidence(BrokerObservation observation) async {
    final payload = jsonEncode(observation.toJson());
    BrokerObservation.fromJson(jsonDecode(payload) as Map<String, dynamic>);
    final key = await _key();
    if (observation.reservationsChecked && !key.startsWith('kis:live:')) {
      throw const StorageError('KIS 예약 증거의 계좌·환경 범위가 다릅니다.');
    }
    await (await database()).insert('broker_observations', {
      'scope': key,
      'digest': sha256.convert(utf8.encode(payload)).toString(),
      'observed_at': observation.observedAt.toUtc().toIso8601String(),
      'payload': payload,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> save(
    BrokerObservation observation, {
    List<ReconcileFinding> reviewFindings = const [],
  }) async {
    final payload = jsonEncode(observation.toJson());
    BrokerObservation.fromJson(jsonDecode(payload) as Map<String, dynamic>);
    final key = await _key();
    final db = await database();
    await db.transaction((txn) async {
      if (observation.reservationsChecked && !key.startsWith('kis:live:')) {
        throw const StorageError('KIS 예약 증거의 계좌·환경 범위가 다릅니다.');
      }
      for (final finding in reviewFindings) {
        await writeExecutionReviewHold(
          txn,
          key,
          finding,
          observation.observedAt,
        );
      }
      final digest = sha256.convert(utf8.encode(payload)).toString();
      await recordActualExecutions(txn, key, observation, digest);
      await txn.insert('broker_observations', {
        'scope': key,
        'digest': digest,
        'observed_at': observation.observedAt.toUtc().toIso8601String(),
        'payload': payload,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.insert('reconciliation_checkpoints', {
        'scope': key,
        'through_date': observation.toDate,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}

Future<void> writeExecutionReviewHold(
  DatabaseExecutor db,
  String scope,
  ReconcileFinding finding,
  DateTime observedAt,
) async {
  if (!const {
    ReconcileDeltaType.partialFill,
    ReconcileDeltaType.unknownFill,
  }.contains(finding.type)) {
    return;
  }
  final evidence = sha256
      .convert(utf8.encode('${finding.type.name}:${finding.detail}'))
      .toString();
  await db.insert('execution_review_holds', {
    'scope': scope,
    'evidence_key': evidence,
    'first_seen_at': observedAt.toUtc().toIso8601String(),
    'detail': finding.detail,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
}
