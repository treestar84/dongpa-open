// 큰루프 AllocationPolicy(§5) 골든·엣지·밴드·결정론 테스트. 골든 수치는 폐형식을
// 손으로 정확히 계산한 리터럴이다(설명은 각 그룹 상단 주석 참조).
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/allocation_policy.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';

const _dongpa = 'dongpa_soxl';
const _breakout = 'breakout_soxl';

List<RiskBudget> _fixtureBudgets() => const [
  RiskBudget(strategyId: _dongpa, budget: 0.70),
  RiskBudget(strategyId: _breakout, budget: 0.30),
];

Map<String, double> _fixtureSigma() => const {_dongpa: 0.40, _breakout: 0.50};

Map<String, String> _bothOperating() => const {
  _dongpa: 'operating',
  _breakout: 'operating',
};

void main() {
  test(
    'invalid risk budgets never produce an allocation, even before storage',
    () {
      for (final invalid in const [
        RiskBudget(strategyId: _dongpa, budget: .3),
        RiskBudget(strategyId: bondIefStrategyId, budget: .3),
        RiskBudget(strategyId: bondStrategyId, budget: .3),
        RiskBudget(strategyId: ' ', budget: .3),
        RiskBudget(strategyId: _breakout, budget: -.3),
      ]) {
        expect(
          computeAllocationPlan(
            dial: 50,
            riskBudgets: [
              const RiskBudget(strategyId: _dongpa, budget: .7),
              invalid,
            ],
            sigmaByStrategy: _fixtureSigma(),
            totalCapital: 20000,
            drawdownFactor: 1,
            currentNotionalByStrategy: const {},
            runModeByStrategy: _bothOperating(),
            asOf: DateTime.utc(2026, 11, 30),
            planIdSeed: 'invalid-risk-budget',
          ),
          isNull,
          reason: invalid.strategyId,
        );
      }
    },
  );
  group('골든: dial × drawdownFactor (σ={0.40,0.50}, b={0.70,0.30})', () {
    // 폐형식 유도(고정 fixture 기준):
    //   n_dongpa = (0.70/0.40) / (0.70/0.40 + 0.30/0.50) = 35/47
    //   n_breakout = (0.30/0.50) / (...) = 12/47
    //   σ_rp = n_dongpa·0.40 + n_breakout·0.50 = 20/47
    //   k = (σ_target·ddf) / σ_rp = (dial/500·ddf) × (47/20) = dial·ddf·0.0047
    //   (이 fixture에서는 k가 0.85를 넘지 않아 캡이 걸리지 않는다 — 별도 캡 테스트로 커버)
    //   w_dongpa = (35/47)·k, w_breakout = (12/47)·k, w_bond = 1−k
    const cases = [
      // (dial, ddf, expected k, w_dongpa, w_breakout, w_bond)
      [0, 1.0, 0.0, 0.0, 0.0, 1.0],
      [0, 0.75, 0.0, 0.0, 0.0, 1.0],
      [0, 0.5, 0.0, 0.0, 0.0, 1.0],
      [0, 0.25, 0.0, 0.0, 0.0, 1.0],
      [30, 1.0, 0.141, 0.105, 0.036, 0.859],
      [30, 0.75, 0.10575, 0.07875, 0.027, 0.89425],
      [30, 0.5, 0.0705, 0.0525, 0.018, 0.9295],
      [30, 0.25, 0.03525, 0.02625, 0.009, 0.96475],
      [50, 1.0, 0.235, 0.175, 0.06, 0.765],
      [50, 0.75, 0.17625, 0.13125, 0.045, 0.82375],
      [50, 0.5, 0.1175, 0.0875, 0.03, 0.8825],
      [50, 0.25, 0.05875, 0.04375, 0.015, 0.94125],
      [70, 1.0, 0.329, 0.245, 0.084, 0.671],
      [70, 0.75, 0.24675, 0.18375, 0.063, 0.75325],
      [70, 0.5, 0.1645, 0.1225, 0.042, 0.8355],
      [70, 0.25, 0.08225, 0.06125, 0.021, 0.91775],
      [100, 1.0, 0.47, 0.35, 0.12, 0.53],
      [100, 0.75, 0.3525, 0.2625, 0.09, 0.6475],
      [100, 0.5, 0.235, 0.175, 0.06, 0.765],
      [100, 0.25, 0.1175, 0.0875, 0.03, 0.8825],
    ];

    for (final c in cases) {
      final dial = c[0].toInt();
      final ddf = c[1].toDouble();
      final wDongpa = c[3].toDouble();
      final wBreakout = c[4].toDouble();
      final wBond = c[5].toDouble();

      test('dial=$dial ddf=$ddf', () {
        final plan = computeAllocationPlan(
          dial: dial,
          riskBudgets: _fixtureBudgets(),
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: 20000,
          drawdownFactor: ddf,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-test-$dial-$ddf',
        );

        expect(plan, isNotNull);
        final byId = {for (final a in plan!.allocations) a.strategyId: a};

        expect(byId[_dongpa]!.targetWeight, closeTo(wDongpa, 1e-9));
        expect(byId[_breakout]!.targetWeight, closeTo(wBreakout, 1e-9));
        expect(byId['bond_sgov']!.targetWeight, closeTo(wBond, 1e-9));

        // Σn_i = 1 (활성 루프가 있을 때만 의미 있음).
        if (dial > 0) {
          // n_i = w_i / k 이므로 Σ(w_i/k) = 1 이어야 한다.
          final k = dial * ddf * 0.0047;
          final nSum =
              byId[_dongpa]!.targetWeight / k +
              byId[_breakout]!.targetWeight / k;
          expect(nSum, closeTo(1.0, 1e-9));
        }

        // Σw_i ≤ 1 − BOND_FLOOR
        final riskWeightSum =
            byId[_dongpa]!.targetWeight + byId[_breakout]!.targetWeight;
        expect(riskWeightSum, lessThanOrEqualTo(0.85 + 1e-9));

        // Σ w_i·σ_i == min(σ_target×ddf, 0.85×σ_rp)
        const sigmaRp = 20 / 47;
        final sigmaTarget = (dial / 100) * 0.20;
        final portfolioSigma =
            byId[_dongpa]!.targetWeight * 0.40 +
            byId[_breakout]!.targetWeight * 0.50;
        final expectedPortfolioSigma = (sigmaTarget * ddf < 0.85 * sigmaRp)
            ? sigmaTarget * ddf
            : 0.85 * sigmaRp;
        expect(portfolioSigma, closeTo(expectedPortfolioSigma, 1e-9));

        expect(plan.dialValue, dial);
        expect(plan.drawdownFactor, ddf);
        expect(plan.totalCapital, 20000);
      });
    }

    test('dial 0 → 위험 전부 0, bond 100%', () {
      final plan = computeAllocationPlan(
        dial: 0,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-dial-0',
      )!;
      final byId = {for (final a in plan.allocations) a.strategyId: a};
      expect(byId[_dongpa]!.targetWeight, 0.0);
      expect(byId[_breakout]!.targetWeight, 0.0);
      expect(byId['bond_sgov']!.targetWeight, closeTo(1.0, 1e-9));
    });
  });

  group('k 상한 캡(0.85)', () {
    test('σ가 매우 낮아 k가 상한을 넘으면 0.85로 캡되고 bond는 정확히 0.15', () {
      // 단일 활성 루프, σ=0.01 → σ_rp=0.01, k = 0.20/0.01 = 20 → 캡 0.85.
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: const [RiskBudget(strategyId: _dongpa, budget: 1.0)],
        sigmaByStrategy: const {_dongpa: 0.01},
        totalCapital: 10000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: const {_dongpa: 'operating'},
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-k-cap',
      )!;
      final byId = {for (final a in plan.allocations) a.strategyId: a};
      expect(byId[_dongpa]!.targetWeight, closeTo(0.85, 1e-9));
      expect(byId['bond_sgov']!.targetWeight, closeTo(0.15, 1e-9));
    });
  });

  group('엣지케이스 (fail-closed, §5.3)', () {
    test('σ 무효(0/NaN/∞) 루프는 제외되고 enroll 제안만 남는다', () {
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: const [
          RiskBudget(strategyId: _dongpa, budget: 0.70),
          RiskBudget(strategyId: 'nan_loop', budget: 0.15),
          RiskBudget(strategyId: 'inf_loop', budget: 0.10),
          RiskBudget(strategyId: 'zero_loop', budget: 0.05),
        ],
        sigmaByStrategy: {
          _dongpa: 0.40,
          'nan_loop': double.nan,
          'inf_loop': double.infinity,
          'zero_loop': 0.0,
        },
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: const {
          _dongpa: 'operating',
          'nan_loop': 'operating',
          'inf_loop': 'operating',
          'zero_loop': 'operating',
        },
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-invalid-sigma',
      )!;
      final byId = {for (final a in plan.allocations) a.strategyId: a};
      expect(byId['nan_loop']!.targetWeight, 0.0);
      expect(byId['nan_loop']!.action, AllocationAction.enroll);
      expect(byId['inf_loop']!.targetWeight, 0.0);
      expect(byId['inf_loop']!.action, AllocationAction.enroll);
      expect(byId['zero_loop']!.targetWeight, 0.0);
      expect(byId['zero_loop']!.action, AllocationAction.enroll);
      // 유효한 dongpa_soxl만 남아 정규화(n=1)되어 전액 위험 예산을 받는다.
      expect(byId[_dongpa]!.targetWeight, greaterThan(0.0));
    });

    test('totalCapital ≤ 0 → 플랜 생성 거부(null)', () {
      expect(
        computeAllocationPlan(
          dial: 50,
          riskBudgets: _fixtureBudgets(),
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: 0,
          drawdownFactor: 1.0,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-zero-capital',
        ),
        isNull,
      );
      expect(
        computeAllocationPlan(
          dial: 50,
          riskBudgets: _fixtureBudgets(),
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: -1000,
          drawdownFactor: 1.0,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-negative-capital',
        ),
        isNull,
      );
    });

    test('drawdownFactor 손상(0/NaN/음수/1 초과) → 0.25 적용 + rationale', () {
      for (final bad in [0.0, -0.5, double.nan, double.infinity, 1.5]) {
        final plan = computeAllocationPlan(
          dial: 100,
          riskBudgets: _fixtureBudgets(),
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: 20000,
          drawdownFactor: bad,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-bad-ddf-$bad',
        )!;
        expect(plan.drawdownFactor, 0.25);
        expect(
          plan.rationale.any((r) => r.contains('0.25로 대체')),
          isTrue,
          reason: 'bad=$bad',
        );
      }
    });

    test('활성 위험 루프 0개 → 전액 bond 플랜', () {
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: const {_dongpa: 'preview', _breakout: 'paper'},
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-no-active',
      )!;
      final byId = {for (final a in plan.allocations) a.strategyId: a};
      expect(byId[_dongpa]!.targetWeight, 0.0);
      expect(byId[_dongpa]!.action, AllocationAction.enroll);
      expect(byId[_breakout]!.targetWeight, 0.0);
      expect(byId[_breakout]!.action, AllocationAction.enroll);
      expect(byId['bond_sgov']!.targetWeight, closeTo(1.0, 1e-9));
    });

    test(
      'b 합 0 → 기본 예산 폴백(dongpa_soxl 0.45/breakout_soxl 0.30) + rationale',
      () {
        final plan = computeAllocationPlan(
          dial: 100,
          riskBudgets: const [
            RiskBudget(strategyId: _dongpa, budget: 0.0),
            RiskBudget(strategyId: _breakout, budget: 0.0),
          ],
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: 20000,
          drawdownFactor: 1.0,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-zero-budget',
        )!;
        final byId = {for (final a in plan.allocations) a.strategyId: a};
        // 기본 예산 폴백(dongpa_soxl 0.45/dongpa_tqqq 0.25/breakout_soxl 0.30, M4)
        // 적용 시 값(dial=100,ddf=1.0) — 폴백은 defaultRiskBudgets 값을 그대로
        // normalizedB로 쓰지만, 이 호출은 dongpa_tqqq를 riskBudgets에 넣지
        // 않았으므로 activeIds에는 여전히 dongpa/breakout 둘만 들어간다.
        expect(byId[_dongpa]!.targetWeight, closeTo(0.3, 1e-9));
        expect(byId[_breakout]!.targetWeight, closeTo(0.16, 1e-9));
        expect(plan.rationale.any((r) => r.contains('기본 예산')), isTrue);
      },
    );
  });

  group('밴드(§5.4)', () {
    test('경계 정확히 5%p 이내 → withinBand=true, action=hold', () {
      // dial=100,ddf=1.0 → w_dongpa=0.35 (notional 7000). current를 정확히
      // 5%p(=1000) 차이 나는 6000으로 설정하면 경계값(==0.05)도 포함되어야 한다.
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {_dongpa: 6000},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-band-edge',
      )!;
      final dongpa = plan.allocations.firstWhere(
        (a) => a.strategyId == _dongpa,
      );
      expect(dongpa.withinBand, isTrue);
      expect(dongpa.action, AllocationAction.hold);
    });

    test('경계 밖(5%p 초과) → withinBand=false, action=increase/decrease', () {
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {
          _dongpa: 5900,
        }, // target 7000, diff 1100 > 1000
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-band-outside',
      )!;
      final dongpa = plan.allocations.firstWhere(
        (a) => a.strategyId == _dongpa,
      );
      expect(dongpa.withinBand, isFalse);
      expect(dongpa.action, AllocationAction.increase);
    });

    test('target 0, current>0인 활성 루프 → retire', () {
      final plan = computeAllocationPlan(
        dial: 100,
        riskBudgets: const [
          RiskBudget(strategyId: _dongpa, budget: 0.0),
          RiskBudget(strategyId: _breakout, budget: 1.0),
        ],
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {_dongpa: 3000},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-retire',
      )!;
      final dongpa = plan.allocations.firstWhere(
        (a) => a.strategyId == _dongpa,
      );
      expect(dongpa.targetWeight, 0.0);
      expect(dongpa.action, AllocationAction.retire);
    });
  });

  group('결정론(REQ-004)', () {
    test('같은 입력 두 번 호출 → inputsHash·전 필드 동일', () {
      AllocationPlan build() => computeAllocationPlan(
        dial: 70,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 0.75,
        currentNotionalByStrategy: const {_dongpa: 4000, _breakout: 1500},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25, 9, 0, 0),
        planIdSeed: 'plan-20260725-090000',
      )!;

      final a = build();
      final b = build();

      expect(a.inputsHash, b.inputsHash);
      expect(a.inputsHash, isNotEmpty);
      expect(a.planId, b.planId);
      expect(a.dialValue, b.dialValue);
      expect(a.sigmaTarget, b.sigmaTarget);
      expect(a.drawdownFactor, b.drawdownFactor);
      expect(a.totalCapital, b.totalCapital);
      expect(a.rationale, b.rationale);
      for (var i = 0; i < a.allocations.length; i++) {
        expect(a.allocations[i].toJson(), b.allocations[i].toJson());
      }
    });

    test('맵 삽입 순서가 달라도 같은 내용이면 같은 해시', () {
      final sigmaA = {_dongpa: 0.40, _breakout: 0.50};
      final sigmaB = {_breakout: 0.50, _dongpa: 0.40};

      final planA = computeAllocationPlan(
        dial: 50,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: sigmaA,
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-order-test',
      )!;
      final planB = computeAllocationPlan(
        dial: 50,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: sigmaB,
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-order-test',
      )!;

      expect(planA.inputsHash, planB.inputsHash);
    });

    test('asOf·planIdSeed가 달라도 경제적 입력이 같으면 같은 해시', () {
      // 해시는 "같은 경제적 입력인가"의 판별자다. 재계산 시각·플랜ID가 해시에
      // 섞이면 REQ-050(동일 입력 재제안 생략)과 REQ-056(승인 시점 해시 재검)이
      // 항상 불일치로 깨진다.
      AllocationPlan buildAt(DateTime asOf, String seed) =>
          computeAllocationPlan(
            dial: 70,
            riskBudgets: _fixtureBudgets(),
            sigmaByStrategy: _fixtureSigma(),
            totalCapital: 20000,
            drawdownFactor: 0.75,
            currentNotionalByStrategy: const {_dongpa: 4000, _breakout: 1500},
            runModeByStrategy: _bothOperating(),
            asOf: asOf,
            planIdSeed: seed,
          )!;

      final morning = buildAt(DateTime.utc(2026, 7, 25, 9), 'plan-a');
      final evening = buildAt(DateTime.utc(2026, 7, 25, 21), 'plan-b');

      expect(morning.inputsHash, evening.inputsHash);
      expect(morning.planId, isNot(evening.planId));

      // 경제적 입력(다이얼)이 다르면 해시도 달라야 한다.
      final differentDial = computeAllocationPlan(
        dial: 30,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 0.75,
        currentNotionalByStrategy: const {_dongpa: 4000, _breakout: 1500},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25, 9),
        planIdSeed: 'plan-a',
      )!;
      expect(differentDial.inputsHash, isNot(morning.inputsHash));
    });
  });

  group('국면 방어분배(computeDefenseSplit)', () {
    test('verifiedDefenseSymbols가 비어 있으면 국면 무관 전액 bond_sgov', () {
      for (final regime in [
        'riskOn',
        'constructive',
        'neutral',
        'defensive',
        'riskOff',
        'unknown',
      ]) {
        final split = computeDefenseSplit(
          bondWeight: 0.5,
          regimeLevel: regime,
          verifiedDefenseSymbols: const {},
        );
        expect(split['bond_sgov'], closeTo(0.5, 1e-9));
        expect(split['bond_ief'], 0.0);
        expect(split['gold_gld'], 0.0);
      }
    });

    test('riskOn/미인식 레짐은 검증 여부와 무관하게 전액 bond_sgov(매트릭스 미개입)', () {
      final split = computeDefenseSplit(
        bondWeight: 0.4,
        regimeLevel: 'riskOn',
        verifiedDefenseSymbols: const {'bond_ief', 'gold_gld'},
      );
      expect(split['bond_sgov'], closeTo(0.4, 1e-9));
      expect(split['bond_ief'], 0.0);
      expect(split['gold_gld'], 0.0);
    });

    test('전부 검증됨 — 국면별 §5.2 표 그대로 분배(합=bondWeight)', () {
      const table = {
        'constructive': {'bond_sgov': 0.60, 'bond_ief': 0.30, 'gold_gld': 0.10},
        'neutral': {'bond_sgov': 0.50, 'bond_ief': 0.30, 'gold_gld': 0.20},
        'defensive': {'bond_sgov': 0.40, 'bond_ief': 0.35, 'gold_gld': 0.25},
        'riskOff': {'bond_sgov': 0.50, 'bond_ief': 0.25, 'gold_gld': 0.25},
      };
      for (final entry in table.entries) {
        final split = computeDefenseSplit(
          bondWeight: 1.0,
          regimeLevel: entry.key,
          verifiedDefenseSymbols: const {'bond_ief', 'gold_gld'},
        );
        expect(split['bond_sgov'], closeTo(entry.value['bond_sgov']!, 1e-9));
        expect(split['bond_ief'], closeTo(entry.value['bond_ief']!, 1e-9));
        expect(split['gold_gld'], closeTo(entry.value['gold_gld']!, 1e-9));
        final sum = split.values.fold(0.0, (a, b) => a + b);
        expect(sum, closeTo(1.0, 1e-9));
      }
    });

    test('bond_ief만 검증됨 — gold_gld 몫은 sgov로 되돌아간다(표 재정규화 안 함)', () {
      final split = computeDefenseSplit(
        bondWeight: 1.0,
        regimeLevel: 'neutral', // sgov 0.50 / ief 0.30 / gld 0.20
        verifiedDefenseSymbols: const {'bond_ief'},
      );
      expect(split['bond_ief'], closeTo(0.30, 1e-9));
      expect(split['gold_gld'], 0.0);
      expect(split['bond_sgov'], closeTo(0.70, 1e-9)); // 0.50 + 0.20(미검증 gld 몫)
    });

    test(
      'computeAllocationPlan에 regimeLevel·verifiedDefenseSymbols를 넘기면 3개 PlannedAllocation으로 분배된다',
      () {
        final plan = computeAllocationPlan(
          dial: 30, // k=0.141, bondWeight=0.859 (기존 골든과 동일 fixture)
          riskBudgets: _fixtureBudgets(),
          sigmaByStrategy: _fixtureSigma(),
          totalCapital: 20000,
          drawdownFactor: 1.0,
          currentNotionalByStrategy: const {},
          runModeByStrategy: _bothOperating(),
          asOf: DateTime.utc(2026, 7, 25),
          planIdSeed: 'plan-regime-test',
          regimeLevel: 'neutral',
          verifiedDefenseSymbols: const {'bond_ief', 'gold_gld'},
        )!;
        final byId = {for (final a in plan.allocations) a.strategyId: a};
        const bondWeight = 0.859;
        expect(
          byId['bond_sgov']!.targetWeight,
          closeTo(bondWeight * 0.50, 1e-9),
        );
        expect(
          byId['bond_ief']!.targetWeight,
          closeTo(bondWeight * 0.30, 1e-9),
        );
        expect(
          byId['gold_gld']!.targetWeight,
          closeTo(bondWeight * 0.20, 1e-9),
        );
        // 위험 슬리브 비중은 국면 파라미터와 무관 — 기존 골든과 동일해야 한다.
        expect(byId['dongpa_soxl']!.targetWeight, closeTo(0.105, 1e-9));
        expect(byId['breakout_soxl']!.targetWeight, closeTo(0.036, 1e-9));
      },
    );

    test('regimeLevel이 달라지면 inputsHash도 달라진다(REQ-004 결정론)', () {
      final base = computeAllocationPlan(
        dial: 30,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-hash-a',
        regimeLevel: 'neutral',
        verifiedDefenseSymbols: const {'bond_ief', 'gold_gld'},
      )!;
      final differentRegime = computeAllocationPlan(
        dial: 30,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-hash-b',
        regimeLevel: 'defensive',
        verifiedDefenseSymbols: const {'bond_ief', 'gold_gld'},
      )!;
      expect(base.inputsHash, isNot(differentRegime.inputsHash));

      // 기본값(regimeLevel 생략)은 'neutral'과 동일 해시가 아니다 — verifiedDefenseSymbols
      // 기본값(빈 집합)이 다르기 때문. 대신 둘 다 빈 집합이면 regimeLevel 차이만으로도
      // 해시가 갈리는지 확인한다(분배표 자체는 100% bond_sgov로 동일하더라도 입력 자체는
      // 다른 경제적 조건이므로 REQ-004상 해시가 달라야 한다).
      final neutralUnverified = computeAllocationPlan(
        dial: 30,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-hash-c',
        regimeLevel: 'neutral',
      )!;
      final defensiveUnverified = computeAllocationPlan(
        dial: 30,
        riskBudgets: _fixtureBudgets(),
        sigmaByStrategy: _fixtureSigma(),
        totalCapital: 20000,
        drawdownFactor: 1.0,
        currentNotionalByStrategy: const {},
        runModeByStrategy: _bothOperating(),
        asOf: DateTime.utc(2026, 7, 25),
        planIdSeed: 'plan-hash-d',
        regimeLevel: 'defensive',
      )!;
      expect(
        neutralUnverified.inputsHash,
        isNot(defensiveUnverified.inputsHash),
      );
      // 두 경우 모두 미검증이라 실제 분배는 100% bond_sgov로 동일함을 재확인.
      final byIdC = {
        for (final a in neutralUnverified.allocations) a.strategyId: a,
      };
      expect(byIdC['bond_ief']!.targetWeight, 0.0);
    });
  });
}
