import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/market/market_models.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import 'market_format.dart';
import 'market_pins.dart';
import 'market_compare_sheet.dart';

class WatchView extends ConsumerStatefulWidget {
  const WatchView({super.key, required this.onOpenDetail});

  final VoidCallback onOpenDetail;

  @override
  ConsumerState<WatchView> createState() => _WatchViewState();
}

class _WatchViewState extends ConsumerState<WatchView> {
  final _search = TextEditingController();
  MarketPriceDirection? _direction;
  bool _starredOnly = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(sortedMarketWatchRowsProvider);
    final selected = ref.watch(selectedMarketSymbolProvider);
    final pins = ref.watch(marketPinsProvider);
    final comparing = ref.watch(
      marketComparisonProvider.select((keys) => keys.length),
    );
    return AsyncValueView<List<MarketWatchItem>>(
      value: rows,
      onRetry: () => ref.read(marketRefreshProvider)(),
      data: (data) {
        if (data.isEmpty) return const EmptyMarketData();
        final rows = _filterRows(data, _search.text)
            .where((row) => !_starredOnly || pins.contains(row.symbol.listing))
            .toList();
        final demo = ref.watch(marketDataModeProvider).isDemo;
        MarketPriceDirection direction(MarketWatchItem row) =>
            row.quote.direction;
        final visible = rows
            .where((r) => _direction == null || _direction == direction(r))
            .toList();
        final counts = {
          for (final d in MarketPriceDirection.values)
            d: rows.where((r) => direction(r) == d).length,
        };
        return CustomScrollView(
          key: const ValueKey('watchlist-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: _SymbolSearchField(
                controller: _search,
                onChanged: (_) => setState(() => _direction = null),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        FilterChip(
                          key: const ValueKey('market-starred-only'),
                          avatar: const Icon(Icons.star_rounded, size: 18),
                          label: const Text('고정만'),
                          tooltip: '이번 실행에서 고정한 종목',
                          selected: _starredOnly,
                          showCheckmark: false,
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          onSelected: (value) => setState(() {
                            _starredOnly = value;
                            _direction = null;
                          }),
                        ),
                        TextButton.icon(
                          key: const ValueKey('market-compare-open'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => showMarketComparison(context),
                          icon: const Icon(Icons.compare_arrows_rounded),
                          label: Text(
                            comparing == 0 ? '종목 비교' : '종목 비교 · $comparing',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (visible.isEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.filter_alt_off),
                        onPressed: () => setState(() {
                          _direction = null;
                          _starredOnly = false;
                          _search.clear();
                        }),
                        label: const Text('결과 없음 · 검색과 필터 해제'),
                      ),
                    Text(
                      '${demo ? '데모' : '조회'} · ${_search.text.trim().isEmpty ? '관심 종목' : '검색 결과'} ${rows.length}개',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final (d, label) in [
                          (MarketPriceDirection.up, '상승'),
                          (MarketPriceDirection.down, '하락'),
                          (MarketPriceDirection.flat, '보합'),
                          (MarketPriceDirection.unavailable, '미확인'),
                        ])
                          Semantics(
                            selected: _direction == d,
                            child: TextButton(
                              key: ValueKey('watch-${d.name}'),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                foregroundColor: _direction == d
                                    ? Colors.black
                                    : directionColor(d),
                                backgroundColor: _direction == d
                                    ? directionColor(d)
                                    : AppColors.surface,
                              ),
                              onPressed: () => setState(
                                () => _direction = _direction == d ? null : d,
                              ),
                              child: Text(
                                '$label ${counts[d]}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (visible.isNotEmpty) ...[
              SliverToBoxAdapter(child: _SortToolbar()),
              SliverToBoxAdapter(child: _WatchHeaderRow()),
            ],
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 16),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final row = visible[index];
                  return _WatchRow(
                    item: row,
                    direction: direction(row),
                    selected: row.symbol.listing == selected.listing,
                    onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      ref.read(selectedMarketSymbolProvider.notifier).state =
                          row.symbol;
                      widget.onOpenDetail();
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SymbolSearchField extends StatelessWidget {
  const _SymbolSearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: TextField(
        key: const ValueKey('market-symbol-search-field'),
        controller: controller,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
        decoration: InputDecoration(
          constraints: const BoxConstraints(minHeight: 48),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: '검색어 지우기',
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                  icon: const Icon(Icons.close, size: 20),
                ),
          prefixIcon: const Icon(
            Icons.search,
            size: 18,
            color: AppColors.textMuted,
          ),
          hintText: '종목명·티커·거래소 검색',
          hintStyle: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
          filled: true,
          fillColor: AppColors.surfaceVariant,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: AppColors.marketUp),
          ),
        ),
      ),
    );
  }
}

List<MarketWatchItem> _filterRows(List<MarketWatchItem> rows, String query) {
  final normalizedQuery = query.trim().toLowerCase();
  if (normalizedQuery.isEmpty) return rows;
  return rows
      .where((row) {
        return row.symbol.symbol.toLowerCase().contains(normalizedQuery) ||
            row.symbol.name.toLowerCase().contains(normalizedQuery) ||
            row.symbol.normalizedExchange.toLowerCase().contains(
              normalizedQuery,
            ) ||
            row.symbol.quoteExchangeCode.toLowerCase().contains(
              normalizedQuery,
            ) ||
            switch (row.symbol.quoteExchangeCode) {
              'NAS' =>
                'nasdaq'.contains(normalizedQuery) ||
                    'nasd'.contains(normalizedQuery),
              'AMS' => 'amex'.contains(normalizedQuery),
              'NYS' => 'nyse'.contains(normalizedQuery),
              _ => false,
            };
      })
      .toList(growable: false);
}

class _SortToolbar extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(marketSortModeProvider);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          _SortChip(
            label: '등록순',
            selected: sort == MarketSortMode.watchlist,
            mode: MarketSortMode.watchlist,
          ),
          _SortChip(
            label: '종목',
            selected: sort == MarketSortMode.symbol,
            mode: MarketSortMode.symbol,
          ),
          _SortChip(
            label: '가격',
            selected: sort == MarketSortMode.price,
            mode: MarketSortMode.price,
          ),
          _SortChip(
            label: '등락률',
            selected: sort == MarketSortMode.changeRate,
            mode: MarketSortMode.changeRate,
          ),
        ],
      ),
    );
  }
}

class _SortChip extends ConsumerWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    required this.mode,
  });

  final String label;
  final bool selected;
  final MarketSortMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return InkWell(
      onTap: () => ref.read(marketSortModeProvider.notifier).state = mode,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.marketSelection
              : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? AppColors.marketUp : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

bool _stackWatchRow(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 440 ||
    MediaQuery.textScalerOf(context).scale(14) > 18;

class _WatchHeaderRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    if (_stackWatchRow(context)) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(12, 9, 12, 7),
        child: _HeaderText('종목 · 현재가(USD) · 등락률 · 거래량'),
      );
    }
    return const Padding(
      padding: EdgeInsets.fromLTRB(12, 9, 12, 7),
      child: Row(
        children: [
          SizedBox(width: 48),
          Expanded(flex: 5, child: _HeaderText('종목')),
          Expanded(flex: 3, child: _HeaderText('현재가', alignEnd: true)),
          Expanded(flex: 3, child: _HeaderText('등락률', alignEnd: true)),
          Expanded(flex: 3, child: _HeaderText('거래량', alignEnd: true)),
        ],
      ),
    );
  }
}

class _HeaderText extends StatelessWidget {
  const _HeaderText(this.text, {this.alignEnd = false});

  final String text;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: alignEnd ? TextAlign.end : TextAlign.start,
      style: const TextStyle(
        color: AppColors.textMuted,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _WatchRow extends StatelessWidget {
  const _WatchRow({
    required this.item,
    required this.direction,
    required this.selected,
    required this.onTap,
  });

  final MarketWatchItem item;
  final MarketPriceDirection direction;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final quote = item.quote;
    final available = direction != MarketPriceDirection.unavailable;
    final color = directionColor(direction);
    final stacked = _stackWatchRow(context);
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              item.symbol.normalizedSymbol,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              item.symbol.quoteExchangeCode,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
        Text(
          item.symbol.name,
          maxLines: stacked ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
      ],
    );
    final metrics = [
      Text(
        available ? marketPrice(quote.price) : '확인 불가',
        textAlign: TextAlign.end,
        style: TextStyle(
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(
        available ? signedPercent(quote.changeRate) : '—',
        textAlign: TextAlign.end,
        style: TextStyle(
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(
        switch (quote.confirmedVolume) {
          final n? => stacked ? '거래량 ${compactInt(n)}' : compactInt(n),
          null => stacked ? '거래량 —' : '—',
        },
        textAlign: TextAlign.end,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
      ),
    ];
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AppColors.marketSelection : AppColors.background,
            border: const Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              MarketPinButton(symbol: item.symbol),
              if (stacked)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: metrics,
                      ),
                    ],
                  ),
                )
              else ...[
                Expanded(flex: 5, child: name),
                for (final value in metrics) Expanded(flex: 3, child: value),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
