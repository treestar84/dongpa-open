import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/currency_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../regime/regime_dashboard_cards.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/history_chart.dart';
import '../widgets/money_text.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

class DashboardTab extends ConsumerWidget {
  const DashboardTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(dongpaStateProvider);
    return AsyncValueView<DongpaState>(
      value: state,
      onRetry: () => ref.invalidate(dongpaStateProvider),
      data: (data) => _DashboardBody(state: data, ref: ref),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.state, required this.ref});

  final DongpaState state;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        ref.invalidate(dongpaPriceDataProvider);
        ref.invalidate(dongpaStateProvider);
      },
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _SummaryStrip(state: state),
          _AssetChartCard(records: state.records),
          _PriceChartCard(prices: state.prices),
          _CumulativeStatsCard(state: state),
          const RegimeStatusCard(),
          const RegimeSignalSummaryCard(),
          _PnlAuditCard(records: state.records),
          _RecordAuditCard(records: state.records),
        ],
      ),
    );
  }
}

// ── 상단 요약 스트립 ──────────────────────────────────────────────────────────

class _SummaryStrip extends ConsumerWidget {
  const _SummaryStrip({required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final isSF = state.currentMode == 'SF';
    final pnlRate = state.boardSummary.assetPnlRate;
    final pnlColor = pnlRate >= 0 ? AppColors.positive : AppColors.negative;
    final pnlSign = pnlRate >= 0 ? '+' : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        children: [
          Row(
            children: [
              StatusChip(
                label: isSF ? 'SF' : 'AG',
                status: isSF ? ChipStatus.info : ChipStatus.warn,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '동파 총자산 (${currency.code})',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                    MoneyText(
                      state.totalAssets,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$pnlSign${pnlRate.toStringAsFixed(2)}%',
                style: TextStyle(
                  color: pnlColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── 자산 추이 차트 ────────────────────────────────────────────────────────────

class _AssetChartCard extends ConsumerWidget {
  const _AssetChartCard({required this.records});

  final List<DongpaBoardRow> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final rate = ref.watch(usdKrwRateProvider).rate;
    return SectionCard(
      title: '자산 추이',
      child: HistoryChart(
        title: '자산 추이',
        sourceLabel: '동파 SOXL 계산 원장 · 입출금 포함 · ${currency.code}',
        points: [
          for (final row in records)
            if (row.closePrice != null)
              HistoryChartPoint(DateTime.parse(row.date), row.totalAssets),
        ],
        formatValue: (value) =>
            formatUsdForCurrency(value, currency, usdKrwRate: rate),
      ),
    );
  }
}

class _PriceChartCard extends StatelessWidget {
  const _PriceChartCard({required this.prices});
  final List<PriceBar> prices;

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'SOXL 가격',
    child: HistoryChart(
      title: 'SOXL 가격',
      sourceLabel: '저장된 일별 종가 · USD',
      points: [
        for (final bar in prices) HistoryChartPoint(bar.date, bar.close),
      ],
      formatValue: formatUsd,
    ),
  );
}

// ── 누적 통계 카드 ────────────────────────────────────────────────────────────

class _CumulativeStatsCard extends ConsumerWidget {
  const _CumulativeStatsCard({required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final cum = state.mobileView.cumulativeSummary;
    final mob = state.mobileSummary;
    return SectionCard(
      title: '누적 통계',
      child: Column(
        children: [
          _StatRow('시즌', '${mob.season}'),
          const SizedBox(height: 8),
          _StatRow('총 매수', '${mob.buyCount}회'),
          const SizedBox(height: 8),
          _StatRow('손절', '${mob.stopLossCount}회'),
          const Divider(height: 20, color: AppColors.border),
          _MoneyRow('총 실현손익', cum.totalRealizedPnl),
          const SizedBox(height: 8),
          _MoneyRow('평가손익', cum.unrealizedPnl),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '자산수익률',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              MoneyText(
                cum.assetPnlRate,
                currency: '%',
                colorize: true,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const Divider(height: 20, color: AppColors.border),
          _StatRow('보유주식', '${state.holdingQty}주'),
          const SizedBox(height: 8),
          _StatRow(
            '투자금',
            formatUsdForCurrency(
              state.currentCapital,
              currency,
              usdKrwRate: usdKrwRate,
            ),
          ),
          const SizedBox(height: 8),
          _StatRow(
            '예수금',
            formatUsdForCurrency(
              state.cashBalance,
              currency,
              usdKrwRate: usdKrwRate,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(this.label, this.value);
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
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

class _MoneyRow extends StatelessWidget {
  const _MoneyRow(this.label, this.amount);
  final String label;
  final double amount;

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
          amount,
          colorize: true,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

// ── PNL 요약 카드 ────────────────────────────────────────────────────────────

class _PnlAuditCard extends StatelessWidget {
  const _PnlAuditCard({required this.records});

  final List<DongpaBoardRow> records;

  @override
  Widget build(BuildContext context) {
    final allMonths = _buildAllMonthlyPnl(records);
    final allSeasons = _buildAllSeasonPnl(records);
    final months = allMonths.take(6).toList();
    final seasons = allSeasons.take(6).toList();
    return SectionCard(
      title: 'PNL 요약',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AuditSubhead('월별 PNL'),
          Text(
            '미리보기 ${months.length}/${allMonths.length}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          if (months.isEmpty)
            const _EmptyAuditText('실현손익이 있는 월이 없습니다')
          else
            for (var i = 0; i < months.length; i++) ...[
              _PnlRow(
                label: months[i].label,
                realizedPnl: months[i].realizedPnl,
                tradeCount: months[i].tradeCount,
                totalAssets: months[i].totalAssets,
              ),
              if (i < months.length - 1)
                const Divider(height: 14, color: AppColors.border),
            ],
          const Divider(height: 22, color: AppColors.border),
          const _AuditSubhead('시즌 PNL'),
          Text(
            '미리보기 ${seasons.length}/${allSeasons.length}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          if (seasons.isEmpty)
            const _EmptyAuditText('시즌 데이터가 없습니다')
          else
            for (var i = 0; i < seasons.length; i++) ...[
              _PnlRow(
                label: '시즌 ${seasons[i].season}',
                realizedPnl: seasons[i].realizedPnl,
                tradeCount: seasons[i].tradeCount,
                totalAssets: seasons[i].totalAssets,
              ),
              if (i < seasons.length - 1)
                const Divider(height: 14, color: AppColors.border),
            ],
        ],
      ),
    );
  }
}

class _PnlRow extends ConsumerWidget {
  const _PnlRow({
    required this.label,
    required this.realizedPnl,
    required this.tradeCount,
    required this.totalAssets,
  });

  final String label;
  final double realizedPnl;
  final int tradeCount;
  final double totalAssets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '청산 $tradeCount건 · 월/시즌 말 자산 ${formatUsdForCurrency(totalAssets, currency, usdKrwRate: usdKrwRate)}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        MoneyText(
          realizedPnl,
          colorize: true,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _PnlBucket {
  const _PnlBucket({
    required this.label,
    required this.realizedPnl,
    required this.tradeCount,
    required this.totalAssets,
    this.season,
  });

  final String label;
  final double realizedPnl;
  final int tradeCount;
  final double totalAssets;
  final int? season;
}

List<_PnlBucket> _buildAllMonthlyPnl(List<DongpaBoardRow> records) {
  final keys = <String>[];
  final rowsByMonth = <String, List<DongpaBoardRow>>{};
  for (final row in records.where((r) => r.realizedPnl != null)) {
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
      realizedPnl: rows.fold(0.0, (sum, r) => sum + (r.realizedPnl ?? 0)),
      tradeCount: rows.length,
      totalAssets: rows.last.totalAssets,
    );
  }).toList();
}

List<_PnlBucket> _buildAllSeasonPnl(List<DongpaBoardRow> records) {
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
    final closed = rows.where((r) => r.realizedPnl != null).toList();
    return _PnlBucket(
      label: '시즌 $season',
      season: season,
      realizedPnl: closed.fold(0.0, (sum, r) => sum + (r.realizedPnl ?? 0)),
      tradeCount: closed.length,
      totalAssets: rows.last.totalAssets,
    );
  }).toList();
}

// ── 운용 원장 요약 카드 ─────────────────────────────────────────────────────────

enum _RecordFilter { all, open, closed, renewal, stopLoss }

class _RecordAuditCard extends StatefulWidget {
  const _RecordAuditCard({required this.records});

  final List<DongpaBoardRow> records;

  @override
  State<_RecordAuditCard> createState() => _RecordAuditCardState();
}

class _RecordAuditCardState extends State<_RecordAuditCard> {
  int? _season;
  _RecordFilter _filter = _RecordFilter.all;

  @override
  Widget build(BuildContext context) {
    final seasons = widget.records.map((r) => r.season).toSet().toList()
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
    final rows = filtered.reversed.take(30).toList();

    return SectionCard(
      title: '운용 원장 요약',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int?>(
                  initialValue: _season,
                  dropdownColor: AppColors.surface,
                  decoration: _auditInputDecoration('시즌'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('전체 시즌'),
                    ),
                    for (final season in seasons)
                      DropdownMenuItem<int?>(
                        value: season,
                        child: Text('시즌 $season'),
                      ),
                  ],
                  onChanged: (value) => setState(() => _season = value),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChip(
                label: '전체',
                selected: _filter == _RecordFilter.all,
                onTap: () => setState(() => _filter = _RecordFilter.all),
              ),
              _FilterChip(
                label: '오픈',
                selected: _filter == _RecordFilter.open,
                onTap: () => setState(() => _filter = _RecordFilter.open),
              ),
              _FilterChip(
                label: '청산',
                selected: _filter == _RecordFilter.closed,
                onTap: () => setState(() => _filter = _RecordFilter.closed),
              ),
              _FilterChip(
                label: '갱신',
                selected: _filter == _RecordFilter.renewal,
                onTap: () => setState(() => _filter = _RecordFilter.renewal),
              ),
              _FilterChip(
                label: '손절',
                selected: _filter == _RecordFilter.stopLoss,
                onTap: () => setState(() => _filter = _RecordFilter.stopLoss),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '미리보기 ${rows.length}/${filtered.length}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          if (rows.isEmpty)
            const _EmptyAuditText('조건에 맞는 원장 기록이 없습니다')
          else
            for (final row in rows) _RecordExpansion(row: row),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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
      selectedColor: AppColors.accent.withValues(alpha: 0.22),
      backgroundColor: AppColors.surfaceVariant,
      side: BorderSide(color: selected ? AppColors.accent : AppColors.border),
      labelStyle: TextStyle(
        color: selected ? AppColors.accentLight : AppColors.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _RecordExpansion extends ConsumerWidget {
  const _RecordExpansion({required this.row});

  final DongpaBoardRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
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
            '시드 ${_money(row.seedAmount, currency, usdKrwRate: usdKrwRate)} · 매수가 ${_money(row.buyFillPrice, currency, usdKrwRate: usdKrwRate)} · 목표 ${_money(row.sellTargetPrice, currency, usdKrwRate: usdKrwRate)}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          children: [_FormulaBlock(row: row)],
        ),
      ),
    );
  }
}

class _FormulaBlock extends ConsumerWidget {
  const _FormulaBlock({required this.row});

  final DongpaBoardRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          const _AuditSubhead('계산 근거'),
          const SizedBox(height: 8),
          _AuditRow(
            '시드 금액',
            _money(row.seedAmount, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '매수 주문가',
            _money(row.buyOrderPrice, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '종가',
            _money(row.closePrice, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '체결 매수가',
            _money(row.buyFillPrice, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '매수 수량/금액',
            '${row.buyQty ?? '-'}주 / ${_money(row.buyAmount, currency, usdKrwRate: usdKrwRate)}',
          ),
          _AuditRow(
            '매수 수수료',
            _money(row.buyCommission, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '매도 목표가',
            _money(row.sellTargetPrice, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow('손절 예정일', row.stopLossDate ?? '-'),
          _AuditRow(
            '매도일/체결가',
            '${row.sellDate ?? '-'} / ${_money(row.sellFillPrice, currency, usdKrwRate: usdKrwRate)}',
          ),
          _AuditRow(
            '매도 금액/수수료',
            '${_money(row.sellAmount, currency, usdKrwRate: usdKrwRate)} / ${_money(row.sellCommissionSec, currency, usdKrwRate: usdKrwRate)}',
          ),
          _AuditRow(
            '실현손익',
            _money(row.realizedPnl, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '평가손익',
            _money(row.currentEvalPnl, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '평가손익률',
            row.currentEvalPnlRate == null
                ? '-'
                : '${row.currentEvalPnlRate!.toStringAsFixed(2)}%',
          ),
          _AuditRow(
            '갱신/복리 반영',
            '${row.isRenewed ? '갱신일' : '일반일'} / ${_money(row.compoundAmount, currency, usdKrwRate: usdKrwRate)}',
          ),
          _AuditRow(
            '갱신 기간 손익',
            _money(row.periodRealizedPnl, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow('인출 반영률', _percent(row.withdrawalRate)),
          _AuditRow(
            '인출 제외액',
            _money(row.withdrawalAmount, currency, usdKrwRate: usdKrwRate),
          ),
          _AuditRow(
            '유효 복리율',
            '${_percent(row.effectiveProfitCompoundRate)} / ${_percent(row.effectiveLossCompoundRate)}',
          ),
          _AuditRow(
            '자본/현금/총자산',
            '${_money(row.capital, currency, usdKrwRate: usdKrwRate)} / ${_money(row.cashBalance, currency, usdKrwRate: usdKrwRate)} / ${_money(row.totalAssets, currency, usdKrwRate: usdKrwRate)}',
          ),
        ],
      ),
    );
  }
}

class _AuditSubhead extends StatelessWidget {
  const _AuditSubhead(this.label);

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

class _EmptyAuditText extends StatelessWidget {
  const _EmptyAuditText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
    );
  }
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

String _money(
  double? value,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) => value == null
    ? '-'
    : formatUsdForCurrency(value, currency, usdKrwRate: usdKrwRate);

String _percent(double? value) =>
    value == null ? '-' : '${(value * 100).toStringAsFixed(2)}%';
