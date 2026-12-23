// BigLoopStore 단위 테스트: dial 라운드트립/격리, enabled 기본값, 예산 재정규화,
// 플랜 이력 롤링, 브로커 스코프 분리.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';
import 'package:trade_bot/providers/bigloop_provider.dart';
import 'package:trade_bot/providers/market_allocation_provider.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/persistence/json_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/drawdown_gate.dart';
import 'package:trade_bot/domain/dongpa/dongpa_capital_adjustment.dart';

import 'support/fake_path_provider.dart';

AllocationPlan _plan(
  String id, {
  AllocationVerdict verdict = AllocationVerdict.proposed,
  DateTime? asOf,
}) => AllocationPlan(
  planId: id,
  asOf: asOf ?? DateTime(2026, 7, 24),
  dialValue: 30,
  sigmaTarget: 0.06,
  drawdownFactor: 1.0,
  totalCapital: 13000,
  allocations: const [
    PlannedAllocation(
      strategyId: 'dongpa_soxl',
      targetWeight: 0.5,
      targetNotional: 6500,
      currentNotional: 6000,
      withinBand: true,
      action: AllocationAction.hold,
    ),
  ],
  rationale: const ['test'],
  verdict: verdict,
  inputsHash: 'hash-$id',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bigloop_store_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test(
    'registered funding supplies the normal budget and volatility providers; saved budgets win',
    () async {
      final policy = MarketPolicy.fromJson({
        'version': 'next',
        'lookbackSessions': 20,
        'reviewMinutes': 60,
        'maxObservationAgeDays': 5,
        'references': {'SPY': '시장'},
        'strategies': [
          for (final id in ['new_trend', 'new_other'])
            {'id': id, 'symbol': 'SPY', 'label': id, 'principle': '등록된 원칙'},
        ],
        'funding': {
          'new_trend': {'defaultRiskBudget': .7, 'seedVolatility': .8},
          'new_other': {'defaultRiskBudget': .3},
        },
      });
      final c = ProviderContainer(
        overrides: [
          marketPolicyProvider.overrideWith((_) async => policy),
          bigloopPerfStatsProvider.overrideWith((_) async => {}),
        ],
      );
      addTearDown(c.dispose);
      final initial = await c.read(bigloopRiskBudgetsProvider.future);
      expect(
        {for (final b in initial) b.strategyId: b.budget},
        {'new_trend': .7, 'new_other': .3},
      );
      expect(await c.read(bigloopSigmaByStrategyProvider.future), {
        'new_trend': .8,
      });
      await c.read(bigLoopStoreProvider).saveRiskBudgets(const [
        RiskBudget(strategyId: 'new_trend', budget: .2),
        RiskBudget(strategyId: 'new_other', budget: .8),
      ]);
      c.invalidate(bigloopRiskBudgetsProvider);
      expect(
        (await c.read(bigloopRiskBudgetsProvider.future)).first.budget,
        .2,
      );
    },
  );

  group('dial', () {
    test('저장/로드 라운드트립', () async {
      const store = BigLoopStore();
      await store.saveDial(
        AggressivenessDial(
          value: 45,
          updatedAt: DateTime(2026, 7, 24),
          updatedBy: 'user',
        ),
      );

      final loaded = await store.loadDial();
      expect(loaded, isNotNull);
      expect(loaded!.value, 45);
      expect(loaded.updatedBy, 'user');
    });

    test('없으면 null을 반환한다', () async {
      const store = BigLoopStore();
      expect(await store.loadDial(), isNull);
    });

    test('updatedBy가 user가 아닌 파일은 무시하고 null을 반환한다(REQ-002)', () async {
      const store = BigLoopStore();
      final path = await AppPaths.bigloopDialFile();
      await JsonStore.write(path, {
        'value': 60,
        'updated_at': DateTime(2026, 7, 24).toIso8601String(),
        'updated_by': 'system',
      });

      expect(await store.loadDial(), isNull);
    });

    test('저장은 항상 updatedBy를 user로 강제한다', () async {
      const store = BigLoopStore();
      await store.saveDial(
        AggressivenessDial(
          value: 200, // 범위 밖
          updatedAt: DateTime(2026, 7, 24),
          updatedBy: 'someone-else',
        ),
      );

      final loaded = await store.loadDial();
      expect(loaded!.value, 100); // clamp
      expect(loaded.updatedBy, 'user');
    });
  });

  group('enabled', () {
    test('파일이 없으면 기본값은 false다(REQ-057)', () async {
      const store = BigLoopStore();
      expect(await store.loadEnabled(), isFalse);
    });

    test('저장/로드 라운드트립', () async {
      const store = BigLoopStore();
      await store.saveEnabled(true);
      expect(await store.loadEnabled(), isTrue);
    });

    test('손상된 파일도 기본값 false로 폴백한다', () async {
      const store = BigLoopStore();
      final path = await AppPaths.bigloopEnabledFile();
      await File(path).parent.create(recursive: true);
      await File(path).writeAsString('{ not valid json');

      expect(await store.loadEnabled(), isFalse);
    });
  });

  group('risk budgets', () {
    test(
      'invalid risk budgets cannot overwrite saved settings or silently recover as defaults',
      () async {
        const store = BigLoopStore();
        const original = RiskBudget(strategyId: 'a', budget: 1);
        await store.saveRiskBudgets([original]);
        await expectLater(
          store.saveRiskBudgets([original, original]),
          throwsA(isA<BusinessError>()),
        );
        expect((await store.loadRiskBudgets()).single.strategyId, 'a');
        final path = await AppPaths.bigloopRiskBudgetsFile();
        for (final bad in [
          [original.toJson(), original.toJson()],
          [
            original.toJson(),
            {'strategy_id': 'b'},
          ],
          [original.toJson(), 2],
          [
            {'strategy_id': 'b', 'budget': -1},
          ],
        ]) {
          await JsonStore.write(path, bad);
          await expectLater(
            store.loadRiskBudgets(),
            throwsA(isA<BusinessError>()),
          );
        }
        await File(path).writeAsString('{');
        for (var restart = 0; restart < 2; restart++) {
          await expectLater(
            store.loadRiskBudgets(),
            throwsA(isA<StorageError>()),
          );
        }
      },
    );
    test(
      '파일이 없으면 기본 예산(dongpa_soxl 0.45/dongpa_tqqq 0.25/breakout_soxl 0.30)을 반환한다',
      () async {
        const store = BigLoopStore();
        final budgets = await store.loadRiskBudgets();
        final byId = {for (final b in budgets) b.strategyId: b};
        expect(byId['dongpa_soxl']!.budget, 0.45);
        expect(byId['dongpa_tqqq']!.budget, 0.25);
        expect(byId['breakout_soxl']!.budget, 0.30);
        expect(budgets.every((b) => !b.tiltEnabled), isTrue);
      },
    );

    test('저장 시 위험 루프 합이 1.0으로 재정규화된다', () async {
      const store = BigLoopStore();
      await store.saveRiskBudgets(const [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 2.0),
        RiskBudget(strategyId: 'breakout_soxl', budget: 2.0),
      ]);

      final loaded = await store.loadRiskBudgets();
      final sum = loaded.fold<double>(0.0, (s, b) => s + b.budget);
      expect(sum, closeTo(1.0, 1e-9));
      final byId = {for (final b in loaded) b.strategyId: b};
      expect(byId['dongpa_soxl']!.budget, closeTo(0.5, 1e-9));
    });

    test('합이 0이면 기본 예산으로 폴백한다', () async {
      const store = BigLoopStore();
      await store.saveRiskBudgets(const [
        RiskBudget(strategyId: 'dongpa_soxl', budget: 0.0),
      ]);

      final loaded = await store.loadRiskBudgets();
      final byId = {for (final b in loaded) b.strategyId: b};
      expect(byId['dongpa_soxl']!.budget, 0.45);
      expect(byId['dongpa_tqqq']!.budget, 0.25);
      expect(byId['breakout_soxl']!.budget, 0.30);
    });
  });

  group('current plan', () {
    test('저장/로드 라운드트립', () async {
      const store = BigLoopStore();
      await store.saveCurrentPlan(_plan('p1'));
      final loaded = await store.loadCurrentPlan();
      expect(loaded, isNotNull);
      expect(loaded!.planId, 'p1');
    });

    test('null 저장은 파일을 삭제한다', () async {
      const store = BigLoopStore();
      await store.saveCurrentPlan(_plan('p1'));
      await store.saveCurrentPlan(null);
      expect(await store.loadCurrentPlan(), isNull);
    });
  });

  group('plan history', () {
    test('append 후 순서대로 조회된다', () async {
      const store = BigLoopStore();
      await store.appendPlanHistory(_plan('p1'));
      await store.appendPlanHistory(_plan('p2'));

      final history = await store.loadPlanHistory();
      expect(history.map((p) => p.planId).toList(), ['p1', 'p2']);
    });

    test('200건을 초과하면 오래된 기록부터 삭제된다', () async {
      const store = BigLoopStore();
      for (var i = 0; i < 205; i++) {
        await store.appendPlanHistory(_plan('p$i'));
      }

      final history = await store.loadPlanHistory();
      expect(history, hasLength(BigLoopStore.maxHistoryEntries));
      expect(history.first.planId, 'p5');
      expect(history.last.planId, 'p204');
    });

    test('동시 append는 어느 기록도 유실하지 않는다', () async {
      const store = BigLoopStore();
      await Future.wait([
        for (var i = 0; i < 12; i++) store.appendPlanHistory(_plan('c$i')),
      ]);

      final ids = (await store.loadPlanHistory()).map((p) => p.planId).toSet();
      expect(ids, {for (var i = 0; i < 12; i++) 'c$i'});
    });
  });

  group('dial history', () {
    test('append 후 순서대로 조회된다', () async {
      const store = BigLoopStore();
      final now = DateTime(2026, 7, 26);
      await store.appendDialHistory(
        DialChangeRecord(
          value: 50,
          previousValue: 30,
          updatedAt: now,
          updatedBy: 'user',
        ),
      );
      await store.appendDialHistory(
        DialChangeRecord(
          value: 40,
          previousValue: 50,
          updatedAt: now,
          updatedBy: 'user',
        ),
      );

      final history = await store.loadDialHistory();
      expect(history.map((r) => r.value).toList(), [50, 40]);
      expect(history[1].previousValue, 50);
    });

    test('50건을 초과하면 오래된 기록부터 삭제된다', () async {
      const store = BigLoopStore();
      final now = DateTime(2026, 7, 26);
      for (var i = 0; i < 55; i++) {
        await store.appendDialHistory(
          DialChangeRecord(
            value: i,
            previousValue: i - 1,
            updatedAt: now,
            updatedBy: 'user',
          ),
        );
      }

      final history = await store.loadDialHistory();
      expect(history, hasLength(BigLoopStore.maxDialHistoryEntries));
      expect(history.first.value, 5);
      expect(history.last.value, 54);
    });
  });

  group('drawdown state', () {
    test('저장/로드 라운드트립', () async {
      const store = BigLoopStore();
      final state = DrawdownGateState.initial(13000);
      await store.saveDrawdownState(state);

      final loaded = await store.loadDrawdownState();
      expect(loaded, isNotNull);
      expect(loaded!.level, DrawdownGateLevel.normal);
      expect(loaded.peakAssets, 13000);
    });
  });

  group('drawdown record(§16 P3)', () {
    test('저장/로드 라운드트립(상태 + 마지막 적용일)', () async {
      const store = BigLoopStore();
      final record = DrawdownGateRecord(
        state: DrawdownGateState.initial(13000),
        lastAdvancedDate: DateTime(2026, 7, 24),
      );
      await store.saveDrawdownRecord(record);

      final loaded = await store.loadDrawdownRecord();
      expect(loaded, isNotNull);
      expect(loaded!.state.level, DrawdownGateLevel.normal);
      expect(loaded.state.peakAssets, 13000);
      expect(loaded.lastAdvancedDate, DateTime(2026, 7, 24));
    });

    test('레거시 평면 포맷(사전 P3) 파일도 이관해서 읽는다', () async {
      const store = BigLoopStore();
      await store.saveDrawdownState(DrawdownGateState.initial(9000));

      final loaded = await store.loadDrawdownRecord();
      expect(loaded, isNotNull);
      expect(loaded!.state.peakAssets, 9000);
      expect(loaded.lastAdvancedDate, isNull);
    });

    test('없으면 null을 반환한다', () async {
      const store = BigLoopStore();
      expect(await store.loadDrawdownRecord(), isNull);
    });
  });

  group('성과 통계(§11, REQ-080~084)', () {
    test('저장/로드 라운드트립', () async {
      const store = BigLoopStore();
      await store.savePerfStats({
        'dongpa_soxl': const StrategyPerformanceStats(
          strategyId: 'dongpa_soxl',
          dailyReturns: [0.01, -0.02],
          tiltMultiplier: 1.1,
        ),
      });

      final loaded = await store.loadPerfStats();
      expect(loaded['dongpa_soxl']!.dailyReturns, [0.01, -0.02]);
      expect(loaded['dongpa_soxl']!.tiltMultiplier, 1.1);
    });

    test('파일이 없으면 빈 맵을 반환한다', () async {
      const store = BigLoopStore();
      expect(await store.loadPerfStats(), isEmpty);
    });

    test('손상된 파일은 빈 맵으로 폴백한다(REQ-084)', () async {
      const store = BigLoopStore();
      final path = await AppPaths.bigloopPerfStatsFile();
      await File(path).parent.create(recursive: true);
      await File(path).writeAsString('{ not valid json');

      expect(await store.loadPerfStats(), isEmpty);
    });
  });

  group('브로커 스코프 분리', () {
    test('kis(기본값)와 kiwoom 스코프는 서로 다른 파일에 저장된다', () async {
      final kis = BigLoopStore(brokerScope: 'kis');
      final kiwoom = BigLoopStore(brokerScope: 'kiwoom');

      await kis.saveDial(
        AggressivenessDial(
          value: 10,
          updatedAt: DateTime(2026, 7, 24),
          updatedBy: 'user',
        ),
      );
      await kiwoom.saveDial(
        AggressivenessDial(
          value: 90,
          updatedAt: DateTime(2026, 7, 24),
          updatedBy: 'user',
        ),
      );

      expect((await kis.loadDial())!.value, 10);
      expect((await kiwoom.loadDial())!.value, 90);

      final legacyPath = p.join(tempDir.path, 'bigloop_dial.json');
      final kiwoomPath = p.join(tempDir.path, 'bigloop_dial_kiwoom.json');
      expect(File(legacyPath).existsSync(), isTrue);
      expect(File(kiwoomPath).existsSync(), isTrue);
    });
  });

  group('자본 조정(REQ-058)', () {
    test('append는 planId 기준 멱등이고 순서를 보존한다', () async {
      const store = BigLoopStore();
      final a = DongpaCapitalAdjustment(
        id: 'plan-1',
        effectiveFrom: DateTime(2026, 7, 20),
        targetCapital: 9000,
      );
      final b = DongpaCapitalAdjustment(
        id: 'plan-2',
        effectiveFrom: DateTime(2026, 7, 24),
        targetCapital: 11000,
      );

      await store.appendCapitalAdjustment(a);
      await store.appendCapitalAdjustment(b);
      // 같은 planId 재시도(승인 재시도 멱등성) — 중복 추가되지 않아야 한다.
      await store.appendCapitalAdjustment(
        DongpaCapitalAdjustment(
          id: 'plan-1',
          effectiveFrom: DateTime(2026, 7, 21),
          targetCapital: 99999,
        ),
      );

      final loaded = await store.loadCapitalAdjustments();
      expect(loaded.length, 2);
      expect(loaded[0].id, 'plan-1');
      expect(loaded[0].targetCapital, 9000);
      expect(loaded[1].id, 'plan-2');
    });

    test('파일 없음은 빈 목록, 브로커 스코프는 분리된다', () async {
      const kis = BigLoopStore();
      const kiwoom = BigLoopStore(brokerScope: 'kiwoom');
      expect(await kis.loadCapitalAdjustments(), isEmpty);

      await kiwoom.appendCapitalAdjustment(
        DongpaCapitalAdjustment(
          id: 'plan-kw',
          effectiveFrom: DateTime(2026, 7, 24),
          targetCapital: 5000,
        ),
      );
      expect(await kis.loadCapitalAdjustments(), isEmpty);
      expect((await kiwoom.loadCapitalAdjustments()).single.id, 'plan-kw');
    });
  });
}
