import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_realtime_client.dart';
import '../../domain/market/market_models.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/status_chip.dart';
import 'market_format.dart';

class CurrentView extends ConsumerWidget {
  const CurrentView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = ref.watch(selectedMarketQuoteProvider);
    final tape = ref.watch(selectedMarketRealtimeTapeProvider);
    return AsyncValueView<MarketQuote?>(
      value: quote,
      onRetry: () => ref.invalidate(marketWatchSnapshotProvider),
      data: (data) {
        if (data == null) return const EmptyMarketData();
        if (data.status != MarketDataStatus.fresh &&
            data.status != MarketDataStatus.demo) {
          return EmptyMarketData(
            message:
                '${data.symbol.normalizedSymbol} · 시세 확인 불가\n${data.message ?? '새로고침 후 다시 확인하세요.'}',
          );
        }
        final depthLevels = _latestDepthLevels(tape.valueOrNull ?? const []);
        return ListView(
          padding: const EdgeInsets.only(bottom: 18),
          children: [
            _QuotePanel(quote: data),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
              child: Row(
                children: [
                  const Text(
                    '호가',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (ref.watch(marketRealtimeIsDemoProvider)) ...[
                    const SizedBox(width: 6),
                    const StatusChip(label: '데모 데이터', status: ChipStatus.warn),
                  ],
                ],
              ),
            ),
            _DepthLadder(referencePrice: data.price, levels: depthLevels),
          ],
        );
      },
    );
  }
}

class _QuotePanel extends StatelessWidget {
  const _QuotePanel({required this.quote});

  final MarketQuote quote;

  @override
  Widget build(BuildContext context) {
    final color = directionColor(quote.direction);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          const Icon(Icons.star_border, color: AppColors.textMuted, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  quote.symbol.symbol,
                  key: ValueKey('market-current-symbol-${quote.symbol.symbol}'),
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  quote.symbol.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                money(quote.price),
                style: TextStyle(
                  color: color,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '${signedMoney(quote.change)}  ${signedPercent(quote.changeRate)}',
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DepthLadder extends StatelessWidget {
  const _DepthLadder({required this.referencePrice, required this.levels});

  final double referencePrice;
  final List<MarketDepthLevel> levels;

  @override
  Widget build(BuildContext context) {
    final rows =
        levels.isEmpty ? _fallbackDepthLevels(referencePrice) : [...levels]
          ..sort((a, b) {
            if (a.side != b.side) {
              return a.side == MarketDepthSide.ask ? -1 : 1;
            }
            return a.level.compareTo(b.level);
          });
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          for (final row in rows)
            _DepthRow(price: row.price, quantity: row.quantity, side: row.side),
        ],
      ),
    );
  }
}

class _DepthRow extends StatelessWidget {
  const _DepthRow({
    required this.price,
    required this.quantity,
    required this.side,
  });

  final double price;
  final int quantity;
  final MarketDepthSide side;

  @override
  Widget build(BuildContext context) {
    final isAsk = side == MarketDepthSide.ask;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isAsk ? AppColors.marketAsk : AppColors.marketBid,
        border: const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              isAsk ? '매도' : '매수',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
          Text(
            money(price),
            style: TextStyle(
              color: isAsk ? AppColors.marketUp : AppColors.marketDown,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 72,
            child: Text(
              compactInt(quantity),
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

List<MarketDepthLevel> _latestDepthLevels(List<MarketRealtimeEvent> events) {
  for (final event in events.reversed) {
    if (event is MarketDepthSnapshotEvent) return event.levels;
  }
  return const [];
}

List<MarketDepthLevel> _fallbackDepthLevels(double referencePrice) {
  final asks = [referencePrice + 0.2, referencePrice + 0.1, referencePrice];
  final bids = [
    referencePrice - 0.1,
    referencePrice - 0.2,
    referencePrice - 0.3,
  ];
  return [
    for (var i = 0; i < asks.length; i++)
      MarketDepthLevel(
        side: MarketDepthSide.ask,
        level: i + 1,
        price: asks[i],
        quantity: 900 + i * 120,
      ),
    for (var i = 0; i < bids.length; i++)
      MarketDepthLevel(
        side: MarketDepthSide.bid,
        level: i + 1,
        price: bids[i],
        quantity: 1200 + i * 180,
      ),
  ];
}
