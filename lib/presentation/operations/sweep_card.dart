// 구성 스윕 카드(모듈 D UI). 전략 탭 고급 섹션에서 그리드 서치 + 워크포워드
// 검증을 실행하고 결과를 표로 보여준다. **결과는 정보 제공만** — config 적용
// 버튼은 없다(설계도 §3 D/§6-2, L1 report-only; 적용은 레짐 confirm 흐름의 몫).
// PageStorage 타입 충돌을 피하려고 카드 전체를 독립 bucket으로 격리한다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../data/backtest/sweep_driver.dart';
import '../../domain/backtest/sweep_models.dart';
import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/sweep_provider.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/eta_progress_ring.dart';

/// 드라이버(`sweep_driver.dart`)의 `maxConcurrent` 기본값 — 동시 실행 개수
/// 표시에만 쓰는 상수(카드는 이 값을 바꿔 호출하지 않는다).
const _kSweepMaxConcurrent = 4;

const _objectiveLabels = <SweepObjective, String>{
  SweepObjective.calmar: 'Calmar',
  SweepObjective.maxDrawdown: '최대낙폭',
  SweepObjective.totalReturn: '총수익',
  SweepObjective.sqn: 'SQN',
  SweepObjective.multiMetric: '종합',
};

/// 매수율 축 후보 배율(base 대비 ±20% 3점).
const _rateMultipliers = <double>[0.8, 1.0, 1.2];

/// 결과 표에 노출하는 상위 후보 행 수.
const _topRows = 8;

/// 스윕 실행 모드 — 그리드(카티전 곱)/랜덤(연속 범위 표본추출).
enum _SweepMode { grid, random }

/// 랜덤 서치 축 토글에 쓰는 키. [RandomSweepSpec]의 필드명과 1:1 대응.
const _randomAxisLabels = <String, String>{
  'seedSplit': '분할수',
  'safeBuyRate': '안전 매수율',
  'aggressiveBuyRate': '공격 매수율',
  'safeSellRate': '안전 매도율',
  'aggressiveSellRate': '공격 매도율',
  'safeHoldDays': '안전 보유일',
  'aggressiveHoldDays': '공격 보유일',
  'renewalPeriod': '갱신주기',
};

/// 랜덤 서치 축 토글 UI 순서(칩 표시 순서, dedupe/spec 필드 순서와 무관).
const _randomAxisOrder = <String>[
  'seedSplit',
  'safeBuyRate',
  'aggressiveBuyRate',
  'safeSellRate',
  'aggressiveSellRate',
  'safeHoldDays',
  'aggressiveHoldDays',
  'renewalPeriod',
];

class SweepCard extends StatelessWidget {
  const SweepCard({super.key});

  @override
  Widget build(BuildContext context) {
    // 독립 PageStorageBucket으로 격리 — 다른 고급 카드(ExpansionTile bool)와
    // 이 카드 내부 위젯 상태가 같은 버킷을 공유하지 않게 한다.
    return PageStorage(
      bucket: PageStorageBucket(),
      child: const DsExpandable(
        title: '구성 스윕',
        subtitle: '그리드 · 워크포워드',
        children: [_SweepPanel()],
      ),
    );
  }
}

class _SweepPanel extends ConsumerStatefulWidget {
  const _SweepPanel();

  @override
  ConsumerState<_SweepPanel> createState() => _SweepPanelState();
}

class _SweepPanelState extends ConsumerState<_SweepPanel> {
  final Set<int> _seedSplits = {};
  final Set<double> _safeRateMults = {};
  final Set<double> _aggrRateMults = {};
  final Set<double> _safeSellRateMults = {};
  final Set<double> _aggrSellRateMults = {};
  final Set<int> _safeHoldDays = {};
  final Set<int> _aggrHoldDays = {};
  final Set<int> _renewalPeriods = {};
  SweepObjective _objective = SweepObjective.calmar;

  _SweepMode _mode = _SweepMode.grid;
  final Set<String> _randomAxes = {};
  final _sampleCountCtrl = TextEditingController(text: '100');
  final _seedCtrl = TextEditingController(text: '42');

  final _trainMonthsCtrl = TextEditingController(text: '24');
  final _validateMonthsCtrl = TextEditingController(text: '6');

  bool _running = false;
  bool _walkForwardRunning = false;
  String? _message;
  int? _loadedSeedSplit;

  // 실행 중 진행 표시(진행 그리드/ETA 링, 설계도 §3.3·§3.7)에 쓰는 상태.
  // 드라이버의 onCandidateDone 콜백으로 실제 완료 개수를 받는다. 콜백 도착
  // 전(첫 후보 완료 전)에는 직전 실행 기준 외삽 진행률로 대체한다.
  Stopwatch? _runStopwatch;
  int? _runTotalCandidates;
  int? _runCompleted;
  double? _runMsPerCandidateBaseline;
  Timer? _runTicker;

  void _startProgressTracking(int totalCandidates) {
    _runStopwatch = Stopwatch()..start();
    _runTotalCandidates = totalCandidates;
    _runCompleted = null;
    _runMsPerCandidateBaseline = ref.read(sweepMsPerCandidateProvider);
    _runTicker?.cancel();
    _runTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  /// 드라이버가 후보 하나를 끝낼 때마다 호출된다(메인 isolate).
  void _onCandidateDone(int completed, int total) {
    if (!mounted) return;
    setState(() {
      _runCompleted = completed;
      _runTotalCandidates = total;
    });
  }

  /// [elapsed]/[candidateCount]로 이동평균(ms/후보)을 갱신한다. 다음 실행의
  /// ETA 외삽 기준이 된다(이번 실행 자체의 진행률 표시에는 쓰지 않는다).
  void _recordProgressBaseline(Duration elapsed, int candidateCount) {
    if (candidateCount <= 0) return;
    final msPerCandidate = elapsed.inMilliseconds / candidateCount;
    if (msPerCandidate <= 0) return;
    final prev = ref.read(sweepMsPerCandidateProvider);
    final next = prev == null
        ? msPerCandidate
        : (prev * 0.5 + msPerCandidate * 0.5);
    ref.read(sweepMsPerCandidateProvider.notifier).state = next;
  }

  void _stopProgressTracking() {
    _runTicker?.cancel();
    _runTicker = null;
    _runStopwatch?.stop();
    _runStopwatch = null;
    _runTotalCandidates = null;
    _runCompleted = null;
    _runMsPerCandidateBaseline = null;
  }

  /// 진행률(0~0.99 클램프). 실제 완료 카운트(onCandidateDone)가 있으면 그것을
  /// 우선하고, 아직 없으면 직전 실행 기준(baseline) 외삽으로 대체한다. 둘 다
  /// 없으면 `null`(=진행률 신호 없음, 링은 indeterminate로만 표시).
  double? _estimatedProgress() {
    final total = _runTotalCandidates;
    final completed = _runCompleted;
    if (completed != null && total != null && total > 0) {
      final raw = completed / total;
      return raw > 0.99 ? 0.99 : raw;
    }
    final baseline = _runMsPerCandidateBaseline;
    final elapsedMs = _runStopwatch?.elapsedMilliseconds;
    if (baseline == null || total == null || total <= 0 || elapsedMs == null) {
      return null;
    }
    final estimatedTotalMs = baseline * total;
    if (estimatedTotalMs <= 0) return null;
    final raw = elapsedMs / estimatedTotalMs;
    return raw < 0 ? 0.0 : (raw > 0.99 ? 0.99 : raw);
  }

  @override
  void dispose() {
    _runTicker?.cancel();
    _sampleCountCtrl.dispose();
    _seedCtrl.dispose();
    _trainMonthsCtrl.dispose();
    _validateMonthsCtrl.dispose();
    super.dispose();
  }

  /// base seedSplit이 바뀌면 후보 칩 기본 선택을 base 하나로 초기화한다.
  void _syncDefaults(DongpaConfig config) {
    if (_loadedSeedSplit == config.seedSplit) return;
    _loadedSeedSplit = config.seedSplit;
    _seedSplits
      ..clear()
      ..add(config.seedSplit);
  }

  List<int> _seedCandidates(DongpaConfig config) {
    final base = config.seedSplit;
    final values = <int>{};
    for (var d = -2; d <= 2; d++) {
      final v = base + d;
      if (v >= 1) values.add(v);
    }
    final sorted = values.toList()..sort();
    return sorted;
  }

  /// 보유일/갱신주기처럼 값 범위가 넓은 정수 축의 후보(base ±α, base 포함).
  List<int> _intCandidates(int base, List<int> deltas) {
    final values = <int>{
      base,
      for (final d in deltas)
        if (base + d >= 1) base + d,
    };
    final sorted = values.toList()..sort();
    return sorted;
  }

  double _round4(double v) => (v * 10000).roundToDouble() / 10000;

  bool get _hasAxis =>
      _seedSplits.isNotEmpty ||
      _safeRateMults.isNotEmpty ||
      _aggrRateMults.isNotEmpty ||
      _safeSellRateMults.isNotEmpty ||
      _aggrSellRateMults.isNotEmpty ||
      _safeHoldDays.isNotEmpty ||
      _aggrHoldDays.isNotEmpty ||
      _renewalPeriods.isNotEmpty;

  SweepSpec _buildSpec(DongpaConfig config) {
    final seeds = _seedSplits.toList()..sort();
    final safeRates = (_safeRateMults.toList()..sort())
        .map((m) => _round4(config.safeBuyRate * m))
        .toList();
    final aggrRates = (_aggrRateMults.toList()..sort())
        .map((m) => _round4(config.aggressiveBuyRate * m))
        .toList();
    final safeSellRates = (_safeSellRateMults.toList()..sort())
        .map((m) => _round4(config.safeSellRate * m))
        .toList();
    final aggrSellRates = (_aggrSellRateMults.toList()..sort())
        .map((m) => _round4(config.aggressiveSellRate * m))
        .toList();
    final safeHoldDaysList = _safeHoldDays.toList()..sort();
    final aggrHoldDaysList = _aggrHoldDays.toList()..sort();
    final renewalPeriods = _renewalPeriods.toList()..sort();
    return SweepSpec(
      seedSplits: seeds,
      safeBuyRates: safeRates,
      aggressiveBuyRates: aggrRates,
      safeSellRates: safeSellRates,
      aggressiveSellRates: aggrSellRates,
      safeHoldDaysList: safeHoldDaysList,
      aggressiveHoldDaysList: aggrHoldDaysList,
      renewalPeriods: renewalPeriods,
      objective: _objective,
    );
  }

  /// [expandGrid]와 동일한 카티전 곱 규칙(빈 축=1개 고정)으로 예상 후보 수를
  /// 미리 계산한다. 500 초과 시 실행 버튼을 사전 차단하는 데 쓴다.
  int _candidateCount() {
    int axisLen(Set<Object> s) => s.isEmpty ? 1 : s.length;
    return axisLen(_seedSplits) *
        axisLen(_safeRateMults) *
        axisLen(_aggrRateMults) *
        axisLen(_safeSellRateMults) *
        axisLen(_aggrSellRateMults) *
        axisLen(_safeHoldDays) *
        axisLen(_aggrHoldDays) *
        axisLen(_renewalPeriods);
  }

  int _parseMonths(TextEditingController ctrl, int fallback) {
    final v = int.tryParse(ctrl.text.trim());
    return (v != null && v > 0) ? v : fallback;
  }

  /// 표본 수 입력 파싱 — 1 미만/파싱 실패는 기본 100, 상한(500) 초과는 클램프.
  int _parseSampleCount() {
    final v = int.tryParse(_sampleCountCtrl.text.trim());
    if (v == null || v < 1) return 100;
    return v > kSweepGridMaxCandidates ? kSweepGridMaxCandidates : v;
  }

  int _parseSeed() {
    final v = int.tryParse(_seedCtrl.text.trim());
    return v ?? 42;
  }

  /// base×0.5~×1.5 범위(정수 축은 반올림 후 1 미만 클램프).
  IntRange _autoIntRange(int base) {
    final lo = (base * 0.5).round();
    final hi = (base * 1.5).round();
    return (min: lo < 1 ? 1 : lo, max: hi < 1 ? 1 : hi);
  }

  DoubleRange _autoDoubleRange(double base) =>
      (min: base * 0.5, max: base * 1.5);

  RandomSweepSpec _buildRandomSpec(DongpaConfig config) {
    return RandomSweepSpec(
      sampleCount: _parseSampleCount(),
      seed: _parseSeed(),
      seedSplitRange: _randomAxes.contains('seedSplit')
          ? _autoIntRange(config.seedSplit)
          : null,
      safeBuyRateRange: _randomAxes.contains('safeBuyRate')
          ? _autoDoubleRange(config.safeBuyRate)
          : null,
      aggressiveBuyRateRange: _randomAxes.contains('aggressiveBuyRate')
          ? _autoDoubleRange(config.aggressiveBuyRate)
          : null,
      safeSellRateRange: _randomAxes.contains('safeSellRate')
          ? _autoDoubleRange(config.safeSellRate)
          : null,
      aggressiveSellRateRange: _randomAxes.contains('aggressiveSellRate')
          ? _autoDoubleRange(config.aggressiveSellRate)
          : null,
      safeHoldDaysRange: _randomAxes.contains('safeHoldDays')
          ? _autoIntRange(config.safeHoldDays)
          : null,
      aggressiveHoldDaysRange: _randomAxes.contains('aggressiveHoldDays')
          ? _autoIntRange(config.aggressiveHoldDays)
          : null,
      renewalPeriodRange: _randomAxes.contains('renewalPeriod')
          ? _autoIntRange(config.renewalPeriod)
          : null,
      objective: _objective,
    );
  }

  Future<void> _runSweep(DongpaConfig config, DongpaPriceData priceData) async {
    if (!_hasAxis) {
      setState(() => _message = '스윕할 축(분할수·매수율)을 하나 이상 선택하세요');
      return;
    }
    setState(() {
      _running = true;
      _message = null;
    });
    _startProgressTracking(_candidateCount());
    // await 전에 캡처 — 실행 도중 위젯이 dispose돼도 전역 provider인
    // notifier는 유효하며, dispose 후 ref를 사용하는 경로를 막는다.
    final sweepResultNotifier = ref.read(sweepResultProvider.notifier);
    final walkForwardResultNotifier = ref.read(
      walkForwardResultProvider.notifier,
    );
    try {
      final result = await ref
          .read(sweepRunnerProvider)
          .run(
            spec: _buildSpec(config),
            config: config,
            priceData: priceData,
            onCandidateDone: _onCandidateDone,
          );
      sweepResultNotifier.state = result;
      // 스펙이 바뀌었을 수 있으니 이전 워크포워드 결과는 무효화한다.
      walkForwardResultNotifier.state = null;
      _recordProgressBaseline(result.elapsed, result.rows.length);
      if (!mounted) return;
      setState(() {
        _message =
            '후보 ${result.rows.length}개 · ${result.elapsed.inMilliseconds}ms';
      });
    } on ArgumentError catch (e) {
      if (!mounted) return;
      setState(() => _message = '그리드가 너무 큽니다: ${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '스윕 실패: $e');
    } finally {
      _stopProgressTracking();
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _runRandomSweep(
    DongpaConfig config,
    DongpaPriceData priceData,
  ) async {
    if (_randomAxes.isEmpty) {
      setState(() => _message = '스윕할 축을 하나 이상 선택하세요');
      return;
    }
    setState(() {
      _running = true;
      _message = null;
    });
    // await 전에 캡처 — 실행 도중 위젯이 dispose돼도 전역 provider인
    // notifier는 유효하며, dispose 후 ref를 사용하는 경로를 막는다.
    final sweepResultNotifier = ref.read(sweepResultProvider.notifier);
    final walkForwardResultNotifier = ref.read(
      walkForwardResultProvider.notifier,
    );
    try {
      final spec = _buildRandomSpec(config);
      final candidates = sampleRandomCandidates(spec, config);
      _startProgressTracking(candidates.length);
      final result = await ref
          .read(sweepRunnerProvider)
          .runCandidates(
            candidates: candidates,
            config: config,
            priceData: priceData,
            objective: _objective,
            onCandidateDone: _onCandidateDone,
          );
      sweepResultNotifier.state = result;
      // 스펙이 바뀌었을 수 있으니 이전 워크포워드 결과는 무효화한다.
      walkForwardResultNotifier.state = null;
      _recordProgressBaseline(result.elapsed, result.rows.length);
      if (!mounted) return;
      setState(() {
        _message =
            '후보 ${result.rows.length}개(요청 ${spec.sampleCount}, 중복 제거 포함) · '
            '${result.elapsed.inMilliseconds}ms';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '스윕 실패: $e');
    } finally {
      _stopProgressTracking();
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _runWalkForward(
    DongpaConfig config,
    DongpaPriceData priceData,
  ) async {
    final experiment = ref.read(sweepResultProvider)?.experiment;
    if (experiment?.marketDataSha256 != null &&
        sweepMarketDataSha256(experiment!.baseConfig, priceData) !=
            experiment.marketDataSha256) {
      setState(() {
        _message = '가격 또는 주간모드 입력이 바뀌었습니다. 스윕을 다시 실행하세요.';
      });
      return;
    }
    setState(() {
      _walkForwardRunning = true;
      _message = null;
    });
    // await 전에 캡처 — 실행 도중 위젯이 dispose돼도 전역 provider인
    // notifier는 유효하며, dispose 후 ref를 사용하는 경로를 막는다.
    final walkForwardResultNotifier = ref.read(
      walkForwardResultProvider.notifier,
    );
    try {
      final runner = ref.read(sweepRunnerProvider);
      final result = experiment == null
          // 레거시 세션/테스트 fixture는 experiment가 없다. 실제 새 스윕은
          // 반드시 아래 exact-candidates 경로를 사용한다.
          ? await runner.walkForward(
              spec: _buildSpec(config),
              config: config,
              priceData: priceData,
              trainMonths: _parseMonths(_trainMonthsCtrl, 24),
              validateMonths: _parseMonths(_validateMonthsCtrl, 6),
            )
          : await runner.walkForwardCandidates(
              spec: SweepSpec(objective: experiment.objective),
              config: experiment.baseConfig,
              priceData: priceData,
              trainMonths: _parseMonths(_trainMonthsCtrl, 24),
              validateMonths: _parseMonths(_validateMonthsCtrl, 6),
              candidates: experiment.candidates,
            );
      walkForwardResultNotifier.state = result;
      if (!mounted) return;
      if (result.windows.isEmpty) {
        setState(() => _message = '워크포워드 창을 만들 히스토리가 부족합니다');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '워크포워드 실패: $e');
    } finally {
      if (mounted) setState(() => _walkForwardRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(dongpaConfigProvider).valueOrNull;
    // 가격 데이터를 watch해 미리 로드·유지한다(콜백 시점에 AsyncLoading이면
    // 스윕이 조립할 입력이 없다). null이면 실행 버튼을 비활성화한다.
    final priceData = ref.watch(dongpaPriceDataProvider).valueOrNull;
    final result = ref.watch(sweepResultProvider);
    final walkForward = ref.watch(walkForwardResultProvider);

    if (config == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final priceReady = priceData != null && !priceData.isEmpty;
    _syncDefaults(config);
    final seedCandidates = _seedCandidates(config);
    final safeHoldDaysCandidates = _intCandidates(config.safeHoldDays, const [
      -10,
      -5,
      5,
      10,
    ]);
    final aggrHoldDaysCandidates = _intCandidates(
      config.aggressiveHoldDays,
      const [-5, -2, 2, 5],
    );
    final renewalPeriodCandidates = _intCandidates(config.renewalPeriod, const [
      -10,
      -5,
      5,
      10,
    ]);
    final candidateCount = _candidateCount();
    final overCap = candidateCount > kSweepGridMaxCandidates;

    final randomButtonEnabled = priceReady && !_walkForwardRunning;
    final gridButtonEnabled = priceReady && !overCap && !_walkForwardRunning;

    return Column(
      key: const ValueKey('sweep-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSegmentedTabs(
          key: const ValueKey('sweep-mode-segment'),
          items: const ['그리드', '랜덤'],
          selectedIndex: _mode == _SweepMode.grid ? 0 : 1,
          onChanged: (i) => setState(() {
            _mode = i == 0 ? _SweepMode.grid : _SweepMode.random;
            _message = null;
          }),
        ),
        const SizedBox(height: 14),
        if (_mode == _SweepMode.grid) ...[
          _SweepFieldLabel('분할수 후보', 'base ${config.seedSplit}'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final v in seedCandidates)
                _SweepChip(
                  key: ValueKey('sweep-seed-chip-$v'),
                  label: v == config.seedSplit ? '$v (base)' : '$v',
                  selected: _seedSplits.contains(v),
                  onTap: () => setState(() {
                    if (!_seedSplits.remove(v)) _seedSplits.add(v);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _SweepFieldLabel('안전 매수율', 'base ${_pct(config.safeBuyRate)}'),
          const SizedBox(height: 6),
          _rateChips(_safeRateMults, config.safeBuyRate, 'safe'),
          const SizedBox(height: 12),
          _SweepFieldLabel('공격 매수율', 'base ${_pct(config.aggressiveBuyRate)}'),
          const SizedBox(height: 6),
          _rateChips(_aggrRateMults, config.aggressiveBuyRate, 'aggr'),
          const SizedBox(height: 12),
          _SweepFieldLabel('안전 매도율', 'base ${_pct(config.safeSellRate)}'),
          const SizedBox(height: 6),
          _rateChips(_safeSellRateMults, config.safeSellRate, 'safe-sell'),
          const SizedBox(height: 12),
          _SweepFieldLabel('공격 매도율', 'base ${_pct(config.aggressiveSellRate)}'),
          const SizedBox(height: 6),
          _rateChips(
            _aggrSellRateMults,
            config.aggressiveSellRate,
            'aggr-sell',
          ),
          const SizedBox(height: 12),
          _SweepFieldLabel('안전 보유일', 'base ${config.safeHoldDays}'),
          const SizedBox(height: 6),
          _intChips(
            _safeHoldDays,
            safeHoldDaysCandidates,
            config.safeHoldDays,
            'safe-hold',
          ),
          const SizedBox(height: 12),
          _SweepFieldLabel('공격 보유일', 'base ${config.aggressiveHoldDays}'),
          const SizedBox(height: 6),
          _intChips(
            _aggrHoldDays,
            aggrHoldDaysCandidates,
            config.aggressiveHoldDays,
            'aggr-hold',
          ),
          const SizedBox(height: 12),
          _SweepFieldLabel('갱신주기', 'base ${config.renewalPeriod}'),
          const SizedBox(height: 6),
          _intChips(
            _renewalPeriods,
            renewalPeriodCandidates,
            config.renewalPeriod,
            'renewal',
          ),
          const SizedBox(height: 12),
        ] else ...[
          _SweepFieldLabel('랜덤 서치 축', 'base × 0.5 ~ × 1.5 자동 범위'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final axis in _randomAxisOrder)
                _SweepChip(
                  key: ValueKey('sweep-random-axis-chip-$axis'),
                  label: _randomAxisLabels[axis]!,
                  selected: _randomAxes.contains(axis),
                  onTap: () => setState(() {
                    if (!_randomAxes.remove(axis)) _randomAxes.add(axis);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MonthField(
                  key: const ValueKey('sweep-random-sample-count-field'),
                  label: '표본 수 (상한 $kSweepGridMaxCandidates)',
                  controller: _sampleCountCtrl,
                  fallback: 100,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MonthField(
                  key: const ValueKey('sweep-random-seed-field'),
                  label: 'seed',
                  controller: _seedCtrl,
                  fallback: 42,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        const _SweepFieldLabel('목적함수', ''),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final o in SweepObjective.values)
              _SweepChip(
                key: ValueKey('sweep-objective-chip-${o.name}'),
                label: _objectiveLabels[o]!,
                selected: _objective == o,
                onTap: () => setState(() => _objective = o),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_mode == _SweepMode.grid) ...[
          Text(
            '예상 후보 수 $candidateCount / $kSweepGridMaxCandidates',
            key: const ValueKey('sweep-candidate-count'),
            style: TextStyle(
              color: overCap ? AppColors.negative : AppColors.textMuted,
              fontSize: 12,
              fontWeight: overCap ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
        ],
        _running
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: _SweepRunningStatus(
                  totalCandidates: _runTotalCandidates ?? 0,
                  elapsed: _runStopwatch?.elapsed ?? Duration.zero,
                  progress: _estimatedProgress(),
                  completed: _runCompleted,
                ),
              )
            : OutlinedButton.icon(
                key: const ValueKey('sweep-run-button'),
                onPressed: _mode == _SweepMode.grid
                    ? (gridButtonEnabled
                          ? () => _runSweep(config, priceData)
                          : null)
                    : (randomButtonEnabled
                          ? () => _runRandomSweep(config, priceData)
                          : null),
                icon: Icon(
                  _mode == _SweepMode.grid
                      ? Icons.grid_view_outlined
                      : Icons.casino_outlined,
                  size: 18,
                ),
                label: const Text('스윕 실행'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accentLight,
                  side: const BorderSide(color: AppColors.border),
                ),
              ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          Text(
            _message!,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ],
        if (result != null) ...[
          const SizedBox(height: 12),
          _StableRecommendations(result: result),
          const SizedBox(height: 10),
          _SweepResultTable(result: result, objective: _objective),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MonthField(
                  key: const ValueKey('sweep-train-months-field'),
                  label: '학습(개월)',
                  controller: _trainMonthsCtrl,
                  fallback: 24,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MonthField(
                  key: const ValueKey('sweep-validate-months-field'),
                  label: '검증(개월)',
                  controller: _validateMonthsCtrl,
                  fallback: 6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _walkForwardRunning
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Center(child: CircularProgressIndicator()),
                )
              : OutlinedButton.icon(
                  key: const ValueKey('sweep-walkforward-button'),
                  onPressed: (priceReady && !_running)
                      ? () => _runWalkForward(config, priceData)
                      : null,
                  icon: const Icon(Icons.timeline_outlined, size: 18),
                  label: const Text('워크포워드 검증'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accentLight,
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
          if (walkForward != null && walkForward.windows.isNotEmpty) ...[
            const SizedBox(height: 12),
            _WalkForwardList(result: walkForward, objective: _objective),
          ],
        ],
        const SizedBox(height: 10),
        const Text(
          '결과는 참고용 — 적용은 레짐 제안에서',
          key: ValueKey('sweep-report-only-note'),
          style: TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
      ],
    );
  }

  Widget _rateChips(Set<double> selected, double baseRate, String prefix) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final m in _rateMultipliers)
          _SweepChip(
            key: ValueKey('sweep-$prefix-rate-chip-${m.toStringAsFixed(1)}'),
            label: m == 1.0 ? '기준' : '${m < 1 ? '−' : '+'}20%',
            selected: selected.contains(m),
            onTap: () => setState(() {
              if (!selected.remove(m)) selected.add(m);
            }),
          ),
      ],
    );
  }

  Widget _intChips(
    Set<int> selected,
    List<int> candidates,
    int base,
    String prefix,
  ) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final v in candidates)
          _SweepChip(
            key: ValueKey('sweep-$prefix-chip-$v'),
            label: v == base ? '$v (base)' : '$v',
            selected: selected.contains(v),
            onTap: () => setState(() {
              if (!selected.remove(v)) selected.add(v);
            }),
          ),
      ],
    );
  }
}

/// digits-only 입력 + 포커스 이탈 시 파싱 실패·0이면 기본값으로 되돌려
/// 입력값과 실제 동작(fallback 적용) 불일치를 없앤다.
class _MonthField extends StatefulWidget {
  const _MonthField({
    super.key,
    required this.label,
    required this.controller,
    required this.fallback,
  });

  final String label;
  final TextEditingController controller;
  final int fallback;

  @override
  State<_MonthField> createState() => _MonthFieldState();
}

class _MonthFieldState extends State<_MonthField> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) return;
    final v = int.tryParse(widget.controller.text.trim());
    if (v == null || v <= 0) {
      widget.controller.text = '${widget.fallback}';
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChange)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        labelText: widget.label,
        labelStyle: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
      ),
    );
  }
}

/// 스윕 실행 중 헤더(설계도 §3.3 진행 그리드 + §3.7 ETA 링). 드라이버가
/// 후보별 완료 콜백을 주지 않아 완료 개수는 알 수 없다 — 총 후보 수와
/// 경과시간, (있으면) 직전 실행 기준 외삽 진행률만 정직하게 보여준다.
class _SweepRunningStatus extends StatelessWidget {
  const _SweepRunningStatus({
    required this.totalCandidates,
    required this.elapsed,
    required this.progress,
    this.completed,
  });

  final int totalCandidates;
  final Duration elapsed;
  final double? progress;

  /// 실제 완료 후보 수(onCandidateDone). 첫 후보 완료 전에는 null.
  final int? completed;

  @override
  Widget build(BuildContext context) {
    final elapsedText = formatShortDuration(elapsed);
    final countText = completed == null
        ? '후보 $totalCandidates개'
        : '완료 $completed/$totalCandidates';
    return Row(
      children: [
        EtaProgressRing(progress: progress, elapsed: elapsed),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '실행 중 · $countText(동시 최대 $_kSweepMaxConcurrent개) · 경과 $elapsedText',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ),
      ],
    );
  }
}

class _SweepFieldLabel extends StatelessWidget {
  const _SweepFieldLabel(this.label, this.hint);

  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (hint.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(
            hint,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ],
      ],
    );
  }
}

class _SweepChip extends StatelessWidget {
  const _SweepChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.accentLight.withValues(alpha: 0.12)
                : AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppColors.accentLight : AppColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.accentLight : AppColors.textSecondary,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _StableRecommendations extends StatelessWidget {
  const _StableRecommendations({required this.result});

  final SweepResult result;

  @override
  Widget build(BuildContext context) {
    final recommendations = result.stableRecommendations.take(3).toList();
    if (recommendations.isEmpty) {
      return const Text(
        '안정 구간 추천: 후보 또는 표본이 부족합니다.',
        style: TextStyle(color: AppColors.textMuted, fontSize: 11),
      );
    }
    return Container(
      key: const ValueKey('sweep-stable-recommendations'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '안정 구간 추천',
            style: TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          for (final recommendation in recommendations)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_changedSummary(recommendation.row.candidate.changedParams)} · '
                  '안정점수 ${recommendation.stabilityScore.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                Text(
                  _stabilityRangeSummary(recommendation.ranges),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          const SizedBox(height: 3),
          const Text(
            '탐색 공간의 국소 강건성 휴리스틱이며 통계적 신뢰구간이 아닙니다.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

String _stabilityRangeSummary(Map<String, ({double min, double max})> ranges) {
  if (ranges.isEmpty) return '인접 후보 범위 없음';
  String number(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(3);
  return ranges.entries
      .map(
        (entry) =>
            '${entry.key} ${number(entry.value.min)}~${number(entry.value.max)}',
      )
      .join(' · ');
}

class _SweepResultTable extends StatelessWidget {
  const _SweepResultTable({required this.result, required this.objective});

  final SweepResult result;
  final SweepObjective objective;

  @override
  Widget build(BuildContext context) {
    final top = result.rows.take(_topRows).toList();
    return Container(
      key: const ValueKey('sweep-result-table'),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SweepRowHeader(),
          _SweepResultRow(
            key: const ValueKey('sweep-base-row'),
            row: result.baseRow,
            objective: objective,
            isBase: true,
          ),
          for (var i = 0; i < top.length; i++)
            _SweepResultRow(
              key: ValueKey('sweep-result-row-$i'),
              row: top[i],
              objective: objective,
              isBase: false,
            ),
        ],
      ),
    );
  }
}

class _SweepRowHeader extends StatelessWidget {
  const _SweepRowHeader();

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: AppColors.textMuted,
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: const [
          Expanded(flex: 4, child: Text('구성', style: style)),
          Expanded(
            flex: 2,
            child: Text('점수', textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            flex: 2,
            child: Text('총수익', textAlign: TextAlign.right, style: style),
          ),
          Expanded(
            flex: 2,
            child: Text('낙폭', textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }
}

class _SweepResultRow extends StatelessWidget {
  const _SweepResultRow({
    super.key,
    required this.row,
    required this.objective,
    required this.isBase,
  });

  final SweepResultRow row;
  final SweepObjective objective;
  final bool isBase;

  @override
  Widget build(BuildContext context) {
    final summary = isBase
        ? '기준(base)'
        : _changedSummary(row.candidate.changedParams);
    final labelColor = isBase ? AppColors.accentLight : AppColors.textPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _showDetail(context, row, objective, isBase),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            border: const Border(
              bottom: BorderSide(color: AppColors.border, width: 0.5),
            ),
            color: isBase
                ? AppColors.accentLight.withValues(alpha: 0.06)
                : Colors.transparent,
          ),
          child: Row(
            children: [
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        summary,
                        style: TextStyle(
                          color: labelColor,
                          fontSize: 12,
                          fontWeight: isBase
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                    // 다중검정(BH) 보정 후에도 유의한 후보만 별 표시 —
                    // 랜덤서치 위양성 구분용.
                    if (row.significantAfterAdjustment == true)
                      const Padding(
                        padding: EdgeInsets.only(left: 3),
                        child: Text(
                          '★',
                          style: TextStyle(
                            color: AppColors.positive,
                            fontSize: 10,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  _score(row.objectiveScore),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  _pct(row.stats.totalReturnRate),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: row.stats.totalReturnRate >= 0
                        ? AppColors.positive
                        : AppColors.negative,
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  _pct(row.stats.maxDrawdownRate),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showDetail(
  BuildContext context,
  SweepResultRow row,
  SweepObjective objective,
  bool isBase,
) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) =>
        _SweepDetailSheet(row: row, objective: objective, isBase: isBase),
  );
}

class _SweepDetailSheet extends StatelessWidget {
  const _SweepDetailSheet({
    required this.row,
    required this.objective,
    required this.isBase,
  });

  final SweepResultRow row;
  final SweepObjective objective;
  final bool isBase;

  @override
  Widget build(BuildContext context) {
    final s = row.stats;
    final reliability = backtestStatReliability(s);
    final title = isBase
        ? '기준(base)'
        : _changedSummary(row.candidate.changedParams);
    return SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('sweep-detail-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: AppColors.accentLight,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${_objectiveLabels[objective]} 점수 ${_score(row.objectiveScore)}',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            _DetailRow('총수익률', _pct(s.totalReturnRate)),
            _DetailRow(s.isAnnualized ? 'CAGR' : '기간수익률(<1년)', _pct(s.cagr)),
            _DetailRow('Sharpe', _num(s.sharpe)),
            _DetailRow('Sortino', _num(s.sortino)),
            _DetailRow(
              s.isAnnualized ? 'Calmar' : '기간수익/MDD(<1년)',
              _num(s.calmar),
            ),
            _DetailRow(
              'SQN',
              reliability.sqnUsable
                  ? _num(s.sqn)
                  : '표본 부족 (${s.tradeCount}/30)',
            ),
            _DetailRow(
              'mean-profit p',
              reliability.pValueUsable && s.meanProfitPValue != null
                  ? _num(s.meanProfitPValue!)
                  : '표본 부족 (${s.tradeCount}/30)',
            ),
            _DetailRow(
              '순열검정 p',
              row.permutationPValue == null
                  ? '표본 부족'
                  : _num(row.permutationPValue!),
            ),
            _DetailRow('다중검정(BH 5%)', switch (row.significantAfterAdjustment) {
              null => '판정 불가',
              true => '유의 — 보정 후에도 살아남음',
              false => '기각 — 우연 범위(후보 수 감안)',
            }),
            _DetailRow('최대낙폭', _pct(s.maxDrawdownRate)),
            _DetailRow('최장 수중기간(일)', '${s.maxDrawdownDays}'),
            _DetailRow('Profit Factor', _num(s.profitFactor)),
            _DetailRow('승률', _pct(s.winRate)),
            _DetailRow(
              '연속 승/패',
              '${s.maxConsecutiveWins} / ${s.maxConsecutiveLosses}',
            ),
            _DetailRow('거래 수', '${s.tradeCount}건'),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _WalkForwardList extends StatelessWidget {
  const _WalkForwardList({required this.result, required this.objective});

  final WalkForwardResult result;
  final SweepObjective objective;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('sweep-walkforward-list'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '워크포워드 (train 최적 → validate)',
            style: TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < result.windows.length; i++)
            _WalkForwardRow(
              key: ValueKey('sweep-walkforward-row-$i'),
              window: result.windows[i],
              objective: objective,
            ),
        ],
      ),
    );
  }
}

class _WalkForwardRow extends StatelessWidget {
  const _WalkForwardRow({
    super.key,
    required this.window,
    required this.objective,
  });

  final WalkForwardWindow window;
  final SweepObjective objective;

  @override
  Widget build(BuildContext context) {
    final fallbackScores = scoreObjectivePool(objective, [
      window.bestValidateStats,
      window.baseValidateStats,
    ]);
    final best = window.bestValidateObjectiveScore ?? fallbackScores.first;
    final base = window.baseValidateObjectiveScore ?? fallbackScores.last;
    final outperforms = best >= base;
    final (vs, ve) = window.validateRange;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            outperforms ? Icons.trending_up : Icons.trending_down,
            size: 16,
            color: outperforms ? AppColors.positive : AppColors.negative,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'validate ${dateDash(vs)} ~ ${dateDash(ve)}',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${_changedSummary(window.bestInTrain.changedParams)} · '
                  '${outperforms ? 'base 대비 우세' : 'base 대비 열세'} '
                  '(총수익 ${_pct(window.bestValidateStats.totalReturnRate)} vs '
                  '${_pct(window.baseValidateStats.totalReturnRate)})',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _changedSummary(Map<String, Object> changed) {
  if (changed.isEmpty) return 'base';
  const labels = <String, String>{
    'seedSplit': '분할',
    'safeBuyRate': 'SF매수',
    'aggressiveBuyRate': 'AG매수',
    'safeSellRate': 'SF매도',
    'aggressiveSellRate': 'AG매도',
    'safeHoldDays': 'SF보유',
    'aggressiveHoldDays': 'AG보유',
    'renewalPeriod': '갱신',
  };
  final parts = <String>[];
  changed.forEach((key, value) {
    final label = labels[key] ?? key;
    final text = value is double ? _pct(value) : '$value';
    parts.add('$label $text');
  });
  return parts.join(' · ');
}

String _pct(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return '${(v * 100).toStringAsFixed(2)}%';
}

String _num(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return v.toStringAsFixed(3);
}

String _score(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return v.toStringAsFixed(3);
}
