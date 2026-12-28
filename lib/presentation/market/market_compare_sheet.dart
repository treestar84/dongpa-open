import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/market/market_models.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import 'market_format.dart';

Future<void> showMarketComparison(BuildContext context) {
  FocusScope.of(context).unfocus();
  final scope = ProviderScope.containerOf(context, listen: false);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => UncontrolledProviderScope(
      container: scope,
      child: const FractionallySizedBox(
        heightFactor: .91,
        child: SafeArea(top: false, child: _CompareSheet()),
      ),
    ),
  );
}

/// One app session, independent of sheet lifetime and watchlist filters.
/// Keep identifiers only. Prune on completed, unfiltered snapshots; a
/// loading or failed response has no authority to remove a selection.
final marketComparisonProvider =
    NotifierProvider<MarketComparison, Set<MarketListing>>(
      MarketComparison.new,
    );

class MarketComparison extends Notifier<Set<MarketListing>> {
  @override
  Set<MarketListing> build() {
    ref.listen(sortedMarketWatchRowsProvider, (_, next) {
      if (next.isLoading || next.hasError) return;
      final keys = next.requireValue.map((item) => item.symbol.listing).toSet();
      final kept = state.intersection(keys);
      if (kept.length != state.length) state = Set.unmodifiable(kept);
    });
    return const {};
  }

  void select(MarketListing key, bool selected) {
    final rows = ref.read(sortedMarketWatchRowsProvider);
    if (rows.isLoading || rows.hasError) return;
    final available = rows.requireValue
        .where((r) => r.symbol.hasListing)
        .map((r) => r.symbol.listing)
        .toSet();
    final next = state.intersection(available);
    if (selected) {
      if (next.length < 3 && available.contains(key)) next.add(key);
    } else {
      next.remove(key);
    }
    state = Set.unmodifiable(next);
  }

  void clear() => state = const {};
}

class _CompareSheet extends ConsumerWidget {
  const _CompareSheet();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(sortedMarketWatchRowsProvider);
    final source = ref.watch(marketDataModeProvider);
    final stored = ref.watch(marketComparisonProvider);
    final keys = rows.valueOrNull?.map((row) => row.symbol.listing).toSet();
    final selection = keys == null
        ? <MarketListing>{}
        : stored.intersection(keys);
    final control = ref.read(marketComparisonProvider.notifier);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 6, top: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '종목 비교 · ${selection.length}/3',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('market-compare-reset'),
                tooltip: '비교 선택 초기화',
                onPressed: stored.isEmpty ? null : control.clear,
                icon: const Icon(Icons.restart_alt),
              ),
              IconButton(
                key: const ValueKey('market-compare-close'),
                tooltip: '비교 닫기',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Expanded(
          child: rows.when(
            loading: () => const EmptyMarketData(message: '시세 갱신 중'),
            error: (_, _) => Center(
              child: TextButton(
                onPressed: () => ref.read(marketRefreshProvider)(),
                child: const Text('조회 실패 · 다시 시도'),
              ),
            ),
            data: (all) {
              final byKey = {for (final row in all) row.symbol.listing: row};
              final chosen = [for (final id in selection) ?byKey[id]];
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${source.label} · USD · 종목별 조회 시각은 다를 수 있습니다.',
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    if (all.isEmpty)
                      const Text('비교할 관심 종목이 없습니다.')
                    else if (chosen.length < 2)
                      const Text('전체 관심 종목에서 2~3개를 선택하세요.')
                    else
                      for (final item in chosen) _QuoteCard(item),
                    const Divider(height: 24),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final row in all)
                          FilterChip(
                            key: ValueKey(
                              'market-compare-toggle-${row.symbol.realtimeKey}',
                            ),
                            label: Text(
                              '${row.symbol.normalizedSymbol} · ${row.symbol.quoteExchangeCode}',
                            ),
                            tooltip: row.symbol.name,
                            selected: selection.contains(row.symbol.listing),
                            materialTapTargetSize: MaterialTapTargetSize.padded,
                            onSelected:
                                !row.symbol.hasListing ||
                                    (selection.length >= 3 &&
                                        !selection.contains(row.symbol.listing))
                                ? null
                                : (yes) =>
                                      control.select(row.symbol.listing, yes),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard(this.item);
  final MarketWatchItem item;

  @override
  Widget build(BuildContext context) {
    final s = item.symbol;
    final q = item.quote;
    return Container(
      key: ValueKey('market-comparison-${s.realtimeKey}'),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${s.normalizedSymbol} · ${s.quoteExchangeCode}  ${s.name}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          if (q.direction == MarketPriceDirection.unavailable)
            const Text('미확인 · 종목과 거래소에 맞는 유효한 시세 없음')
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  marketPrice(q.price),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
                Text(
                  '${signedMoney(q.change)}  (${signedPercent(q.changeRate)})',
                  style: TextStyle(
                    color: directionColor(q.direction),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 14,
              children: [
                Text('전일 종가 ${marketPrice(q.previousClose)}'),
                if (q.confirmedVolume case final n?)
                  Text('거래량 $n주')
                else
                  const Text('거래량 미확인'),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              '조회 ${marketKst(q.fetchedAt)}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
