import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/regime/regime_bridge.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/domain/regime/regime_policy.dart';
import 'package:trade_bot/data/regime/regime_store.dart';
import 'package:trade_bot/providers/regime_provider.dart'
    show consecutivePriorRegimeDays;

ConfirmedRegimeRecord _confirmed(DateTime date, RegimeLevel level) =>
    ConfirmedRegimeRecord(
      date: date,
      level: level,
      bullScore: 1.0,
      bearScore: 1.0,
    );

MacroIndicatorStatus _macro(
  MacroIndicatorId id,
  MacroSignalState state, {
  bool available = true,
  DateTime? updatedAt,
}) {
  if (!available) {
    return MacroIndicatorStatus.unavailable(
      id: id,
      title: id.name,
      subtitle: '',
      reason: 'no data',
    );
  }
  return MacroIndicatorStatus(
    id: id,
    title: id.name,
    subtitle: '',
    state: state,
    valueLabel: '',
    updatedAt: updatedAt ?? DateTime(2026, 7, 14),
    detailLines: const [],
  );
}

MacroDashboardSnapshot _snapshot(
  List<MacroIndicatorStatus> statuses, {
  DateTime? fetchedAt,
}) {
  return MacroDashboardSnapshot(
    statuses: statuses,
    fetchedAt: fetchedAt ?? DateTime(2026, 7, 14),
    sourceLabel: 'test',
  );
}

IndicatorStatus _indicator(IndicatorFamily family, IndicatorSignalState state) {
  return IndicatorStatus.available(
    family: family,
    title: family.name,
    subtitle: '',
    state: state,
  );
}

/// 모든 배수를 1.0으로 고정한 정책 (손계산 검증용).
RegimePolicy _unitPolicy({bool enabled = false}) {
  return RegimePolicy(
    enabled: enabled,
    macroIndicatorWeights: {
      for (final id in MacroIndicatorId.values) id: 1.0,
    },
    indicatorFamilyWeights: {
      for (final f in IndicatorFamily.values) f: 1.0,
    },
  );
}

void main() {
  final asOf = DateTime(2026, 7, 14, 12);

  group('evaluateRegime 증거 가중합', () {
    test('bull이 지배하면 riskOn (배수 1.0 손계산)', () {
      // growthCycle supportive(bull, base 0.7) + volatility verySupportive(bull, 1.0)
      // + trendTemplate buy(bull, base 0.7). bear 0 → net 1.0 → riskOn.
      final macro = _snapshot([
        _macro(MacroIndicatorId.growthCycle, MacroSignalState.supportive),
        _macro(MacroIndicatorId.volatility, MacroSignalState.verySupportive),
      ]);
      final decision = evaluateRegime(
        macro: macro,
        indicators: [
          _indicator(IndicatorFamily.trendTemplate, IndicatorSignalState.buy),
        ],
        policy: _unitPolicy(),
        asOf: asOf,
      );
      expect(decision.bullScore, closeTo(0.7 + 1.0 + 0.7, 1e-9));
      expect(decision.bearScore, 0.0);
      expect(decision.netScore, closeTo(1.0, 1e-9));
      expect(decision.level, RegimeLevel.riskOn);
    });

    test('bull/bear 균형이면 neutral', () {
      // growthCycle supportive(bull 0.7) vs creditRisk risk(bear 0.8) →
      // net = (0.7-0.8)/(1.5) ≈ -0.067 → neutral.
      final macro = _snapshot([
        _macro(MacroIndicatorId.growthCycle, MacroSignalState.supportive),
        _macro(MacroIndicatorId.creditRisk, MacroSignalState.risk),
      ]);
      final decision = evaluateRegime(
        macro: macro,
        indicators: const [],
        policy: _unitPolicy(),
        asOf: asOf,
      );
      expect(decision.netScore, closeTo((0.7 - 0.8) / 1.5, 1e-9));
      expect(decision.level, RegimeLevel.neutral);
    });

    test('unavailable 지표는 제외', () {
      final macro = _snapshot([
        _macro(MacroIndicatorId.growthCycle, MacroSignalState.stress,
            available: false),
        _macro(MacroIndicatorId.volatility, MacroSignalState.verySupportive),
      ]);
      final decision = evaluateRegime(
        macro: macro,
        indicators: const [],
        policy: _unitPolicy(),
        asOf: asOf,
      );
      expect(decision.bearScore, 0.0);
      expect(decision.bullScore, closeTo(1.0, 1e-9));
    });

    test('topBull/topBear는 각 3건 이하 가중 내림차순', () {
      final macro = _snapshot([
        _macro(MacroIndicatorId.volatility, MacroSignalState.verySupportive),
        _macro(MacroIndicatorId.growthCycle, MacroSignalState.supportive),
        _macro(MacroIndicatorId.marketBreadth, MacroSignalState.stable),
        _macro(MacroIndicatorId.financialConditions, MacroSignalState.supportive),
      ]);
      final decision = evaluateRegime(
        macro: macro,
        indicators: const [],
        policy: _unitPolicy(),
        asOf: asOf,
      );
      expect(decision.topBull.length, 3);
      expect(
        decision.topBull[0].weight,
        greaterThanOrEqualTo(decision.topBull[1].weight),
      );
    });
  });

  group('레벨 경계 테이블', () {
    final policy = const RegimePolicy();
    test('경계값', () {
      expect(policy.levelForNetScore(0.5), RegimeLevel.riskOn);
      expect(policy.levelForNetScore(0.2), RegimeLevel.constructive);
      expect(policy.levelForNetScore(0.19), RegimeLevel.neutral);
      expect(policy.levelForNetScore(0.0), RegimeLevel.neutral);
      expect(policy.levelForNetScore(-0.19), RegimeLevel.neutral);
      expect(policy.levelForNetScore(-0.2), RegimeLevel.defensive);
      expect(policy.levelForNetScore(-0.49), RegimeLevel.defensive);
      expect(policy.levelForNetScore(-0.5), RegimeLevel.riskOff);
    });
  });

  group('히스테리시스 (confirmDays=3)', () {
    final policy = const RegimePolicy();
    test('최초 확정 이력 없으면 raw 그대로', () {
      expect(
        policy.resolveLevel(raw: RegimeLevel.riskOn, consecutiveDays: 0),
        RegimeLevel.riskOn,
      );
    });
    test('2일차엔 전환 안 됨, 3일차에 확정', () {
      // 새 레벨 defensive가 previous=neutral 대비 며칠 유지돼야 하는지.
      RegimeLevel resolve(int days) => policy.resolveLevel(
            raw: RegimeLevel.defensive,
            previousConfirmed: RegimeLevel.neutral,
            consecutiveDays: days,
          );
      expect(resolve(0), RegimeLevel.neutral); // 1일차
      expect(resolve(1), RegimeLevel.neutral); // 2일차
      expect(resolve(2), RegimeLevel.defensive); // 3일차 확정
    });
    test('raw가 이미 확정 레벨과 같으면 유지', () {
      expect(
        policy.resolveLevel(
          raw: RegimeLevel.neutral,
          previousConfirmed: RegimeLevel.neutral,
          consecutiveDays: 0,
        ),
        RegimeLevel.neutral,
      );
    });
  });

  group('confirmedLevelFor 이력 재생 (confirmDays=3)', () {
    const policy = RegimePolicy();
    test('빈 이력은 null', () {
      expect(policy.confirmedLevelFor(const []), isNull);
    });
    test('첫 관측일은 즉시 확정(부트스트랩)', () {
      expect(
        policy.confirmedLevelFor(const [RegimeLevel.neutral]),
        RegimeLevel.neutral,
      );
    });
    test('새 레벨은 3연속 유지돼야 확정 전환', () {
      // neutral 확정 후 defensive 2일 → 아직 neutral, 3일째 → defensive.
      expect(
        policy.confirmedLevelFor(const [
          RegimeLevel.neutral,
          RegimeLevel.defensive,
          RegimeLevel.defensive,
        ]),
        RegimeLevel.neutral,
      );
      expect(
        policy.confirmedLevelFor(const [
          RegimeLevel.neutral,
          RegimeLevel.defensive,
          RegimeLevel.defensive,
          RegimeLevel.defensive,
        ]),
        RegimeLevel.defensive,
      );
    });
    test('연속이 깨지면 카운트 리셋', () {
      // defensive 2일 후 neutral 1일이 껴 연속이 끊기면 재확정 실패.
      expect(
        policy.confirmedLevelFor(const [
          RegimeLevel.neutral,
          RegimeLevel.defensive,
          RegimeLevel.defensive,
          RegimeLevel.neutral,
          RegimeLevel.defensive,
        ]),
        RegimeLevel.neutral,
      );
    });
  });

  group('룩어헤드 방지', () {
    test('거시 관측 시점(updatedAt)이 asOf보다 미래면 ArgumentError', () {
      // fetchedAt은 과거지만 실제 관측 시각이 미래인 데이터는 거부돼야 한다.
      final macro = _snapshot(
        [
          _macro(
            MacroIndicatorId.volatility,
            MacroSignalState.stable,
            updatedAt: asOf.add(const Duration(days: 1)),
          ),
        ],
        fetchedAt: asOf.subtract(const Duration(hours: 1)),
      );
      expect(
        () => evaluateRegime(
          macro: macro,
          indicators: const [],
          policy: _unitPolicy(),
          asOf: asOf,
        ),
        throwsArgumentError,
      );
    });

    test('priceDataLastDate가 asOf보다 미래면 ArgumentError', () {
      final macro = _snapshot([
        _macro(MacroIndicatorId.volatility, MacroSignalState.stable),
      ]);
      expect(
        () => evaluateRegime(
          macro: macro,
          indicators: const [],
          policy: _unitPolicy(),
          asOf: asOf,
          priceDataLastDate: asOf.add(const Duration(days: 1)),
        ),
        throwsArgumentError,
      );
    });

    test('같은 달력일이면 인스턴트가 몇 시간 뒤여도 통과(시간대 잡음 무시)', () {
      // asOf는 02:00 UTC, 데이터 관측(priceDataLastDate)은 같은 날 20:00 UTC —
      // 인스턴트로는 '미래'지만 달력일이 같으므로 룩어헤드가 아니다. 과거엔
      // 인스턴트 비교라 이런 시간대 축 불일치를 오탐(ArgumentError)했다.
      final asOfUtc = DateTime.utc(2026, 7, 14, 2);
      final macro = _snapshot([
        _macro(MacroIndicatorId.volatility, MacroSignalState.verySupportive),
      ]);
      final decision = evaluateRegime(
        macro: macro,
        indicators: const [],
        policy: _unitPolicy(),
        asOf: asOfUtc,
        priceDataLastDate: DateTime.utc(2026, 7, 14, 20),
      );
      expect(decision.level, RegimeLevel.riskOn);
    });

    test('관측일이 평가일보다 하루 뒤면 여전히 거부(보수성 유지)', () {
      final asOfUtc = DateTime.utc(2026, 7, 14, 23);
      final macro = _snapshot([
        _macro(MacroIndicatorId.volatility, MacroSignalState.stable),
      ]);
      expect(
        () => evaluateRegime(
          macro: macro,
          indicators: const [],
          policy: _unitPolicy(),
          asOf: asOfUtc,
          priceDataLastDate: DateTime.utc(2026, 7, 15, 1),
        ),
        throwsArgumentError,
      );
    });

    test('fetchedAt이 미래여도 실제 관측 시점이 과거면 통과(조회 시각은 가드 대상 아님)', () {
      // H2 회귀 방지: 과거엔 fetchedAt(≈now) 비교라 이 케이스를 못 잡았다.
      final macro = _snapshot(
        [
          _macro(
            MacroIndicatorId.volatility,
            MacroSignalState.verySupportive,
            updatedAt: asOf.subtract(const Duration(days: 1)),
          ),
        ],
        fetchedAt: asOf.add(const Duration(days: 3)),
      );
      final decision = evaluateRegime(
        macro: macro,
        indicators: const [],
        policy: _unitPolicy(),
        asOf: asOf,
        priceDataLastDate: asOf.subtract(const Duration(days: 1)),
      );
      expect(decision.dataAsOf.isAfter(asOf), isFalse);
      expect(decision.level, RegimeLevel.riskOn);
    });
  });

  group('proposeOverride 제안 + clamp', () {
    final base = DongpaConfig.defaultConfig; // seedSplit 5, aggBuy 0.05, ...

    RegimeDecision decisionFor(RegimeLevel level) => RegimeDecision(
          level: level,
          bullScore: 1,
          bearScore: 1,
          topBull: const [],
          topBear: const [],
          asOf: asOf,
          dataAsOf: asOf,
        );

    test('disabled 정책은 항상 null', () {
      final override = proposeOverride(
        decisionFor(RegimeLevel.riskOff),
        base,
        const RegimePolicy(enabled: false),
      );
      expect(override, isNull);
    });

    test('neutral/constructive는 변경 없음(null)', () {
      const policy = RegimePolicy(enabled: true);
      expect(
        proposeOverride(decisionFor(RegimeLevel.neutral), base, policy),
        isNull,
      );
      expect(
        proposeOverride(decisionFor(RegimeLevel.constructive), base, policy),
        isNull,
      );
    });

    test('riskOff: seedSplit+1(주당 1스텝 정합), 매수율×0.8, 보유일 단축', () {
      const policy = RegimePolicy(enabled: true);
      final o = proposeOverride(decisionFor(RegimeLevel.riskOff), base, policy)!;
      expect(o.seedSplit, base.seedSplit + 1); // 6 — RiskGate 1스텝 한도와 정합(H3)
      expect(o.aggressiveBuyRate, closeTo(0.05 * 0.8, 1e-9)); // 0.04
      expect(o.safeHoldDays, (base.safeHoldDays * 0.7).round()); // 21
      expect(o.aggressiveHoldDays, (base.aggressiveHoldDays * 0.7).round()); // 5
    });

    test('riskOff seedSplit clamp 상한 12', () {
      const policy = RegimePolicy(enabled: true);
      final wide = base.copyWith(seedSplit: 11);
      final o = proposeOverride(decisionFor(RegimeLevel.riskOff), wide, policy)!;
      expect(o.seedSplit, 12);
    });

    test('riskOn: 매수율×1.1 clamp 상한 0.10', () {
      const policy = RegimePolicy(enabled: true);
      final o = proposeOverride(decisionFor(RegimeLevel.riskOn), base, policy)!;
      expect(o.aggressiveBuyRate, closeTo(0.05 * 1.1, 1e-9));
      expect(o.seedSplit, isNull);

      final hot = base.copyWith(aggressiveBuyRate: 0.095);
      final o2 =
          proposeOverride(decisionFor(RegimeLevel.riskOn), hot, policy)!;
      expect(o2.aggressiveBuyRate, 0.10);
    });
  });

  group('JSON round-trip', () {
    test('RegimeDecision', () {
      final d = RegimeDecision(
        level: RegimeLevel.defensive,
        bullScore: 1.5,
        bearScore: 2.5,
        topBull: [
          const RegimeEvidence(
            sourceId: 'macro.growthCycle',
            stance: RegimeStance.bull,
            weight: 0.7,
            rationale: 'x',
          ),
        ],
        topBear: const [],
        asOf: asOf,
        dataAsOf: asOf,
      );
      final back = RegimeDecision.fromJson(d.toJson());
      expect(back.level, d.level);
      expect(back.bullScore, d.bullScore);
      expect(back.bearScore, d.bearScore);
      expect(back.topBull.single.sourceId, 'macro.growthCycle');
      expect(back.asOf, d.asOf);
    });

    test('DongpaParamOverride', () {
      final d = RegimeDecision(
        level: RegimeLevel.riskOff,
        bullScore: 0,
        bearScore: 3,
        topBull: const [],
        topBear: const [],
        asOf: asOf,
        dataAsOf: asOf,
      );
      final o = DongpaParamOverride(
        seedSplit: 7,
        aggressiveBuyRate: 0.04,
        safeHoldDays: 21,
        aggressiveHoldDays: 5,
        basis: d,
      );
      final back = DongpaParamOverride.fromJson(o.toJson());
      expect(back.seedSplit, 7);
      expect(back.aggressiveBuyRate, 0.04);
      expect(back.safeHoldDays, 21);
      expect(back.aggressiveHoldDays, 5);
      expect(back.basis.level, RegimeLevel.riskOff);
      expect(back.isEmpty, isFalse);
    });

    test('RegimePolicy', () {
      const p = RegimePolicy(
        enabled: true,
        confirmDays: 4,
        macroIndicatorWeights: {MacroIndicatorId.growthCycle: 1.4},
        indicatorFamilyWeights: {IndicatorFamily.trendTemplate: 1.6},
      );
      final back = RegimePolicy.fromJson(p.toJson());
      expect(back.enabled, isTrue);
      expect(back.confirmDays, 4);
      expect(back.macroIndicatorWeights[MacroIndicatorId.growthCycle], 1.4);
      expect(back.indicatorFamilyWeights[IndicatorFamily.trendTemplate], 1.6);
    });

    test('DongpaParamOverride isEmpty', () {
      final d = RegimeDecision(
        level: RegimeLevel.neutral,
        bullScore: 0,
        bearScore: 0,
        topBull: const [],
        topBear: const [],
        asOf: asOf,
        dataAsOf: asOf,
      );
      expect(DongpaParamOverride(basis: d).isEmpty, isTrue);
    });
  });

  group('consecutivePriorRegimeDays (H1 이중 카운트 방지)', () {
    final asOf = DateTime.utc(2026, 7, 14, 12);

    test('오늘 자 레코드는 제외하고 직전 연속일만 센다', () {
      final history = [
        _confirmed(DateTime.utc(2026, 7, 11), RegimeLevel.defensive),
        _confirmed(DateTime.utc(2026, 7, 12), RegimeLevel.defensive),
        _confirmed(DateTime.utc(2026, 7, 13), RegimeLevel.defensive),
        // 같은 날 재빌드로 이미 적재된 오늘치 — 카운트되면 안 됨.
        _confirmed(DateTime.utc(2026, 7, 14, 9), RegimeLevel.defensive),
      ];
      expect(
        consecutivePriorRegimeDays(
          history: history,
          rawToday: RegimeLevel.defensive,
          asOf: asOf,
        ),
        3,
      );
    });

    test('오늘치만 있으면 0 (첫 관측일에 확정 불가)', () {
      final history = [
        _confirmed(DateTime.utc(2026, 7, 14, 9), RegimeLevel.riskOff),
      ];
      expect(
        consecutivePriorRegimeDays(
          history: history,
          rawToday: RegimeLevel.riskOff,
          asOf: asOf,
        ),
        0,
      );
    });

    test('다른 레벨을 만나면 중단한다', () {
      final history = [
        _confirmed(DateTime.utc(2026, 7, 10), RegimeLevel.defensive),
        _confirmed(DateTime.utc(2026, 7, 11), RegimeLevel.neutral),
        _confirmed(DateTime.utc(2026, 7, 12), RegimeLevel.defensive),
        _confirmed(DateTime.utc(2026, 7, 13), RegimeLevel.defensive),
      ];
      expect(
        consecutivePriorRegimeDays(
          history: history,
          rawToday: RegimeLevel.defensive,
          asOf: asOf,
        ),
        2,
      );
    });
  });
}
