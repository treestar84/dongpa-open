import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import '../../data/dongpa/ledger_review.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/broker_provider.dart';
import '../../providers/currency_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../design_system/ds_components.dart';
import '../regime/regime_dashboard_cards.dart';
import '../theme/colors.dart';
import '../widgets/history_chart.dart';
import '../widgets/money_text.dart';
import '../widgets/review_controls.dart';
import '../widgets/review_source.dart';
import '../widgets/section_card.dart';
import 'ledger_browser.dart';
import 'ledger_inspection.dart';
import 'ledger_periods.dart';
import 'saved_performance.dart';

class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});
  @override
  State<DashboardTab> createState() => _HomeState();
}

class _HomeState extends State<DashboardTab> {
  int section = 0;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: DsSegmentedTabs(
          items: const ['계산 원장', '저장 기록'],
          selectedIndex: section,
          onChanged: (value) => setState(() => section = value),
        ),
      ),
      Expanded(
        child: ConfirmedReview(
          child: section == 0
              ? const _CurrentCalculation()
              : const SavedPerformance(),
        ),
      ),
    ],
  );
}

class _CurrentCalculation extends ConsumerWidget {
  const _CurrentCalculation();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(dongpaStateProvider);
    Future<void> refresh() async {
      ref.invalidate(dongpaPriceDataProvider);
      ref.invalidate(dongpaStateProvider);
      try {
        // The state provider awaits the refreshed price data before simulation.
        await ref.read(dongpaStateProvider.future);
      } catch (_) {
        // The provider owns the visible failure. Do not leak raw storage errors.
      }
    }

    return RefreshIndicator(
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      onRefresh: refresh,
      child: result.isLoading
          ? const SingleChildScrollView(
              child: ReviewNotice('계산 원장 확인 중', loading: true),
            )
          : result.hasError
          ? SingleChildScrollView(
              child: ReviewNotice('계산 원장을 불러오지 못했습니다.', retry: refresh),
            )
          : _DashboardBody(
              key: ObjectKey(result.requireValue),
              state: result.requireValue,
            ),
    );
  }
}

class _DashboardBody extends StatefulWidget {
  const _DashboardBody({super.key, required this.state});
  final DongpaState state;
  @override
  State<_DashboardBody> createState() => _DashboardState();
}

class _DashboardState extends State<_DashboardBody> {
  late final review = LedgerReview(widget.state.records);
  final _ledger = GlobalKey(),
      _periods = GlobalKey(),
      _compare = GlobalKey(),
      _costs = GlobalKey();
  String? _scope;
  List<LedgerEntry>? _selection;

  void reveal(GlobalKey target) {
    final context = target.currentContext;
    if (context != null) Scrollable.ensureVisible(context);
  }

  void inspect(String? scope, List<LedgerEntry>? entries) {
    FocusScope.of(context).unfocus();
    setState(() {
      _scope = scope;
      _selection = entries;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) reveal(_ledger);
    });
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SummaryStrip(state: widget.state, review: review),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 4,
            children: [
              for (final (text, target) in [
                if (review.observations.isNotEmpty) ('기간 비교', _compare),
                ('구간 손익', _periods),
                ('비용 대조', _costs),
                ('원장 탐색', _ledger),
              ])
                TextButton(onPressed: () => reveal(target), child: Text(text)),
            ],
          ),
        ),
        _AssetChartCard(records: review.observations),
        _PriceChartCard(prices: widget.state.prices),
        KeyedSubtree(
          key: _compare,
          child: ObservationInspection(review: review, inspect: inspect),
        ),
        _CumulativeStatsCard(review: review),
        const RegimeStatusCard(),
        const RegimeSignalSummaryCard(),
        SectionCard(
          key: _periods,
          title: 'PNL 요약',
          child: LedgerPeriods(
            review: review,
            onEvidence: (p) => inspect('${p.label} 청산 근거', p.entries),
          ),
        ),
        CostInspection(key: _costs, review: review, inspect: inspect),
        SectionCard(
          key: _ledger,
          title: '운용 원장 요약',
          child: LedgerBrowser(
            key: ObjectKey(_selection ?? review.entries),
            entries: _selection ?? review.entries,
            scope: _scope,
            clear: () => inspect(null, null),
          ),
        ),
      ],
    ),
  );
}

bool _validPrices(List<PriceBar> bars) {
  DateTime? previous;
  for (final bar in bars) {
    if (!bar.close.isFinite ||
        bar.close <= 0 ||
        bar.date.year < 2000 ||
        (previous != null && calendarDayDifference(bar.date, previous) <= 0)) {
      return false;
    }
    previous = bar.date;
  }
  return true;
}

class _SummaryStrip extends ConsumerWidget {
  const _SummaryStrip({required this.state, required this.review});
  final DongpaState state;
  final LedgerReview review;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final fx = ref.watch(usdKrwRateProvider);
    final selected = ref.watch(selectedBrokerProvider);
    final row = review.last;
    final pnl = state.boardSummary.assetPnlRate;
    final stored = state.prices.isEmpty || !_validPrices(state.prices)
        ? null
        : dateDash(state.prices.last.date);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReviewHint(
            '${selected.shortName} · 동파 SOXL 계산 원장 기준 · 실제 계좌 수익률과 다를 수 있습니다.',
          ),
          if (row == null)
            ReviewHint(
              review.seriesIssue ?? '계산을 마친 원장 행이 없습니다.',
              warning: true,
            )
          else ...[
            const SizedBox(height: 8),
            ReviewHint('동파 총자산 (${currency.code})'),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MoneyText(
                  row.totalAssets,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (state.totalAssets == row.totalAssets && pnl.isFinite)
                  Text(
                    '초기 자본 대비 ${pnl >= 0 ? '+' : ''}${pnl.toStringAsFixed(2)}%',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: pnl >= 0 ? AppColors.positive : AppColors.negative,
                    ),
                  ),
              ],
            ),
            Text(
              '계산 ${row.date} · ${row.mode}',
              style: const TextStyle(
                color: AppColors.accentLight,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          ReviewHint(
            '저장 종가 ${stored ?? '미확인'} · 예고 ${review.projectionCount}행 제외',
          ),
          if (currency == DisplayCurrency.krw)
            ReviewHint(
              '원화 표시 · ${fx.isFallback ? '대체 환율' : fx.source} 1 USD = ${fx.rate}원',
              warning: fx.isFallback,
            ),
        ],
      ),
    );
  }
}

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
        inlineExpand: true,
        title: '자산 추이',
        sourceLabel: '동파 SOXL 계산 원장 · 입출금 포함 · ${currency.code}',
        points: [
          for (final row in records)
            HistoryChartPoint(
              parseDashedTradingDate(row.date),
              row.totalAssets,
            ),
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
    child: !_validPrices(prices)
        ? const ReviewHint('저장 가격 날짜 또는 종가 확인 필요', warning: true)
        : HistoryChart(
            inlineExpand: true,
            title: 'SOXL 가격',
            sourceLabel: '저장된 일별 종가 · USD · 계산일 이후 포함 가능',
            points: [
              for (final bar in prices) HistoryChartPoint(bar.date, bar.close),
            ],
            formatValue: formatUsd,
          ),
  );
}

class _CumulativeStatsCard extends ConsumerWidget {
  const _CumulativeStatsCard({required this.review});
  final LedgerReview review;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = review.last;
    if (last == null) return const SizedBox.shrink();
    final currency = ref.watch(displayCurrencyProvider);
    final fx = ref.watch(usdKrwRateProvider).rate;
    String money(double value) => value.isFinite
        ? formatUsdForCurrency(value, currency, usdKrwRate: fx)
        : '미확인';
    final open = review.entries.where((e) => e.kind == LedgerKind.open);
    final unresolved = review.entries.any((e) => e.kind == LedgerKind.invalid);
    final complete =
        !unresolved &&
        open.every(
          (e) =>
              e.row.buyAmount?.isFinite == true &&
              e.row.buyAmount! > 0 &&
              e.row.buyCommission?.isFinite == true &&
              e.row.buyCommission! >= 0,
        );
    final cost = open.fold(
      0.0,
      (sum, e) => sum + (e.row.buyAmount ?? 0) + (e.row.buyCommission ?? 0),
    );
    return SectionCard(
      title: '누적 통계',
      child: Column(
        children: [
          ReviewMetric('계산 시즌', '${last.season}'),
          ReviewMetric('총 매수', '${review.closed.length + open.length}회'),
          ReviewMetric(
            '손절 예정일 청산',
            '${review.closed.where((e) => e.stopped).length}회',
          ),
          const Divider(color: AppColors.border),
          ReviewMetric('총 실현손익', money(review.realized.toDouble())),
          ReviewMetric(
            '평가손익',
            complete ? money(last.evaluationAmount - cost) : '미확인',
          ),
          if (unresolved)
            const ReviewHint('확인 필요한 기록을 매수·청산 집계에서 제외했습니다.', warning: true),
          const Divider(color: AppColors.border),
          ReviewMetric(
            '보유주식',
            last.holdingQty < 0 ? '미확인' : '${last.holdingQty}주',
          ),
          ReviewMetric('투자금', money(last.capital)),
          ReviewMetric('예수금', money(last.cashBalance)),
        ],
      ),
    );
  }
}
