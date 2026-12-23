import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/monte_carlo.dart';

void main() {
  group('runMonteCarlo', () {
    test('2건 미만이면 null 반환', () {
      expect(
        runMonteCarlo(tradePnls: [], initialCapital: 10000),
        isNull,
      );
      expect(
        runMonteCarlo(tradePnls: [100], initialCapital: 10000),
        isNull,
      );
    });

    test('동일 seed는 동일 결과를 낸다 (결정론)', () {
      final tradePnls = [120.0, -80.0, 50.0, -30.0, 200.0, -60.0];
      final r1 = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 300, seed: 7),
      )!;
      final r2 = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 300, seed: 7),
      )!;

      expect(r1.totalReturn, equals(r2.totalReturn));
      expect(r1.maxDrawdown, equals(r2.maxDrawdown));
      expect(r1.lossProbability, equals(r2.lossProbability));
      expect(r1.pathCount, 300);
      expect(r1.tradeCount, tradePnls.length);
    });

    test('다른 seed는 (일반적으로) 다른 결과를 낸다', () {
      final tradePnls = [120.0, -80.0, 50.0, -30.0, 200.0, -60.0, 15.0, -5.0];
      final r1 = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 1),
      )!;
      final r2 = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 2),
      )!;

      expect(r1.totalReturn, isNot(equals(r2.totalReturn)));
    });

    test('전 트레이드가 동일값이면 분위 폭이 0이다', () {
      final tradePnls = [100.0, 100.0, 100.0, 100.0];
      final r = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 200, seed: 42),
      )!;

      // 재표집해도 모든 값이 100이므로 경로별 결과가 항상 동일해야 한다.
      expect(r.totalReturn.p05, closeTo(r.totalReturn.p95, 1e-9));
      expect(r.totalReturn.p50, closeTo(r.totalReturn.p95, 1e-9));
      expect(r.maxDrawdown.p05, closeTo(r.maxDrawdown.p95, 1e-9));
      // 모든 트레이드가 이익이므로 낙폭도 0이어야 한다.
      expect(r.maxDrawdown.p50, closeTo(0.0, 1e-9));
    });

    test('전부 양수 트레이드면 lossProbability는 0이다', () {
      final tradePnls = [10.0, 20.0, 5.0, 30.0, 15.0];
      final r = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 99),
      )!;

      expect(r.lossProbability, 0.0);
      // 항상 이익만 나므로 총수익률 분위수도 모두 양수여야 한다.
      expect(r.totalReturn.p05, greaterThan(0.0));
    });

    test('전부 음수 트레이드면 lossProbability는 1이다', () {
      final tradePnls = [-10.0, -20.0, -5.0, -30.0, -15.0];
      final r = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 3),
      )!;

      expect(r.lossProbability, 1.0);
    });

    test('큰 음수 트레이드 반복으로 자본이 소진돼도 maxDrawdown은 1.0을 넘지 않는다', () {
      // initialCapital(1000)보다 훨씬 큰 손실 트레이드를 섞어 경로 도중
      // equity가 음수로 내려가려는 상황을 강제한다.
      final tradePnls = [-5000.0, -3000.0, 100.0, -4000.0, 50.0];
      final r = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 1000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 5),
      )!;

      expect(r.maxDrawdown.p50, lessThanOrEqualTo(1.0));
      expect(r.maxDrawdown.p95, lessThanOrEqualTo(1.0));
      expect(r.lossProbability, greaterThan(0.0));
    });

    test('파산(equity=0) 경로는 이후 양수 pnl로 부활하지 않는다', () {
      // 첫 트레이드가 자본을 정확히 0으로 만들고, 이후 트레이드는 전부 큰
      // 양수라 재표집 경로 대부분이 "파산 후 부활" 유혹에 노출된다.
      final tradePnls = [-1000.0, 5000.0, 5000.0, 5000.0];
      final r = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 1000,
        spec: const MonteCarloSpec(pathCount: 500, seed: 21),
      )!;

      // 순서상 첫 표집이 -1000이면 즉시 파산 확정(totalReturn=-1.0,
      // maxDrawdown=1.0)이어야 하며, 이후 표집된 양수 pnl로 되살아나면 안 된다.
      expect(r.totalReturn.p05, -1.0);
      expect(r.lossProbability, greaterThan(0.0));
    });
  });

  group('runMonteCarloInIsolate', () {
    test('Isolate 실행 결과가 동기 실행과 동일하다', () async {
      final tradePnls = [120.0, -80.0, 50.0, -30.0, 200.0, -60.0];
      const spec = MonteCarloSpec(pathCount: 200, seed: 11);

      final sync = runMonteCarlo(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: spec,
      )!;
      final isolateResult = await runMonteCarloInIsolate(
        tradePnls: tradePnls,
        initialCapital: 10000,
        spec: spec,
      );

      expect(isolateResult, isNotNull);
      expect(isolateResult!.totalReturn, equals(sync.totalReturn));
      expect(isolateResult.maxDrawdown, equals(sync.maxDrawdown));
      expect(isolateResult.lossProbability, sync.lossProbability);
    });

    test('트레이드 2건 미만이면 null 반환', () async {
      final result = await runMonteCarloInIsolate(
        tradePnls: [42.0],
        initialCapital: 10000,
      );
      expect(result, isNull);
    });
  });
}
