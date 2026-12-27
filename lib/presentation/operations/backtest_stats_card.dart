import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/backtest/backtest_stat_reliability.dart';
import '../../domain/backtest/backtest_stats.dart';
import '../../domain/performance/daily_performance.dart';
import '../../providers/backtest_provider.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import '../widgets/money_text.dart' show formatUsd;
import '../widgets/section_card.dart';

/// 현재 V1 설정을 재생한 결과다. 랩에서 마지막으로 실행한 조건과 독립적이다.
String _calmar(BacktestStats s) =>
    s.isAnnualized && s.maxDrawdownRate > 0 ? _ratio(s.calmar) : '산출 제외';

String _sqn(BacktestStats s) =>
    backtestStatReliability(s).sqnUsable ? _ratio(s.sqn) : '산출 제외';

class BacktestStatsCard extends ConsumerWidget {
  const BacktestStatsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref
        .watch(dongpaBacktestStatsProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    if (stats == null ||
        (stats.tradeCount == 0 && stats.cashBlockedBuys == 0)) {
      return const SizedBox.shrink();
    }

    final skipped = '가용 현금·분할 한도 부족으로 매수 ${stats.cashBlockedBuys}건 제외';
    if (stats.tradeCount == 0) {
      return SectionCard(
        title: '현재 동파 V1 모의 성과',
        child: Text('청산 거래가 없습니다. $skipped'),
      );
    }
    return SectionCard(
      title: '성과 통계',
      child: InkWell(
        key: const ValueKey('backtest-stats-card'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _showDetail(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '현재 동파 V1 설정의 모의 성과 · 청산 ${stats.tradeCount}건',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (stats.cashBlockedBuys > 0) Text(skipped),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, size) {
                final minWidth =
                    MediaQuery.textScalerOf(context).scale(15) * 6.25;
                final columns = ((size.maxWidth + 8) / (minWidth + 8))
                    .floor()
                    .clamp(1, 4);
                final width = (size.maxWidth - 8 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    for (final tile in [
                      _StatTile(
                        label: '총수익률',
                        value: _pct(stats.totalReturnRate),
                        accent: stats.totalReturnRate >= 0
                            ? AppColors.positive
                            : AppColors.negative,
                      ),
                      _StatTile(
                        label: 'Calmar',
                        value: _calmar(stats),
                        accent: AppColors.info,
                      ),
                      _StatTile(
                        label: 'SQN',
                        value: _sqn(stats),
                        accent: AppColors.info,
                      ),
                      _StatTile(
                        label: '최대낙폭',
                        value: _pct(-stats.maxDrawdownRate),
                        accent: AppColors.negative,
                      ),
                    ])
                      SizedBox(width: width, child: tile),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            const Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '전체 지표·일별 추이 보기',
                  style: TextStyle(color: AppColors.accent, fontSize: 12),
                ),
                Icon(Icons.chevron_right, color: AppColors.accent, size: 16),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _BacktestStatsDetailSheet(),
    );
  }
}

class _BacktestStatsDetailSheet extends ConsumerWidget {
  const _BacktestStatsDetailSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref
        .watch(dongpaBacktestStatsProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    final history = ref
        .watch(dailyPerformanceHistoryProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <DailyPerformance>[]);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      maxChildSize: 0.92,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          const Text(
            '동파 V1 모의 성과',
            key: ValueKey('backtest-stats-detail-title'),
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          if (stats != null) ...[
            _MetricRow('총수익률', _pct(stats.totalReturnRate)),
            if (stats.isAnnualized) _MetricRow('CAGR', _pct(stats.cagr)),
            _MetricRow(
              'Sharpe',
              stats.annualVolatility > 0 ? _ratio(stats.sharpe) : '변동 없음',
            ),
            _MetricRow(
              'Sortino',
              stats.maxDrawdownRate > 0 ? _ratio(stats.sortino) : '하락 없음',
            ),
            _MetricRow('Calmar', _calmar(stats)),
            _MetricRow('최대낙폭', _pct(-stats.maxDrawdownRate)),
            _MetricRow('최장 미회복', '${stats.maxDrawdownDays}거래일'),
            _MetricRow('SQN', _sqn(stats)),
            _MetricRow(
              '총이익 / 총손실',
              stats.lossCount > 0 ? _ratio(stats.profitFactor) : '손실 없음',
            ),
            _MetricRow('승률', _pct(stats.winRate)),
            _MetricRow(
              '연속 승/패',
              '${stats.maxConsecutiveWins}/${stats.maxConsecutiveLosses}',
            ),
            _MetricRow('청산 거래', '${stats.tradeCount}건'),
            const SizedBox(height: 8),
            const KoreanText(
              '칼마 비율은 1년 이상의 연복리 수익률과 낙폭이 필요합니다. SQN은 청산 30건 이상이며 손익에 변동이 있을 때만 표시합니다.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ],
          const SizedBox(height: 24),
          const Text(
            '일별 성과 스냅샷',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (history.isEmpty)
            const Text(
              '기록된 일별 스냅샷이 없습니다.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            )
          else
            for (final entry in history.reversed.take(14))
              _SnapshotRow(entry: entry),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: accent,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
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

class _SnapshotRow extends StatelessWidget {
  const _SnapshotRow({required this.entry});

  final DailyPerformance entry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          Text(
            entry.date,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          Text(
            '${formatUsd(entry.totalAssets)} · 낙폭 ${_pct(entry.drawdownRate)}',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

String _pct(double v) {
  if (v.isNaN || v.isInfinite) return '-';
  return '${(v * 100).toStringAsFixed(2)}%';
}

String _ratio(double v) {
  if (!v.isFinite) return '산출 제외';
  return v.toStringAsFixed(2);
}
