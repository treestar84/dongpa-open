import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/compact_card_decision.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/presentation/theme/colors.dart';

void main() {
  group('indicator models', () {
    test('indicator states expose seven ordered Korean labels', () {
      expect(IndicatorSignalState.values, [
        IndicatorSignalState.strongBuy,
        IndicatorSignalState.buy,
        IndicatorSignalState.healthy,
        IndicatorSignalState.neutral,
        IndicatorSignalState.caution,
        IndicatorSignalState.danger,
        IndicatorSignalState.avoid,
      ]);

      expect(IndicatorSignalState.strongBuy.label, '사도 됨');
      expect(IndicatorSignalState.buy.label, '매수/보유');
      expect(IndicatorSignalState.healthy.label, '양호');
      expect(IndicatorSignalState.neutral.label, '관망');
      expect(IndicatorSignalState.caution.label, '주의');
      expect(IndicatorSignalState.danger.label, '위험');
      expect(IndicatorSignalState.avoid.label, '사면 안됨');
    });

    test('unavailable status is separate from signal states', () {
      final status = IndicatorStatus.unavailable(
        family: IndicatorFamily.relativeStrength,
        title: 'RS',
        subtitle: '상대강도',
        reason: '벤치마크 데이터 없음',
      );

      expect(status.availability, IndicatorAvailability.unavailable);
      expect(status.state, isNull);
      expect(status.displayLabel, '데이터 없음');
      expect(status.color, AppColors.indicatorUnavailable);
      expect(status.title, 'RS');
      expect(status.reason, '벤치마크 데이터 없음');
    });

    test('unavailable status exposes explicit compact decision defaults', () {
      final status = IndicatorStatus.unavailable(
        family: IndicatorFamily.relativeStrength,
        title: 'RS',
        subtitle: '상대강도',
        reason: '벤치마크 데이터 없음',
      );

      expect(status.compactDecision.stateOrScore, '데이터 없음');
      expect(status.compactDecision.primaryMetric.value, '데이터 없음');
      expect(status.compactDecision.confirmationMetric.value, '확인 불가');
      expect(status.compactDecision.blockerRiskMetric.value, '벤치마크 데이터 없음');
      expect(status.compactDecision.freshnessAvailabilityLabel, '데이터 없음');
    });

    test('unavailable compact decision normalizes blank risk reason', () {
      for (final reason in ['', '   ', '\n\t']) {
        final decision = CompactCardDecision.unavailable(reason: reason);

        expect(decision.blockerRiskMetric.value, '데이터가 부족합니다.');
      }
    });

    test('P0 stock indicator families are in the default registry', () {
      expect(defaultIndicatorRegistry.map((entry) => entry.family), [
        IndicatorFamily.relativeStrength,
        IndicatorFamily.mansfieldRelativeStrength,
        IndicatorFamily.trendTemplate,
        IndicatorFamily.squeezeMomentum,
        IndicatorFamily.macd,
        IndicatorFamily.rsiStochRsi,
        IndicatorFamily.bollingerBands,
        IndicatorFamily.ichimokuCloud,
        IndicatorFamily.smartMoneyConcept,
        IndicatorFamily.overlays,
        IndicatorFamily.anchoredVwap,
        IndicatorFamily.adxDmi,
        IndicatorFamily.onBalanceVolume,
        IndicatorFamily.volumeProfile,
        IndicatorFamily.superTrend,
        IndicatorFamily.trendlineBreaks,
        IndicatorFamily.waveTrend,
        IndicatorFamily.moneyFlowIndex,
        IndicatorFamily.keltnerChannels,
        IndicatorFamily.parabolicSar,
        IndicatorFamily.hullMovingAverage,
        IndicatorFamily.intrabarStrength,
        IndicatorFamily.barPositionReversal9,
        IndicatorFamily.barPositionDelta1,
        IndicatorFamily.high52wRatio,
        IndicatorFamily.carhartMomentum,
        IndicatorFamily.returnSkew60,
        IndicatorFamily.rollingBeta252,
      ]);
      expect(
        defaultIndicatorRegistry
            .singleWhere((entry) => entry.family == IndicatorFamily.macd)
            .requiredBars,
        35,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere((entry) => entry.family == IndicatorFamily.rsiStochRsi)
            .requiredBars,
        32,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere(
              (entry) => entry.family == IndicatorFamily.bollingerBands,
            )
            .requiredBars,
        21,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere(
              (entry) => entry.family == IndicatorFamily.ichimokuCloud,
            )
            .requiredBars,
        79,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere(
              (entry) => entry.family == IndicatorFamily.anchoredVwap,
            )
            .requiredBars,
        20,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere((entry) => entry.family == IndicatorFamily.adxDmi)
            .requiredBars,
        28,
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere(
              (entry) => entry.family == IndicatorFamily.onBalanceVolume,
            )
            .title,
        'OBV',
      );
      expect(
        defaultIndicatorRegistry
            .singleWhere(
              (entry) => entry.family == IndicatorFamily.volumeProfile,
            )
            .subtitle,
        contains('근사'),
      );
    });

    test('all signal states map to dedicated indicator colors', () {
      final colors = {
        for (final state in IndicatorSignalState.values) state: state.color,
      };

      expect(
        colors[IndicatorSignalState.strongBuy],
        AppColors.indicatorStrongBuy,
      );
      expect(colors[IndicatorSignalState.buy], AppColors.indicatorBuy);
      expect(colors[IndicatorSignalState.healthy], AppColors.indicatorHealthy);
      expect(colors[IndicatorSignalState.neutral], AppColors.indicatorNeutral);
      expect(colors[IndicatorSignalState.caution], AppColors.indicatorCaution);
      expect(colors[IndicatorSignalState.danger], AppColors.indicatorDanger);
      expect(colors[IndicatorSignalState.avoid], AppColors.indicatorAvoid);
      expect(colors.values.toSet(), hasLength(7));
    });
  });
}
