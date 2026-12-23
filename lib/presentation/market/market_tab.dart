import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../shell/nav_state.dart';
import '../design_system/ds_motion.dart';
import 'market_chart_view.dart';
import 'market_current_view.dart';
import 'market_trades_view.dart';
import 'market_watch_view.dart';

export 'market_chart_view.dart'
    show marketCandlesFromBars, marketChartDrawingWidth, marketChartXForCandle;

class MarketTab extends ConsumerStatefulWidget {
  const MarketTab({super.key});

  @override
  ConsumerState<MarketTab> createState() => _MarketTabState();
}

class _MarketTabState extends ConsumerState<MarketTab> {
  void _showSection(MarketSection next) {
    ref.read(marketSectionProvider.notifier).state = next;
  }

  Future<void> _refresh() async {
    ref.invalidate(marketWatchSnapshotProvider);
    ref.invalidate(selectedMarketChartBarsProvider);
    ref.invalidate(selectedMarketRealtimeEventsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final section = ref.watch(marketSectionProvider);
    return Column(
      children: [
        _MarketHeader(section: section, onChanged: _showSection),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: IndexedStack(
              index: MarketSection.values.indexOf(section),
              children: [
                WatchView(
                  onOpenDetail: () => _showSection(MarketSection.current),
                ),
                const CurrentView(),
                const TradesView(),
                const ChartView(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MarketHeader extends ConsumerWidget {
  const _MarketHeader({required this.section, required this.onChanged});

  final MarketSection section;
  final ValueChanged<MarketSection> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(marketDataModeProvider);
    final symbol = ref.watch(selectedMarketSymbolProvider);
    return Container(
      color: AppColors.background,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SizedBox(
              height: 36,
              child: Row(
                children: [
                  const SizedBox(width: 12),

                  Expanded(
                    child: Text(
                      section == MarketSection.watch
                          ? '관심 종목'
                          : symbol.normalizedSymbol,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Text(
                    mode.label,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
            if (section != MarketSection.watch &&
                symbol.observationNote != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Text(
                  symbol.observationNote!,
                  key: const ValueKey('market-symbol-reading-note'),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
            SizedBox(
              height:
                  48 *
                  (MediaQuery.textScalerOf(context).scale(12) / 12).clamp(
                    1.0,
                    double.infinity,
                  ),
              child: Row(
                children: [
                  for (final item in MarketSection.values)
                    Expanded(
                      child: _SectionButton(
                        section: item,
                        selected: section == item,
                        onTap: () => onChanged(item),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionButton extends StatelessWidget {
  const _SectionButton({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final MarketSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: TextButton(
        key: ValueKey('market-section-${section.name}'),
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: selected
              ? AppColors.accentLight
              : AppColors.textMuted,
          animationDuration: DsMotion.duration(context, DsMotion.response),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _sectionLabel(section),
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: DsMotion.duration(context, DsMotion.response),
              height: 2,
              width: 16,
              decoration: BoxDecoration(
                color: selected ? AppColors.accentLight : Colors.transparent,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _sectionLabel(MarketSection section) => switch (section) {
  MarketSection.watch => '관심',
  MarketSection.current => '현재가',
  MarketSection.trades => '체결',
  MarketSection.chart => '차트',
};
