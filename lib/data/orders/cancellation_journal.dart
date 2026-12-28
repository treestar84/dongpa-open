import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/orders/order_account_scope.dart';

typedef CancelOrderKey = ({
  String? date,
  String exchange,
  String symbol,
  String orderNo,
});

CancelOrderKey cancelOrderKey(PendingOrder order) => (
  date: order.tradingDate,
  exchange: order.exchange,
  symbol: order.symbol,
  orderNo: order.orderNo,
);

/// A missing cancel receipt across process death must never authorize a replay.
class CancellationJournal {
  const CancellationJournal(this.scope, this.database);
  // Resolve the same captured identity for claim, release and acknowledgement,
  // even if a different account becomes active during an HTTP request.
  final Future<OrderAccountScope?> scope;
  final Future<Database> Function() database;

  static const table = 'order_cancel_attempts';
  static const fields = [
    'scope',
    'trade_date',
    'exchange',
    'symbol',
    'order_no',
    'quantity',
    'at',
    'receipt',
  ];
  static const _where =
      'scope = ? AND trade_date = ? AND exchange = ? AND symbol = ? AND order_no = ?';

  Future<List<String>> _key(CancelOrderKey order) async {
    final account = await scope;
    if (account == null ||
        account.environment != 'live' ||
        order.date == null) {
      throw const StorageError('취소할 실전 계좌·미국 거래일을 확인하세요.');
    }
    return [
      account.key,
      order.date!,
      order.exchange,
      order.symbol,
      order.orderNo,
    ];
  }

  Future<void> claim(PendingOrder order, int qty, DateTime at) async {
    final key = await _key(cancelOrderKey(order));
    await (await database()).transaction((tx) async {
      final prior = await tx.query(table, where: _where, whereArgs: key);
      if (prior.isNotEmpty) {
        final receipt = prior.single['receipt'];
        throw BusinessError(
          receipt == null
              ? '이 원주문의 취소 결과 확인 중 · 증권사 미체결·체결 내역을 확인하세요.'
              : '이미 취소 접수됨 · 취소번호 $receipt · 증권사 잔여 수량을 확인하세요.',
        );
      }
      await tx.insert(table, {
        for (var i = 0; i < key.length; i++) fields[i]: key[i],
        'quantity': qty,
        'at': at.toUtc().toIso8601String(),
      });
    });
  }

  Future<void> acknowledge(PendingOrder order, String receipt) async {
    final key = await _key(cancelOrderKey(order));
    final n = await (await database()).update(
      table,
      {'receipt': receipt},
      where: _where,
      whereArgs: key,
    );
    if (n != 1) throw const StorageError('취소 접수번호 저장 실패');
  }

  Future<void> release(PendingOrder order) async {
    final key = await _key(cancelOrderKey(order));
    await (await database()).delete(
      table,
      where: '$_where AND receipt IS NULL',
      whereArgs: key,
    );
  }

  Future<Map<String, Object?>?> find(CancelOrderKey order) async {
    final key = await _key(order);
    final rows = await (await database()).query(
      table,
      columns: ['receipt'],
      where: _where,
      whereArgs: key,
    );
    return rows.singleOrNull;
  }

  Future<List<Map<String, Object?>>> recent() async {
    final account = await scope;
    if (account == null || account.environment != 'live') return const [];
    return (await database()).query(
      table,
      columns: fields.sublist(1),
      where: 'scope = ?',
      whereArgs: [account.key],
      orderBy: 'at DESC',
      limit: 20,
    );
  }
}
