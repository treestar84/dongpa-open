import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../domain/indicators/indicator_models.dart';
import '../../domain/indicators/indicator_usage.dart';
import '../../domain/market/market_models.dart';
import '../../domain/market/observation_age.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/indicator_provider.dart';
import '../../providers/market_provider.dart';
import '../widgets/async_value_view.dart';
import 'indicator_explanation_sheet.dart';
import 'indicator_header.dart';
import 'indicator_status_widgets.dart';
import 'signal_explorer.dart';

class IndicatorsTab extends ConsumerWidget {
  const IndicatorsTab({super.key, this.onOpenChart});
  final VoidCallback? onOpenChart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statuses = ref.watch(selectedIndicatorStatusesProvider);
    final symbol = ref.watch(selectedMarketSymbolProvider);
    final mode = ref.watch(marketDataModeProvider);
    return AsyncValueView<List<IndicatorStatus>>(
      value: statuses,
      onRetry: () => ref.invalidate(selectedMarketPairProvider),
      data: (items) => SignalExplorer<IndicatorStatus>(
        viewId: 'symbol',
        items: items,
        usageOf: (s) => indicatorUsage(s.family),
        codeOf: (s) => '${s.title} ${s.subtitle}',
        isStarter: (s) => starterIndicators.contains(s.family),
        conditionOf: (s) =>
            s.availability == IndicatorAvailability.unavailable ||
                s.state == null
            ? SignalCondition.missing
            : const {
                IndicatorSignalState.caution,
                IndicatorSignalState.danger,
                IndicatorSignalState.avoid,
              }.contains(s.state)
            ? SignalCondition.attention
            : SignalCondition.other,
        readingOrder:
            '먼저 거시 환경을 보고, 종목의 추세 → 힘·과열 → 거래량을 확인하세요. 최종 배분과 주문은 전략 화면에서 별도로 검토합니다.',
        header: [
          IndicatorsHeader(
            selectedSymbol: symbol,
            symbols: defaultMarketSymbols,
            intervalLabel: MarketChartInterval.oneDay.label,
            modeLabel: mode.label,
            onSymbolChanged: (next) =>
                ref.read(selectedMarketSymbolProvider.notifier).state = next,
          ),
          IndicatorDataSummary(
            statuses: items,
            asOf: ref.watch(dongpaNowProvider),
          ),
        ],
        itemBuilder: (status, view) => IndicatorCell(
          status: status,
          view: view,
          onTap: () => showIndicatorExplanationSheet(
            context,
            status,
            onOpenChart: onOpenChart,
          ),
        ),
      ),
    );
  }
}

class IndicatorDataSummary extends StatelessWidget {
  const IndicatorDataSummary({
    super.key,
    required this.statuses,
    required this.asOf,
  });
  final DateTime asOf;
  final List<IndicatorStatus> statuses;

  @override
  Widget build(BuildContext context) {
    final available = statuses
        .where((s) => s.availability == IndicatorAvailability.available)
        .length;
    final contexts = statuses
        .map((s) => s.dataContext)
        .whereType<IndicatorDataContext>();
    final data = contexts.isEmpty ? null : contexts.first;
    final date = data?.priceAsOf;
    final dateLabel = date == null
        ? '가격 기준일 확인 불가'
        : '가격 기준 ${DateFormat('yyyy.MM.dd').format(date)} · 일봉 ${data!.barCount}개';
    final missing = statuses.where(
      (s) => s.availability == IndicatorAvailability.unavailable,
    );
    final reason = missing.isEmpty ? null : missing.first.reason;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '확인 가능한 지표 $available/${statuses.length}개',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(dateLabel, style: Theme.of(context).textTheme.bodySmall),
          if (observationAge(date, asOf) == ObservationAge.future)
            const Text('미래 기준일이 감지되어 시장 해석에서 제외했습니다.'),
          if (observationAge(date, asOf) == ObservationAge.old) ...[
            const SizedBox(height: 8),
            const Text('최근 7일 가격이 없습니다. 새로고침 후 기준일을 확인하세요.'),
          ],
          if (data?.benchmarkFailed == true) ...[
            const SizedBox(height: 8),
            Text('비교 종목 ${data!.benchmarkSymbol} 조회 실패 · 상대 지표는 보류됩니다.'),
          ] else if (data != null) ...[
            const SizedBox(height: 4),
            Text(
              '비교 ${data.benchmarkSymbol} · ${data.benchmarkAsOf == null ? '기준일 확인 불가' : DateFormat('yyyy.MM.dd').format(data.benchmarkAsOf!)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (reason != null && reason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(reason),
          ],
          if (reason == 'KIS API 설정 필요' && GoRouter.maybeOf(context) != null)
            TextButton.icon(
              onPressed: () => context.go('/settings'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('시세 연결 설정'),
            ),
        ],
      ),
    );
  }
}
