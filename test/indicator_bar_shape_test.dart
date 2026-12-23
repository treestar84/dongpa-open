// 페이즈 4 봉형태·미시구조 실험 지표 7종의 손계산 검증 + NaN 전파 + 판정 매핑.
//
// 지표 1(봉내부 강도)·4(52주 신고가 비율)·5(Carhart 모멘텀)은 소수점까지 손으로
// 산출한 상수를 박고, 나머지는 정의(공개 시리즈 함수·판정 상태)로 교차 검증한다.
// 공통 계약: 룩백 부족·정의 미정의(c=l 등)는 0으로 숨기지 않고 unavailable로
// 표면화한다(fillna 0 금지). delta 시프트 d≥1이라 룩어헤드가 없다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/indicators/indicator_calculators.dart';
import 'package:trade_bot/domain/indicators/indicator_guide.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';

MarketChartBar _ohlc({
  required double open,
  required double high,
  required double low,
  required double close,
  int volume = 100,
}) {
  return MarketChartBar(
    time: DateTime.utc(2024, 1, 1),
    open: open,
    high: high,
    low: low,
    close: close,
    volume: volume,
  );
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

/// 정렬된 벤치마크(모두 같은 날짜 시퀀스)를 만든다.
List<MarketChartBar> _closes(List<double> closes) {
  return _dated([
    for (final close in closes)
      _ohlc(open: close, high: close + 0.5, low: close - 0.5, close: close),
  ]);
}

IndicatorStatus _statusOf(
  IndicatorFamily family, {
  required List<MarketChartBar> bars,
  List<MarketChartBar> benchmark = const [],
}) {
  return calculateIndicatorStatuses(
    bars: bars,
    benchmarkBars: benchmark,
  ).singleWhere((status) => status.family == family);
}

void main() {
  group('봉내부 강도 (intrabar strength)', () {
    test('손계산: (c−o)/((h−l)+0.001)의 5일 SMA 절대 벡터', () {
      // 6봉. raw[i]=(c−o)/((h−l)+0.001).
      //  bar0 o10 h11 l9  c10 → 0/(2.001)=0
      //  bar1 o10 h12 l10 c12 → 2/(2.001)=0.99950025
      //  bar2 o12 h12 l11 c11 → -1/(1.001)=-0.999000999
      //  bar3 o11 h13 l11 c13 → 2/(2.001)=0.99950025
      //  bar4 o13 h13 l12 c12 → -1/(1.001)=-0.999000999
      //  bar5 o12 h14 l12 c14 → 2/(2.001)=0.99950025
      // SMA5(raw[1..5]) = (0.99950025-0.999000999+0.99950025
      //                    -0.999000999+0.99950025)/5 = 0.39999976/5... 실제:
      //   합 = 0.99950025*3 − 0.999000999*2 = 2.99850075 − 1.998001998
      //       = 1.000498752 → /5 = 0.2000997504
      final bars = _dated([
        _ohlc(open: 10, high: 11, low: 9, close: 10),
        _ohlc(open: 10, high: 12, low: 10, close: 12),
        _ohlc(open: 12, high: 12, low: 11, close: 11),
        _ohlc(open: 11, high: 13, low: 11, close: 13),
        _ohlc(open: 13, high: 13, low: 12, close: 12),
        _ohlc(open: 12, high: 14, low: 12, close: 14),
      ]);
      final series = intrabarStrengthSeries(bars);
      expect(series.last, closeTo(0.2000997504, 1e-9));
      final status = _statusOf(IndicatorFamily.intrabarStrength, bars: bars);
      expect(status.metrics['intrabarStrengthSmoothed'], closeTo(0.2000997504, 1e-9));
      // 0.2 이상 → buy.
      expect(status.state, IndicatorSignalState.buy);
    });

    test('5봉(요구 6봉 미만)은 unavailable — 0으로 숨기지 않음', () {
      final bars = _dated([
        for (var i = 0; i < 5; i += 1)
          _ohlc(open: 10, high: 11, low: 9, close: 10.5),
      ]);
      final status = _statusOf(IndicatorFamily.intrabarStrength, bars: bars);
      expect(status.availability, IndicatorAvailability.unavailable);
    });

    test('전량 상단 마감은 강세(strongBuy)', () {
      final bars = _dated([
        for (var i = 0; i < 8; i += 1)
          _ohlc(open: 10.0 + i, high: 10.9 + i, low: 9.9 + i, close: 10.9 + i),
      ]);
      final status = _statusOf(IndicatorFamily.intrabarStrength, bars: bars);
      expect(status.state, IndicatorSignalState.strongBuy);
    });
  });

  group('봉위치 반전 9일', () {
    test('종가=저가 구간이 끼면 NaN 전파 → unavailable (fillna 0 금지)', () {
      // 10봉 중 현재(마지막) 봉이 종가=저가 → term 미정의.
      final bars = _dated([
        for (var i = 0; i < 9; i += 1)
          _ohlc(open: 10, high: 12, low: 9, close: 11),
        _ohlc(open: 10, high: 12, low: 10, close: 10), // close==low
      ]);
      final status = _statusOf(IndicatorFamily.barPositionReversal9, bars: bars);
      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.reason, contains('종가=저가'));
    });

    test('9봉 전 대비 위치가 내려가면 양수(반전 후보)', () {
      // 9봉 전은 종가가 고가 근처(위치↑), 현재는 저가 근처(위치↓) → reversal>0.
      final bars = _dated([
        _ohlc(open: 10, high: 12, low: 10, close: 11.9), // term 큼(위치 상단)
        for (var i = 0; i < 8; i += 1)
          _ohlc(open: 10, high: 12, low: 10, close: 11),
        _ohlc(open: 10, high: 12, low: 10, close: 10.1), // 위치 하단
      ]);
      final status = _statusOf(IndicatorFamily.barPositionReversal9, bars: bars);
      expect(status.availability, IndicatorAvailability.available);
      expect(status.value, greaterThan(0));
    });
  });

  group('봉위치 델타 1일', () {
    test('6봉 미만은 unavailable', () {
      final bars = _dated([
        for (var i = 0; i < 5; i += 1)
          _ohlc(open: 10, high: 12, low: 10, close: 11),
      ]);
      final status = _statusOf(IndicatorFamily.barPositionDelta1, bars: bars);
      expect(status.availability, IndicatorAvailability.unavailable);
    });

    test('doji(고=저)는 +0.001 방어로 항=0, 평활 정의됨', () {
      final bars = _dated([
        for (var i = 0; i < 8; i += 1) _ohlc(open: 10, high: 10, low: 10, close: 10),
      ]);
      final series = barPositionDelta1Series(bars);
      expect(series.last, closeTo(0, 1e-9));
      final status = _statusOf(IndicatorFamily.barPositionDelta1, bars: bars);
      expect(status.availability, IndicatorAvailability.available);
      expect(status.state, IndicatorSignalState.neutral);
    });
  });

  group('52주 신고가 비율', () {
    test('손계산: 종가/252일 최고 종가 = 비율', () {
      // 253봉. 종가가 0..251 구간에서 최고 251(index 251), 마지막(index 252)은 200.
      // ts_max(close,252) = 마지막 252봉(index 1..252) 중 최고 = 251. 비율=200/251.
      final closes = [
        for (var i = 0; i < 252; i += 1) 100.0 + i, // 100..351? index i close=100+i
      ];
      // 위 정의를 단순화: close = 100 + i (증가), 마지막 봉만 급락.
      final list = <double>[for (var i = 0; i < 252; i += 1) 100.0 + i];
      list.add(300.0); // index 252, 급락(직전 최고 351 대비)
      final bars = _closes(list);
      // 최근 252봉 = index 1..252. 최고 종가 = index 251 = 100+251 = 351.
      final status = _statusOf(IndicatorFamily.high52wRatio, bars: bars);
      expect(status.metrics['high52wMaxClose'], closeTo(351.0, 1e-9));
      expect(status.metrics['high52wClose'], closeTo(300.0, 1e-9));
      expect(status.value, closeTo(300.0 / 351.0, 1e-9));
      // 0.85 = 300/351 ≈ 0.8547 → healthy.
      expect(status.state, IndicatorSignalState.healthy);
      // 참고: 상단 closes는 미사용(가독성 위해 남김).
      expect(closes.length, 252);
    });

    test('신고가에 붙으면(비율 1.0) strongBuy', () {
      final list = [for (var i = 0; i < 253; i += 1) 100.0 + i];
      final status = _statusOf(IndicatorFamily.high52wRatio, bars: _closes(list));
      expect(status.value, closeTo(1.0, 1e-9));
      expect(status.state, IndicatorSignalState.strongBuy);
    });

    test('252봉 미만은 unavailable', () {
      final list = [for (var i = 0; i < 251; i += 1) 100.0 + i];
      final status = _statusOf(IndicatorFamily.high52wRatio, bars: _closes(list));
      expect(status.availability, IndicatorAvailability.unavailable);
    });
  });

  group('Carhart 모멘텀 (12−1)', () {
    test('손계산: ret(252) − ret(21)', () {
      // 253봉, close = 100 * 1.001^i 로 로그선형. 마지막 index 252.
      //   ret252 = c[252]/c[0] − 1 = 1.001^252 − 1
      //   ret21  = c[252]/c[231] − 1 = 1.001^21 − 1
      final list = <double>[
        for (var i = 0; i < 253; i += 1) 100.0 * _pow1001(i),
      ];
      final bars = _closes(list);
      final ret252 = _pow1001(252) - 1;
      final ret21 = _pow1001(21) - 1;
      final expected = ret252 - ret21;
      final status = _statusOf(IndicatorFamily.carhartMomentum, bars: bars);
      expect(status.metrics['carhartReturn252'], closeTo(ret252, 1e-9));
      expect(status.metrics['carhartReturn21'], closeTo(ret21, 1e-9));
      expect(status.value, closeTo(expected, 1e-9));
    });

    test('253봉 미만은 unavailable', () {
      final list = [for (var i = 0; i < 252; i += 1) 100.0 + i];
      final status = _statusOf(IndicatorFamily.carhartMomentum, bars: _closes(list));
      expect(status.availability, IndicatorAvailability.unavailable);
    });
  });

  group('수익률 왜도 60일', () {
    test('변화 없는 수익률(σ=0)은 정의되지 않아 unavailable', () {
      // 종가가 일정하면 일간수익률이 전부 0 → 표준편차 0 → 왜도 미정의.
      final bars = _closes([for (var i = 0; i < 61; i += 1) 50.0]);
      final status = _statusOf(IndicatorFamily.returnSkew60, bars: bars);
      expect(status.availability, IndicatorAvailability.unavailable);
    });

    test('61봉 이상·변동 있으면 available하고 −왜도를 값으로 노출', () {
      final bars = _closes([
        for (var i = 0; i < 80; i += 1) 50.0 + (i % 3 == 0 ? 2.0 : -0.5) * (i % 5),
      ]);
      final status = _statusOf(IndicatorFamily.returnSkew60, bars: bars);
      expect(status.availability, IndicatorAvailability.available);
      // 지표 = −왜도.
      expect(status.metrics['returnSkewIndicator'], closeTo(-status.metrics['returnSkewRaw']!, 1e-12));
    });
  });

  group('롤링 베타 252일', () {
    test('벤치마크 없으면 unavailable', () {
      final bars = _closes([for (var i = 0; i < 260; i += 1) 100.0 + i]);
      final status = _statusOf(IndicatorFamily.rollingBeta252, bars: bars);
      expect(status.availability, IndicatorAvailability.unavailable);
    });

    test('종목 산술수익률 = 3×벤치마크면 베타=3, 위험선호(strongBuy) 판정', () {
      // 변동하는 벤치마크 수익률 r[i]를 만들고 종목 수익률을 정확히 3·r[i]로
      // 구성하면 Cov(3r, r)/Var(r) = 3이 된다.
      final benchReturns = [
        for (var i = 0; i < 259; i += 1) 0.002 * math.sin(i * 0.7),
      ];
      final benchCloses = <double>[100.0];
      final assetCloses = <double>[50.0];
      for (final r in benchReturns) {
        benchCloses.add(benchCloses.last * (1 + r));
        assetCloses.add(assetCloses.last * (1 + 3 * r));
      }
      final status = _statusOf(
        IndicatorFamily.rollingBeta252,
        bars: _closes(assetCloses),
        benchmark: _closes(benchCloses),
      );
      expect(status.availability, IndicatorAvailability.available);
      expect(status.value, closeTo(3.0, 1e-9));
      expect(status.state, IndicatorSignalState.strongBuy);
    });

    test('253봉 미만은 unavailable', () {
      final bars = _closes([for (var i = 0; i < 252; i += 1) 100.0 + i]);
      final bench = _closes([for (var i = 0; i < 252; i += 1) 100.0 + i]);
      final status = _statusOf(
        IndicatorFamily.rollingBeta252,
        bars: bars,
        benchmark: bench,
      );
      expect(status.availability, IndicatorAvailability.unavailable);
    });
  });

  group('레지스트리·가이드 완전성', () {
    test('신규 7종이 계산·가이드 레지스트리에 모두 존재한다', () {
      const newFamilies = [
        IndicatorFamily.intrabarStrength,
        IndicatorFamily.barPositionReversal9,
        IndicatorFamily.barPositionDelta1,
        IndicatorFamily.high52wRatio,
        IndicatorFamily.carhartMomentum,
        IndicatorFamily.returnSkew60,
        IndicatorFamily.rollingBeta252,
      ];
      for (final family in newFamilies) {
        expect(
          defaultIndicatorRegistry.any((entry) => entry.family == family),
          isTrue,
          reason: '${family.name} 레지스트리 누락',
        );
        expect(
          () => indicatorGuideFor(family),
          returnsNormally,
          reason: '${family.name} 가이드 누락',
        );
        expect(indicatorGuideFor(family).chartGuide.mode, ChartGuideMode.none);
      }
    });
  });
}

double _pow1001(int exponent) => _powK(exponent, 1.001);

double _powK(int exponent, double base) {
  var value = 1.0;
  for (var i = 0; i < exponent; i += 1) {
    value *= base;
  }
  return value;
}
