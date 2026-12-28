// 백테스트 랩(모듈 D)의 실행 접합점. BacktestScenario를 받아 심볼별 가격을
// 확보하고(동파 파이프라인 재사용 또는 모듈 C 가격 서비스/캐시), 전략에 맞는
// 시뮬레이터(dongpa_simulator.simulate / breakout_simulator.simulateBreakout)를
// Isolate에서 호출해 BacktestRunResult로 묶는다. 시뮬레이터/엔진은 호출만
// 하고 절대 수정하지 않는다. 자동 config 적용은 없다 — 결과는 세션 상태로만
// 유지되고 참고용이다(report-only).
import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/time.dart';
import '../core/trading_date.dart';
import '../data/backtest/backtest_price_cache.dart';
import '../data/backtest/backtest_data_preflight.dart';
import '../data/backtest/backtest_input_digest.dart';
import '../data/backtest/backtest_price_service.dart';
import '../data/backtest/backtest_run_history_store.dart';
import '../data/breakout/breakout_simulator.dart';
import '../data/dongpa/dongpa_mode.dart';
import '../data/dongpa/dongpa_simulator.dart';
import '../data/dongpa_v2/dongpa_v2_engine.dart';
import '../data/dongpa_v2/dongpa_v2_mode.dart';
import '../domain/backtest/backtest_scenario.dart';
import '../domain/backtest/backtest_data_contract.dart';
import '../domain/backtest/backtest_engine_version.dart';
import '../domain/backtest/backtest_series.dart';
import '../domain/backtest/backtest_stats.dart';
import '../domain/backtest/backtest_trade_book.dart';
import '../domain/backtest/benchmark.dart';
import '../domain/backtest/backtest_validation.dart';
import '../domain/backtest/monte_carlo.dart';
import '../domain/backtest/risk_xray.dart';
import '../domain/breakout/breakout_config.dart';
import '../domain/breakout/breakout_types.dart';
import '../domain/dongpa/dongpa_config.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/dongpa_v2/dongpa_v2_config.dart';
import '../domain/dongpa_v2/dongpa_v2_types.dart';

DateTime? _parseDate(String value) {
  if (value.length != 10) return null;
  final parts = value.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  final parsed = DateTime(y, m, d);
  if (parsed.year != y || parsed.month != m || parsed.day != d) return null;
  return parsed;
}

List<(DateTime, double)> _toDatedPrices(List<(String, double)> raw) {
  final out = <(DateTime, double)>[];
  for (var index = 0; index < raw.length; index++) {
    final row = raw[index];
    final date = _parseDate(row.$1);
    if (date == null) {
      throw FormatException(
        '가격 데이터의 날짜 형식이 잘못되었습니다 '
        '(index=$index, value=${row.$1}).',
      );
    }
    out.add((date, row.$2));
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return out;
}

String _dateLabel(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

List<(DateTime, DateTime, double)> _resolveDongpaV2WeeklyRsi(
  DongpaPriceData priceData,
  DateTime asOfDate,
) {
  final qqq = <DongpaV2PriceBar>[];
  for (var index = 0; index < priceData.rsiPrices.length; index++) {
    final (rawDate, close) = priceData.rsiPrices[index];
    final date = _parseDate(rawDate);
    if (date == null) {
      throw FormatException(
        'QQQ 종가 날짜 형식이 잘못되었습니다 '
        '(index=$index, value=$rawDate).',
      );
    }
    if (!date.isAfter(asOfDate)) {
      qqq.add(DongpaV2PriceBar(date: date, close: close));
    }
  }
  final weeks = dongpaV2WeeklyCloses(qqq);
  final values = dongpaV2SmaRsi14(weeks.map((week) => week.$3).toList());
  final computed = <(DateTime, DateTime, double)>[
    for (var index = 0; index < weeks.length; index++)
      if (!values[index].isNaN)
        (weeks[index].$1, weeks[index].$2, values[index]),
  ];
  if (priceData.weeklyRsiValues.isNotEmpty) {
    final result = <(DateTime, DateTime, double)>[];
    for (var index = 0; index < priceData.weeklyRsiValues.length; index++) {
      final (rawStart, rawEnd, rsi) = priceData.weeklyRsiValues[index];
      final start = _parseDate(rawStart);
      final end = _parseDate(rawEnd);
      if (start == null || end == null) {
        throw FormatException(
          'QQQ 주간 RSI 날짜 형식이 잘못되었습니다 '
          '(index=$index, start=$rawStart, end=$rawEnd).',
        );
      }
      if (!end.isAfter(asOfDate)) result.add((start, end, rsi));
    }
    // 저장된 주간 RSI가 현재 완성 주기 기준이면, 과거 수·목요일
    // 컷오프의 부분 주간 신호가 없다. 이 경우만 컷오프까지의
    // raw QQQ로 해당 주를 복원해 미래 금요일 종가 참조를 막는다.
    if (computed.isNotEmpty) {
      final current = computed.last;
      final sameAsOfWeek = _weekMonday(current.$2) == _weekMonday(asOfDate);
      if (sameAsOfWeek) {
        final sameWeekIndex = result.lastIndexWhere(
          (entry) => _weekMonday(entry.$2) == _weekMonday(current.$2),
        );
        if (sameWeekIndex < 0) {
          result.add(current);
        } else if (result[sameWeekIndex].$2 != current.$2) {
          result[sameWeekIndex] = current;
        }
      }
    }
    result.sort((a, b) => a.$2.compareTo(b.$2));
    return result;
  }
  return computed;
}

DateTime _weekMonday(DateTime value) => mondayOfWeek(value);

DongpaV2Settings _backtestDongpaV2Settings(
  DongpaV2Settings base, {
  required DateTime startDate,
  required double extraCostPerSideBps,
}) {
  final extraRate = extraCostPerSideBps / 10000;
  return DongpaV2Settings(
    startDate: startDate,
    initialCapital: base.initialCapital,
    periods: [
      for (final period in base.periods)
        DongpaV2ConfigPeriod(
          effectiveDate: period.effectiveDate,
          maxHorses: period.maxHorses,
          profitCompoundRate: period.profitCompoundRate,
          lossCompoundRate: period.lossCompoundRate,
          monthlyWithdrawalRate: period.monthlyWithdrawalRate,
          monthlyWithdrawalDay: period.monthlyWithdrawalDay,
          commissionRate: period.commissionRate + extraRate,
          secFeeRate: period.secFeeRate,
          renewalPeriod: period.renewalPeriod,
          aggressiveBuyRate: period.aggressiveBuyRate,
          aggressiveSellRate: period.aggressiveSellRate,
          aggressiveHoldDays: period.aggressiveHoldDays,
          safeBuyRate: period.safeBuyRate,
          safeSellRate: period.safeSellRate,
          safeHoldDays: period.safeHoldDays,
        ),
    ],
    adjustments: base.adjustments
        .where((adjustment) => !adjustment.date.isBefore(startDate))
        .toList(growable: false),
    sellTargetPolicy: base.sellTargetPolicy,
    executionPolicy: base.executionPolicy,
    schemaVersion: base.schemaVersion,
  );
}

bool _isFreshToday(DateTime fetchedAtUtc) {
  final now = DateTime.now().toUtc();
  return fetchedAtUtc.year == now.year &&
      fetchedAtUtc.month == now.month &&
      fetchedAtUtc.day == now.day;
}

/// [computeBuyHold]의 요약 통계와 별개로, UI가 실제 곡선을 그릴 수 있도록
/// [prices](시나리오 구간, 날짜 오름차순)를 [initialCapital] 스케일로 환산한
/// 자산곡선을 만든다. equity_t = initialCapital × close_t / close_0. 가격이
/// 2개 미만이거나 첫 종가가 0 이하이면 빈 리스트(계산 무의미).
List<EquityPoint> _buildBenchmarkEquity(
  List<(DateTime, double)> prices,
  double initialCapital, {
  DateTime? baselineDate,
}) {
  if (prices.length < 2) return const [];
  final startPrice = prices.first.$2;
  if (startPrice <= 0) return const [];
  return [
    if (baselineDate != null)
      EquityPoint(date: baselineDate, equity: initialCapital),
    for (final (date, close) in prices)
      EquityPoint(date: date, equity: initialCapital * close / startPrice),
  ];
}

class _ResolvedSymbolPrices {
  const _ResolvedSymbolPrices({
    required this.prices,
    required this.source,
    required this.sourceVersion,
    required this.fetchedAtUtc,
  });

  final List<(String, double)> prices;
  final String source;
  final String? sourceVersion;
  final DateTime? fetchedAtUtc;
}

// ---- Isolate 오프로드(동파) — sweep_driver.dart의 패턴을 자체 복제. 해당
// 파일은 수정 대상이 아니라 private 헬퍼를 재사용할 수 없다.
class _DongpaScenarioArgs {
  const _DongpaScenarioArgs({
    required this.config,
    required this.prices,
    required this.weekModes,
    required this.holidays,
    required this.today,
  });

  final DongpaConfig config;
  final List<(DateTime, double)> prices;
  final List<WeekMode> weekModes;
  final Set<DateTime> holidays;
  final DateTime today;
}

List<SimRow> _simulateDongpaIsolate(_DongpaScenarioArgs args) =>
    simulateFundedHistory(
      args.config,
      args.prices,
      args.weekModes,
      args.holidays,
      args.today,
    );

Future<List<SimRow>> _simulateDongpaInIsolate(
  DongpaConfig config,
  List<(DateTime, double)> prices,
  List<WeekMode> weekModes,
  Set<DateTime> holidays,
  DateTime today,
) => Isolate.run(
  () => _simulateDongpaIsolate(
    _DongpaScenarioArgs(
      config: config,
      prices: prices,
      weekModes: weekModes,
      holidays: holidays,
      today: today,
    ),
  ),
);

class _DongpaV2ScenarioArgs {
  const _DongpaV2ScenarioArgs({
    required this.settings,
    required this.prices,
    required this.weeklyRsi,
    required this.asOfDate,
  });

  final DongpaV2Settings settings;
  final List<DongpaV2PriceBar> prices;
  final List<(DateTime, DateTime, double)> weeklyRsi;
  final DateTime asOfDate;
}

DongpaV2State _simulateDongpaV2Isolate(_DongpaV2ScenarioArgs args) =>
    const DongpaV2Engine().build(
      settings: args.settings,
      prices: args.prices,
      rsiPrices: const [],
      suppliedWeeklyRsi: args.weeklyRsi,
      asOfDate: args.asOfDate,
    );

Future<DongpaV2State> _simulateDongpaV2InIsolate(
  DongpaV2Settings settings,
  List<(DateTime, double)> prices,
  List<(DateTime, DateTime, double)> weeklyRsi,
  DateTime asOfDate,
) => Isolate.run(
  () => _simulateDongpaV2Isolate(
    _DongpaV2ScenarioArgs(
      settings: settings,
      prices: [
        for (final (date, close) in prices)
          DongpaV2PriceBar(date: date, close: close),
      ],
      weeklyRsi: weeklyRsi,
      asOfDate: asOfDate,
    ),
  ),
);

// ---- Isolate 오프로드(돌파).
class _BreakoutScenarioArgs {
  const _BreakoutScenarioArgs({
    required this.config,
    required this.prices,
    required this.today,
  });

  final BreakoutConfig config;
  final List<(DateTime, double)> prices;
  final DateTime today;
}

List<BreakoutSimRow> _simulateBreakoutIsolate(_BreakoutScenarioArgs args) =>
    simulateBreakout(args.config, args.prices, args.today);

Future<List<BreakoutSimRow>> _simulateBreakoutInIsolate(
  BreakoutConfig config,
  List<(DateTime, double)> prices,
  DateTime today,
) => Isolate.run(
  () => _simulateBreakoutIsolate(
    _BreakoutScenarioArgs(config: config, prices: prices, today: today),
  ),
);

const costStressBps = 10.0;
const costStressSteps = [5.0, costStressBps, 25.0, 50.0];
const maxAdditionalCostBps = 1000.0;

bool validBacktestSymbol(String value) =>
    RegExp(r'^[A-Z0-9]+([.-][A-Z0-9]+)*$').hasMatch(value);

/// 시나리오 실행기. UI(모듈 E)는 이 provider가 노출한 러너를 호출한다 —
/// 위젯 테스트는 [priceService]/[priceCache]에 fake를 주입해 네트워크 없이
/// 검증할 수 있다(sweep_provider.dart의 SweepRunner 패턴).
class BacktestLabRunner {
  const BacktestLabRunner({
    required this.priceService,
    required this.priceCache,
  });

  final BacktestPriceService priceService;
  final BacktestPriceCache priceCache;

  /// 데이터를 확보하고 범위를 검증한 불변 입력을 만든다. 이 단계만 fetch/cache
  /// 접근을 수행하며 [execute]는 네트워크를 다시 사용하지 않는다.
  Future<PreparedBacktestRun> prepare({
    required BacktestScenario scenario,
    required DongpaConfig dongpaBaseConfig,
    required BreakoutConfig breakoutBaseConfig,
    required DongpaPriceData dongpaPriceData,
    DongpaV2Settings? dongpaV2BaseSettings,
    DateTime Function()? clock,
  }) async {
    final isDongpa = scenario.strategy == BacktestStrategy.dongpa;
    final isDongpaV2 = scenario.strategy == BacktestStrategy.dongpaV2;
    final symbol = scenario.symbol.trim().toUpperCase();
    if (!validBacktestSymbol(symbol)) {
      throw const FormatException('미국 종목 기호를 확인하세요. 예) SOXL 또는 BRK-B');
    }
    if (isDongpaV2 && symbol != 'SOXL') {
      throw ArgumentError.value(
        scenario.symbol,
        'symbol',
        '동파 V2 백테스트는 SOXL 매매만 지원합니다',
      );
    }
    final extra = scenario.extraCostPerSideBps;
    if (!extra.isFinite || extra < 0 || extra > maxAdditionalCostBps) {
      throw ArgumentError.value(
        extra,
        'extraCostPerSideBps',
        '편도 추가 비용은 0~1,000bp 범위로 입력하세요.',
      );
    }
    final requestedAt = (clock ?? nowEt)();
    final resolved = await _resolveSymbolPrices(
      symbol,
      dongpaPriceData,
      latestSession: latestCompletedBacktestSession(
        requestedAt,
        through: scenario.endDate,
      ),
    );
    final now = clock == null ? nowEt() : requestedAt;
    final completed = latestCompletedBacktestSession(now);
    final fetched = resolved.fetchedAtUtc;
    final lastKnownClose = fetched == null || fetched.isAfter(now)
        ? completed
        : latestCompletedBacktestSession(toEt(fetched));
    final raw = _toDatedPrices(resolved.prices);
    // Never let a partial candle become final just because a cached file
    // happens to be opened after the bell. Keep future rows for rejection.
    final today = normalizeBacktestDate(now);
    final allPrices = raw
        .where(
          (bar) => bar.$1.isAfter(today) || !bar.$1.isAfter(lastKnownClose),
        )
        .toList(growable: false);
    if (allPrices.isEmpty) {
      throw Exception("'${scenario.symbol}' 가격 데이터가 없습니다. 심볼·기간을 확인하세요.");
    }
    // 휴장일·장중 요청의 계산 범위는 마감된 마지막 실제 봉까지다.
    // 그래야 UI가 표시한 effectiveEnd, 엔진 today, 데이터 해시가 항상 같다.
    final baseDongpa = scenario.dongpaOverride ?? dongpaBaseConfig;
    final baseDongpaV2 =
        scenario.dongpaV2Override ??
        dongpaV2BaseSettings ??
        DongpaV2Settings.standardDefault;
    final baseBreakout = scenario.breakoutOverride ?? breakoutBaseConfig;
    final end = scenario.endDate;
    final signalCutoff = allPrices
        .lastWhere(
          (row) => end == null || !row.$1.isAfter(end),
          orElse: () => allPrices.first,
        )
        .$1;
    final fullWeekModes = isDongpa
        ? computeWeekModes(
            resolved.prices,
            dongpaPriceData.rsiPrices,
            scenario.startDate,
            weeklyRsiValues: dongpaPriceData.weeklyRsiValues,
            through: signalCutoff,
          )
        : const <WeekMode>[];
    final requiredWarmup = isDongpa || isDongpaV2
        ? 1
        : (baseBreakout.entryChannelDays > baseBreakout.atrPeriod
                  ? baseBreakout.entryChannelDays
                  : baseBreakout.atrPeriod) +
              1;

    final inputIssues = <BacktestDataIssue>[
      if (raw.length != allPrices.length)
        const BacktestDataIssue(
          code: 'UNFINISHED_SESSION_EXCLUDED',
          severity: BacktestIssueSeverity.warning,
          message: '조회 시점에 마감되지 않은 일봉은 제외했습니다.',
        ),
      if (fetched != null && fetched.isAfter(now.toUtc()))
        const BacktestDataIssue(
          code: 'FUTURE_FETCH',
          severity: BacktestIssueSeverity.blocking,
          message: '시세 조회 시각이 미래입니다. 기기 시각을 확인하고 새로 조회하세요.',
        ),
    ];
    if ((isDongpa || isDongpaV2) && dongpaPriceData.weeklyRsiValues.isEmpty) {
      final signals = _toDatedPrices(
        dongpaPriceData.rsiPrices,
      ).where((row) => !row.$1.isAfter(signalCutoff)).toList();
      final invalid =
          signals.isEmpty ||
          signals.last.$1 != signalCutoff ||
          !preflightBacktestData(
            prices: signals,
            requestedStart: signals.first.$1,
            requestedEnd: signalCutoff,
            requiredWarmupBars: 0,
            now: now,
          ).canExecute;
      if (invalid) {
        inputIssues.add(
          const BacktestDataIssue(
            code: 'QQQ_SIGNAL_INCOMPLETE',
            severity: BacktestIssueSeverity.blocking,
            message: 'QQQ 신호용 종가가 누락되었거나 유효하지 않습니다. 시세를 다시 받으세요.',
          ),
        );
      } else if (isDongpa &&
          groupWeeklyCloses(
                signals
                    .where(
                      (s) => s.$1.isBefore(mondayOfWeek(scenario.startDate)),
                    )
                    .toList(),
                keepPartialWeek: true,
              ).length <
              16) {
        inputIssues.add(
          const BacktestDataIssue(
            code: 'QQQ_RSI_WARMUP',
            severity: BacktestIssueSeverity.warning,
            message:
                '시작 전 QQQ 이력이 16주 미만입니다. 초기 모드 계산에서 부족한 주간 RSI는 50으로 시작합니다.',
          ),
        );
      }
    }
    if (isDongpaV2 && scenario.startDate.isBefore(baseDongpaV2.startDate)) {
      inputIssues.add(
        BacktestDataIssue(
          code: 'V2_START_BEFORE_INCEPTION',
          severity: BacktestIssueSeverity.blocking,
          message:
              'V2 시작일은 설정 시작일 ${_dateLabel(baseDongpaV2.startDate)}보다 빠를 수 없습니다.',
        ),
      );
    }
    var engineInputPrices = allPrices;
    if (isDongpaV2) {
      // V2 전략 탄생 이전의 전체 이력은 모드 상태에 필요하지 않다.
      // 전략 시작 직전 1개 봉만 기준점으로 남겨, 사전점검·해시·
      // 실제 엔진 입력이 동일한 범위를 사용하게 한다.
      final baselineIndex = allPrices.lastIndexWhere(
        (point) => point.$1.isBefore(baseDongpaV2.startDate),
      );
      if (baselineIndex >= 0) {
        engineInputPrices = allPrices.sublist(baselineIndex);
      }
    }
    final coverage = preflightBacktestData(
      prices: engineInputPrices,
      requestedStart: scenario.startDate,
      requestedEnd: scenario.endDate,
      requiredWarmupBars: requiredWarmup,
      now: now,
      weekModes: fullWeekModes,
      requireWeekModes: isDongpa,
      fetchedAtUtc: resolved.fetchedAtUtc,
      additionalIssues: inputIssues,
    );
    final simulationEnd = coverage.effectiveEnd;
    final prices = engineInputPrices
        .where((p) => !p.$1.isAfter(coverage.effectiveEnd))
        .toList(growable: false);
    final weekModes = fullWeekModes
        .where(
          (m) =>
              !m.end.isBefore(coverage.effectiveStart) &&
              !m.start.isAfter(coverage.effectiveEnd),
        )
        .toList(growable: false);
    final v2WeeklyRsi = isDongpaV2
        ? _resolveDongpaV2WeeklyRsi(dongpaPriceData, simulationEnd)
        : const <(DateTime, DateTime, double)>[];
    final v2ConfiguredStart =
        isDongpaV2 && scenario.startDate.isBefore(baseDongpaV2.startDate)
        ? baseDongpaV2.startDate
        : scenario.startDate;
    final DongpaConfig? dongpaConfig = isDongpa
        ? baseDongpa.copyWith(
            startDate: scenario.startDate,
            commissionRate: baseDongpa.commissionRate + extra / 10000,
          )
        : null;
    final DongpaV2Settings? dongpaV2Settings = isDongpaV2
        ? _backtestDongpaV2Settings(
            baseDongpaV2,
            startDate: v2ConfiguredStart,
            extraCostPerSideBps: extra,
          )
        : null;
    final BreakoutConfig? breakoutConfig = !isDongpa && !isDongpaV2
        ? baseBreakout.copyWith(
            startDate: scenario.startDate,
            commissionRate: baseBreakout.commissionRate + extra / 10000,
          )
        : null;
    if (isDongpaV2 && v2WeeklyRsi.isEmpty) {
      throw StateError('V2 QQQ 주간 RSI 입력을 만들 수 없습니다.');
    }
    if (isDongpaV2 && coverage.canExecute) {
      try {
        computeDongpaV2WeekModes(
          strategyPrices: [
            for (final (date, close) in prices)
              DongpaV2PriceBar(date: date, close: close),
          ],
          rsiPrices: const [],
          startDate: scenario.startDate,
          suppliedWeeklyRsi: v2WeeklyRsi,
        );
      } catch (error) {
        throw StateError('V2 모드 입력 검증 실패: $error');
      }
    }
    final initialCapital = switch (scenario.strategy) {
      BacktestStrategy.dongpa => dongpaConfig!.initialCapital,
      BacktestStrategy.dongpaV2 => dongpaV2Settings!.initialCapital,
      BacktestStrategy.breakout => breakoutConfig!.initialCapital,
    };
    final startV2Period = isDongpaV2
        ? baseDongpaV2.effectiveAt(v2ConfiguredStart)
        : null;
    final secFeeRate = switch (scenario.strategy) {
      BacktestStrategy.dongpa => dongpaConfig!.secFeeRate,
      BacktestStrategy.dongpaV2 => startV2Period!.secFeeRate,
      BacktestStrategy.breakout => breakoutConfig!.secFeeRate,
    };
    final baseCommission = switch (scenario.strategy) {
      BacktestStrategy.dongpa => baseDongpa.commissionRate,
      BacktestStrategy.dongpaV2 => startV2Period!.commissionRate,
      BacktestStrategy.breakout => baseBreakout.commissionRate,
    };
    final effectiveCommission = baseCommission + extra / 10000;
    final provenance = BacktestDataProvenance(
      source: resolved.source,
      sourceVersion: resolved.sourceVersion,
      fetchedAtUtc: resolved.fetchedAtUtc,
      marketDataSha256: marketDataSha256(
        symbol: symbol,
        prices: prices,
        simulationEnd: simulationEnd,
        weekModes: weekModes,
        signalInputs: [
          for (final (start, end, rsi) in v2WeeklyRsi)
            '${_dateLabel(start)},${_dateLabel(end)},${rsi.toStringAsFixed(10)}',
        ],
      ),
      engineVersion: backtestEngineVersion,
    );
    final calibration = scenario.calibration;
    return PreparedBacktestRun(
      scenario: scenario,
      prices: List.unmodifiable(prices),
      weekModes: List.unmodifiable(weekModes),
      dongpaV2WeeklyRsi: List.unmodifiable(v2WeeklyRsi),
      observedClosedWeekdays: Set.unmodifiable(
        buildObservedClosedWeekdays(prices),
      ),
      simulationEnd: simulationEnd,
      initialCapital: initialCapital,
      coverage: coverage,
      provenance: provenance,
      costModel: BacktestCostModelSnapshot(
        model: isDongpaV2
            ? 'effectiveDatedCommissionSurchargePerSide'
            : 'commissionSurchargePerSide',
        baseCommissionRate: baseCommission,
        extraCostPerSideBps: extra,
        effectiveCommissionRate: effectiveCommission,
        secFeeRate: secFeeRate,
        valueSource: calibration != null
            ? 'fillsP75'
            : (extra == 0 ? 'zeroDefault' : 'manual'),
        calibrationSymbol: calibration == null ? null : symbol,
        calibrationQuantile: calibration == null ? null : 0.75,
        calibrationBuySamples: calibration?.buys,
        calibrationSellSamples: calibration?.sells,
        calibrationBuyP75Bps: calibration?.buyP75,
        calibrationSellP75Bps: calibration?.sellP75,
        calibratedAtUtc: calibration?.atUtc,
      ),
      dongpaConfig: dongpaConfig,
      dongpaV2Settings: dongpaV2Settings,
      v2CostBasis: isDongpaV2 ? baseDongpaV2 : null,
      breakoutConfig: breakoutConfig,
    );
  }

  /// Only the surcharge changes. Validate the original configuration before
  /// each trial, including every V2 period and the filtered cash movements.
  double _trialTotal(PreparedBacktestRun run, double additional) {
    final cost = run.costModel;
    final original = cost.extraCostPerSideBps;
    final total = original + additional;
    if (!original.isFinite ||
        original < 0 ||
        !additional.isFinite ||
        additional < 0 ||
        total > maxAdditionalCostBps ||
        run.scenario.extraCostPerSideBps != original) {
      throw StateError('비교할 편도 추가 비용과 합계 한도 1,000bp를 확인하세요.');
    }
    final rate = cost.baseCommissionRate;
    final fees = cost.secFeeRate;
    if (!run.canExecute ||
        run.simulationEnd != run.coverage.effectiveEnd ||
        !run.initialCapital.isFinite ||
        run.initialCapital <= 0 ||
        !rate.isFinite ||
        rate < 0 ||
        !fees.isFinite ||
        fees < 0 ||
        cost.effectiveCommissionRate != rate + original / 10000 ||
        rate + total / 10000 + fees >= 1) {
      throw StateError('비교에 필요한 실행 범위와 비용 기준을 확인할 수 없습니다.');
    }

    void check(double capital, double commission, double sec) {
      if (capital != run.initialCapital ||
          commission != cost.effectiveCommissionRate ||
          sec != fees) {
        throw StateError('준비한 자본과 수수료가 실행 자료와 다릅니다.');
      }
    }

    switch (run.scenario.strategy) {
      case BacktestStrategy.dongpa:
        final config = run.dongpaConfig;
        if (config == null || config.startDate != run.scenario.startDate) {
          throw StateError('동파 설정을 확인할 수 없습니다.');
        }
        check(config.initialCapital, config.commissionRate, config.secFeeRate);
      case BacktestStrategy.breakout:
        final config = run.breakoutConfig;
        if (config == null || config.startDate != run.scenario.startDate) {
          throw StateError('돌파 설정을 확인할 수 없습니다.');
        }
        check(config.initialCapital, config.commissionRate, config.secFeeRate);
      case BacktestStrategy.dongpaV2:
        final basis = run.v2CostBasis;
        final effective = run.dongpaV2Settings;
        if (basis == null || effective == null) {
          throw StateError('V2 기간별 기본 수수료가 없습니다.');
        }
        final start = run.scenario.startDate.isBefore(basis.startDate)
            ? basis.startDate
            : run.scenario.startDate;
        final first = basis.effectiveAt(start);
        check(
          basis.initialCapital,
          first.commissionRate + original / 10000,
          first.secFeeRate,
        );
        if (first.commissionRate != rate ||
            basis.periods.any(
              (p) => p.commissionRate + total / 10000 + p.secFeeRate >= 1,
            ) ||
            !const DeepCollectionEquality().equals(
              _backtestDongpaV2Settings(
                basis,
                startDate: start,
                extraCostPerSideBps: original,
              ).toJson(),
              effective.toJson(),
            )) {
          throw StateError('V2 기간별 비용과 준비한 설정을 대조할 수 없습니다.');
        }
    }
    return total;
  }

  /// Re-execute the same bars and warm-up. A different cost may change
  /// affordable quantities, trade count and every subsequent trade.
  Future<BacktestStats> stressCosts(
    PreparedBacktestRun prepared, {
    double additionalBps = costStressBps,
  }) async {
    final total = _trialTotal(prepared, additionalBps);
    final series = await _simulate(prepared, trialTotalBps: total);
    final performance = timeWeightedSeries(series);
    final stats = computeStatsFromSeries(
      performance,
      totalBars: prepared.coverage.resultBarCount,
    );
    final trades = BacktestTradeBook(
      series.trades,
      start: prepared.coverage.effectiveStart,
      end: prepared.simulationEnd,
    );
    if (performance.equity.length != prepared.coverage.resultBarCount + 1 ||
        performance.equity.last.date != prepared.simulationEnd ||
        performance.equity.any((p) => !p.equity.isFinite || p.equity < 0) ||
        !trades.matchesSummary(stats.tradeCount) ||
        !(stats.totalReturnRate * 100).isFinite ||
        !stats.maxDrawdownRate.isFinite ||
        stats.maxDrawdownRate < 0 ||
        stats.maxDrawdownRate > 1) {
      throw StateError('비교할 일별 성과와 거래를 확인할 수 없습니다.');
    }
    return stats;
  }

  Future<BacktestSeries> _simulate(
    PreparedBacktestRun prepared, {
    double? trialTotalBps,
  }) async {
    if (!prepared.canExecute) {
      final reasons = prepared.coverage.issues
          .where((issue) => issue.isBlocking)
          .map((issue) => issue.code)
          .join(', ');
      throw StateError(
        '데이터 범위 점검의 차단 오류를 해결한 뒤 실행하세요'
        '${reasons.isEmpty ? '' : ' ($reasons)'}.',
      );
    }
    final trialRate = trialTotalBps == null
        ? null
        : prepared.costModel.baseCommissionRate + trialTotalBps / 10000;
    final BacktestSeries rawSeries;
    switch (prepared.scenario.strategy) {
      case BacktestStrategy.dongpa:
        final rows = await _simulateDongpaInIsolate(
          trialRate == null
              ? prepared.dongpaConfig!
              : prepared.dongpaConfig!.copyWith(commissionRate: trialRate),
          prepared.prices,
          prepared.weekModes,
          prepared.observedClosedWeekdays,
          prepared.simulationEnd,
        );
        rawSeries = seriesFromSimRows(rows);
      case BacktestStrategy.dongpaV2:
        final state = await _simulateDongpaV2InIsolate(
          trialTotalBps == null
              ? prepared.dongpaV2Settings!
              : _backtestDongpaV2Settings(
                  prepared.v2CostBasis!,
                  startDate: prepared.dongpaV2Settings!.startDate,
                  extraCostPerSideBps: trialTotalBps,
                ),
          prepared.prices,
          prepared.dongpaV2WeeklyRsi,
          prepared.simulationEnd,
        );
        rawSeries = seriesFromDongpaV2State(state);
      case BacktestStrategy.breakout:
        final rows = await _simulateBreakoutInIsolate(
          trialRate == null
              ? prepared.breakoutConfig!
              : prepared.breakoutConfig!.copyWith(commissionRate: trialRate),
          prepared.prices,
          prepared.simulationEnd,
        );
        rawSeries = seriesFromBreakoutRows(rows);
    }
    return prependInitialEquityPoint(
      rawSeries,
      date: prepared.coverage.baselineDate,
      initialCapital: prepared.initialCapital,
    );
  }

  /// 준비된 입력을 실행한다. 호출 사이에 가격 fetch/cache를 다시 하지 않는다.
  Future<BacktestRunResult> execute(PreparedBacktestRun prepared) async {
    final stopwatch = Stopwatch()..start();
    final scenario = prepared.scenario;
    final series = await _simulate(prepared);
    final performance = timeWeightedSeries(series);
    final stats = computeStatsFromSeries(
      performance,
      totalBars: prepared.coverage.resultBarCount,
    );
    final totalWealthSeries = wealthAdjustedSeries(series);
    final totalWealthStats = series.cashFlows.isEmpty
        ? null
        : computeStatsFromSeries(
            totalWealthSeries,
            totalBars: prepared.coverage.resultBarCount,
          );
    final cumulativeContributions = series.cashFlows.fold<double>(
      0,
      (sum, flow) => sum + flow.contribution,
    );
    final cumulativeWithdrawals = series.cashFlows.fold<double>(
      0,
      (sum, flow) => sum + flow.withdrawal,
    );
    final benchmarkPrices = prepared.prices
        .where(
          (p) =>
              !p.$1.isBefore(prepared.coverage.effectiveStart) &&
              !p.$1.isAfter(prepared.coverage.effectiveEnd),
        )
        .toList(growable: false);
    final benchmark = computeBuyHold(
      benchmarkPrices,
      baselineDate: prepared.coverage.baselineDate,
    );
    final benchmarkEquity = _buildBenchmarkEquity(
      benchmarkPrices,
      prepared.initialCapital,
      baselineDate: prepared.coverage.baselineDate,
    );
    final tradePnls = series.trades
        .where((t) => t.pnl != null)
        .map((t) => t.pnl!)
        .toList(growable: false);
    final monteCarlo = tradePnls.length >= 2
        ? await runMonteCarloInIsolate(
            tradePnls: tradePnls,
            initialCapital: prepared.initialCapital,
          )
        : null;
    // 통계 검증 3종 + 리스크 X-ray(전부 report-only). 일별 수익률은 equity
    // 곡선에서 파생 — 표본 부족 시 각 함수가 null을 반환한다.
    final dailyReturns = performance.dailyReturns;
    final permutation = await runPermutationTestInIsolate(
      dailyReturns: dailyReturns,
    );
    final bootstrapSharpe = await runBootstrapSharpeCiInIsolate(
      dailyReturns: dailyReturns,
    );
    final walkForward = runWalkForward(dailyReturns: dailyReturns);
    final riskXray = computeRiskXray(
      dailyReturns: dailyReturns,
      tradePnls: tradePnls,
      initialCapital: prepared.initialCapital,
    );
    stopwatch.stop();
    return BacktestRunResult(
      scenario: scenario,
      series: series,
      performanceSeries: performance,
      stats: stats,
      benchmark: benchmark,
      benchmarkEquity: benchmarkEquity,
      monteCarlo: monteCarlo,
      elapsed: stopwatch.elapsed,
      coverage: prepared.coverage,
      provenance: prepared.provenance,
      costModel: prepared.costModel,
      totalWealthStats: totalWealthStats,
      cumulativeContributions: cumulativeContributions,
      cumulativeWithdrawals: cumulativeWithdrawals,
      simulationEnd: prepared.simulationEnd,
      permutation: permutation,
      bootstrapSharpe: bootstrapSharpe,
      walkForward: walkForward,
      riskXray: riskXray,
    );
  }

  /// [scenario]를 실행해 [BacktestRunResult]를 만든다.
  ///
  /// - 심볼이 'SOXL'이면 [dongpaPriceData]의 가격을 그대로 쓴다(중복 조회
  ///   없음). 그 외 심볼은 캐시가 당일(UTC) fetchedAt이면 재사용하고, 아니면
  ///   [priceService]로 조회 후 캐시에 저장한다.
  /// - 주간 모드(SF/AG)는 항상 [dongpaPriceData]의 QQQ 기반 파이프라인
  ///   (rsiPrices/weeklyRsiValues)을 사용한다 — 모드 판정은 심볼과 무관하게
  ///   유효하다(§모듈 D-2 지시).
  Future<BacktestRunResult> run({
    required BacktestScenario scenario,
    required DongpaConfig dongpaBaseConfig,
    required BreakoutConfig breakoutBaseConfig,
    required DongpaPriceData dongpaPriceData,
    DongpaV2Settings? dongpaV2BaseSettings,
  }) async {
    final prepared = await prepare(
      scenario: scenario,
      dongpaBaseConfig: dongpaBaseConfig,
      breakoutBaseConfig: breakoutBaseConfig,
      dongpaPriceData: dongpaPriceData,
      dongpaV2BaseSettings: dongpaV2BaseSettings,
    );
    return execute(prepared);
  }

  Future<_ResolvedSymbolPrices> _resolveSymbolPrices(
    String symbol,
    DongpaPriceData dongpaPriceData, {
    required DateTime latestSession,
  }) async {
    if (symbol == 'SOXL') {
      return _ResolvedSymbolPrices(
        prices: dongpaPriceData.prices,
        source: 'dongpaCache',
        sourceVersion: dongpaPriceData.sourceVersion,
        fetchedAtUtc: DateTime.tryParse(
          dongpaPriceData.fetchedAt ?? '',
        )?.toUtc(),
      );
    }

    final cached = await priceCache.load(symbol);
    if (cached != null &&
        _isFreshToday(cached.fetchedAt) &&
        !cached.fetchedAt.isAfter(DateTime.now()) &&
        cached.prices.isNotEmpty &&
        cached.prices.last.$1.compareTo(_dateLabel(latestSession)) >= 0 &&
        !latestCompletedBacktestSession(
          toEt(cached.fetchedAt),
        ).isBefore(latestSession)) {
      return _ResolvedSymbolPrices(
        prices: cached.prices,
        source: 'yahooBacktestCache',
        sourceVersion: 'backtest-yahoo-us-v2',
        fetchedAtUtc: cached.fetchedAt.toUtc(),
      );
    }

    final start = DateTime.utc(2010, 1, 1);
    final end = DateTime.now().toUtc().add(const Duration(days: 2));
    final fetchedAt = DateTime.now().toUtc();
    final fetched = await priceService.fetchDailyCloses(
      symbol: symbol,
      start: start,
      end: end,
      requireVerifiedUsSeries: true,
    );
    await priceCache.save(symbol, fetched, fetchedAtUtc: fetchedAt);
    return _ResolvedSymbolPrices(
      prices: fetched,
      source: 'yahooFresh',
      sourceVersion: 'backtest-yahoo-us-v2',
      fetchedAtUtc: fetchedAt,
    );
  }
}

final backtestPriceServiceProvider = Provider<BacktestPriceService>((ref) {
  final service = BacktestPriceService();
  ref.onDispose(service.close);
  return service;
});

final backtestPriceCacheProvider = Provider<BacktestPriceCache>(
  (_) => BacktestPriceCache(),
);

final backtestLabRunnerProvider = Provider<BacktestLabRunner>(
  (ref) => BacktestLabRunner(
    priceService: ref.watch(backtestPriceServiceProvider),
    priceCache: ref.watch(backtestPriceCacheProvider),
  ),
);

/// 세션 내 백테스트 랩 결과 보관(영속 불필요). 카드가 실행 후 여기에
/// 써넣고, UI는 이 값을 읽어 렌더한다(sweep_provider.dart의
/// sweepResultProvider 패턴).
final backtestLabResultProvider = StateProvider<BacktestRunResult?>(
  (_) => null,
);

/// Independent of the panel's lifetime. Closing an otherwise uncontested run
/// must still deliver its result, while a new edit or run owns the same slot.
class BacktestActivity {
  Object _latest = Object();

  /// Observe the current run without replacing it when starting a diagnostic.
  bool Function() observe() {
    final ticket = _latest;
    return () => identical(ticket, _latest);
  }

  bool Function() begin() {
    final ticket = Object();
    _latest = ticket;
    return () => identical(_latest, ticket);
  }

  void supersede() => _latest = Object();
}

final backtestActivityProvider = Provider<BacktestActivity>((ref) {
  final activity = BacktestActivity();
  // A separate panel or provider client can also publish a result.
  ref.listen(backtestLabResultProvider, (_, _) => activity.supersede());
  ref.onDispose(activity.supersede);
  return activity;
});

/// 백테스트 랩 실행 기록(저장·비교) 저장소. 실행 성공 시 카드가 이 저장소에
/// 자동으로 기록을 남긴다(mock_submit_history_store와 동일 패턴 —
/// kisMockSubmitHistoryStoreProvider 참조).
final backtestRunHistoryStoreProvider = Provider<BacktestRunHistoryStore>(
  (_) => const BacktestRunHistoryStore(),
);
