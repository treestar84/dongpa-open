// 어드바이저리 어댑터(lib/domain/bigloop/advisory_adapter.dart) 테스트.
// 분류표 전수·stance 접기·거시 isAvailable 처리·sourceId 관례를 검증한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/advisory_adapter.dart';
import 'package:trade_bot/domain/bigloop/advisory_scorecard.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';

final _experimentalFamilies = {
  IndicatorFamily.intrabarStrength,
  IndicatorFamily.barPositionReversal9,
  IndicatorFamily.barPositionDelta1,
  IndicatorFamily.high52wRatio,
  IndicatorFamily.carhartMomentum,
  IndicatorFamily.returnSkew60,
  IndicatorFamily.rollingBeta252,
};

MacroDashboardSnapshot _emptyMacro() => MacroDashboardSnapshot(
  statuses: const [],
  fetchedAt: DateTime.utc(2026, 7, 25),
  sourceLabel: 'test',
);

void main() {
  group('분류표 전수(§7.1)', () {
    test('정식 21종 전부 분류돼 있고 실험 7종은 맵에 없다', () {
      for (final family in IndicatorFamily.values) {
        if (_experimentalFamilies.contains(family)) {
          expect(
            advisoryCategoryByFamily.containsKey(family),
            isFalse,
            reason: '실험 지표 $family는 분류표에서 제외돼야 한다',
          );
        } else {
          expect(
            advisoryCategoryByFamily.containsKey(family),
            isTrue,
            reason: '정식 지표 $family가 분류표에 없다',
          );
        }
      }
      expect(
        advisoryCategoryByFamily.length,
        IndicatorFamily.values.length - _experimentalFamilies.length,
      );
    });
  });

  group('종목 stance 접기', () {
    test('strongBuy → +1', () {
      final indicators = [
        IndicatorStatus.available(
          family: IndicatorFamily.trendTemplate,
          title: 't',
          subtitle: 's',
          state: IndicatorSignalState.strongBuy,
        ),
      ];
      final inputs = buildAdvisoryInputs(
        indicators: indicators,
        macro: _emptyMacro(),
      );
      expect(inputs, hasLength(1));
      expect(inputs.single.stance, 1);
      expect(inputs.single.isValid, isTrue);
      expect(inputs.single.category, AdvisoryCategory.trend);
      expect(inputs.single.sourceId, 'indicator.trendTemplate');
    });

    test('neutral → 0', () {
      final indicators = [
        IndicatorStatus.available(
          family: IndicatorFamily.macd,
          title: 't',
          subtitle: 's',
          state: IndicatorSignalState.neutral,
        ),
      ];
      final inputs = buildAdvisoryInputs(
        indicators: indicators,
        macro: _emptyMacro(),
      );
      expect(inputs.single.stance, 0);
      expect(inputs.single.isValid, isTrue);
    });

    test('danger → −1', () {
      final indicators = [
        IndicatorStatus.available(
          family: IndicatorFamily.bollingerBands,
          title: 't',
          subtitle: 's',
          state: IndicatorSignalState.danger,
        ),
      ];
      final inputs = buildAdvisoryInputs(
        indicators: indicators,
        macro: _emptyMacro(),
      );
      expect(inputs.single.stance, -1);
      expect(inputs.single.category, AdvisoryCategory.volatility);
    });

    test('실험 지표는 채택하지 않는다', () {
      final indicators = [
        IndicatorStatus.available(
          family: IndicatorFamily.high52wRatio,
          title: 't',
          subtitle: 's',
          state: IndicatorSignalState.strongBuy,
        ),
      ];
      final inputs = buildAdvisoryInputs(
        indicators: indicators,
        macro: _emptyMacro(),
      );
      expect(inputs, isEmpty);
    });

    test('availability=unavailable → isValid=false', () {
      final indicators = [
        IndicatorStatus.unavailable(
          family: IndicatorFamily.trendTemplate,
          title: 't',
          subtitle: 's',
          reason: 'no data',
        ),
      ];
      final inputs = buildAdvisoryInputs(
        indicators: indicators,
        macro: _emptyMacro(),
      );
      expect(inputs.single.isValid, isFalse);
    });
  });

  group('거시 isAvailable 처리', () {
    test('isAvailable=false → isValid=false(state가 neutral이어도)', () {
      final macro = MacroDashboardSnapshot(
        statuses: [
          MacroIndicatorStatus.unavailable(
            id: MacroIndicatorId.growthCycle,
            title: 't',
            subtitle: 's',
            reason: 'stale',
          ),
        ],
        fetchedAt: DateTime.utc(2026, 7, 25),
        sourceLabel: 'test',
      );
      final inputs = buildAdvisoryInputs(indicators: const [], macro: macro);
      expect(inputs, hasLength(1));
      // MacroIndicatorStatus.unavailable은 원본 state가 neutral로 강제 채워지지만,
      // isAvailable=false를 먼저 검사해 isValid=false여야 한다(결측이
      // 중립 0점으로 오염되면 안 됨).
      expect(macro.statuses.single.state, MacroSignalState.neutral);
      expect(inputs.single.isValid, isFalse);
      expect(inputs.single.stance, 0);
    });

    test('isAvailable=true → RegimePolicy.macroStance로 접힌다', () {
      final macro = MacroDashboardSnapshot(
        statuses: [
          MacroIndicatorStatus(
            id: MacroIndicatorId.financialConditions,
            title: 't',
            subtitle: 's',
            state: MacroSignalState.stress,
            valueLabel: 'v',
            updatedAt: DateTime.utc(2026, 7, 25),
            detailLines: const [],
          ),
        ],
        fetchedAt: DateTime.utc(2026, 7, 25),
        sourceLabel: 'test',
      );
      final inputs = buildAdvisoryInputs(indicators: const [], macro: macro);
      expect(inputs.single.isValid, isTrue);
      expect(inputs.single.stance, -1);
      expect(inputs.single.category, AdvisoryCategory.macro);
      expect(inputs.single.sourceId, 'macro.financialConditions');
    });

    test('거시 전 19종을 모두 macro 카테고리로 채택한다', () {
      final statuses = [
        for (final id in MacroIndicatorId.values)
          MacroIndicatorStatus(
            id: id,
            title: 't',
            subtitle: 's',
            state: MacroSignalState.neutral,
            valueLabel: 'v',
            updatedAt: DateTime.utc(2026, 7, 25),
            detailLines: const [],
          ),
      ];
      final macro = MacroDashboardSnapshot(
        statuses: statuses,
        fetchedAt: DateTime.utc(2026, 7, 25),
        sourceLabel: 'test',
      );
      final inputs = buildAdvisoryInputs(indicators: const [], macro: macro);
      expect(inputs, hasLength(MacroIndicatorId.values.length));
      expect(inputs.every((i) => i.category == AdvisoryCategory.macro), isTrue);
    });
  });

  group('report-only 정적 검사(REQ-045와 동형)', () {
    test(
      'advisory_scorecard.dart / advisory_adapter.dart는 쓰기 저장소를 참조하지 않는다',
      () {
        final sources = [
          'lib/domain/bigloop/advisory_scorecard.dart',
          'lib/domain/bigloop/advisory_adapter.dart',
        ];
        for (final path in sources) {
          final content = _readSource(path);
          for (final needle in ['Store', 'save(', '.write(', 'writeAsString']) {
            expect(
              content.contains(needle),
              isFalse,
              reason: '$path 에 쓰기 관련 토큰($needle)이 있으면 안 됨',
            );
          }
        }
      },
    );
  });
}

String _readSource(String relativePath) {
  return File(relativePath).readAsStringSync();
}
