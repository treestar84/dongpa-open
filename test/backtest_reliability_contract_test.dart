import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/backtest/backtest_data_preflight.dart';
import 'package:trade_bot/data/backtest/backtest_input_digest.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';
import 'package:trade_bot/domain/backtest/execution_cost_calibration.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';

void main() {
  group('백테스트 데이터 계약', () {
    test('미 동부 정규·조기 마감 시각, 추수감사절과 주말을 구분한다', () {
      expect(
        latestCompletedBacktestSession(DateTime(2026, 11, 27, 12, 59)),
        DateTime(2026, 11, 25),
      );
      expect(
        latestCompletedBacktestSession(DateTime(2026, 11, 27, 13)),
        DateTime(2026, 11, 27),
      );
      expect(
        latestCompletedBacktestSession(DateTime(2026, 11, 29, 18)),
        DateTime(2026, 11, 27),
      );
      expect(
        latestCompletedBacktestSession(DateTime(2026, 11, 30, 15, 59)),
        DateTime(2026, 11, 27),
      );
      expect(
        latestCompletedBacktestSession(DateTime(2026, 11, 30, 16)),
        DateTime(2026, 11, 30),
      );
    });

    test('종료일 하루 누락도 차단하되 주말·휴장·조기 마감 전에는 직전 종가를 쓴다', () {
      final close = DateTime(2026, 11, 25);
      BacktestDataCoverage range(DateTime end, DateTime now) =>
          preflightBacktestData(
            prices: [(DateTime(2026, 11, 24), 10.0), (close, 11.0)],
            requestedStart: DateTime(2026, 11, 24),
            requestedEnd: end,
            requiredWarmupBars: 0,
            now: now,
          );
      final end = DateTime(2026, 11, 27);
      expect(
        range(DateTime(2026, 11, 26), DateTime(2026, 12, 1)).canExecute,
        isTrue,
      );
      expect(range(end, DateTime(2026, 11, 27, 12, 59)).canExecute, isTrue);
      final missing = range(end, DateTime(2026, 11, 27, 13));
      expect(missing.canExecute, isFalse);
      expect(missing.issues.map((i) => i.code), contains('END_NOT_COVERED'));
      expect(
        range(DateTime(2026, 11, 29), DateTime(2026, 12, 1)).canExecute,
        isFalse,
      );
      expect(
        latestCompletedBacktestSession(
          DateTime(2026, 12, 1),
          through: DateTime(2026, 11, 29),
        ),
        end,
      );
    });

    test('공식 휴장일만 휴장일로 취급한다', () {
      final closed = buildObservedClosedWeekdays([
        (DateTime(2025, 7, 3), 100.0),
        (DateTime(2025, 7, 7), 101.0),
      ]);

      expect(closed, contains(DateTime(2025, 7, 4)));
      expect(closed, isNot(contains(DateTime(2025, 7, 5))));
      expect(closed, isNot(contains(DateTime(2025, 7, 6))));
    });

    test('토요일 신정은 전날 금요일을 휴장으로 만들지 않는다', () {
      expect(
        UsEquityBacktestCalendar.isTradingDay(DateTime(2021, 12, 31)),
        isTrue,
      );
      expect(
        UsEquityBacktestCalendar.isTradingDay(DateTime(2022, 1, 3)),
        isTrue,
      );
    });

    test('정상 거래일 한 봉 누락은 조용히 휴장 처리하지 않고 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [
          (DateTime(2025, 7, 2), 100.0),
          (DateTime(2025, 7, 3), 101.0),
          // 7/4 휴장 뒤 정상 거래일인 7/7을 의도적으로 누락.
          (DateTime(2025, 7, 8), 102.0),
        ],
        requestedStart: DateTime(2025, 7, 2),
        requiredWarmupBars: 0,
        now: DateTime(2025, 7, 9),
      );

      expect(coverage.canExecute, isFalse);
      expect(
        coverage.issues.map((issue) => issue.code),
        contains('MISSING_TRADING_DAYS'),
      );
      expect(
        coverage.issues
            .firstWhere((issue) => issue.code == 'MISSING_TRADING_DAYS')
            .message,
        contains('2025-07-07'),
      );
    });

    test('공식 휴장일 가격 봉도 입력 오류로 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [
          (DateTime(2025, 7, 3), 100.0),
          (DateTime(2025, 7, 4), 101.0),
          (DateTime(2025, 7, 7), 102.0),
        ],
        requestedStart: DateTime(2025, 7, 3),
        requiredWarmupBars: 0,
        now: DateTime(2025, 7, 8),
      );

      expect(coverage.canExecute, isFalse);
      expect(
        coverage.issues.map((issue) => issue.code),
        contains('UNEXPECTED_MARKET_CLOSED_BARS'),
      );
    });

    test('명시한 과거 종료일의 해시는 뒤에 추가된 신규 봉으로 변하지 않는다', () {
      final historical = [
        (DateTime(2024, 1, 2), 100.0),
        (DateTime(2024, 1, 3), 101.0),
      ];
      final withFuture = [...historical, (DateTime(2024, 1, 4), 102.0)];
      final first = marketDataSha256(
        symbol: 'SOXL',
        prices: historical,
        simulationEnd: DateTime(2024, 1, 3),
        weekModes: const [],
      );
      final second = marketDataSha256(
        symbol: 'SOXL',
        prices: withFuture
            .where((p) => !p.$1.isAfter(DateTime(2024, 1, 3)))
            .toList(),
        simulationEnd: DateTime(2024, 1, 3),
        weekModes: const [],
      );
      expect(second, first);
    });

    test('해시는 봉·신호 입력 순서가 달라도 canonical 값이 같다', () {
      final ordered = [
        (DateTime(2024, 1, 2), 100.0),
        (DateTime(2024, 1, 3), 101.0),
      ];
      final digest = marketDataSha256(
        symbol: 'SOXL',
        prices: ordered,
        simulationEnd: DateTime(2024, 1, 3),
        signalInputs: const ['2024-W01,40', '2024-W02,50'],
      );
      final reordered = marketDataSha256(
        symbol: 'soxl',
        prices: ordered.reversed.toList(),
        simulationEnd: DateTime(2024, 1, 3),
        signalInputs: const ['2024-W02,50', '2024-W01,40'],
      );
      expect(reordered, digest);
    });

    test('요청 범위 밖 시작과 부족한 워밍업은 실행을 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [(DateTime(2024, 1, 2), 100.0), (DateTime(2024, 1, 3), 101.0)],
        requestedStart: DateTime(2024, 1, 1),
        requiredWarmupBars: 1,
        now: DateTime(2024, 1, 4),
      );
      expect(coverage.canExecute, isFalse);
      expect(coverage.issues.map((i) => i.code), contains('START_NOT_COVERED'));
      expect(
        coverage.issues.map((i) => i.code),
        contains('INSUFFICIENT_WARMUP'),
      );
    });

    test('엄격 계약은 단절된 지표·워밍업 구간을 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [
          (DateTime(2020, 1, 2), 50.0),
          (DateTime(2025, 1, 6), 100.0),
          (DateTime(2025, 1, 7), 101.0),
        ],
        requestedStart: DateTime(2025, 1, 6),
        requestedEnd: DateTime(2025, 1, 7),
        requiredWarmupBars: 1,
        now: DateTime(2025, 1, 8),
      );

      expect(coverage.canExecute, isFalse);
      expect(
        coverage.issues.map((issue) => issue.code),
        contains('MISSING_ENGINE_INPUT_DAYS'),
      );
    });

    test('엄격 계약은 최신 모드의 미래 가격 봉을 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [
          (DateTime(2025, 1, 6), 100.0),
          (DateTime(2025, 1, 7), 101.0),
          (DateTime(2025, 1, 8), 102.0),
        ],
        requestedStart: DateTime(2025, 1, 6),
        requiredWarmupBars: 0,
        now: DateTime(2025, 1, 7),
        fetchedAtUtc: DateTime.utc(2025, 1, 7),
      );

      expect(coverage.canExecute, isFalse);
      expect(
        coverage.issues.map((issue) => issue.code),
        contains('FUTURE_PRICE_BARS'),
      );
    });

    test('엄격 계약은 조회만 최신인 오래된 가격을 차단한다', () {
      final coverage = preflightBacktestData(
        prices: [(DateTime(2025, 1, 2), 100.0), (DateTime(2025, 1, 3), 101.0)],
        requestedStart: DateTime(2025, 1, 2),
        requiredWarmupBars: 0,
        now: DateTime(2025, 2, 3),
        fetchedAtUtc: DateTime.utc(2025, 2, 3),
      );

      expect(coverage.canExecute, isFalse);
      expect(
        coverage.issues.map((issue) => issue.code),
        contains('LATEST_SESSION_NOT_COVERED'),
      );
    });

    test('명시적 호환 계약은 기존 전략의 사전점검 결과를 보존한다', () {
      final coverage = preflightBacktestData(
        prices: [
          (DateTime(2020, 1, 2), 50.0),
          (DateTime(2025, 1, 6), 100.0),
          (DateTime(2025, 1, 7), 101.0),
        ],
        requestedStart: DateTime(2025, 1, 6),
        requestedEnd: DateTime(2025, 1, 7),
        requiredWarmupBars: 1,
        now: DateTime(2025, 1, 8),
        policy: BacktestDataValidationPolicy.legacyCompatible,
      );

      expect(coverage.canExecute, isTrue);
      expect(
        coverage.issues.map((issue) => issue.code),
        isNot(contains('MISSING_ENGINE_INPUT_DAYS')),
      );
    });
  });

  group('실체결 비용 보정', () {
    final tracked = TrackedOrder(
      id: 't1',
      phase: OrderPhase.filled,
      method: 'MOC',
      side: OrderSide.buy,
      qty: 10,
      price: 100,
      createdAt: DateTime(2025, 1, 2, 15),
      orderNo: 'A1',
      symbol: 'SOXL',
      exchange: 'NYSE',
    );

    FilledOrder filled({
      String qty = '10',
      String orderNo = 'A1',
      String? day = '20250102',
      String exchange = 'NYSE',
    }) => FilledOrder(
      orderNo: orderNo,
      symbol: 'SOXL',
      exchange: exchange,
      tradingDate: day,
      side: 'buy',
      ordQty: '10',
      filledQty: qty,
      filledPrice: 100.5,
      orderTime: '155900',
    );

    test('부분체결과 주문번호 불일치는 표본으로 만들지 않는다', () {
      expect(
        ExecutionCostObservation.fromExactMatch(
          brokerScope: 'kis',
          tracked: tracked,
          filled: filled(qty: '9'),
          closePrice: 100,
          observedAtUtc: DateTime.utc(2025, 1, 2),
        ),
        isNull,
      );
      expect(
        ExecutionCostObservation.fromExactMatch(
          brokerScope: 'kis',
          tracked: tracked,
          filled: filled(orderNo: 'OTHER'),
          closePrice: 100,
          observedAtUtc: DateTime.utc(2025, 1, 2),
        ),
        isNull,
      );
    });

    test('브로커 거래일·거래소와 전량 체결이 확인된 비용만 사용한다', () {
      ExecutionCostObservation? match(FilledOrder fill) =>
          ExecutionCostObservation.fromExactMatch(
            brokerScope: 'kis:live:fixture',
            tracked: tracked,
            filled: fill,
            closePrice: 100,
            observedAtUtc: DateTime.utc(2025, 1, 3),
          );
      expect(match(filled())?.adverseCostBps, closeTo(50, .0001));
      for (final other in [
        filled(qty: '9.6'),
        filled(qty: 'NaN'),
        filled(day: null),
        filled(day: '20250103'),
        filled(exchange: 'NASD'),
      ]) {
        expect(match(other), isNull);
      }
    });

    test('매수·매도 각각 10건 전에는 추천하지 않는다', () {
      final samples = List.generate(
        10,
        (i) => ExecutionCostObservation(
          id: 'b$i',
          brokerScope: 'kis',
          orderNo: 'b$i',
          symbol: 'SOXL',
          side: 'buy',
          method: 'MOC',
          tradeDate: DateTime(2025, 1, i + 1),
          filledQty: 1,
          paperModelFillPrice: 100,
          actualFillPrice: 100.1,
          adverseCostBps: 10,
          observedAtUtc: DateTime.utc(2025, 1, 1),
        ),
      );
      expect(
        recommendExecutionCost(
          observations: samples,
          brokerScope: 'kis',
          symbol: 'SOXL',
          nowUtc: DateTime.utc(2025, 2, 1),
        ),
        isNull,
      );
    });
  });
}
