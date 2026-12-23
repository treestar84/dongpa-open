import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/strategy/strategy_execution_audit.dart';
import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/account/account_models.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/kis_provider.dart';
import '../design_system/ds_components.dart';
import '../design_system/ds_tokens.dart';
import '../dongpa_parity/dongpa_pnl_realized_table.dart';
import '../dongpa_parity/dongpa_record_tables.dart';
import '../regime/regime_audit_card.dart';
import '../shell/nav_state.dart';
import 'order_lifecycle_card.dart';
import 'broker_observation_card.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';
import '../widgets/top_category_tabs.dart';

class HistoryAuditTab extends ConsumerWidget {
  const HistoryAuditTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(dongpaStateProvider);
    final accountSnapshot = ref.watch(accountSnapshotProvider);
    final runStates = ref.watch(strategyRunStatesProvider);
    final section = ref.watch(historySectionProvider);
    return AsyncValueView<DongpaState>(
      value: state,
      onRetry: () => ref.invalidate(dongpaStateProvider),
      data: (data) => RefreshIndicator(
        color: AppColors.accent,
        backgroundColor: AppColors.surface,
        onRefresh: () async {
          ref.invalidate(dongpaStateProvider);
          ref.invalidate(accountSnapshotProvider);
          ref.invalidate(strategyRunStatesProvider);
        },
        child: IndexedStack(
          index: HistorySection.values.indexOf(section),
          children: [
            _sectionList(
              key: const PageStorageKey('history-overview-section'),
              children: [
                _HistorySectionSelector(section: section),
                _AuditOverview(state: data),
                const RegimeAuditCard(),
              ],
            ),
            _sectionList(
              key: const PageStorageKey('history-pnl-section'),
              children: [
                _HistorySectionSelector(section: section),
                _PnlAuditSection(records: data.records),
              ],
            ),
            _sectionList(
              key: const PageStorageKey('history-execution-section'),
              children: [
                _HistorySectionSelector(section: section),
                _ExecutionAuditSection(
                  state: data,
                  accountSnapshot: accountSnapshot,
                  runStates: runStates,
                ),
                const BrokerObservationCard(),
                const SizedBox(height: 12),
                const OrderLifecycleCard(),
              ],
            ),
            _sectionList(
              key: const PageStorageKey('history-record-section'),
              children: [
                _HistorySectionSelector(section: section),
                _RecordAuditSection(records: data.records),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Widget _sectionList({
    required Key key,
    required List<Widget> children,
  }) {
    return ListView(
      key: key,
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }
}

class _HistorySectionSelector extends ConsumerWidget {
  const _HistorySectionSelector({required this.section});

  final HistorySection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TopCategoryTabs<HistorySection>(
      key: const ValueKey('history-section-tabs'),
      items: HistorySection.values,
      selected: section,
      labelOf: _historySectionLabel,
      itemKeyPrefix: 'history-section-tab',
      onChanged: (item) =>
          ref.read(historySectionProvider.notifier).state = item,
    );
  }
}

class _AuditOverview extends StatelessWidget {
  const _AuditOverview({required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context) {
    final closed = state.records.where((row) => row.sellDate != null).length;
    final renewed = state.records.where((row) => row.isRenewed).length;
    final stopLoss = state.records
        .where(
          (row) =>
              row.sellDate != null &&
              row.stopLossDate != null &&
              row.sellDate == row.stopLossDate,
        )
        .length;
    return SectionCard(
      title: '감사 요약',
      child: Column(
        children: [
          _MetricRow('원장 기록', '${state.records.length}개'),
          const SizedBox(height: 8),
          _MetricRow('청산 행', '$closed개'),
          const SizedBox(height: 8),
          _MetricRow('갱신 행', '$renewed개'),
          const SizedBox(height: 8),
          _MetricRow('손절 행', '$stopLoss개'),
          const Divider(height: 20, color: AppColors.border),
          _MoneyMetricRow('총 실현손익', state.totalRealizedPnl),
          const SizedBox(height: 8),
          _MetricRow('마지막 가격일', state.lastPriceDate ?? '-'),
        ],
      ),
    );
  }
}

class _PnlAuditSection extends StatelessWidget {
  const _PnlAuditSection({required this.records});

  final List<DongpaBoardRow> records;

  @override
  Widget build(BuildContext context) {
    final months = _buildMonthlyPnl(records);
    final seasons = _buildSeasonPnl(records);
    return SectionCard(
      title: 'PNL 감사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DongpaPnlSummaryAndRealizedTable(records: records),
          const Divider(height: 24, color: AppColors.border),
          const _Subhead('월별 PNL'),
          const SizedBox(height: 8),
          if (months.isEmpty)
            const _EmptyText('실현손익이 있는 월이 없습니다')
          else
            for (var i = 0; i < months.length; i++) ...[
              _PnlBucketRow(bucket: months[i]),
              if (i < months.length - 1)
                const Divider(height: 14, color: AppColors.border),
            ],
          const Divider(height: 22, color: AppColors.border),
          const _Subhead('시즌 PNL'),
          const SizedBox(height: 8),
          if (seasons.isEmpty)
            const _EmptyText('시즌 데이터가 없습니다')
          else
            for (var i = 0; i < seasons.length; i++) ...[
              _PnlBucketRow(bucket: seasons[i]),
              if (i < seasons.length - 1)
                const Divider(height: 14, color: AppColors.border),
            ],
        ],
      ),
    );
  }
}

class _ExecutionAuditSection extends StatelessWidget {
  const _ExecutionAuditSection({
    required this.state,
    required this.accountSnapshot,
    required this.runStates,
  });

  final DongpaState state;
  final AsyncValue<AccountSnapshot?> accountSnapshot;
  final AsyncValue<List<StrategyRunState>> runStates;

  @override
  Widget build(BuildContext context) {
    final snapshot = accountSnapshot.valueOrNull;
    final states = runStates.valueOrNull ?? const [];
    final latestRecord = state.records.isEmpty ? null : state.records.last;
    final projection = buildStrategyExecutionAuditProjection(
      filledOrders: snapshot?.filledOrders ?? const [],
      positions: snapshot?.balance.positions ?? const [],
      runStates: states,
      context: StrategyExecutionContext(
        strategyId: 'dongpa_soxl',
        symbol: 'SOXL',
        strategyQty: state.holdingQty,
        contextLabel: '동파 전략 운용 원장',
        protectionNote: 'KIS 체결은 별도 감사로 보관',
        referenceOrderPrice: latestRecord?.buyOrderPrice,
        referenceMode: latestRecord?.mode,
        referenceSeason: latestRecord?.season,
        referenceWeek: latestRecord?.week,
      ),
    );

    return SectionCard(
      title: '내 체결 감사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ExecutionSummary(projection: projection),
          const Divider(height: 22, color: AppColors.border),
          if (projection.rows.isEmpty)
            const _ExecutionEmpty()
          else
            for (var i = 0; i < projection.rows.length; i++) ...[
              _ExecutionRow(row: projection.rows[i]),
              if (i < projection.rows.length - 1)
                const Divider(height: 16, color: AppColors.border),
            ],
        ],
      ),
    );
  }
}

class _ExecutionSummary extends StatelessWidget {
  const _ExecutionSummary({required this.projection});

  final StrategyExecutionAuditProjection projection;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            projection.title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${projection.basis} · ${projection.symbol} ${projection.recentFilledQty}주',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          _AuditRow('계좌 수량', '계좌 ${projection.accountQty}주'),
          _AuditRow('전략 수량', '전략 ${projection.strategyQty}주'),
          _AuditRow('상태', projection.statusLabel),
        ],
      ),
    );
  }
}

class _ExecutionRow extends StatelessWidget {
  const _ExecutionRow({required this.row});

  final StrategyExecutionAuditRow row;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            row.title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${row.contextText} · ${row.orderPriceText}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(
            '체결 ${_money(row.filledPrice)} · ${row.orderTime} · ${row.executionNote}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _ExecutionEmpty extends StatelessWidget {
  const _ExecutionEmpty();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _EmptyText('최근 30일 체결 내역이 없습니다'),
        SizedBox(height: 6),
        _EmptyText('KIS 체결 데이터 대기 중'),
      ],
    );
  }
}

enum _RecordFilter { all, open, closed, renewal, stopLoss }

class _RecordAuditSection extends StatefulWidget {
  const _RecordAuditSection({required this.records});

  final List<DongpaBoardRow> records;

  @override
  State<_RecordAuditSection> createState() => _RecordAuditSectionState();
}

class _RecordAuditSectionState extends State<_RecordAuditSection> {
  static const _pageSize = 50;

  int? _season;
  _RecordFilter _filter = _RecordFilter.all;
  int _visibleCount = _pageSize;
  int _viewIndex = 0;

  void _setSeason(int? value) {
    setState(() {
      _season = value;
      _visibleCount = _pageSize;
    });
  }

  void _setFilter(_RecordFilter value) {
    setState(() {
      _filter = value;
      _visibleCount = _pageSize;
    });
  }

  void _showMore() {
    setState(() {
      _visibleCount += _pageSize;
    });
  }

  @override
  Widget build(BuildContext context) {
    final seasons = widget.records.map((row) => row.season).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final latestDate = widget.records.isEmpty ? '' : widget.records.last.date;
    final filtered = widget.records.where((row) {
      if (_season != null && row.season != _season) return false;
      return switch (_filter) {
        _RecordFilter.all => true,
        _RecordFilter.open => row.isOpen(latestDate),
        _RecordFilter.closed => row.sellDate != null,
        _RecordFilter.renewal => row.isRenewed,
        _RecordFilter.stopLoss =>
          row.sellDate != null &&
              row.stopLossDate != null &&
              row.sellDate == row.stopLossDate,
      };
    }).toList();
    final rows = filtered.reversed.take(_visibleCount).toList();
    final remainingCount = filtered.length - rows.length;

    return SectionCard(
      title: '운용 원장 감사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int?>(
            initialValue: _season,
            dropdownColor: AppColors.surface,
            decoration: _auditInputDecoration('시즌'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('전체 시즌')),
              for (final season in seasons)
                DropdownMenuItem<int?>(
                  value: season,
                  child: Text('시즌 $season'),
                ),
            ],
            onChanged: _setSeason,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 4,
            runSpacing: 8,
            children: [
              _AuditFilterChip(
                label: '전체',
                selected: _filter == _RecordFilter.all,
                onTap: () => _setFilter(_RecordFilter.all),
              ),
              _AuditFilterChip(
                label: '오픈',
                selected: _filter == _RecordFilter.open,
                onTap: () => _setFilter(_RecordFilter.open),
              ),
              _AuditFilterChip(
                label: '청산',
                selected: _filter == _RecordFilter.closed,
                onTap: () => _setFilter(_RecordFilter.closed),
              ),
              _AuditFilterChip(
                label: '갱신',
                selected: _filter == _RecordFilter.renewal,
                onTap: () => _setFilter(_RecordFilter.renewal),
              ),
              _AuditFilterChip(
                label: '손절',
                selected: _filter == _RecordFilter.stopLoss,
                onTap: () => _setFilter(_RecordFilter.stopLoss),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DsSegmentedTabs(
            key: const ValueKey('record-audit-view-toggle'),
            items: const ['목록', '표', '원장'],
            selectedIndex: _viewIndex,
            onChanged: (index) => setState(() => _viewIndex = index),
          ),
          const SizedBox(height: 12),
          switch (_viewIndex) {
            0 => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '표시 ${rows.length}행 / 필터 결과 ${filtered.length}행',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 8),
                if (rows.isEmpty)
                  const _EmptyText('조건에 맞는 원장 기록이 없습니다')
                else
                  for (final row in rows) _RecordRow(row: row),
                if (remainingCount > 0) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('record-audit-show-more'),
                    onPressed: _showMore,
                    icon: const Icon(Icons.expand_more_outlined, size: 18),
                    label: Text('운용 원장 더 보기 ($remainingCount행 남음)'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accentLight,
                      side: const BorderSide(color: AppColors.border),
                    ),
                  ),
                ],
              ],
            ),
            1 => DongpaRecordDenseTable(records: widget.records),
            _ => DongpaRecordLedgerTable(records: widget.records),
          },
        ],
      ),
    );
  }
}

class _PnlBucketRow extends StatelessWidget {
  const _PnlBucketRow({required this.bucket});

  final _PnlBucket bucket;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                bucket.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '청산 ${bucket.tradeCount}건 · 말일 자산 \$${bucket.totalAssets.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        MoneyText(
          bucket.realizedPnl,
          colorize: true,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.row});

  final DongpaBoardRow row;

  @override
  Widget build(BuildContext context) {
    final closed = row.sellDate != null;
    final status = row.buyFillPrice == null
        ? '주문대기'
        : closed
        ? '청산'
        : '보유';
    final statusColor = row.buyFillPrice == null
        ? AppColors.warning
        : closed
        ? AppColors.statusOk
        : AppColors.info;

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Material(
        color: Colors.transparent,
        child: ExpansionTile(
          key: PageStorageKey('history-record-${row.date}-${row.tradingDay}'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
          title: Row(
            children: [
              Container(
                width: 54,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  status,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${row.date} · S${row.season} D${row.tradingDay} · ${row.mode}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Text(
            '시드 ${_money(row.seedAmount)} · 매수가 ${_money(row.buyFillPrice)} · 목표 ${_money(row.sellTargetPrice)}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          children: [_FormulaBlock(row: row)],
        ),
      ),
    );
  }
}

class _FormulaBlock extends StatelessWidget {
  const _FormulaBlock({required this.row});

  final DongpaBoardRow row;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          const _Subhead('계산 근거'),
          const SizedBox(height: 8),
          const _AuditGroupLabel('매수'),
          _AuditRow('시드 금액', _money(row.seedAmount)),
          _AuditRow('매수 주문가', _money(row.buyOrderPrice)),
          _AuditRow('종가', _money(row.closePrice)),
          _AuditRow('체결 매수가', _money(row.buyFillPrice)),
          _AuditRow(
            '매수 수량/금액',
            '${row.buyQty ?? '-'}주 / ${_money(row.buyAmount)}',
          ),
          _AuditRow('매수 수수료', _money(row.buyCommission)),
          const _AuditGroupLabel('매도'),
          _AuditRow('매도 목표가', _money(row.sellTargetPrice)),
          _AuditRow('손절 예정일', row.stopLossDate ?? '-'),
          _AuditRow(
            '매도일/체결가',
            '${row.sellDate ?? '-'} / ${_money(row.sellFillPrice)}',
          ),
          _AuditRow(
            '매도 금액/수수료',
            '${_money(row.sellAmount)} / ${_money(row.sellCommissionSec)}',
          ),
          const _AuditGroupLabel('손익'),
          _AuditRow('실현손익', _money(row.realizedPnl)),
          _AuditRow('평가손익', _money(row.currentEvalPnl)),
          _AuditRow(
            '평가손익률',
            row.currentEvalPnlRate == null
                ? '-'
                : '${row.currentEvalPnlRate!.toStringAsFixed(2)}%',
          ),
          const _AuditGroupLabel('갱신·인출'),
          _AuditRow(
            '갱신/복리 반영',
            '${row.isRenewed ? '갱신일' : '일반일'} / ${_money(row.compoundAmount)}',
          ),
          _AuditRow('갱신 기간 손익', _money(row.periodRealizedPnl)),
          _AuditRow('인출 반영률', _percent(row.withdrawalRate)),
          _AuditRow('인출 제외액', _money(row.withdrawalAmount)),
          _AuditRow(
            '유효 복리율',
            '${_percent(row.effectiveProfitCompoundRate)} / ${_percent(row.effectiveLossCompoundRate)}',
          ),
          _AuditRow(
            '자본/현금/총자산',
            '${_money(row.capital)} / ${_money(row.cashBalance)} / ${_money(row.totalAssets)}',
          ),
        ],
      ),
    );
  }
}

class _AuditFilterChip extends StatelessWidget {
  const _AuditFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: AppColors.accent.withValues(alpha: 0.16),
      backgroundColor: AppColors.surfaceVariant.withValues(alpha: 0.72),
      side: BorderSide.none,
      shape: const RoundedRectangleBorder(),
      labelStyle: TextStyle(
        color: selected ? AppColors.accentLight : AppColors.textMuted,
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

class _Subhead extends StatelessWidget {
  const _Subhead(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        color: AppColors.accentLight,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _AuditGroupLabel extends StatelessWidget {
  const _AuditGroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(label, style: DsTextStyles.sectionLabel),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _MoneyMetricRow extends StatelessWidget {
  const _MoneyMetricRow(this.label, this.value);

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        MoneyText(
          value,
          colorize: true,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _AuditRow extends StatelessWidget {
  const _AuditRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 98,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyText extends StatelessWidget {
  const _EmptyText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
    );
  }
}

class _PnlBucket {
  const _PnlBucket({
    required this.label,
    required this.realizedPnl,
    required this.tradeCount,
    required this.totalAssets,
  });

  final String label;
  final double realizedPnl;
  final int tradeCount;
  final double totalAssets;
}

List<_PnlBucket> _buildMonthlyPnl(List<DongpaBoardRow> records) {
  final keys = <String>[];
  final rowsByMonth = <String, List<DongpaBoardRow>>{};
  for (final row in records.where((row) => row.realizedPnl != null)) {
    final date = row.sellDate ?? row.date;
    final key = date.length >= 7 ? date.substring(0, 7) : date;
    rowsByMonth
        .putIfAbsent(key, () {
          keys.add(key);
          return [];
        })
        .add(row);
  }
  keys.sort((a, b) => b.compareTo(a));
  return keys.map((key) {
    final rows = rowsByMonth[key]!;
    return _PnlBucket(
      label: key,
      realizedPnl: rows.fold(0.0, (sum, row) => sum + (row.realizedPnl ?? 0)),
      tradeCount: rows.length,
      totalAssets: rows.last.totalAssets,
    );
  }).toList();
}

List<_PnlBucket> _buildSeasonPnl(List<DongpaBoardRow> records) {
  final seasons = <int>[];
  final rowsBySeason = <int, List<DongpaBoardRow>>{};
  for (final row in records) {
    rowsBySeason
        .putIfAbsent(row.season, () {
          seasons.add(row.season);
          return [];
        })
        .add(row);
  }
  seasons.sort((a, b) => b.compareTo(a));
  return seasons.map((season) {
    final rows = rowsBySeason[season]!;
    final closed = rows.where((row) => row.realizedPnl != null).toList();
    return _PnlBucket(
      label: '시즌 $season',
      realizedPnl: closed.fold(0.0, (sum, row) => sum + (row.realizedPnl ?? 0)),
      tradeCount: closed.length,
      totalAssets: rows.last.totalAssets,
    );
  }).toList();
}

InputDecoration _auditInputDecoration(String label) => InputDecoration(
  labelText: label,
  labelStyle: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
  filled: true,
  fillColor: AppColors.surfaceVariant,
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: const BorderSide(color: AppColors.accent),
  ),
);

String _historySectionLabel(HistorySection section) => switch (section) {
  HistorySection.overview => '요약',
  HistorySection.pnl => 'PNL',
  HistorySection.execution => '내 체결',
  HistorySection.record => '운용 원장',
};

String _money(double? value) =>
    value == null ? '-' : '\$${value.toStringAsFixed(2)}';

String _percent(double? value) =>
    value == null ? '-' : '${(value * 100).toStringAsFixed(2)}%';
