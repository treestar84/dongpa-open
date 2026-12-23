import 'package:decimal/decimal.dart';
import '../account/account_models.dart';
import '../dongpa/dongpa_settlement.dart';
import 'broker_cost_statement.dart';

/// Unique perfect matching, never allocates an aggregate or uses row ordering.
/// Removing each chosen edge detects every alternative perfect matching.
List<BrokerCostRow> matchBrokerCosts(
  List<FilledOrder> fills,
  List<BrokerCostRow> rows,
) {
  if (fills.length != rows.length || fills.length > 100) {
    throw const SettlementReviewRequired(
      '비용 행과 체결 건수가 다릅니다. 합계 비용은 회차별로 추정 배분하지 않습니다.',
    );
  }
  final edges = [
    for (final f in fills)
      [
        for (var j = 0; j < rows.length; j++)
          if (f.tradingDate == rows[j].date &&
              f.symbol == rows[j].symbol &&
              f.side == rows[j].side &&
              Decimal.parse(f.filledQty) == Decimal.fromInt(rows[j].qty) &&
              Decimal.parse(f.filledPrice.toString()) *
                      Decimal.parse(f.filledQty) ==
                  settlementMoney(rows[j].grossUsd))
            j,
      ],
  ];
  List<int>? solve({int? omitFill, int? omitRow}) {
    final owner = List<int>.filled(rows.length, -1);
    bool visit(int f, Set<int> seen) {
      for (final r in edges[f]) {
        if ((f == omitFill && r == omitRow) || !seen.add(r)) continue;
        if (owner[r] < 0 || visit(owner[r], seen)) {
          owner[r] = f;
          return true;
        }
      }
      return false;
    }

    for (var i = 0; i < fills.length; i++) {
      if (!visit(i, {})) return null;
    }
    final result = List<int>.filled(fills.length, -1);
    for (var r = 0; r < owner.length; r++) {
      result[owner[r]] = r;
    }
    return result;
  }

  final match = solve();
  if (match == null) {
    throw const SettlementReviewRequired('체결 수량·대금과 일치하는 비용 증거가 없습니다.');
  }
  for (var i = 0; i < match.length; i++) {
    if (solve(omitFill: i, omitRow: match[i]) != null) {
      throw const SettlementReviewRequired(
        '동일 수량·대금의 비용 연결이 여러 가지입니다. 사람이 확인해야 합니다.',
      );
    }
  }
  return [for (final i in match) rows[i]];
}
