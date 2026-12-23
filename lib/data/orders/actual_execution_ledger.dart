import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/orders/order_reconciliation.dart';
import 'broker_observation_store.dart';
import 'tracked_order_store.dart';

String executionIdentity(
  String date,
  String no,
  String symbol,
  String exchange,
  String side,
) => sha256
    .convert(utf8.encode(jsonEncode([date, no, symbol, exchange, side])))
    .toString();

/// Cumulative broker fills -> append-only quantity/gross deltas. No invented
/// fees, settlement cash or lot allocation. Corrections retain their own delta.
Future<void> recordActualExecutions(
  DatabaseExecutor db,
  String scope,
  BrokerObservation observation,
  String sourceDigest,
) async {
  final orders =
      (await db.query('order_journal', where: 'scope = ?', whereArgs: [scope]))
          .map(
            (r) => trackedOrderFromJson(
              jsonDecode(r['payload'] as String) as Map<String, dynamic>,
            ),
          )
          .toList();
  for (final fill in observation.fills) {
    final key = executionIdentity(
      fill.tradingDate!,
      fill.orderNo,
      fill.symbol,
      fill.exchange,
      fill.side,
    );
    final qty = double.parse(fill.filledQty).toInt();
    final gross =
        Decimal.parse(fill.filledPrice.toString()) * Decimal.fromInt(qty);
    final old = await db.query(
      'actual_execution_events',
      where: 'scope = ? AND execution_key = ?',
      whereArgs: [scope, key],
      orderBy: 'seq DESC',
      limit: 1,
    );
    final oldQty = old.isEmpty ? 0 : old.single['cumulative_qty'] as int;
    final oldGross = old.isEmpty
        ? Decimal.zero
        : Decimal.parse(old.single['cumulative_gross'] as String);
    if (qty < oldQty) {
      throw const FormatException('누적 체결 수량이 감소해 자동 반영하지 않습니다.');
    }
    if (qty == oldQty && gross == oldGross) continue;
    final owned = isKnownBrokerFill(orders, fill)
        ? orders.singleWhere(
            (o) =>
                o.orderNo == fill.orderNo &&
                o.tradingDate == fill.tradingDate &&
                o.symbol == fill.symbol &&
                o.exchange == fill.exchange &&
                o.side.name == fill.side,
          )
        : null;
    await db.insert('actual_execution_events', {
      'scope': scope,
      'execution_key': key,
      'source_digest': sourceDigest,
      'trading_date': fill.tradingDate,
      'order_no': fill.orderNo,
      'symbol': fill.symbol,
      'exchange': fill.exchange,
      'side': fill.side,
      'cumulative_qty': qty,
      'cumulative_gross': gross.toString(),
      'delta_qty': qty - oldQty,
      'delta_gross': (gross - oldGross).toString(),
      'strategy_id': owned?.strategyId,
      'order_id': owned?.id,
    });
  }
}

/// Rebuild derived execution deltas from immutable source observations. Used in
/// migration/restore; row sequence is not an enduring execution identity.
Future<void> rebuildActualExecutions(DatabaseExecutor db) async {
  await db.delete('actual_execution_events');
  for (var offset = 0; ; offset += 100) {
    final rows = await db.query(
      'broker_observations',
      orderBy: 'observed_at ASC, rowid ASC',
      limit: 100,
      offset: offset,
    );
    for (final row in rows) {
      await recordActualExecutions(
        db,
        row['scope'] as String,
        BrokerObservation.fromJson(
          jsonDecode(row['payload'] as String) as Map<String, dynamic>,
        ),
        row['digest'] as String,
      );
    }
    if (rows.length < 100) break;
  }
}
