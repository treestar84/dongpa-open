import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/performance/daily_performance.dart';
import '../../providers/backtest_provider.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';

/// 성과 통계 카드. 현행 동파 리플레이(SimRow 시계열)에 computeBacktestStats를
/// 적용한 요약 4지표(총수익률/Calmar/SQN/최대낙폭)를 한 줄 타일로 보여준다.
/// 거래가 0건이면(리플레이에 청산 트레이드가 없음) [SizedBox.shrink]로 접혀
/// 기존 화면이 불변이다. 탭하면 전체 지표와 일별 성과 스냅샷 추이를 담은
/// 모달을 연다.
class BacktestStatsCard extends ConsumerWidget {
  const BacktestStatsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref
        .watch(dongpaBacktestStatsProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    if (stats == null || stats.tradeCount == 0) {
      return const SizedBox.shrink();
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
            Row(
              children: [
                _StatTile(
                  label: '총수익률',
                  value: _pct(stats.totalReturnRate),
                  accent: stats.totalReturnRate >= 0
                      ? AppColors.positive
                      : AppColors.negative,
                ),
                _StatTile(
                  label: 'Calmar',
                  value: _ratio(stats.calmar),
                  accent: AppColors.info,
                ),
                _StatTile(
                  label: 'SQN',
                  value: stats.sqn.toStringAsFixed(2),
                  accent: AppColors.info,
                ),
                _StatTile(
                  label: '최대낙폭',
                  value: _pct(-stats.maxDrawdownRate),
                  accent: AppColors.negative,
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.end,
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
            '백테스트 통계',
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
            _MetricRow('CAGR', _pct(stats.cagr)),
            _MetricRow('Sharpe', stats.sharpe.toStringAsFixed(2)),
            _MetricRow('Sortino', stats.sortino.toStringAsFixed(2)),
            _MetricRow('Calmar', _ratio(stats.calmar)),
            _MetricRow('최대낙폭', _pct(-stats.maxDrawdownRate)),
            _MetricRow('최장 수중기간(일)', '${stats.maxDrawdownDays}'),
            _MetricRow('SQN', stats.sqn.toStringAsFixed(2)),
            _MetricRow('Profit Factor', _ratio(stats.profitFactor)),
            _MetricRow('승률', _pct(stats.winRate)),
            _MetricRow(
              '연속 승/패',
              '${stats.maxConsecutiveWins}/${stats.maxConsecutiveLosses}',
            ),
            _MetricRow('거래 수', '${stats.tradeCount}건'),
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
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            entry.date,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          Text(
            '\$${entry.totalAssets.toStringAsFixed(2)} · 낙폭 ${_pct(entry.drawdownRate)}',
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
  if (v.isNaN) return '-';
  if (v.isInfinite) return v > 0 ? '∞' : '-∞';
  return v.toStringAsFixed(2);
}
