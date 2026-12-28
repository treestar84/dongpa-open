part of 'backtest_lab_card.dart';

String _blockReason(ComparisonBlock value) => switch (value) {
  ComparisonBlock.selection => '서로 다른 기록을 2~3건 선택하세요.',
  ComparisonBlock.legacy => '구버전 기록에 실행 근거가 부족합니다.',
  ComparisonBlock.strategy => '전략이 다릅니다.',
  ComparisonBlock.symbol => '종목이 다릅니다.',
  ComparisonBlock.missingRange => '실제 계산 기간을 확인할 수 없습니다.',
  ComparisonBlock.period => '실제 시작일 또는 종료일이 다릅니다.',
  ComparisonBlock.baseline => '초기자본 기준일이 다릅니다.',
  ComparisonBlock.sessions => '관측 거래일 수가 다릅니다.',
  ComparisonBlock.missingMarket => '시세 식별값을 확인할 수 없습니다.',
  ComparisonBlock.market => '사용한 시세가 다릅니다.',
  ComparisonBlock.missingEngine => '엔진 버전을 확인할 수 없습니다.',
  ComparisonBlock.engine => '엔진 버전이 다릅니다.',
  ComparisonBlock.missingCost => '추가 비용 근거를 확인할 수 없습니다.',
};

class _ComparisonBasis extends StatelessWidget {
  const _ComparisonBasis(this.comparison, {this.dialog = false});
  final bool dialog;
  final BacktestHistoryComparison comparison;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (comparison.comparable)
        const Text(
          '같은 시세와 기간입니다. 가장 먼저 실행한 기록 1을 기준으로 차이를 표시합니다.',
          style: _note,
        )
      else ...[
        Text(
          '조건이 맞지 않아 우열을 표시하지 않습니다.',
          key: dialog
              ? const ValueKey('backtest-lab-comparison-warning')
              : null,
          style: const TextStyle(color: AppColors.focusAmber, fontSize: 13),
        ),
        for (final reason in comparison.blocks.entries)
          Text(
            '기록 ${reason.value.map((i) => i + 1).join("·")} · ${_blockReason(reason.key)}',
            key: ValueKey(
              'lab-history-${dialog ? "dialog-" : ""}reason-${reason.key.name}',
            ),
            style: _note,
          ),
      ],
      const SizedBox(height: 6),
      Text(switch (comparison.configuration) {
        ConfigurationMatch.same => '저장된 엔진 설정이 같습니다.',
        ConfigurationMatch.different => '저장된 엔진 설정에 차이가 있습니다.',
        ConfigurationMatch.incomplete => '전체 설정이 같은지는 확인할 수 없습니다.',
      }, style: _note),
      if (comparison.differentSurcharges)
        const Text('편도 추가 비용이 다릅니다. 파라미터 차이에서 수치를 확인하세요.', style: _note),
    ],
  );
}

class _HistoryPanel extends StatelessWidget {
  const _HistoryPanel({required this.session, required this.running});
  final BacktestHistorySession session;
  final bool running;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final history = session.history;
      final headline = history.unreadable
          ? '파일 확인 필요 · 읽기 전용'
          : history.blocked
          ? '확인 가능 ${history.length}건 · 읽기 전용'
          : session.busy
          ? '기록 확인 중…'
          : history.isEmpty
          ? '기록 없음'
          : '최근 ${history.length}건 · 2~3건 선택해 비교';
      return PageStorage(
        bucket: PageStorageBucket(),
        child: DsExpandable(
          title: '실행 기록',
          subtitle: headline,
          children: [_HistoryList(session: session, running: running)],
        ),
      );
    },
  );
}

class _HistoryList extends StatefulWidget {
  const _HistoryList({required this.session, required this.running});
  final BacktestHistorySession session;
  final bool running;

  @override
  State<_HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<_HistoryList> {
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool _matches(RecordSearch terms, BacktestRunHistoryEntry entry) {
    if (terms.isEmpty) return true;
    final local = deviceLocalTime(entry.executedAt);
    return terms.matches([
      entry.id,
      entry.symbol,
      entry.strategy.name,
      _strategyLabel(entry.strategy),
      _shortHash(entry.configHash),
      for (final d in [
        local,
        entry.startDate,
        entry.endDate,
        entry.coverage?.effectiveStart,
        entry.coverage?.effectiveEnd,
      ])
        if (d != null) ...[dateDash(d), dateCompact(d)],
    ]);
  }

  void _compare() {
    final selected = widget.session.selection;
    if (selected.length < 2 || selected.length > 3 || widget.session.busy) {
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => _CompareDialog(entries: selected),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final history = session.history;
    final selected = session.selection;
    final terms = RecordSearch(search.text);
    final visible = history.where((e) => _matches(terms, e)).toList();
    final disabled = session.busy || widget.running;
    // 같은 configHash를 2건 이상 공유하는 그룹만 감쇠 상태를 파생한다
    // (반복 실행 성과 추이). report-only 표시용.
    String? groupKey(BacktestRunHistoryEntry entry) => entry.configHash == null
        ? null
        : '${entry.strategy.name}/${entry.provenance?.engineVersion}/${entry.configHash}';
    final groups = <String, List<BacktestRunHistoryEntry>>{};
    for (final e in history) {
      final hash = groupKey(e);
      if (hash != null) groups.putIfAbsent(hash, () => []).add(e);
    }
    final decayByHash = <String, DecayState>{};
    groups.forEach((hash, list) {
      if (list.length < 2) return;
      final state = deriveRunHistoryDecayState([
        for (final e in list)
          RunHistoryDecayPoint(
            executedAt: e.executedAt,
            sharpe: e.stats.sharpe,
          ),
      ]);
      if (state != null) decayByHash[hash] = state;
    });

    return Column(
      key: const ValueKey('backtest-lab-history-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (history.blocked)
          Semantics(
            liveRegion: true,
            child: Text(
              history.unreadable
                  ? '실행 기록 파일을 읽지 못했습니다. 원본을 복구하고 다시 불러오기 전까지 저장과 삭제를 중지합니다.'
                  : '기록 ${history.rejected}건을 확인할 수 없습니다. 읽을 수 있는 기록만 표시합니다. 원본을 복구하고 다시 불러오기 전까지 저장과 삭제를 중지합니다.',
              key: const ValueKey('lab-history-readonly'),
              style: _note.copyWith(color: AppColors.focusAmber),
            ),
          ),
        if (session.notice case final message?)
          Semantics(liveRegion: true, child: Text(message, style: _note)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('lab-history-reload'),
            onPressed: disabled ? null : session.reload,
            child: Text(session.busy ? '기록 확인 중…' : '기록 다시 불러오기'),
          ),
        ),
        if (history.isEmpty && !history.blocked && !session.busy)
          const Text('실행 기록 없음', style: _note),
        if (history.isNotEmpty) ...[
          TextField(
            key: const ValueKey('lab-history-query'),
            controller: search,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: '실행 기록 검색',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '기록 검색 지우기',
                      onPressed: () => setState(search.clear),
                      icon: const Icon(Icons.close),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          const Text('종목, 전략, 시작일·종료일, 실행일 또는 실행 번호로 찾습니다.', style: _note),
          Text('전체 ${history.length}건 중 ${visible.length}건 표시', style: _note),
          if (selected.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('비교할 기록 · 실행이 빠른 순', style: _sectionHeading),
            for (final (index, item) in selected.indexed)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${item.symbol} · ${_strategyLabel(item.strategy)} · ${_dateTime(item.executedAt)}',
                    style: _note,
                  ),
                  TextButton(
                    key: ValueKey('lab-history-remove-${item.id}'),
                    onPressed: () => session.toggle(item.id),
                    child: Text('기록 ${index + 1} 선택 해제'),
                  ),
                ],
              ),
            if (selected.length >= 2)
              _ComparisonBasis(BacktestHistoryComparison(selected)),
            if (selected.length == 3)
              const Text(
                '세 건까지 비교할 수 있습니다. 다른 기록을 고르려면 하나를 해제하세요.',
                style: _note,
              ),
          ],
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('backtest-lab-history-compare-button'),
            onPressed: selected.length >= 2 && !disabled ? _compare : null,
            child: Text('비교 (${selected.length}/3)'),
          ),
          if (visible.isEmpty)
            const Text('검색 결과가 없습니다. 선택한 기록은 그대로 유지됩니다.', style: _note),
          for (final entry in visible)
            _HistoryRow(
              key: ValueKey('backtest-lab-history-row-${entry.id}'),
              entry: entry,
              selected: session.selected(entry.id),
              decayState: decayByHash[groupKey(entry)],
              onToggle: selected.length < 3 || session.selected(entry.id)
                  ? () => session.toggle(entry.id)
                  : null,
              onDelete: session.canDelete && !widget.running
                  ? () => session.delete(entry)
                  : null,
            ),
        ],
      ],
    );
  }
}

String? _shortHash(String? value) {
  if (value == null || !RegExp(r'^[a-fA-F0-9]{1,64}$').hasMatch(value)) {
    return null;
  }
  return value.substring(0, math.min(value.length, 8));
}

String? _runNumber(String id) =>
    RegExp(r'^[a-zA-Z0-9_-]{1,22}$').hasMatch(id) ? id : null;

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    super.key,
    required this.entry,
    required this.selected,
    required this.decayState,
    required this.onToggle,
    required this.onDelete,
  });

  final BacktestRunHistoryEntry entry;
  final bool selected;

  /// 같은 configHash 그룹(2건 이상)에서 파생한 감쇠 상태. 단일 실행이거나
  /// 기준선이 무의미하면 null(칩 미표시).
  final DecayState? decayState;

  final VoidCallback? onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final strategyLabel = _strategyLabel(entry.strategy);
    final start = entry.coverage?.effectiveStart ?? entry.startDate;
    final end = entry.coverage?.effectiveEnd ?? entry.endDate;
    final hash = _shortHash(entry.configHash);
    final title = '$strategyLabel · ${entry.symbol}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            semanticLabel: '$title ${_dateTime(entry.executedAt)} 비교 선택',
            value: selected,
            onChanged: onToggle == null ? null : (_) => onToggle!(),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: _note.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                _FactLine([
                  dateDash(start),
                  end == null ? '~ 종료 미확인' : '~ ${dateDash(end)}',
                ]),
                _FactLine([
                  '수익 ${_pct(entry.stats.totalReturnRate)}',
                  '낙폭 ${_pct(-entry.stats.maxDrawdownRate)}',
                ]),
                _FactLine([
                  '실행 ${_dateTime(entry.executedAt)}',
                  if (_runNumber(entry.id) case final id?) '실행 번호 $id',
                  if (hash != null) '설정 #$hash',
                ]),
                if (decayState != null) _DecayChip(state: decayState!),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('backtest-lab-history-delete-${entry.id}'),
            tooltip: '실행 기록 삭제',
            icon: const Icon(Icons.delete_outline, size: 18),
            color: AppColors.textMuted,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// 반복 실행 성과의 감쇠 상태 칩(report-only 표시). 색은 상태 심각도에 따라
/// 초록(활성)→주황(관찰)→진주황(감쇠)→빨강(중지)으로 강해진다.
class _DecayChip extends StatelessWidget {
  const _DecayChip({required this.state});

  final DecayState state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      DecayState.active => ('활성', AppColors.statusOk),
      DecayState.monitoring => ('관찰', AppColors.warning),
      DecayState.decayed => ('감쇠', AppColors.indicatorCaution),
      DecayState.disabled => ('중지', AppColors.statusError),
    };
    return Container(
      key: ValueKey('backtest-lab-decay-chip-${state.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 선택한 2~3건의 파라미터 차이 + 통계를 나란히 보여주는 비교 모달.
/// 파라미터는 모든 선택 건에서 값이 같으면 표시하지 않는다(ADR-0001 — 같은
/// 정보 중복 표시 금지).
String _dataId(BacktestDataProvenance? provenance) {
  final hash = provenance?.marketDataSha256 ?? '';
  return RegExp(r'^[a-fA-F0-9]{10,64}$').hasMatch(hash)
      ? hash.substring(0, 10)
      : '미확인';
}

class _CompareDialog extends StatelessWidget {
  const _CompareDialog({required this.entries});

  final List<BacktestRunHistoryEntry> entries;

  @override
  Widget build(BuildContext context) {
    final comparison = BacktestHistoryComparison(entries);
    final header = [
      '항목',
      for (final (index, e) in entries.indexed)
        '기록 ${index + 1}\n${_dateTime(e.executedAt)}',
    ];
    final diffRows = _buildParamDiffRows(entries);
    return Dialog(
      key: const ValueKey('backtest-lab-compare-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '시나리오 비교',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                _ComparisonBasis(comparison, dialog: true),
                const SizedBox(height: 4),
                const KoreanText('표를 좌우로 밀어 각 기록을 확인하세요.', style: _note),
                const SizedBox(height: 12),
                if (diffRows.isNotEmpty) ...[
                  const Text(
                    '파라미터 차이',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _CompareTable(
                    key: const ValueKey('backtest-lab-compare-params-table'),
                    header: header,
                    rows: diffRows,
                  ),
                  const SizedBox(height: 16),
                ],
                const Text(
                  '통계',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                _CompareTable(
                  key: const ValueKey('backtest-lab-compare-stats-table'),
                  header: header,
                  rows: _buildStatsRows(comparison),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('닫기'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 비교 표의 셀 한 칸. [color]가 null이면 기본색으로 렌더한다(델타 방향
/// 강조가 필요한 통계 셀만 색을 채운다).
class _CompareCell {
  const _CompareCell(this.text, [this.color]);
  final String text;
  final Color? color;
}

List<List<_CompareCell>> _buildParamDiffRows(
  List<BacktestRunHistoryEntry> entries,
) {
  final rows = <List<_CompareCell>>[];
  void addIfDiffers(String label, List<String> values) {
    if (values.toSet().length > 1) {
      rows.add([_CompareCell(label), for (final v in values) _CompareCell(v)]);
    }
  }

  addIfDiffers('전략', [for (final e in entries) _strategyLabel(e.strategy)]);
  addIfDiffers('심볼', [for (final e in entries) e.symbol]);
  addIfDiffers('시작일', [for (final e in entries) dateDash(e.startDate)]);
  addIfDiffers('종료일', [
    for (final e in entries) e.endDate == null ? '최신' : dateDash(e.endDate!),
  ]);
  addIfDiffers('실제 시작', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.effectiveStart),
  ]);
  addIfDiffers('실제 종료', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.effectiveEnd),
  ]);
  addIfDiffers('기준일', [
    for (final e in entries)
      e.coverage == null ? '미확인' : dateDash(e.coverage!.baselineDate),
  ]);
  addIfDiffers('엔진', [for (final e in entries) _engineName(e)]);
  addIfDiffers('시세 식별자', [for (final e in entries) _dataId(e.provenance)]);
  addIfDiffers('편도 추가(bp)', [
    for (final e in entries)
      e.slippageBps.toString().replaceFirst(RegExp(r'\.0$'), ''),
  ]);

  for (final item in _params.entries) {
    addIfDiffers(item.value, [
      for (final e in entries) '${e.configSnapshot[item.key] ?? "-"}',
    ]);
  }
  return rows;
}

String _engineName(BacktestRunHistoryEntry entry) {
  final id = entry.provenance?.engineVersion;
  return id != null && RegExp(r'^backtest-engine-v\d+([.-]\d+)*$').hasMatch(id)
      ? id
      : '미확인';
}

const _params = <String, String>{
  'initialCapital': '초기자본',
  'seedSplit': '분할 수',
  'maxHorses': '최대 보유 수',
  'safeBuyRate': '안전 매수율',
  'safeSellRate': '안전 매도율',
  'safeHoldDays': '안전 보유일',
  'aggressiveBuyRate': '공격 매수율',
  'aggressiveSellRate': '공격 매도율',
  'aggressiveHoldDays': '공격 보유일',
  'renewalPeriod': '갱신 주기',
  'profitCompoundRate': '이익 재투자율',
  'lossCompoundRate': '손실 반영률',
  'monthlyWithdrawalRate': '월 출금률',
  'commissionRate': '시작 수수료율',
  'secFeeRate': 'SEC 수수료율',
  'entryChannelDays': '진입 기준일 수',
  'exitChannelDays': '청산 기준일 수',
  'atrPeriod': 'ATR 기간',
  'riskPerTradeRate': '거래당 위험 비율',
  'stopLossAtrMultiple': '손절 ATR 배수',
  'maxUnits': '최대 유닛 수',
  'pyramidSpacingAtrMultiple': '추가 진입 간격',
};

String _strategyLabel(BacktestStrategy strategy) => switch (strategy) {
  BacktestStrategy.dongpa => '동파 V1',
  BacktestStrategy.dongpaV2 => '동파 V2',
  BacktestStrategy.breakout => '돌파',
};

/// 통계 비교 행. 첫 열은 기준선(중립), 이후 열은 기준선 대비 델타를 지표
/// 방향([metricHigherIsBetter])에 맞춰 색으로 강조한다. 방향이 무의미한
/// 지표([kind]=null)는 색을 채우지 않는다.
List<_CompareCell> _statRow(
  BacktestHistoryComparison comparison,
  String label,
  MetricKind? kind,
  double Function(BacktestRunHistoryEntry) value,
  String Function(double) fmt,
) {
  final entries = comparison.entries;
  final baseline = value(entries.first);
  final compare = kind != null && comparison.comparable;
  return [
    _CompareCell(label),
    for (var i = 0; i < entries.length; i++)
      _CompareCell(
        value(entries[i]).isFinite ? fmt(value(entries[i])) : '산출 제외',
        (i == 0 ||
                !compare ||
                !baseline.isFinite ||
                !value(entries[i]).isFinite)
            ? null
            : metricSentimentColor(
                metricDeltaSentiment(kind, baseline, value(entries[i])),
              ),
      ),
  ];
}

List<List<_CompareCell>> _buildStatsRows(BacktestHistoryComparison comparison) {
  final entries = comparison.entries;
  return [
    _statRow(
      comparison,
      '총수익률',
      MetricKind.totalReturn,
      (e) => e.stats.totalReturnRate,
      _pct,
    ),
    if (entries.any((e) => e.stats.isAnnualized))
      _statRow(
        comparison,
        '연복리 수익률',
        MetricKind.cagr,
        (e) => e.stats.isAnnualized ? e.stats.cagr : double.nan,
        _pct,
      ),
    _statRow(
      comparison,
      '샤프 비율',
      MetricKind.sharpe,
      (e) => e.stats.annualVolatility > 0 ? e.stats.sharpe : double.nan,
      _num,
    ),
    // 최대낙폭은 크기(양수)로 방향을 판정하고, 표기는 음수로 보여준다.
    _statRow(
      comparison,
      '최대낙폭',
      MetricKind.maxDrawdown,
      (e) => e.stats.maxDrawdownRate,
      (v) => _pct(-v),
    ),
    _statRow(
      comparison,
      '총이익 / 총손실',
      MetricKind.profitFactor,
      (e) => e.stats.lossCount > 0 ? e.stats.profitFactor : double.nan,
      _num,
    ),
    _statRow(
      comparison,
      '승률',
      MetricKind.winRate,
      (e) => e.stats.tradeCount > 0 ? e.stats.winRate : double.nan,
      _pct,
    ),
    _statRow(
      comparison,
      '거래 수',
      null,
      (e) => e.stats.tradeCount.toDouble(),
      (v) => '${v.toInt()}건',
    ),
    if (entries.any((entry) => entry.stats.cashBlockedBuys > 0))
      _statRow(
        comparison,
        '자금 부족 매수 제외',
        null,
        (e) =>
            e.provenance?.engineVersion == backtestEngineVersion &&
                e.strategy != BacktestStrategy.breakout
            ? e.stats.cashBlockedBuys.toDouble()
            : double.nan,
        (v) => '${v.toInt()}건',
      ),
    if (entries.any((entry) => entry.totalWealthStats != null))
      _statRow(
        comparison,
        '순손익 / 초기자본',
        MetricKind.totalReturn,
        (e) => e.totalWealthStats?.totalReturnRate ?? double.nan,
        _pct,
      ),
    if (entries.any((entry) => entry.cumulativeContributions != 0))
      _statRow(
        comparison,
        '누적 입금',
        null,
        (e) => e.schemaVersion < 3 ? double.nan : e.cumulativeContributions,
        formatUsd,
      ),
    if (entries.any((entry) => entry.pendingForcedExitCount != 0))
      _statRow(
        comparison,
        '예정일 도래 미청산',
        null,
        (e) => e.schemaVersion < 3
            ? double.nan
            : e.pendingForcedExitCount.toDouble(),
        (v) => '${v.toInt()}건',
      ),
    if (entries.any((entry) => entry.cumulativeWithdrawals != 0))
      _statRow(
        comparison,
        '누적 출금',
        null,
        (e) => e.schemaVersion < 3 ? double.nan : e.cumulativeWithdrawals,
        formatUsd,
      ),
  ];
}

class _CompareTable extends StatelessWidget {
  const _CompareTable({super.key, required this.header, required this.rows});

  final List<String> header;
  final List<List<_CompareCell>> rows;

  @override
  Widget build(BuildContext context) {
    final unit = MediaQuery.textScalerOf(context).scale(13);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        border: TableBorder.all(color: AppColors.border, width: 0.5),
        columnWidths: {
          0: FixedColumnWidth(unit * 8.5),
          for (var i = 1; i < header.length; i++)
            i: FixedColumnWidth(unit * 10.5),
        },
        children: [
          TableRow(
            decoration: const BoxDecoration(color: AppColors.surfaceVariant),
            children: [
              for (final h in header)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Text(
                    h,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          for (final row in rows)
            TableRow(
              children: [
                for (var i = 0; i < row.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      row[i].text,
                      style: TextStyle(
                        color:
                            row[i].color ??
                            (i == 0
                                ? AppColors.textPrimary
                                : AppColors.textSecondary),
                        fontSize: 13,
                        fontWeight: i == 0
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

String _dateTime(DateTime d) => localMinuteStamp(d);
