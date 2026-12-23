// SweepCard 위젯 테스트. 카드 렌더 → 스윕 실행(fake runner 주입) → 결과 표
// 표시 → 행 탭 상세 모달을 검증한다. 실제 Isolate 리플레이 없이 sweepRunner를
// override해 결과를 즉시 주입한다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/data/backtest/sweep_driver.dart';
import 'package:trade_bot/domain/backtest/sweep_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/operations/sweep_card.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/sweep_provider.dart';

final _config = DongpaConfig(
  startDate: DateTime(2022, 1, 3),
  initialCapital: 10000000,
  seedSplit: 5,
  safeBuyRate: 0.03,
  safeSellRate: 0.02,
  safeHoldDays: 20,
  aggressiveBuyRate: 0.05,
  aggressiveSellRate: 0.04,
  aggressiveHoldDays: 7,
  renewalPeriod: 10,
  profitCompoundRate: 0.8,
  lossCompoundRate: 0.3,
  commissionRate: 0.0007,
);

final _priceData = DongpaPriceData(
  prices: const [('2022-01-03', 100), ('2022-01-04', 101)],
  rsiPrices: const [('2022-01-03', 90), ('2022-01-04', 88)],
  symbolPrices: const {
    'SOXL': [('2022-01-03', 100), ('2022-01-04', 101)],
  },
);

BacktestStats _stats(double ret, double dd) => BacktestStats(
  totalReturnRate: ret,
  cagr: ret,
  sharpe: 1.0,
  sortino: 1.2,
  calmar: 2.0,
  maxDrawdownRate: dd,
  maxDrawdownDays: 5,
  sqn: 1.5,
  meanProfitPValue: 0.03,
  profitFactor: 1.5,
  winRate: 0.6,
  maxConsecutiveWins: 3,
  maxConsecutiveLosses: 2,
  tradeCount: 10,
);

SweepResult _fakeResult() {
  final baseRow = SweepResultRow(
    candidate: SweepCandidate(config: _config, changedParams: const {}),
    stats: _stats(0.10, 0.12),
    objectiveScore: 0.8,
  );
  final rows = [
    SweepResultRow(
      candidate: SweepCandidate(
        config: _config.copyWith(seedSplit: 6),
        changedParams: const {'seedSplit': 6},
      ),
      stats: _stats(0.20, 0.09),
      objectiveScore: 1.4,
    ),
    SweepResultRow(
      candidate: SweepCandidate(
        config: _config.copyWith(seedSplit: 4),
        changedParams: const {'seedSplit': 4},
      ),
      stats: _stats(0.05, 0.15),
      objectiveScore: 0.5,
    ),
  ];
  return SweepResult(
    rows: rows,
    baseRow: baseRow,
    elapsed: const Duration(milliseconds: 7),
  );
}

WalkForwardResult _fakeWalkForward() => WalkForwardResult(
  windows: [
    WalkForwardWindow(
      trainRange: (DateTime(2022, 1, 1), DateTime(2023, 1, 1)),
      validateRange: (DateTime(2023, 1, 1), DateTime(2023, 4, 1)),
      bestInTrain: SweepCandidate(
        config: _config.copyWith(seedSplit: 6),
        changedParams: const {'seedSplit': 6},
      ),
      bestValidateStats: _stats(0.15, 0.08),
      baseValidateStats: _stats(0.10, 0.10),
    ),
  ],
);

class _FakeSweepRunner extends SweepRunner {
  _FakeSweepRunner(this.result, this.walk);

  final SweepResult result;
  final WalkForwardResult walk;

  /// 마지막 walkForward() 호출에 전달된 개월 파라미터(테스트 검증용).
  int? capturedTrainMonths;
  int? capturedValidateMonths;

  /// 마지막 runCandidates() 호출에 전달된 후보 목록·목적함수(랜덤 서치 검증용).
  List<SweepCandidate>? capturedCandidates;
  SweepObjective? capturedObjective;

  @override
  Future<SweepResult> run({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    void Function(int completed, int total)? onCandidateDone,
  }) async => result;

  @override
  Future<SweepResult> runCandidates({
    required List<SweepCandidate> candidates,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    SweepObjective objective = SweepObjective.calmar,
    void Function(int completed, int total)? onCandidateDone,
  }) async {
    capturedCandidates = candidates;
    capturedObjective = objective;
    return result;
  }

  @override
  Future<WalkForwardResult> walkForward({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    int trainMonths = 24,
    int validateMonths = 6,
  }) async {
    capturedTrainMonths = trainMonths;
    capturedValidateMonths = validateMonths;
    return walk;
  }
}

Future<void> _pumpCard(WidgetTester tester, {SweepRunner? runner}) async {
  await tester.binding.setSurfaceSize(const Size(700, 2200));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dongpaConfigProvider.overrideWith((ref) async => _config),
        dongpaPriceDataProvider.overrideWith((ref) async => _priceData),
        sweepRunnerProvider.overrideWithValue(
          runner ?? _FakeSweepRunner(_fakeResult(), _fakeWalkForward()),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SweepCard()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // DsExpandable(ExpansionTile) 펼치기.
  await tester.tap(find.text('구성 스윕'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('카드 렌더 → 스윕 실행 → 결과 표 표시', (tester) async {
    await _pumpCard(tester);

    // 칩·실행 버튼이 렌더된다(base seedSplit 5 칩 포함).
    expect(find.byKey(const ValueKey('sweep-seed-chip-5')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sweep-objective-chip-calmar')),
      findsOneWidget,
    );
    final runButton = find.byKey(const ValueKey('sweep-run-button'));
    expect(runButton, findsOneWidget);

    await tester.tap(runButton);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sweep-result-table')), findsOneWidget);
    expect(find.byKey(const ValueKey('sweep-base-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('sweep-result-row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('sweep-result-row-1')), findsOneWidget);
    // 자동 적용 없음 안내가 노출된다.
    expect(
      find.byKey(const ValueKey('sweep-report-only-note')),
      findsOneWidget,
    );
  });

  testWidgets('결과 행 탭 → 상세 모달(전체 통계)', (tester) async {
    await _pumpCard(tester);
    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sweep-result-row-0')));
    await tester.pumpAndSettle();

    final sheet = find.byKey(const ValueKey('sweep-detail-sheet'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Sharpe')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('SQN')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('거래 수')),
      findsOneWidget,
    );
  });

  testWidgets('워크포워드 검증 → 창별 요약 리스트', (tester) async {
    await _pumpCard(tester);
    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    final wfButton = find.byKey(const ValueKey('sweep-walkforward-button'));
    expect(wfButton, findsOneWidget);
    await tester.ensureVisible(wfButton);
    await tester.tap(wfButton);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('sweep-walkforward-list')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sweep-walkforward-row-0')),
      findsOneWidget,
    );
  });

  testWidgets('새 축(매도율/보유일/갱신주기) 칩을 켜면 예상 후보 수가 갱신된다', (tester) async {
    await _pumpCard(tester);

    final countText = find.byKey(const ValueKey('sweep-candidate-count'));
    expect(countText, findsOneWidget);
    expect(find.text('예상 후보 수 1 / 500'), findsOneWidget);

    // 안전 보유일 축에서 2개 선택하면 그 축만큼 후보 수가 곱해진다(1 → 2).
    final chip1 = find.byKey(const ValueKey('sweep-safe-hold-chip-10'));
    await tester.ensureVisible(chip1);
    await tester.tap(chip1);
    await tester.pumpAndSettle();
    final chip2 = find.byKey(const ValueKey('sweep-safe-hold-chip-15'));
    await tester.ensureVisible(chip2);
    await tester.tap(chip2);
    await tester.pumpAndSettle();

    expect(find.text('예상 후보 수 2 / 500'), findsOneWidget);
  });

  testWidgets('예상 후보 수가 500을 초과하면 스윕 실행 버튼이 비활성화된다', (tester) async {
    await _pumpCard(tester);

    Future<void> selectAll(List<String> keys) async {
      for (final k in keys) {
        final chip = find.byKey(ValueKey(k));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pump();
      }
    }

    // seedSplit(base 5 후보: 3,4,5,6,7 — 5는 이미 선택돼 있어 나머지만 탭).
    await selectAll(const [
      'sweep-seed-chip-3',
      'sweep-seed-chip-4',
      'sweep-seed-chip-6',
      'sweep-seed-chip-7',
    ]);
    // 안전 보유일(base 20 후보: 10,15,20,25,30) 전체.
    await selectAll(const [
      'sweep-safe-hold-chip-10',
      'sweep-safe-hold-chip-15',
      'sweep-safe-hold-chip-20',
      'sweep-safe-hold-chip-25',
      'sweep-safe-hold-chip-30',
    ]);
    // 공격 보유일(base 7 후보: 2,5,7,9,12) 전체.
    await selectAll(const [
      'sweep-aggr-hold-chip-2',
      'sweep-aggr-hold-chip-5',
      'sweep-aggr-hold-chip-7',
      'sweep-aggr-hold-chip-9',
      'sweep-aggr-hold-chip-12',
    ]);
    // 갱신주기(base 10 후보: 5,10,15,20) 전체.
    await selectAll(const [
      'sweep-renewal-chip-5',
      'sweep-renewal-chip-10',
      'sweep-renewal-chip-15',
      'sweep-renewal-chip-20',
    ]);
    // 안전 매수율 배율 2개(축 하나에 2개 이상 선택해야 곱셈에 반영된다).
    await selectAll(const [
      'sweep-safe-rate-chip-0.8',
      'sweep-safe-rate-chip-1.0',
    ]);
    await tester.pumpAndSettle();

    // 5 * 5 * 5 * 4 * 2 = 1000 > 500.
    expect(find.text('예상 후보 수 1000 / 500'), findsOneWidget);

    final runButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('sweep-run-button')),
    );
    expect(runButton.onPressed, isNull);
  });

  testWidgets('워크포워드 train/validate 개월 입력이 실행 시 그대로 전달된다', (tester) async {
    final runner = _FakeSweepRunner(_fakeResult(), _fakeWalkForward());
    await _pumpCard(tester, runner: runner);

    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    final trainField = find.byKey(
      const ValueKey('sweep-train-months-field'),
    );
    final validateField = find.byKey(
      const ValueKey('sweep-validate-months-field'),
    );
    await tester.ensureVisible(trainField);
    await tester.enterText(trainField, '12');
    await tester.ensureVisible(validateField);
    await tester.enterText(validateField, '3');
    await tester.pumpAndSettle();

    final wfButton = find.byKey(const ValueKey('sweep-walkforward-button'));
    await tester.ensureVisible(wfButton);
    await tester.tap(wfButton);
    await tester.pumpAndSettle();

    expect(runner.capturedTrainMonths, 12);
    expect(runner.capturedValidateMonths, 3);
  });

  testWidgets('학습/검증 개월 입력에 숫자 외 문자는 무시되고, 포커스 이탈 시 0·빈값은 기본값으로 되돌아간다', (
    tester,
  ) async {
    await _pumpCard(tester);
    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    final trainField = find.byKey(
      const ValueKey('sweep-train-months-field'),
    );
    await tester.ensureVisible(trainField);
    await tester.tap(trainField);
    await tester.enterText(trainField, 'abc0');
    await tester.pumpAndSettle();
    // digits-only formatter가 문자를 걸러내 '0'만 남는다.
    expect(find.text('0'), findsOneWidget);

    // 다른 필드로 포커스를 옮기면(포커스 이탈) 0은 기본값 24로 되돌아간다.
    final validateField = find.byKey(
      const ValueKey('sweep-validate-months-field'),
    );
    await tester.tap(validateField);
    await tester.pumpAndSettle();
    expect(find.text('24'), findsOneWidget);
  });

  testWidgets('워크포워드 실행 중에는 스윕 실행 버튼이 비활성화된다', (tester) async {
    final blockingRunner = _WalkForwardBlockingRunner();
    await _pumpCard(tester, runner: blockingRunner);

    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    final wfButton = find.byKey(const ValueKey('sweep-walkforward-button'));
    await tester.ensureVisible(wfButton);
    await tester.tap(wfButton);
    await tester.pump();

    // 워크포워드가 진행 중인 동안(자기 버튼은 스피너로 대체) 스윕 실행
    // 버튼은 여전히 렌더되지만 onPressed가 비활성화된다.
    final runButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('sweep-run-button')),
    );
    expect(runButton.onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    blockingRunner.complete();
    await tester.pumpAndSettle();
  });

  testWidgets(
    '실행 도중 위젯이 dispose돼도 결과는 전역 provider에 기록된다(dispose-safety)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(700, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final runner = _PendingSweepRunner(_fakeResult());
      final container = ProviderContainer(
        overrides: [
          dongpaConfigProvider.overrideWith((ref) async => _config),
          dongpaPriceDataProvider.overrideWith((ref) async => _priceData),
          sweepRunnerProvider.overrideWithValue(runner),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: SweepCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('구성 스윕'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
      await tester.pump();
      expect(runner.callCount, 1);

      // 실행이 pending인 상태에서 카드를 트리에서 제거한다.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // dispose 이후에 러너 실행을 완료시켜도 예외 없이 전역 provider에 기록된다.
      runner.complete();
      await tester.pumpAndSettle();

      expect(container.read(sweepResultProvider), isNotNull);
      expect(container.read(sweepResultProvider)!.rows.length, 2);
    },
  );

  testWidgets('모드 전환 → 랜덤 서치 UI(축 토글·표본 수·seed) 노출', (tester) async {
    await _pumpCard(tester);

    // 기본은 그리드 모드 — 그리드 전용 위젯이 보인다.
    expect(find.byKey(const ValueKey('sweep-candidate-count')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sweep-random-sample-count-field')),
      findsNothing,
    );

    expect(find.byKey(const ValueKey('sweep-mode-segment')), findsOneWidget);
    // DsSegmentedTabs는 라벨 텍스트 탭으로 전환된다.
    await tester.tap(find.text('랜덤'));
    await tester.pumpAndSettle();

    // 랜덤 모드에서는 그리드 칩 대신 축 토글 + 표본 수/seed 필드가 보인다.
    expect(find.byKey(const ValueKey('sweep-seed-chip-5')), findsNothing);
    expect(
      find.byKey(const ValueKey('sweep-random-axis-chip-seedSplit')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sweep-random-sample-count-field')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('sweep-random-seed-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('sweep-candidate-count')), findsNothing);
  });

  testWidgets('랜덤 모드에서 축을 선택하지 않고 실행하면 안내 메시지만 뜬다', (tester) async {
    final runner = _FakeSweepRunner(_fakeResult(), _fakeWalkForward());
    await _pumpCard(tester, runner: runner);

    await tester.tap(find.text('랜덤'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    expect(runner.capturedCandidates, isNull);
    expect(find.text('스윕할 축을 하나 이상 선택하세요'), findsOneWidget);
  });

  testWidgets('랜덤 모드에서 축 선택 후 실행하면 runCandidates가 후보 목록으로 호출된다', (
    tester,
  ) async {
    final runner = _FakeSweepRunner(_fakeResult(), _fakeWalkForward());
    await _pumpCard(tester, runner: runner);

    await tester.tap(find.text('랜덤'));
    await tester.pumpAndSettle();

    final axisChip = find.byKey(
      const ValueKey('sweep-random-axis-chip-seedSplit'),
    );
    await tester.ensureVisible(axisChip);
    await tester.tap(axisChip);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    expect(runner.capturedCandidates, isNotNull);
    expect(runner.capturedCandidates, isNotEmpty);
    for (final c in runner.capturedCandidates!) {
      expect(c.changedParams.keys, ['seedSplit']);
      // base(5)×0.5~×1.5 반올림 클램프 범위 = 3~8.
      expect(c.config.seedSplit, inInclusiveRange(3, 8));
    }
    expect(runner.capturedObjective, SweepObjective.calmar);
    expect(find.byKey(const ValueKey('sweep-result-table')), findsOneWidget);
  });

  testWidgets('랜덤 모드 표본 수·seed 입력이 후보 생성에 반영된다(결정론)', (tester) async {
    final runner = _FakeSweepRunner(_fakeResult(), _fakeWalkForward());
    await _pumpCard(tester, runner: runner);

    await tester.tap(find.text('랜덤'));
    await tester.pumpAndSettle();

    final axisChip = find.byKey(
      const ValueKey('sweep-random-axis-chip-seedSplit'),
    );
    await tester.ensureVisible(axisChip);
    await tester.tap(axisChip);
    await tester.pumpAndSettle();

    final sampleField = find.byKey(
      const ValueKey('sweep-random-sample-count-field'),
    );
    await tester.ensureVisible(sampleField);
    await tester.enterText(sampleField, '10');
    final seedField = find.byKey(const ValueKey('sweep-random-seed-field'));
    await tester.ensureVisible(seedField);
    await tester.enterText(seedField, '99');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sweep-run-button')));
    await tester.pumpAndSettle();

    final direct = sampleRandomCandidates(
      RandomSweepSpec(
        sampleCount: 10,
        seed: 99,
        seedSplitRange: const (min: 3, max: 8),
      ),
      _config,
    );
    expect(runner.capturedCandidates!.length, direct.length);
    for (var i = 0; i < direct.length; i++) {
      expect(
        runner.capturedCandidates![i].config.seedSplit,
        direct[i].config.seedSplit,
      );
    }
  });
}

/// run()이 completer로 제어될 때까지 대기하는 fake — dispose-safety 회귀
/// 테스트용(위젯이 사라진 뒤 completer를 완료해도 예외가 나지 않아야 한다).
class _PendingSweepRunner extends SweepRunner {
  _PendingSweepRunner(this.result);

  final SweepResult result;
  final _completer = Completer<void>();
  int callCount = 0;

  void complete() {
    if (!_completer.isCompleted) _completer.complete();
  }

  @override
  Future<SweepResult> run({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    void Function(int completed, int total)? onCandidateDone,
  }) async {
    callCount++;
    await _completer.future;
    return result;
  }

  @override
  Future<WalkForwardResult> walkForward({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    int trainMonths = 24,
    int validateMonths = 6,
  }) async => _fakeWalkForward();
}

/// walkForward()가 completer로 제어될 때까지 대기하는 fake — 워크포워드 실행
/// 중 스윕 버튼 상호배제를 검증하기 위한 러너. run()은 즉시 완료한다.
class _WalkForwardBlockingRunner extends SweepRunner {
  final _completer = Completer<WalkForwardResult>();

  void complete() {
    if (!_completer.isCompleted) _completer.complete(_fakeWalkForward());
  }

  @override
  Future<SweepResult> run({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    void Function(int completed, int total)? onCandidateDone,
  }) async => _fakeResult();

  @override
  Future<WalkForwardResult> walkForward({
    required SweepSpec spec,
    required DongpaConfig config,
    required DongpaPriceData priceData,
    int trainMonths = 24,
    int validateMonths = 6,
  }) => _completer.future;
}
