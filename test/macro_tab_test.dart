import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/macro/macro_guide.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/presentation/macro/macro_regime_chart.dart';
import 'package:trade_bot/presentation/macro/macro_tab.dart';
import 'package:trade_bot/providers/macro_provider.dart';

void main() {
  test('every macro indicator has a registry guide covering the snapshot', () {
    final ids = _snapshot().statuses.map((status) => status.id).toList();
    expect(ids, MacroIndicatorId.values);
    for (final id in MacroIndicatorId.values) {
      expect(macroGuideRegistry.containsKey(id), isTrue, reason: id.name);
    }
  });

  testWidgets('macro tab provides a focused list with source context', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_macroApp(_snapshot()));
    await tester.pumpAndSettle();

    expect(find.text('거시 환경'), findsOneWidget);
    expect(find.textContaining('FRED API + KIS ETF'), findsOneWidget);
    final size = tester.getSize(
      find.byKey(const ValueKey('macro-cell-financialConditions')),
    );
    expect(size.width, greaterThan(size.height));
    expect(find.text('6개 표시 · 전체 19개'), findsOneWidget);
  });

  testWidgets(
    'list cell shows observed value and date without a synthetic score',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_macroApp(_snapshot()));
      await tester.pumpAndSettle();

      final cell = find.byKey(const ValueKey('macro-cell-financialConditions'));
      expect(
        find.descendant(of: cell, matching: find.text('금융환경')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cell, matching: find.text('우호적')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cell, matching: find.textContaining('점수')),
        findsNothing,
      );
      expect(
        find.descendant(of: cell, matching: find.textContaining('-0.45 · 기준')),
        findsOneWidget,
      );
      // 공식/원천 코드가 메인 그리드에 새어나오지 않는다 (모달에만 존재).
      expect(find.textContaining('NFCI'), findsNothing);
      expect(find.textContaining('z-score'), findsNothing);
      expect(find.text('판정 구간'), findsNothing);
    },
  );

  testWidgets(
    'macro list and detail remain readable at 320dp with large text',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            macroDashboardProvider.overrideWith((ref) async => _snapshot()),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const Scaffold(body: MacroTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cell = find.byKey(const ValueKey('macro-cell-financialConditions'));
      await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      await tester.tap(cell);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('데이터·판정 기준'));
      await tester.tap(find.text('데이터·판정 기준'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('macro-threshold-table')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'original source codes find macro indicators behind Korean titles',
    (tester) async {
      await tester.pumpWidget(_macroApp(_snapshot()));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('signal-search')),
        'CFNAI',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('macro-cell-growthCycle')),
        findsOneWidget,
      );
      expect(find.text('전체 19개에서 검색 · 1개 결과'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('signal-search')),
        'VIX',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('macro-cell-volatility')),
        findsOneWidget,
      );
    },
  );

  testWidgets('tapping a cell opens the registry-driven 3-layer detail', (
    tester,
  ) async {
    await tester.pumpWidget(_macroApp(_snapshot()));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('macro-cell-financialConditions')),
    );
    await tester.pumpAndSettle();

    // 헤더는 레지스트리의 일반인 눈높이 제목을 쓴다.
    expect(find.text('금융환경'), findsWidgets);
    // 현재 판정·값은 항상 상단에 보인다.
    expect(find.text('현재 판정: 우호적'), findsOneWidget);
    expect(find.text('-0.45'), findsWidgets);
    // 3계층 펼침 헤더가 있다.
    expect(find.text('데이터·판정 기준'), findsOneWidget);
    expect(find.text('상세설명'), findsOneWidget);
    expect(find.text('기술설명'), findsOneWidget);
    expect(find.textContaining('데이터 기준일'), findsOneWidget);

    // 접힌 상태에서는 상세 본문(임계표·산식)이 아직 트리에 없다.
    expect(find.byKey(const ValueKey('macro-threshold-table')), findsNothing);
    final sheetTextCollapsed = _macroSheetText(tester);
    expect(sheetTextCollapsed, isNot(contains('표준화된 z-score')));
  });

  testWidgets('data guide expands into a threshold table with active band', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_macroApp(_snapshot()));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('macro-cell-financialConditions')),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('데이터·판정 기준'));
    await tester.tap(find.text('데이터·판정 기준'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('macro-threshold-table')), findsOneWidget);
    expect(find.text('판정 구간'), findsOneWidget);
    // 7단계 상태 라벨과 값 구간이 표로 나온다.
    expect(find.text('자금 조달이 매우 원활'), findsOneWidget);
    expect(find.text('금융 스트레스 심화'), findsOneWidget);
    final data = macroGuideRegistry[MacroIndicatorId.financialConditions]!.data;
    expect(find.text(data.thresholds.first.range), findsOneWidget);
  });

  testWidgets('technical guide expands into formula and reliability', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_macroApp(_snapshot()));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('macro-cell-financialConditions')),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('기술설명'));
    await tester.tap(find.text('기술설명'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('macro-technical-explanation')),
      findsOneWidget,
    );
    expect(find.text('정의'), findsOneWidget);
    expect(find.text('산식'), findsOneWidget);
    expect(find.text('신뢰도'), findsOneWidget);
    expect(find.textContaining('표준화된 z-score'), findsOneWidget);
    // 현재 수치 원문(detailLine)은 기술설명 안으로 격리된다.
    expect(find.text('현재 수치 원문'), findsOneWidget);
    expect(
      find.text('NFCI는 0보다 낮을수록 돈 빌리기와 시장 자금 조달이 쉬운 편입니다.'),
      findsOneWidget,
    );
  });

  testWidgets('every macro cell opens a complete 3-layer detail', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final snapshot = _snapshot();
    await tester.pumpWidget(_macroApp(snapshot));
    await tester.pumpAndSettle();

    await tester.tap(find.text('전체 지표'));
    await tester.pumpAndSettle();
    for (final status in snapshot.statuses) {
      final cell = find.byKey(ValueKey('macro-cell-${status.id.name}'));
      await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      await tester.tap(cell);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: status.id.name);
      final guide = macroGuideRegistry[status.id]!;
      expect(find.text(guide.plainTitle), findsWidgets, reason: status.id.name);
      expect(
        find.textContaining('현재 판정:'),
        findsOneWidget,
        reason: status.id.name,
      );
      expect(find.text('데이터·판정 기준'), findsOneWidget, reason: status.id.name);
      expect(find.text('상세설명'), findsOneWidget, reason: status.id.name);
      expect(find.text('기술설명'), findsOneWidget, reason: status.id.name);

      // 펼치면 임계표가 나오고 예외가 없다.
      await tester.ensureVisible(find.text('데이터·판정 기준'));
      await tester.tap(find.text('데이터·판정 기준'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('macro-threshold-table')),
        findsOneWidget,
        reason: status.id.name,
      );

      // 모달 닫기.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('source-gated indicator still renders guide with 데이터 없음', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_macroApp(_snapshot()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('전체 지표'));
    await tester.pumpAndSettle();
    const gatedId = MacroIndicatorId.putCallRatio;
    final cell = find.byKey(ValueKey('macro-cell-${gatedId.name}'));
    await tester.scrollUntilVisible(cell, 200, scrollable: _signalScroll());
    await tester.ensureVisible(cell);
    await tester.pumpAndSettle();
    await tester.tap(cell);
    await tester.pumpAndSettle();

    final guide = macroGuideRegistry[gatedId]!;
    expect(find.text(guide.plainTitle), findsWidgets);
    expect(find.text('현재 판정: 데이터 없음'), findsOneWidget);
    // 데이터가 없어도 정적 판정 구간 표는 제공된다.
    await tester.ensureVisible(find.text('데이터·판정 기준'));
    await tester.tap(find.text('데이터·판정 기준'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('macro-threshold-table')), findsOneWidget);
  });

  testWidgets('live external snapshot surfaces current value in detail', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_macroApp(_liveExternalSnapshot()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('전체 지표'));
    await tester.pumpAndSettle();
    const id = MacroIndicatorId.putCallRatio;
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('macro-cell-${id.name}')),
      200,
      scrollable: _signalScroll(),
    );
    await tester.tap(find.byKey(ValueKey('macro-cell-${id.name}')));
    await tester.pumpAndSettle();

    expect(find.text('현재 판정: 양호'), findsOneWidget);
    expect(find.text('0.92'), findsWidgets);
    expect(_sourceGatedTitle(id), 'Put/Call Ratio');
  });

  test(
    'computeBelowThresholdSpans merges contiguous below-threshold points',
    () {
      final points = [
        for (var i = 0; i < 8; i++)
          MacroDataPoint(
            date: DateTime.utc(2026, 1, i + 1),
            // index 2,3,4 그리고 6이 0.0 미만 → [2,4] 밴드 하나 + [6,6] 밴드 하나.
            value: switch (i) {
              2 || 3 || 4 || 6 => -0.2,
              _ => 0.3,
            },
          ),
      ];

      final spans = computeBelowThresholdSpans(points, 0.0);

      expect(spans, hasLength(2));
      expect(spans[0].$1, closeTo(1.5, 0.001));
      expect(spans[0].$2, closeTo(4.5, 0.001));
      expect(spans[1].$1, closeTo(5.5, 0.001));
      expect(spans[1].$2, closeTo(6.5, 0.001));
    },
  );

  test('computeBelowThresholdSpans returns empty when nothing is below', () {
    final points = [
      for (var i = 0; i < 4; i++)
        MacroDataPoint(date: DateTime.utc(2026, 1, i + 1), value: 0.5),
    ];
    expect(computeBelowThresholdSpans(points, 0.0), isEmpty);
  });

  testWidgets(
    'growth cycle detail sheet renders regime shading below expansion threshold',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_macroApp(_snapshotWithGrowthCycleSeries()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('macro-cell-growthCycle')),
        200,
        scrollable: _signalScroll(),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('macro-cell-growthCycle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('macro-cell-growthCycle')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('데이터·판정 기준'));
      await tester.tap(find.text('데이터·판정 기준'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final chartFinder = find.byKey(const ValueKey('macro-regime-chart'));
      expect(chartFinder, findsOneWidget);

      final lineChartData = tester
          .widget<LineChart>(find.byType(LineChart))
          .data;
      expect(
        lineChartData.rangeAnnotations.verticalRangeAnnotations,
        isNotEmpty,
      );
      expect(lineChartData.extraLinesData.horizontalLines, hasLength(1));
      final chartBounds = tester.getRect(chartFinder);
      for (final label in ['25/01', '25/10']) {
        final bounds = tester.getRect(find.text(label));
        expect(bounds.left, greaterThanOrEqualTo(chartBounds.left));
        expect(bounds.right, lessThanOrEqualTo(chartBounds.right));
      }
    },
  );

  testWidgets(
    'growth cycle detail sheet hides regime chart when no series is available',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_macroApp(_snapshot()));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('macro-cell-growthCycle')),
        200,
        scrollable: _signalScroll(),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('macro-cell-growthCycle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('macro-cell-growthCycle')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('데이터·판정 기준'));
      await tester.tap(find.text('데이터·판정 기준'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('macro-regime-chart')), findsNothing);
    },
  );
}

String _macroSheetText(WidgetTester tester) {
  final sheet = find.byKey(const ValueKey('macro-detail-sheet-scroll'));
  return tester
      .widgetList<Text>(find.descendant(of: sheet, matching: find.byType(Text)))
      .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
      .where((text) => text.isNotEmpty)
      .join('\n');
}

String _sourceGatedTitle(MacroIndicatorId id) {
  return switch (id) {
    MacroIndicatorId.economicCalendarRisk => '경제 캘린더 위험',
    MacroIndicatorId.putCallRatio => 'Put/Call Ratio',
    MacroIndicatorId.consumerExpectationStress => '소비자 기대 스트레스',
    MacroIndicatorId.sectorRelativeStrength => '섹터 상대강도',
    _ => throw StateError('Unexpected source-gated id: $id'),
  };
}

MacroDashboardSnapshot _liveExternalSnapshot() {
  return MacroDashboardSnapshot(
    fetchedAt: DateTime.utc(2026, 6, 8, 9),
    sourceLabel: 'FRED + Cboe + KIS',
    statuses: [
      MacroIndicatorStatus(
        id: MacroIndicatorId.economicCalendarRisk,
        title: '경제 캘린더 위험',
        subtitle: 'FOMC/CPI/NFP 이벤트',
        state: MacroSignalState.caution,
        valueLabel: 'D-2',
        updatedAt: DateTime.utc(2026, 6, 10),
        metrics: const {
          'economicCalendarDaysUntil': 2,
          'economicCalendarImportance': 3,
          'economicCalendarRiskScore': 80,
          'economicCalendarQualityScore': 75,
        },
        detailLines: const ['2일 뒤 주요 발표가 예정되어 있습니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.putCallRatio,
        title: 'Put/Call Ratio',
        subtitle: 'Cboe total put/call',
        state: MacroSignalState.stable,
        valueLabel: '0.92',
        updatedAt: DateTime.utc(2026, 6, 8),
        metrics: const {
          'putCallRatio': 0.92,
          'putCallRiskScore': 28,
          'putCallQualityScore': 85,
        },
        detailLines: const ['옵션 심리는 중립권입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.consumerExpectationStress,
        title: '소비자 기대 스트레스',
        subtitle: 'Michigan Consumer Sentiment',
        state: MacroSignalState.risk,
        valueLabel: '58.0',
        updatedAt: DateTime.utc(2026, 6, 1),
        metrics: const {
          'consumerSentiment': 58,
          'consumerExpectationStressScore': 76,
          'consumerExpectationQualityScore': 82,
        },
        detailLines: const ['소비자 심리가 낮아 경기 민감 소비에는 부담입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.sectorRelativeStrength,
        title: '섹터 상대강도',
        subtitle: 'SPY 대비 섹터 ETF 20일',
        state: MacroSignalState.supportive,
        valueLabel: '7/11',
        updatedAt: DateTime.utc(2026, 6, 8),
        metrics: const {
          'sectorRelativeAvailable': 11,
          'sectorRelativeOutperforming': 7,
          'sectorRelativeOutperformRatio': 0.6363636364,
          'sectorRelativeQualityScore': 100,
          'sectorRelativeConcentrationRiskScore': 36,
        },
        detailLines: const ['다수 섹터가 SPY를 앞서 시장 폭이 양호합니다.'],
      ),
    ],
  );
}

Widget _macroApp(MacroDashboardSnapshot snapshot) {
  return ProviderScope(
    overrides: [macroDashboardProvider.overrideWith((ref) async => snapshot)],
    child: MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      home: const Scaffold(body: MacroTab()),
    ),
  );
}

MacroDashboardSnapshot _snapshot() {
  return MacroDashboardSnapshot(
    fetchedAt: DateTime.utc(2026, 6, 8, 9),
    sourceLabel: 'FRED API + KIS ETF',
    statuses: [
      MacroIndicatorStatus(
        id: MacroIndicatorId.financialConditions,
        title: '금융환경',
        subtitle: 'Chicago Fed NFCI',
        state: MacroSignalState.supportive,
        valueLabel: '-0.45',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'nfci': -0.45,
          'nfciPrevious30': -0.30,
          'nfciPrevious90': 0.35,
          'nfciChange30': -0.15,
          'nfciChange90': -0.80,
          'nfciMinimum365': -0.90,
          'nfciMaximum365': 0.80,
          'nfciRange365': 1.70,
          'nfciObservationCount365': 52,
          'nfciFiniteObservationCount365': 51,
          'nfciFiniteObservationRatio365': 0.9807692308,
          'nfciRangePosition': 0.2647058824,
          'nfciTighteningDays': 0,
          'nfciRiskDays': 0,
          'nfciStressDays': 0,
          'nfciPhase': 1,
          'nfciAverageDistance': 0.45,
          'nfciRiskDistance': 1.15,
          'nfciStressWatch': 0,
          'nfciQualityScore': 97,
          'nfciStressIntensityScore': 3.97,
          'nfciEasingImpulseScore': 67.77,
          'nfciEasingTransitionEvidence': 1,
          'nfciEasingSignal': 1,
        },
        detailLines: const ['NFCI는 0보다 낮을수록 돈 빌리기와 시장 자금 조달이 쉬운 편입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.creditRisk,
        title: '신용위험',
        subtitle: 'High Yield OAS',
        state: MacroSignalState.stable,
        valueLabel: '3.40%',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'highYieldOas': 3.40,
          'highYieldOasPrevious30': 3.80,
          'highYieldOasPrevious90': 4.20,
          'highYieldOasChange30': -0.40,
          'highYieldOasChange90': -0.80,
          'highYieldOasMinimum365': 3.10,
          'highYieldOasMaximum365': 7.60,
          'highYieldOasRange365': 4.50,
          'highYieldOasObservationCount365': 260,
          'highYieldOasFiniteObservationCount365': 250,
          'highYieldOasFiniteObservationRatio365': 0.9615384615,
          'highYieldOasRangePosition': 0.0666666667,
          'highYieldOasStressDays': 0,
          'highYieldOasRiskDays': 0,
          'highYieldOasPeak30': 7.60,
          'highYieldOasDaysSincePeak30': 30,
          'highYieldOasPeakDrawdownPct': -55.2631578947,
          'highYieldOasReliefConfirmationScore': 92.8,
          'highYieldOasReliefSignal': 1,
          'highYieldOasPhase': 1,
          'highYieldOasRiskDistance': 3.60,
          'highYieldOasStressWatch': 0,
          'highYieldOasQualityScore': 95,
          'highYieldOasStressIntensityScore': 3.67,
        },
        detailLines: const ['위험채권 스프레드가 안정권입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.yieldCurve,
        title: '수익률 곡선',
        subtitle: '10Y-3M 국채금리',
        state: MacroSignalState.supportive,
        valueLabel: '0.80%p',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'yieldCurveSpread': 0.80,
          'yieldCurvePrevious30': 0.30,
          'yieldCurvePrevious90': -0.20,
          'yieldCurveChange30': 0.50,
          'yieldCurveChange90': 1.00,
          'yieldCurveInversionDays': 0,
          'yieldCurveMinimum90': -0.20,
          'yieldCurveMaximum90': 0.80,
          'yieldCurveRange90': 1.00,
          'yieldCurveTrough90': -0.20,
          'yieldCurveDaysSinceTrough90': 90,
          'yieldCurveTroughRecovery': 1.00,
          'yieldCurveObservationCount365': 260,
          'yieldCurveFiniteObservationCount365': 250,
          'yieldCurveFiniteObservationRatio365': 0.9615384615,
          'yieldCurvePhase': 2,
          'yieldCurveRecessionWatch': 0,
          'yieldCurveQualityScore': 97,
          'yieldCurveRecessionPressureScore': 0,
          'yieldCurveSteepeningConfirmationScore': 72.6,
          'yieldCurveZeroRecoverySignal': 1,
        },
        detailLines: const ['장단기 금리차가 양수라 정상 곡선입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.realYield,
        title: '실질금리',
        subtitle: '10년 TIPS 금리',
        state: MacroSignalState.stable,
        valueLabel: '1.20%',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'realYield': 1.20,
          'realYieldPrevious30': 1.00,
          'realYieldPrevious90': 0.70,
          'realYieldChange30': 0.20,
          'realYieldChange90': 0.50,
          'realYieldMinimum365': 0.30,
          'realYieldMaximum365': 2.80,
          'realYieldRange365': 2.50,
          'realYieldPeak90': 2.80,
          'realYieldDaysSincePeak90': 90,
          'realYieldPeakDrawdownPct': -57.1428571429,
          'realYieldObservationCount365': 260,
          'realYieldFiniteObservationCount365': 250,
          'realYieldFiniteObservationRatio365': 0.9615384615,
          'realYieldRangePosition': 0.36,
          'realYieldPressureDays': 0,
          'realYieldRiskDays': 0,
          'realYieldPhase': -1,
          'realYieldBurdenDistance': 1.40,
          'realYieldDiscountRateWatch': 0,
          'realYieldQualityScore': 95,
          'realYieldDiscountRatePressureScore': 19.45,
          'realYieldReliefConfirmationScore': 86.4,
          'realYieldReliefSignal': 1,
        },
        detailLines: const ['실질금리는 아직 중립권입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.inflationExpectations,
        title: '기대물가',
        subtitle: '10년 Breakeven',
        state: MacroSignalState.supportive,
        valueLabel: '2.20%',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'breakeven10y': 2.20,
          'breakeven10yPrevious5': 2.35,
          'breakeven10yPrevious20': 2.35,
          'breakeven10yPrevious30': 2.34,
          'breakeven10yPrevious90': 3.00,
          'breakeven10yChange5': -0.15,
          'breakeven10yChange20': -0.15,
          'breakeven10yChange30': -0.14,
          'breakeven10yChange90': -0.80,
          'breakeven10yMinimum365': 1.40,
          'breakeven10yMaximum365': 3.00,
          'breakeven10yRange365': 1.60,
          'breakeven10yPeak365': 3.00,
          'breakeven10yDaysSincePeak365': 121,
          'breakeven10yPeakDrawdown': -0.80,
          'breakeven10yObservationCount365': 260,
          'breakeven10yFiniteObservationCount365': 250,
          'breakeven10yFiniteObservationRatio365': 0.9615384615,
          'breakeven10yRangePosition': 0.50,
          'breakeven10yAnchoredDays': 45,
          'breakeven10yOverheatingDays': 0,
          'breakeven10yDeflationDays': 0,
          'breakeven10yPhase': 2,
          'breakeven10yUpperBandDistance': 0.20,
          'breakeven10yLowerBandDistance': 0.50,
          'breakeven5y': 2.55,
          'breakeven5yNearestLagDays': 0,
          'breakeven5yPrevious30': 2.35,
          'breakeven5yPrevious90': 2.90,
          'breakeven5yChange30': 0.20,
          'breakeven5yChange90': -0.35,
          'breakeven5yObservationCount365': 260,
          'breakeven5yFiniteObservationCount365': 250,
          'breakeven5yFiniteObservationRatio365': 0.9615384615,
          'breakeven5yQualityScore': 95,
          'breakeven5y10ySpread': 0.35,
          'breakeven5y10ySpreadPrevious30': 0.01,
          'breakeven5y10ySpreadPrevious90': -0.10,
          'breakeven5y10ySpreadChange30': 0.34,
          'breakeven5y10ySpreadChange90': 0.45,
          'breakevenFrontEndPremiumScore': 80.61,
          'breakevenFrontEndPremiumLevelScore': 36.36,
          'breakevenFrontEndPremiumCurveScore': 100,
          'breakevenFrontEndPremiumSpreadChange30Score': 100,
          'breakevenFrontEndPremiumFiveYearChange30Score': 66.67,
          'breakevenFrontEndPremiumRelativeMomentumScore': 100,
          'breakevenFrontEndPremiumTenYearAnchorMultiplier': 1,
          'breakevenFrontEndPremiumSignal': 1,
          'breakeven10yInflationWatch': 0,
          'breakeven10yQualityScore': 95,
          'breakeven10yTailRiskScore': 15.6,
          'breakeven10yUpsideTailRiskScore': 15.6,
          'breakeven10yDownsideTailRiskScore': 0,
          'breakeven10yReaccelerationPressureScore': 1.33,
          'breakeven10yReaccelerationLevelScore': 0,
          'breakeven10yReaccelerationChange5Score': 0,
          'breakeven10yReaccelerationChange20Score': 0,
          'breakeven10yReaccelerationChange30Score': 0,
          'breakeven10yReaccelerationChange90Score': 0,
          'breakeven10yReaccelerationUpperBandScore': 11.11,
          'breakeven10yReaccelerationRangeUpperScore': 0,
          'breakeven10yReaccelerationOverheatingScore': 0,
          'breakeven10yReaccelerationWatchScore': 0,
          'breakeven10yReaccelerationSignal': 0,
          'breakeven10yCoolingConfirmationScore': 98.4,
          'breakeven10yCoolingSignal': 1,
        },
        detailLines: const ['기대물가가 중간 안정 구간입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.volatility,
        title: '변동성',
        subtitle: 'VIX 위험 회피',
        state: MacroSignalState.stable,
        valueLabel: '18.5',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'vix': 18.50,
          'vixChange5': -3.00,
          'vixPrevious30': 16.50,
          'vixPrevious90': 21.00,
          'vixChange30': 2.00,
          'vixChange90': -2.50,
          'vixMinimum365': 12.00,
          'vixMaximum365': 34.00,
          'vixAverage365': 19.25,
          'vixStdDev365': 5.50,
          'vixZScore365': -0.13636,
          'vixPercentile365': 0.42,
          'vixRange365': 22.00,
          'vixObservationCount365': 260,
          'vixFiniteObservationCount365': 250,
          'vixFiniteObservationRatio365': 0.9615384615,
          'vixRangePosition': 0.2954545455,
          'vixCalmDays': 0,
          'vixComplacencyDays': 0,
          'vixElevatedDays': 0,
          'vixShockDays': 0,
          'vixPeak30': 34.00,
          'vixDaysSincePeak30': 18,
          'vixPeakDrawdownPct': -45.5882352941,
          'vixReliefConfirmationScore': 76,
          'vixPeakReliefSignal': 1,
          'vixPhase': -1,
          'vixElevatedDistance': 7.50,
          'vixRiskDistance': 13.50,
          'vixVolatilityWatch': 0,
          'vixQualityScore': 95,
          'vixShockIntensityScore': 10.39,
          'vixComplacencyCompressionScore': 13.07,
          'vixRegimePressureScore': 27.50,
        },
        detailLines: const ['VIX는 아직 정상 변동성 구간입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.fedLiquidity,
        title: 'Fed 유동성',
        subtitle: '중앙은행 유동성 방향',
        state: MacroSignalState.supportive,
        valueLabel: '2.5%/90D',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'fedBalanceSheet': 8100,
          'fedBalanceSheetPrevious30': 8050,
          'fedBalanceSheetPrevious90': 7900,
          'fedBalanceSheetChange30': 50,
          'fedBalanceSheetChange90': 200,
          'fedBalanceSheetChange30Pct': 0.6211180124,
          'fedBalanceSheetChange90Pct': 2.5316455696,
          'fedBalanceSheetMinimum365': 7800,
          'fedBalanceSheetMaximum365': 8200,
          'fedBalanceSheetRange365': 400,
          'fedBalanceSheetTrough365': 7800,
          'fedBalanceSheetDaysSinceTrough365': 35,
          'fedBalanceSheetTroughRecovery': 300,
          'fedBalanceSheetTroughRecoveryPct': 3.8461538462,
          'fedBalanceSheetObservationCount365': 260,
          'fedBalanceSheetFiniteObservationCount365': 250,
          'fedBalanceSheetFiniteObservationRatio365': 0.9615384615,
          'fedBalanceSheetRangePosition': 0.75,
          'reverseRepo': 300,
          'netLiquidity': 7800,
          'reverseRepoAbsorptionRatio': 0.037037037,
          'netLiquidityCoverageRatio': 0.962962963,
          'fedLiquidityExpansionDays': 20,
          'fedLiquidityContractionDays': 0,
          'fedLiquidityStressDays': 0,
          'fedLiquidityPhase': 2,
          'fedLiquidityNeutralDistance': 3.0316455696,
          'fedLiquidityStressDistance': 6.5316455696,
          'fedLiquidityWatch': 0,
          'fedLiquidityQualityScore': 95,
          'fedLiquidityStressIntensityScore': 2.47,
          'fedLiquidityBufferScore': 80.18,
          'fedLiquidityReexpansionConfirmationScore': 80.26,
          'fedLiquidityReexpansionSignal': 1,
        },
        detailLines: const ['최근 90일 Fed 자산이 늘어 유동성 순풍입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.growthCycle,
        title: '경기 사이클',
        subtitle: 'CFNAI 경기활동지수',
        state: MacroSignalState.supportive,
        valueLabel: '0.25',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'cfnaiMa3': 0.25,
          'cfnaiMa3Previous30': -0.02,
          'cfnaiMa3Previous90': -0.38,
          'cfnaiMa3Change30': 0.27,
          'cfnaiMa3Change90': 0.63,
          'cfnaiMa3Minimum365': -0.38,
          'cfnaiMa3Maximum365': 0.25,
          'cfnaiMa3Range365': 0.63,
          'cfnaiMa3Trough365': -0.38,
          'cfnaiMa3ObservationsSinceTrough365': 3,
          'cfnaiMa3TroughRecovery': 0.63,
          'cfnaiMa3ObservationCount365': 12,
          'cfnaiMa3FiniteObservationCount365': 12,
          'cfnaiMa3FiniteObservationRatio365': 1.0,
          'cfnaiMa3RangePosition': 1.0,
          'cfnaiMa3ExpansionMonths': 2,
          'cfnaiMa3ContractionMonths': 0,
          'cfnaiMa3RecessionRiskMonths': 0,
          'cfnaiMa3Phase': 1,
          'cfnaiMa3ExpansionDistance': 0.25,
          'cfnaiMa3RecessionRiskDistance': 0.95,
          'cfnaiMa3GrowthWatch': 0,
          'cfnaiMa3QualityScore': 100,
          'cfnaiMa3DownturnPressureScore': 0,
          'cfnaiMa3ExpansionMomentumScore': 74.38,
          'cfnaiMa3ReaccelerationConfirmationScore': 75.7,
          'cfnaiMa3ReaccelerationSignal': 1,
        },
        detailLines: const ['CFNAI 3개월 평균이 0선을 회복해 경기 확장 구간입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.dollarPressure,
        title: '달러 압력',
        subtitle: 'Broad Dollar Index',
        state: MacroSignalState.caution,
        valueLabel: '3.0%/60D',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'broadDollarIndex': 121.50,
          'broadDollarPrevious30': 119.00,
          'broadDollarPrevious60': 118.00,
          'broadDollarPrevious90': 116.50,
          'broadDollarChange30Pct': 2.1008403361,
          'broadDollarChange60Pct': 2.9661016949,
          'broadDollarChange90Pct': 4.2918454936,
          'broadDollarMinimum365': 116.50,
          'broadDollarMaximum365': 121.50,
          'broadDollarRange365': 5.00,
          'broadDollarPeak365': 121.50,
          'broadDollarDaysSincePeak365': 0,
          'broadDollarPeakDrawdown': 0,
          'broadDollarPeakDrawdownPct': 0,
          'broadDollarObservationCount365': 260,
          'broadDollarFiniteObservationCount365': 250,
          'broadDollarFiniteObservationRatio365': 0.9615384615,
          'broadDollarRangePosition': 1.0,
          'broadDollarStrengthDays': 12,
          'broadDollarRiskDays': 0,
          'broadDollarReliefDays': 0,
          'broadDollarPhase': -1,
          'broadDollarNeutralDistance': -1.4661016949,
          'broadDollarRiskDistance': 1.0338983051,
          'broadDollarWatch': 1,
          'broadDollarQualityScore': 95,
          'broadDollarStressPressureScore': 44.28,
          'broadDollarReliefImpulseScore': 0,
          'broadDollarReliefConfirmationScore': 0,
          'broadDollarReliefSignal': 0,
        },
        detailLines: const ['달러가 60일 기준 강해져 위험자산에는 부담입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.marketBreadth,
        title: '시장 내부건강',
        subtitle: 'SPY/QQQ/IWM/HYG 50일선',
        state: MacroSignalState.supportive,
        valueLabel: '3/4',
        updatedAt: null,
        metrics: const {
          'marketBreadthPositive': 3,
          'marketBreadthAvailable': 4,
          'marketBreadthRatio': 0.75,
          'marketBreadthSpyClose': 510,
          'marketBreadthSpyMa50': 495,
          'marketBreadthSpyMa200': 480,
          'marketBreadthSpyAbove': 1,
          'marketBreadthSpyAbove200': 1,
          'marketBreadthSpyChange20Pct': 4.0,
          'marketBreadthSpyRangePosition': 0.85,
          'marketBreadthSpyParticipationScore': 97,
          'marketBreadthQqqClose': 430,
          'marketBreadthQqqMa50': 420,
          'marketBreadthQqqMa200': 405,
          'marketBreadthQqqAbove': 1,
          'marketBreadthQqqAbove200': 1,
          'marketBreadthQqqChange20Pct': 3.5,
          'marketBreadthQqqRangePosition': 0.80,
          'marketBreadthQqqParticipationScore': 93.5,
          'marketBreadthIwmClose': 190,
          'marketBreadthIwmMa50': 198,
          'marketBreadthIwmMa200': 205,
          'marketBreadthIwmAbove': 0,
          'marketBreadthIwmAbove200': 0,
          'marketBreadthIwmChange20Pct': -2.2,
          'marketBreadthIwmRangePosition': 0.25,
          'marketBreadthIwmParticipationScore': 5,
          'marketBreadthHygClose': 78,
          'marketBreadthHygMa50': 77,
          'marketBreadthHygMa200': 76,
          'marketBreadthHygAbove': 1,
          'marketBreadthHygAbove200': 1,
          'marketBreadthHygChange20Pct': 0.7,
          'marketBreadthHygRangePosition': 0.65,
          'marketBreadthHygParticipationScore': 76.5,
          'marketBreadthLongTrendPositive': 3,
          'marketBreadthLongTrendAvailable': 4,
          'marketBreadthLongTrendRatio': 0.75,
          'marketBreadthMomentumPositive': 3,
          'marketBreadthMomentumAvailable': 4,
          'marketBreadthMomentumRatio': 0.75,
          'marketBreadthRiskAppetitePositive': 2,
          'marketBreadthRiskAppetiteAvailable': 3,
          'marketBreadthRiskAppetiteRatio': 0.6666666667,
          'marketBreadthCreditAbove': 1,
          'marketBreadthSmallCapsAbove': 0,
          'marketBreadthPhase': 2,
          'marketBreadthWatch': 1,
          'marketBreadthQualityScore': 100,
          'marketBreadthFragilityScore': 33.6666666667,
          'marketBreadthParticipationThrustScore': 68.8333333333,
          'marketBreadthLeadershipScore': 95.25,
          'marketBreadthExpansionSupportScore': 40.75,
          'marketBreadthLeadershipGapScore': 54.5,
          'marketBreadthSmallCapMomentumGap': 6.2,
          'marketBreadthCreditMomentumGap': 3.3,
          'marketBreadthSmallCapRangeGap': 0.60,
          'marketBreadthCreditRangeGap': 0.20,
          'marketBreadthLeadershipDivergenceScore': 55.77,
          'marketBreadthLeadershipDivergenceWatch': 1,
        },
        detailLines: const ['주요 ETF 3개가 50일선 위에 있어 시장 폭이 우호적입니다.'],
      ),
      MacroIndicatorStatus.unavailable(
        id: MacroIndicatorId.economicCalendarRisk,
        title: '경제 캘린더 위험',
        subtitle: 'FOMC/CPI/NFP 이벤트',
        reason: '레포지토리에 경제 캘린더 공급자나 API 키 설정이 없습니다.',
      ),
      MacroIndicatorStatus.unavailable(
        id: MacroIndicatorId.putCallRatio,
        title: 'Put/Call Ratio',
        subtitle: '옵션 심리',
        reason: '레포지토리에 Cboe 또는 옵션 거래소 데이터 소스가 없습니다.',
      ),
      MacroIndicatorStatus.unavailable(
        id: MacroIndicatorId.consumerExpectationStress,
        title: '소비자 기대 스트레스',
        subtitle: 'NY Fed 기대조사',
        reason: '월간 설문 데이터 공급자가 설정되지 않았습니다.',
      ),
      MacroIndicatorStatus.unavailable(
        id: MacroIndicatorId.sectorRelativeStrength,
        title: '섹터 상대강도',
        subtitle: 'XL* 섹터 ETF 상대성과',
        reason: '레포지토리에 섹터 ETF 바스켓 데이터 소스가 없습니다.',
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.laborMomentum,
        title: '고용 모멘텀',
        subtitle: '주간 신규 실업수당청구',
        state: MacroSignalState.stable,
        valueLabel: '23.5만 건',
        updatedAt: DateTime.utc(2026, 6, 5),
        metrics: const {
          'initialClaimsMa4': 235000,
          'laborMomentumQualityScore': 95,
          'laborMomentumStressIntensityScore': 16,
        },
        detailLines: const ['주간 신규 실업수당청구의 4주 평균이 안정권입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.sahmRule,
        title: '삼의 법칙',
        subtitle: '실업률 침체 신호',
        state: MacroSignalState.supportive,
        valueLabel: '0.15%p',
        updatedAt: DateTime.utc(2026, 6, 1),
        metrics: const {
          'sahmRule': 0.15,
          'sahmRuleQualityScore': 82,
          'sahmRuleStressIntensityScore': 15,
        },
        detailLines: const ['삼의 법칙 실시간값이 침체 발동선 아래입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.moneySupply,
        title: '통화량',
        subtitle: 'M2 전년비 증가율',
        state: MacroSignalState.stable,
        valueLabel: '4.0%',
        updatedAt: DateTime.utc(2026, 6, 1),
        metrics: const {
          'moneySupplyYoyPct': 4.0,
          'moneySupplyQualityScore': 80,
          'moneySupplyContractionPressureScore': 11,
        },
        detailLines: const ['M2 통화량이 전년비 완만하게 늘고 있습니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.semiconductorCycle,
        title: '반도체 사이클',
        subtitle: '반도체 산업생산 전년비',
        state: MacroSignalState.supportive,
        valueLabel: '8.0%',
        updatedAt: DateTime.utc(2026, 6, 1),
        metrics: const {
          'semiconductorCycleYoyPct': 8.0,
          'semiconductorCycleMomentum3mPct': 1.5,
          'semiconductorCycleQualityScore': 80,
          'semiconductorCycleDownturnPressureScore': 0,
        },
        detailLines: const ['반도체 산업생산이 전년비 확장 중입니다.'],
      ),
      MacroIndicatorStatus(
        id: MacroIndicatorId.capexCycle,
        title: '설비투자 사이클',
        subtitle: '핵심 자본재 신규주문',
        state: MacroSignalState.stable,
        valueLabel: '3.0%',
        updatedAt: DateTime.utc(2026, 6, 1),
        metrics: const {
          'capexCycleYoyPct': 3.0,
          'capexCycleConsecutiveDeclines': 0,
          'capexCycleQualityScore': 80,
          'capexCycleDownturnPressureScore': 14,
        },
        detailLines: const ['핵심 자본재 신규주문이 전년비 증가 중입니다.'],
      ),
    ],
  );
}

/// 레짐 셰이딩 차트 전용 합성 시계열 — 판정 사다리와 무관하게 셰이딩 렌더링
/// 자체만 검증하려고 growthCycle 단일 상태만 담는다.
MacroDashboardSnapshot _snapshotWithGrowthCycleSeries() {
  const values = [0.3, 0.25, 0.1, -0.1, -0.3, -0.45, -0.2, 0.05, 0.2, 0.3];
  final points = [
    for (var i = 0; i < values.length; i++)
      MacroDataPoint(date: DateTime.utc(2025, 1 + i, 1), value: values[i]),
  ];
  return MacroDashboardSnapshot(
    fetchedAt: DateTime.utc(2026, 6, 8, 9),
    sourceLabel: 'FRED API + KIS ETF',
    growthCyclePoints: points,
    statuses: [
      MacroIndicatorStatus(
        id: MacroIndicatorId.growthCycle,
        title: '경기 사이클',
        subtitle: 'CFNAI 경기활동지수',
        state: MacroSignalState.caution,
        valueLabel: values.last.toStringAsFixed(2),
        updatedAt: points.last.date,
        metrics: const {'cfnaiMa3': 0.3, 'expansionThreshold': 0.0},
        detailLines: const ['CFNAI 3개월 평균이 0선 근처에서 등락하고 있습니다.'],
      ),
    ],
  );
}

Finder _signalScroll() => find
    .descendant(
      of: find.byKey(const ValueKey('signal-explorer-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;
