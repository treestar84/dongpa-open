import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/domain/regime/risk_gate.dart';

final _asOf = DateTime(2026, 7, 14, 12);

RegimeDecision _basis() => RegimeDecision(
  level: RegimeLevel.riskOff,
  bullScore: 0,
  bearScore: 3,
  topBull: const [],
  topBear: const [],
  asOf: _asOf,
  dataAsOf: _asOf,
);

DongpaParamOverride _override({
  int? seedSplit,
  double? aggressiveBuyRate,
  int? safeHoldDays,
  int? aggressiveHoldDays,
}) => DongpaParamOverride(
  seedSplit: seedSplit,
  aggressiveBuyRate: aggressiveBuyRate,
  safeHoldDays: safeHoldDays,
  aggressiveHoldDays: aggressiveHoldDays,
  basis: _basis(),
);

// seedSplit 5, aggressiveBuyRate 0.05, safeHoldDays 30, aggressiveHoldDays 7.
final _current = DongpaConfig.defaultConfig;

const _goodEvidence = BacktestEvidence(
  candidateWorstDrawdown: 0.18,
  baseWorstDrawdown: 0.20,
);

bool _hasRule(RiskGateVerdict v, String key) =>
    v.violations.any((s) => s.startsWith('$key:'));

void main() {
  group('규칙 4: 백테스트 근거 (Maker/Checker)', () {
    test('evidence 없으면 기본 거부', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
      );
      expect(v.approved, isFalse);
      expect(_hasRule(v, 'evidence_required'), isTrue);
      expect(v.checkedRules, contains('backtest_evidence'));
    });

    test('candidate 낙폭이 base보다 악화면 거부', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: const BacktestEvidence(
          candidateWorstDrawdown: 0.25,
          baseWorstDrawdown: 0.20,
        ),
      );
      expect(v.approved, isFalse);
      expect(_hasRule(v, 'drawdown_regression'), isTrue);
    });

    test('근거 충분 + 규칙 위반 없으면 승인', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(v.approved, isTrue);
      expect(v.violations, isEmpty);
    });
  });

  group('규칙 1: clamp 허용범위', () {
    test('seedSplit 하한(3) 미만 거부', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 2),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'clamp_seed_split'), isTrue);
      expect(v.approved, isFalse);
    });

    test('매수율 상한(0.10) 초과 거부', () {
      final v = evaluateOverride(
        override: _override(aggressiveBuyRate: 0.20),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'clamp_buy_rate'), isTrue);
    });

    test('보유일 상한(60) 초과 거부', () {
      final v = evaluateOverride(
        override: _override(safeHoldDays: 90),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'clamp_safe_hold_days'), isTrue);
    });
  });

  group('규칙 2: 변경폭 제한', () {
    test('seedSplit ±1 스텝 초과 거부', () {
      // 5 → 7 은 2스텝.
      final v = evaluateOverride(
        override: _override(seedSplit: 7),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'seed_split_step'), isTrue);
    });

    test('7일 내 seedSplit 재변경 거부', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        lastAppliedAt: _asOf.subtract(const Duration(days: 3)),
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'seed_split_weekly'), isTrue);
    });

    test('7일 경과 후 seedSplit 재변경 허용', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        lastAppliedAt: _asOf.subtract(const Duration(days: 8)),
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(v.approved, isTrue);
    });

    test('매수율 ±20% 초과 거부', () {
      // 0.05 → 0.07 은 +40%.
      final v = evaluateOverride(
        override: _override(aggressiveBuyRate: 0.07),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'buy_rate_magnitude'), isTrue);
    });

    test('매수율 ±20% 이내 허용', () {
      // 0.05 → 0.055 은 +10%.
      final v = evaluateOverride(
        override: _override(aggressiveBuyRate: 0.055),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(v.approved, isTrue);
    });
  });

  group('규칙 3: 보유중 seedSplit 축소 금지', () {
    test('보유중 seedSplit 값 감소 거부', () {
      // 5 → 4 (축소), 보유 3주.
      final v = evaluateOverride(
        override: _override(seedSplit: 4),
        current: _current,
        currentHoldingQty: 3,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'holding_seed_split_reduce'), isTrue);
      expect(v.approved, isFalse);
    });

    test('보유중이라도 seedSplit 증가는 허용', () {
      // 5 → 6, 보유 3주.
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 3,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(v.approved, isTrue);
    });

    test('보유 없으면 seedSplit 축소 허용', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 4),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(_hasRule(v, 'holding_seed_split_reduce'), isFalse);
      expect(v.approved, isTrue);
    });
  });

  group('빈 override', () {
    test('변경 없음이면 근거 없이도 승인', () {
      final v = evaluateOverride(
        override: _override(),
        current: _current,
        currentHoldingQty: 5,
        asOf: _asOf,
      );
      expect(v.approved, isTrue);
      expect(v.checkedRules, ['no_change']);
    });
  });

  group('평가한 규칙 기록', () {
    test('checkedRules에 4개 규칙 키 포함', () {
      final v = evaluateOverride(
        override: _override(seedSplit: 6),
        current: _current,
        currentHoldingQty: 0,
        asOf: _asOf,
        evidence: _goodEvidence,
      );
      expect(
        v.checkedRules,
        containsAll(<String>[
          'whitelist_clamp',
          'change_magnitude',
          'holding_seed_split',
          'backtest_evidence',
        ]),
      );
    });
  });
}
