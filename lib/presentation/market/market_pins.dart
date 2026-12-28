import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/market/market_models.dart';
import '../theme/colors.dart';

/// Deliberately scoped to this ProviderScope, independent of account storage.
final marketPinsProvider = StateProvider<Set<MarketListing>>((_) => const {});

class MarketPinButton extends ConsumerWidget {
  const MarketPinButton({super.key, required this.symbol});
  final MarketSymbol symbol;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = symbol.listing;
    final pinned = ref.watch(marketPinsProvider.select((p) => p.contains(key)));
    return SizedBox.square(
      dimension: 48,
      child: IconButton(
        key: ValueKey('market-pin-${symbol.realtimeKey}'),
        tooltip:
            '${key.ticker} · ${key.exchange}  ${pinned ? '고정 해제' : '이번 실행 중 고정'}',
        color: pinned ? AppColors.textPrimary : AppColors.textSecondary,
        icon: Icon(pinned ? Icons.star_rounded : Icons.star_border_rounded),
        onPressed: symbol.hasListing
            ? () {
                ref.read(marketPinsProvider.notifier).update((previous) {
                  final next = {...previous};
                  if (!next.remove(key)) next.add(key);
                  return Set.unmodifiable(next);
                });
              }
            : null,
      ),
    );
  }
}
