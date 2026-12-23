// 신규 종목지표 5종(WaveTrend / MFI / Keltner / Parabolic SAR / Hull MA)의
// 손계산 검증 벡터 + 판정 상태 매핑 + 워밍업 경계 테스트.
//
// 각 지표는 public snapshot/series 함수를 직접 호출해 손으로 산출한 기대값
// 상수와 비교한다. WaveTrend는 정의(첫 값 시드 EMA)를 독립 재구현한 오라클로
// 교차 검증하고, 나머지는 소수점까지 손계산한 상수를 박는다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

MarketChartBar _bar({
  required double high,
  required double low,
  required double close,
  int volume = 100,
}) {
  return MarketChartBar(
    time: DateTime.utc(2024, 1, 1).add(const Duration(days: 1)),
    open: close,
    high: high,
    low: low,
    close: close,
    volume: volume,
  );
}

MarketChartBar _flatBar(double typical, {int volume = 100}) {
  return _bar(high: typical, low: typical, close: typical, volume: volume);
}

/// 시퀀셜 날짜를 부여해 정렬이 안정적이도록 재구성한다.
List<MarketChartBar> _dated(List<MarketChartBar> bars) {
  final start = DateTime.utc(2024, 1, 1);
  return [
    for (var i = 0; i < bars.length; i += 1)
      MarketChartBar(
        time: start.add(Duration(days: i)),
        open: bars[i].open,
        high: bars[i].high,
        low: bars[i].low,
        close: bars[i].close,
        volume: bars[i].volume,
      ),
  ];
}

/// 첫 값 시드 EMA(alpha=2/(n+1)) — 계산기 `_emaSeries`와 동일한 정의를
/// 독립 재구현한 오라클.
List<double> _emaFirstSeed(List<double> values, int period) {
  final multiplier = 2 / (period + 1);
  var current = values.first;
  return [
    for (final value in values)
      current = (value - current) * multiplier + current,
  ];
}

void main() {
  group('WaveTrend (LazyBear)', () {
    test('상수 시계열은 d=0 방어로 WT1=WT2=0 (손계산)', () {
      final bars = _dated([for (var i = 0; i < 8; i += 1) _flatBar(10)]);
      final snapshot = waveTrendSnapshot(bars)!;
      expect(snapshot.wt1, closeTo(0, 1e-9));
      expect(snapshot.wt2, closeTo(0, 1e-9));
    });

    test('독립 오라클(첫 값 시드 EMA)과 WT1·WT2가 일치한다', () {
      final rng = math.Random(7);
      final bars = _dated([
        for (var i = 0; i < 60; i += 1)
          () {
            final base = 40 + 6 * math.sin(i * 0.3) + rng.nextDouble() * 2;
            return _bar(high: base + 1.5, low: base - 1.5, close: base);
          }(),
      ]);
      final ap = [for (final bar in bars) (bar.high + bar.low + bar.close) / 3];
      final esa = _emaFirstSeed(ap, 10);
      final d = _emaFirstSeed(
        [for (var i = 0; i < ap.length; i += 1) (ap[i] - esa[i]).abs()],
        10,
      );
      final ci = [
        for (var i = 0; i < ap.length; i += 1)
          d[i] == 0 ? 0.0 : (ap[i] - esa[i]) / (0.015 * d[i]),
      ];
      final wt1 = _emaFirstSeed(ci, 21);
      final wt2 = [
        for (var i = 0; i < wt1.length; i += 1)
          i < 3
              ? wt1.sublist(0, i + 1).reduce((a, b) => a + b) / (i + 1)
              : (wt1[i] + wt1[i - 1] + wt1[i - 2] + wt1[i - 3]) / 4,
      ];

      final snapshot = waveTrendSnapshot(bars)!;
      expect(snapshot.wt1, closeTo(wt1.last, 1e-9));
      expect(snapshot.wt2, closeTo(wt2.last, 1e-9));
      expect(snapshot.priorWt1, closeTo(wt1[wt1.length - 2], 1e-9));
    });

    test('손계산 절대 벡터: 7봉 합성 시계열의 wt1/wt2 고정값', () {
      // 독립 손계산(정의 그대로, 계산기 코드 미참조). 평탄봉이라 ap=typical.
      // ap  = [10, 12, 11, 13, 12, 14, 13]
      // esa=EMA(ap,10), α1=2/11: [10, 10.3636, 10.4793, 10.9376, 11.1308,
      //                           11.6525, 11.8975]
      // d=EMA(|ap-esa|,10):      [0, 0.2975, 0.3381, 0.6516, 0.6912,
      //                           0.9923, 1.0124]
      // ci=(ap-esa)/(0.015·d):   [0, 366.6667, 102.6667, 211.0063, 83.84,
      //                           157.7135, 72.6045]
      // wt1=EMA(ci,21), α2=2/22:  [0, 33.3333, 39.6364, 55.2154, 57.8177,
      //                           66.8991, 67.4178]
      // wt2=SMA(wt1,4):          [..., 54.8922, 61.8375]
      final bars = _dated([
        _flatBar(10),
        _flatBar(12),
        _flatBar(11),
        _flatBar(13),
        _flatBar(12),
        _flatBar(14),
        _flatBar(13),
      ]);
      final snapshot = waveTrendSnapshot(bars)!;
      expect(snapshot.wt1, closeTo(67.4178, 1e-4));
      expect(snapshot.wt2, closeTo(61.8375, 1e-4));
      expect(snapshot.priorWt1, closeTo(66.8991, 1e-4));
      expect(snapshot.priorWt2, closeTo(54.8922, 1e-4));
    });

    test('워밍업 부족(35봉 미만)은 unavailable', () {
      final statuses = calculateIndicatorStatuses(
        bars: _dated([for (var i = 0; i < 20; i += 1) _flatBar(10 + i.toDouble())]),
        benchmarkBars: const [],
      );
      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.waveTrend,
      );
      expect(status.availability, IndicatorAvailability.unavailable);
    });

    test('상수 시계열(35봉+)의 판정은 neutral', () {
      final statuses = calculateIndicatorStatuses(
        bars: _dated([for (var i = 0; i < 40; i += 1) _flatBar(10)]),
        benchmarkBars: const [],
      );
      final status = statuses.singleWhere(
        (item) => item.family == IndicatorFamily.waveTrend,
      );
      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.neutral);
    });
  });

  group('Money Flow Index', () {
    // 손계산: typical=close(H=L=C), 모든 vol=100, period=3.
    // closes 10,11,12,11,13 → index4 window(i=2,3,4):
    //   up 12(×100=1200) / down 11(1100) / up 13(1300)
    //   pos=2500, neg=1100, MFR=25/11, MFI=100-100/(1+25/11)=69.4444...
    final mfiBars = _dated([
      _flatBar(10),
      _flatBar(11),
      _flatBar(12),
      _flatBar(11),
      _flatBar(13),
    ]);

    test('혼합 케이스 MFI 손계산 (69.4444)', () {
      final snapshot = moneyFlowIndexSnapshot(mfiBars, period: 3)!;
      expect(snapshot.mfi, closeTo(69.44444444, 1e-6));
      // prior(index3) window(i=1,2,3): up 11,12 / down 11 → pos=2300 neg=1100
      expect(snapshot.priorMfi, closeTo(67.64705882, 1e-6));
    });

    test('완전 평탄(pos·neg 모두 0)은 MFI=50 중립', () {
      // typical이 전혀 변하지 않으면 상승·하락 자금흐름이 모두 0이다. 예전에는
      // negative==0만 보고 100(과매수)으로 오판했으나 방향성이 없으므로 50.
      final flat = _dated([for (var i = 0; i < 6; i += 1) _flatBar(12)]);
      expect(moneyFlowIndexSnapshot(flat, period: 3)!.mfi, closeTo(50, 1e-9));
    });

    test('전량 상승은 MFI=100, 전량 하락은 MFI=0', () {
      final up = _dated([for (var i = 0; i < 6; i += 1) _flatBar(10 + i.toDouble())]);
      final down =
          _dated([for (var i = 0; i < 6; i += 1) _flatBar(20 - i.toDouble())]);
      expect(moneyFlowIndexSnapshot(up, period: 3)!.mfi, closeTo(100, 1e-9));
      expect(moneyFlowIndexSnapshot(down, period: 3)!.mfi, closeTo(0, 1e-9));
    });

    test('전량 상승은 caution, 전량 하락은 strongBuy 매핑', () {
      final up =
          _dated([for (var i = 0; i < 20; i += 1) _flatBar(10 + i.toDouble())]);
      final down =
          _dated([for (var i = 0; i < 20; i += 1) _flatBar(60 - i.toDouble())]);
      final upStatus = calculateIndicatorStatuses(bars: up, benchmarkBars: const [])
          .singleWhere((item) => item.family == IndicatorFamily.moneyFlowIndex);
      final downStatus =
          calculateIndicatorStatuses(bars: down, benchmarkBars: const [])
              .singleWhere(
                (item) => item.family == IndicatorFamily.moneyFlowIndex,
              );
      expect(upStatus.state, IndicatorSignalState.caution);
      expect(downStatus.state, IndicatorSignalState.strongBuy);
    });
  });

  group('Keltner Channels', () {
    // 손계산: EMA3(첫 값 시드, alpha=0.5) + ATR3(RMA), 배수 2.
    // closes 10..14, 모든 TR=2 → ATR=2. EMA4=13.0625.
    //   upper=17.0625, lower=9.0625, position=(14-13.0625)/4=0.234375.
    final kcBars = _dated([
      _bar(high: 11, low: 9, close: 10),
      _bar(high: 12, low: 10, close: 11),
      _bar(high: 13, low: 11, close: 12),
      _bar(high: 14, low: 12, close: 13),
      _bar(high: 15, low: 13, close: 14),
    ]);

    test('밴드·ATR·위치 손계산', () {
      final snapshot = keltnerSnapshot(
        kcBars,
        emaPeriod: 3,
        atrPeriod: 3,
        multiplier: 2.0,
      )!;
      expect(snapshot.atr, closeTo(2.0, 1e-9));
      expect(snapshot.middle, closeTo(13.0625, 1e-9));
      expect(snapshot.upper, closeTo(17.0625, 1e-9));
      expect(snapshot.lower, closeTo(9.0625, 1e-9));
      expect(snapshot.position, closeTo(0.234375, 1e-9));
    });

    test('저변동 상승 추세는 스퀴즈 판정', () {
      final snapshot = keltnerSnapshot(
        kcBars,
        emaPeriod: 3,
        atrPeriod: 3,
        multiplier: 2.0,
      )!;
      expect(snapshot.squeezeOn, isTrue);
    });

    test('꾸준한 상승 추세(20봉+)의 판정은 매수측(healthy/buy)', () {
      final bars =
          _dated([for (var i = 0; i < 30; i += 1) () {
            final close = 20 + i * 0.5;
            return _bar(high: close + 0.6, low: close - 0.6, close: close);
          }()]);
      final status = calculateIndicatorStatuses(bars: bars, benchmarkBars: const [])
          .singleWhere((item) => item.family == IndicatorFamily.keltnerChannels);
      expect(
        {IndicatorSignalState.healthy, IndicatorSignalState.buy},
        contains(status.state),
      );
    });
  });

  group('Parabolic SAR', () {
    // 손계산 시나리오: 상승 5봉 뒤 마지막 봉 급락으로 숏 플립(requiredBars=6에
    // 맞춰 플립이 6번째 봉에 오게 함), 7번째 봉은 숏 유지.
    final sarBars = _dated([
      _bar(high: 10, low: 8, close: 9),
      _bar(high: 12, low: 9, close: 11),
      _bar(high: 13, low: 10, close: 12),
      _bar(high: 14, low: 11, close: 13),
      _bar(high: 15, low: 12, close: 14),
      _bar(high: 15.5, low: 6, close: 6.5),
      _bar(high: 8, low: 5, close: 6),
    ]);

    test('SAR 시리즈 손계산 [null,null,8.0,8.2,8.548,15.0,15.5]', () {
      final series = parabolicSarSeries(sarBars);
      expect(series[0], isNull);
      expect(series[1], isNull);
      expect(series[2], closeTo(8.0, 1e-9));
      expect(series[3], closeTo(8.2, 1e-9));
      expect(series[4], closeTo(8.548, 1e-9));
      expect(series[5], closeTo(15.0, 1e-9)); // 플립: SAR=직전 EP=15
      expect(series[6], closeTo(15.5, 1e-9)); // 숏 클램프: max(직전 2봉 고가)
    });

    test('플립 봉에서 danger, 숏 유지 봉에서 avoid 매핑', () {
      final flipStatus =
          calculateIndicatorStatuses(
            bars: _dated(sarBars.sublist(0, 6)),
            benchmarkBars: const [],
          ).singleWhere((item) => item.family == IndicatorFamily.parabolicSar);
      expect(flipStatus.state, IndicatorSignalState.danger);
      expect(flipStatus.metrics['parabolicSarDirection'], -1.0);
      expect(flipStatus.metrics['parabolicSarFlipState'], 1.0);

      final sustainedStatus =
          calculateIndicatorStatuses(bars: sarBars, benchmarkBars: const [])
              .singleWhere(
                (item) => item.family == IndicatorFamily.parabolicSar,
              );
      expect(sustainedStatus.state, IndicatorSignalState.avoid);
      expect(sustainedStatus.metrics['parabolicSarFlipState'], 0.0);
    });
  });

  group('Hull Moving Average', () {
    test('선형 램프에서 HMA=현재 종가 (WMA 합성 손계산)', () {
      // 선형 램프는 WMA 지연이 0이라 HMA(n)=현재값이 되어야 한다.
      final bars = _dated([
        for (var i = 0; i < 6; i += 1)
          _bar(high: 10 + i + 0.5, low: 10 + i - 0.5, close: 10 + i.toDouble()),
      ]);
      final series = hullMaSeries(bars, 4);
      expect(series[4], closeTo(14.0, 1e-9));
      expect(series[5], closeTo(15.0, 1e-9));
    });

    test('상승 추세는 매수측(strongBuy/buy) 판정', () {
      final bars =
          _dated([for (var i = 0; i < 70; i += 1) () {
            final close = 20 + i * 0.6;
            return _bar(high: close + 0.5, low: close - 0.5, close: close);
          }()]);
      final status = calculateIndicatorStatuses(bars: bars, benchmarkBars: const [])
          .singleWhere(
            (item) => item.family == IndicatorFamily.hullMovingAverage,
          );
      expect(
        {IndicatorSignalState.strongBuy, IndicatorSignalState.buy},
        contains(status.state),
      );
      expect(status.metrics['hullHmaLong'], isNotNull);
    });

    test('가용 임계는 12봉 — 11봉은 unavailable, 12봉은 available', () {
      // HMA(9)는 마지막·직전 두 값이 모두 있어야 rising을 판정하는데, 직전
      // HMA는 12번째 봉에서야 확정된다(11봉이면 priorHma가 null). requiredBars
      // 를 11로 두면 11봉에서 계산 데이터 부족으로 떨어졌다 — 임계 12로 교정.
      final ramp = [for (var i = 0; i < 12; i += 1) 10 + i.toDouble()];
      List<MarketChartBar> barsOf(int n) => _dated([
        for (var i = 0; i < n; i += 1)
          _bar(high: ramp[i] + 0.5, low: ramp[i] - 0.5, close: ramp[i]),
      ]);
      final at11 = calculateIndicatorStatuses(bars: barsOf(11), benchmarkBars: const [])
          .singleWhere((item) => item.family == IndicatorFamily.hullMovingAverage);
      expect(at11.availability, IndicatorAvailability.unavailable);
      final at12 = calculateIndicatorStatuses(bars: barsOf(12), benchmarkBars: const [])
          .singleWhere((item) => item.family == IndicatorFamily.hullMovingAverage);
      expect(at12.availability, IndicatorAvailability.available);
    });

    test('HMA55 보조선은 데이터 부족 시 생략', () {
      final bars =
          _dated([for (var i = 0; i < 15; i += 1) _flatBar(10 + i.toDouble())]);
      final snapshot = hullMovingAverageSnapshot(bars)!;
      expect(snapshot.hmaLong, isNull);
    });
  });
}
