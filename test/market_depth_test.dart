import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/market/market_depth.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'support/market_samples.dart';

MarketDepthLevel level(
  int index,
  double price, {
  bool sell = true,
  int qty = 4,
}) => MarketDepthLevel(
  side: sell ? MarketDepthSide.ask : MarketDepthSide.bid,
  level: index,
  price: price,
  quantity: qty,
);

void main() {
  for (final (name, values, reason)
      in <(String, List<MarketDepthLevel>, DepthIssue)>[
        ('empty', [], DepthIssue.missing),
        ('sell only', [ask], DepthIssue.oneSide),
        ('buy only', [bid], DepthIssue.oneSide),
        ('crossed', [ask, level(1, 45, sell: false)], DepthIssue.crossed),
        ('gap', [ask, bid, level(3, 46)], DepthIssue.invalidLevel),
        ('duplicate', [ask, bid, level(1, 46)], DepthIssue.invalidLevel),
        ('reversed asks', [ask, bid, level(2, 43)], DepthIssue.invalidLevel),
        (
          'reversed bids',
          [ask, bid, level(2, 45, sell: false)],
          DepthIssue.invalidLevel,
        ),
        ('same price', [ask, bid, level(2, 44.3)], DepthIssue.invalidLevel),
        ('zero', [bid, level(0, 45)], DepthIssue.invalidLevel),
        for (final n in [
          0.0,
          -1.5,
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ])
          ('bad price $n', [bid, level(1, n)], DepthIssue.invalidLevel),
        for (final n in [0, -1])
          ('bad size $n', [bid, level(1, 45, qty: n)], DepthIssue.invalidLevel),
      ]) {
    test('거부 · $name', () {
      final b = MarketDepthBook.inspect(values);
      expect(b.issue, reason);
      expect(b.asks, isEmpty);
      expect(b.bids, isEmpty);
      expect([b.spread, b.askQuantity, b.bidQuantity], everyElement(isNull));
    });
  }
  test('양쪽 최우선 호가가 같으면 차이는 0이다', () {
    final b = MarketDepthBook.inspect([level(1, 44.2), bid]);
    expect(b.issue, isNull);
    expect(b.spread, Decimal.zero);
  });
  test('전달 순서와 무관하게 정렬하고 소수와 수량 합계를 정확히 계산한다', () {
    const large = 9223372036854775807;
    final input = [
      level(2, 45, qty: large),
      bid,
      level(1, 44.2001, qty: large),
      level(2, 41, sell: false),
    ];
    final b = MarketDepthBook.inspect(input);
    expect(input.first.level, 2);
    input.clear();
    expect(b.asks.map((v) => v.price), [44.2001, 45]);
    expect(b.bids.map((v) => v.price), [44.2, 41]);
    expect(b.askQuantity, BigInt.parse('18446744073709551614'));
    expect(b.bidQuantity, BigInt.from(244));
    expect(b.spread, Decimal.parse('0.0001'));
    expect(b.asks.clear, throwsUnsupportedError);
    expect(b.bids.clear, throwsUnsupportedError);
  });
}
