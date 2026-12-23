import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';

void main() {
  group('computeBuyHold', () {
    test('빈 목록이면 전부 0', () {
      final r = computeBuyHold(const []);
      expect(r.totalReturnRate, 0.0);
      expect(r.cagr, 0.0);
      expect(r.maxDrawdownRate, 0.0);
    });

    test('가격 1개면 전부 0', () {
      final r = computeBuyHold([(DateTime(2020, 1, 1), 100.0)]);
      expect(r.totalReturnRate, 0.0);
      expect(r.cagr, 0.0);
      expect(r.maxDrawdownRate, 0.0);
    });

    test('단조 상승이면 최대낙폭이 0이다', () {
      final start = DateTime(2020, 1, 1);
      final prices = [
        (start, 100.0),
        (start.add(const Duration(days: 10)), 105.0),
        (start.add(const Duration(days: 20)), 110.0),
        (start.add(const Duration(days: 30)), 120.0),
      ];
      final r = computeBuyHold(prices);

      expect(r.maxDrawdownRate, 0.0);
      expect(r.totalReturnRate, closeTo(0.2, 1e-9)); // (120-100)/100
    });

    test('알려진 시계열의 totalReturn/CAGR/MDD가 수기값과 일치한다', () {
      // 첫 종가 100, 730일(정확히 2년) 뒤 종가 144.
      // - totalReturnRate = (144-100)/100 = 0.44
      // - cagr = sqrt(144/100) - 1 = 1.2 - 1 = 0.2 (years = 730/365 = 2)
      // - 중간에 130(신고점) -> 80(저점)으로 하락 후 144(신고점)로 마감.
      //   maxDrawdownRate = (130-80)/130 = 50/130 ≈ 0.3846153846
      final start = DateTime(2020, 1, 1);
      final prices = [
        (start, 100.0),
        (start.add(const Duration(days: 200)), 130.0),
        (start.add(const Duration(days: 400)), 80.0),
        (start.add(const Duration(days: 730)), 144.0),
      ];

      final r = computeBuyHold(prices);

      expect(r.totalReturnRate, closeTo(0.44, 1e-9));
      expect(r.cagr, closeTo(0.2, 1e-9));
      expect(r.maxDrawdownRate, closeTo(50 / 130, 1e-9));
    });

    test('시작 종가가 0이면 totalReturnRate는 0으로 폴백한다', () {
      final start = DateTime(2020, 1, 1);
      final prices = [
        (start, 0.0),
        (start.add(const Duration(days: 30)), 50.0),
      ];
      final r = computeBuyHold(prices);

      expect(r.totalReturnRate, 0.0);
      // startPrice가 양수가 아니므로 cagr도 totalReturnRate로 폴백한다.
      expect(r.cagr, 0.0);
    });

    test('1년 미만은 CAGR로 연율화하지 않고 기간수익률로 표시한다', () {
      final start = DateTime(2025, 1, 2);
      final r = computeBuyHold([
        (start, 100.0),
        (start.add(const Duration(days: 30)), 110.0),
      ]);
      expect(r.cagr, closeTo(0.1, 1e-12));
      expect(r.isAnnualized, isFalse);
      expect(r.spanDays, 30);
    });

    test('초기 기준점은 기간 길이에만 포함하고 수익률 기준 가격은 유지한다', () {
      final firstPrice = DateTime(2025, 1, 2);
      final r = computeBuyHold([
        (firstPrice, 100.0),
        (DateTime(2026, 1, 2), 110.0),
      ], baselineDate: DateTime(2025, 1, 1));
      expect(r.totalReturnRate, closeTo(0.1, 1e-12));
      expect(r.isAnnualized, isTrue);
      expect(r.spanDays, 366);
    });
  });
}
