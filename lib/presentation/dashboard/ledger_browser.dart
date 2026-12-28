import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/dongpa/ledger_review.dart';

import '../../providers/currency_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/review_controls.dart';
import 'ledger_inspection.dart';

enum _Filter {
  all('전체'),
  open('오픈'),
  closed('청산'),
  noBuy('미매수'),
  projection('예고'),
  renewal('갱신'),
  stop('손절'),
  invalid('확인 필요');

  const _Filter(this.label);
  final String label;
  bool accepts(LedgerEntry e) => switch (this) {
    all => true,
    open => e.kind == LedgerKind.open,
    closed => e.kind == LedgerKind.closed,
    noBuy => e.kind == LedgerKind.noBuy,
    projection => e.kind == LedgerKind.projection,
    renewal => e.kind != LedgerKind.projection && e.row.isRenewed,
    stop => e.stopped,
    invalid => e.kind == LedgerKind.invalid || e.costProblem,
  };
}

class LedgerBrowser extends StatefulWidget {
  const LedgerBrowser({
    super.key,
    required this.entries,
    required this.clear,
    this.scope,
  });
  final List<LedgerEntry> entries;
  final String? scope;
  final VoidCallback clear;
  @override
  State<LedgerBrowser> createState() => _BrowserState();
}

class _BrowserState extends State<LedgerBrowser> {
  final search = TextEditingController();
  _Filter filter = _Filter.all;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.entries.reversed
        .where((e) => filter.accepts(e) && e.matches(search.text))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.scope != null) ...[
          Text(
            widget.scope!,
            style: const TextStyle(
              color: AppColors.accentLight,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextButton(
            onPressed: widget.clear,
            child: const Text('범위 해제 · 전체 원장'),
          ),
        ],
        ReviewSearch(
          label: '원장 검색',
          controller: search,
          changed: () => setState(() {}),
        ),
        const ReviewHint('매수·매도일, 시즌 S3, 회차 D8, 모드 SF · 공백으로 조합'),
        const SizedBox(height: 8),
        ReviewChoices(
          labels: {for (final f in _Filter.values) f: f.label},
          selected: filter,
          onChanged: (value) => setState(() => filter = value),
        ),
        if (filter == _Filter.stop)
          const ReviewHint('손절 예정일과 매도일이 같은 청산입니다. 이익 거래도 포함될 수 있습니다.'),
        const SizedBox(height: 8),
        ReviewHint(
          '검색 결과 ${rows.length} / ${widget.entries.length}행 · 최근 원장일 순',
        ),
        ReviewPages<LedgerEntry>(
          key: ValueKey((filter, search.text)),
          label: '원장',
          items: rows,
          empty: '조건에 맞는 원장 기록이 없습니다',
          itemBuilder: (entry) => _RecordExpansion(entry: entry),
        ),
      ],
    );
  }
}

class _RecordExpansion extends ConsumerWidget {
  const _RecordExpansion({required this.entry});
  final LedgerEntry entry;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = entry.row;
    final currency = ref.watch(displayCurrencyProvider);
    final rate = ref.watch(usdKrwRateProvider).rate;
    String amount(double? v) => _money(v, currency, usdKrwRate: rate);
    final (status, color) = switch (entry.kind) {
      LedgerKind.noBuy => ('미매수', AppColors.textSecondary),
      LedgerKind.open => ('보유', AppColors.info),
      LedgerKind.closed => ('청산', AppColors.statusOk),
      LedgerKind.projection => ('예고', AppColors.warning),
      LedgerKind.invalid => ('확인 필요', AppColors.warning),
    };
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 10),
      title: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            status,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          Text(
            '${row.date} · S${row.season} D${row.tradingDay} · ${row.mode}',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (row.sellDate != null)
            ReviewHint('매도 ${row.sellDate} · 실현 ${amount(row.realizedPnl)}')
          else
            ReviewHint(
              '시드 ${amount(row.seedAmount)} · 매수가 ${amount(row.buyFillPrice)} · 목표 ${amount(row.sellTargetPrice)}',
            ),
          if (entry.issue != null) ReviewHint(entry.issue!, warning: true),
          if (entry.mismatch)
            ReviewHint(
              '기록 차이 ${preciseUsd(entry.cost!.difference)} USD',
              warning: true,
            ),
        ],
      ),
      children: [_FormulaBlock(entry: entry)],
    );
  }
}

class _FormulaBlock extends ConsumerWidget {
  const _FormulaBlock({required this.entry});

  final LedgerEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = entry.row;
    final cost = entry.cost;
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
          const Text(
            '계산 근거',
            style: TextStyle(
              color: AppColors.accentLight,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (row.isProjection)
            const ReviewHint('예고 행 · 잔액은 마지막 계산 이후 고정되며 거래가 반영되지 않습니다.'),
          if (cost != null) ...[
            ReviewMetric('매매 차액 · USD', preciseUsd(cost.gross)),
            ReviewMetric('매수 비용 · USD', preciseUsd(cost.buyFee)),
            ReviewMetric('매도 + SEC · USD', preciseUsd(cost.sellFee)),
            ReviewMetric('건별 반올림 · USD', preciseUsd(cost.adjustment)),
            ReviewMetric('재계산 순손익 · USD', preciseUsd(cost.net)),
            ReviewMetric('기록 − 재계산 · USD', preciseUsd(cost.difference)),
          ],
          const SizedBox(height: 8),
          ReviewMetric(
            '시드 금액',
            _money(row.seedAmount, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '매수 주문가',
            _money(row.buyOrderPrice, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '종가',
            _money(row.closePrice, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '체결 매수가',
            _money(row.buyFillPrice, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '매수 수량/금액',
            '${row.buyQty ?? '-'}주 / ${_money(row.buyAmount, currency, usdKrwRate: usdKrwRate)}',
          ),
          ReviewMetric(
            '매수 수수료',
            _money(row.buyCommission, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '매도 목표가',
            _money(row.sellTargetPrice, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric('손절 예정일', row.stopLossDate ?? '-'),
          ReviewMetric(
            '매도일/체결가',
            '${row.sellDate ?? '-'} / ${_money(row.sellFillPrice, currency, usdKrwRate: usdKrwRate)}',
          ),
          ReviewMetric(
            '매도 금액/비용(SEC 포함)',
            '${_money(row.sellAmount, currency, usdKrwRate: usdKrwRate)} / ${_money(row.sellCommissionSec, currency, usdKrwRate: usdKrwRate)}',
          ),
          ReviewMetric(
            '실현손익',
            _money(row.realizedPnl, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '최신 가격 기준 평가손익',
            _money(row.currentEvalPnl, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '최신 가격 기준 평가손익률',
            row.currentEvalPnlRate?.isFinite != true
                ? '-'
                : '${row.currentEvalPnlRate!.toStringAsFixed(2)}%',
          ),
          ReviewMetric(
            '갱신/복리 반영',
            '${row.isRenewed ? '갱신일' : '일반일'} / ${_money(row.compoundAmount, currency, usdKrwRate: usdKrwRate)}',
          ),
          ReviewMetric(
            '갱신 기간 손익',
            _money(row.periodRealizedPnl, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric('인출 반영률', _percent(row.withdrawalRate)),
          ReviewMetric(
            '인출 제외액',
            _money(row.withdrawalAmount, currency, usdKrwRate: usdKrwRate),
          ),
          ReviewMetric(
            '유효 복리율',
            '${_percent(row.effectiveProfitCompoundRate)} / ${_percent(row.effectiveLossCompoundRate)}',
          ),
          ReviewMetric(
            '자본/현금/총자산',
            '${_money(row.capital, currency, usdKrwRate: usdKrwRate)} / ${_money(row.cashBalance, currency, usdKrwRate: usdKrwRate)} / ${_money(row.totalAssets, currency, usdKrwRate: usdKrwRate)}',
          ),
        ],
      ),
    );
  }
}

String _money(
  double? value,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) => value == null || !value.isFinite
    ? '-'
    : formatUsdForCurrency(value, currency, usdKrwRate: usdKrwRate);

String _percent(double? value) => value == null || !value.isFinite
    ? '-'
    : '${(value * 100).toStringAsFixed(2)}%';
