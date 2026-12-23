import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_realtime_client.dart';
import '../../domain/market/market_models.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/status_chip.dart';
import 'market_format.dart';

class TradesView extends ConsumerWidget {
  const TradesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tape = ref.watch(selectedMarketRealtimeTapeProvider);
    return AsyncValueView<List<MarketRealtimeEvent>>(
      value: tape,
      onRetry: () => ref.invalidate(selectedMarketRealtimeTapeProvider),
      data: (events) {
        final ticks = events
            .whereType<MarketTradeTickEvent>()
            .map((event) => event.tick)
            .toList()
            .reversed
            .toList();
        if (ticks.isEmpty) {
          return const Center(
            child: Text('데이터 없음', style: TextStyle(color: AppColors.textMuted)),
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            if (ref.watch(marketRealtimeIsDemoProvider))
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: StatusChip(label: '데모 데이터', status: ChipStatus.warn),
              ),
            for (final tick in ticks) _TickRow(tick: tick),
          ],
        );
      },
    );
  }
}

class _TickRow extends StatelessWidget {
  const _TickRow({required this.tick});

  final MarketTradeTick tick;

  @override
  Widget build(BuildContext context) {
    final color = directionColor(tick.direction);
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${tick.time.hour.toString().padLeft(2, '0')}:${tick.time.minute.toString().padLeft(2, '0')}:${tick.time.second.toString().padLeft(2, '0')}',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ),
          Text(
            money(tick.price),
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 28),
          SizedBox(
            width: 70,
            child: Text(
              compactInt(tick.quantity),
              textAlign: TextAlign.end,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
