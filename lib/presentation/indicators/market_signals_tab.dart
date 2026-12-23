import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/indicator_provider.dart';
import '../../providers/macro_provider.dart';
import '../../providers/market_provider.dart';
import '../macro/macro_tab.dart';
import '../shell/nav_state.dart';
import '../../domain/market/market_models.dart';
import '../market/market_tab.dart';
import 'market_reading_tab.dart';
import '../../providers/bigloop_provider.dart';
import '../theme/colors.dart';
import '../design_system/ds_motion.dart';
import 'indicators_tab.dart';

enum MarketSignalsSection { reading, symbol, macro, quotes }

final marketSignalsSectionProvider = StateProvider<MarketSignalsSection>(
  (ref) => MarketSignalsSection.reading,
);

class MarketSignalsTab extends ConsumerStatefulWidget {
  const MarketSignalsTab({
    super.key,
    this.initialSection = MarketSignalsSection.reading,
  });

  final MarketSignalsSection initialSection;

  @override
  ConsumerState<MarketSignalsTab> createState() => _MarketSignalsTabState();
}

class _MarketSignalsTabState extends ConsumerState<MarketSignalsTab>
    with TickerProviderStateMixin {
  late TabController _controller;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    final initialIndex = widget.initialSection.index;
    _controller = TabController(
      length: MarketSignalsSection.values.length,
      vsync: this,
      initialIndex: initialIndex,
      animationDuration: DsMotion.reveal,
    );
    _controller.addListener(_syncSection);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(marketSignalsSectionProvider.notifier).state =
          widget.initialSection;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = DsMotion.reduced(context);
    if (reduced == _reducedMotion) return;
    _reducedMotion = reduced;
    final index = _controller.index;
    _controller
      ..removeListener(_syncSection)
      ..dispose();
    _controller = TabController(
      length: MarketSignalsSection.values.length,
      vsync: this,
      initialIndex: index,
      animationDuration: reduced ? Duration.zero : DsMotion.reveal,
    )..addListener(_syncSection);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_syncSection)
      ..dispose();
    super.dispose();
  }

  void _syncSection() {
    if (_controller.indexIsChanging) return;
    ref.read(marketSignalsSectionProvider.notifier).state =
        MarketSignalsSection.values[_controller.index];
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(marketSignalsSectionProvider, (_, next) {
      final nextIndex = MarketSignalsSection.values.indexOf(next);
      if (nextIndex != _controller.index) {
        _controller.animateTo(nextIndex);
      }
    });

    final labelSize = MediaQuery.textScalerOf(context).scale(14);
    return Column(
      children: [
        Material(
          color: AppColors.background,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < (labelSize * 4.5 + 14) * 4;
              final scrollTabs =
                  constraints.maxWidth < (labelSize * 2 + 12) * 4;
              return TabBar(
                controller: _controller,
                isScrollable: scrollTabs,
                tabAlignment: scrollTabs
                    ? TabAlignment.start
                    : TabAlignment.fill,
                labelPadding: EdgeInsets.symmetric(
                  horizontal: scrollTabs ? 14 : 4,
                ),
                onTap: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                labelColor: AppColors.accentLight,
                unselectedLabelColor: AppColors.textMuted,
                dividerColor: Colors.transparent,
                labelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                indicatorSize: TabBarIndicatorSize.tab,
                indicatorPadding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
                indicator: BoxDecoration(
                  color: AppColors.surfaceVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
                tabs: [
                  for (final (key, label, short) in const [
                    ('reading', '시장 해석', '해석'),
                    ('symbol', '종목 지표', '종목'),
                    ('macro', '거시 지표', '거시'),
                    ('quote', '시세', '시세'),
                  ])
                    if (compact && short != label)
                      Tab(
                        key: ValueKey('market-tab-$key'),
                        child: Semantics(
                          label: label,
                          excludeSemantics: true,
                          child: Text(short),
                        ),
                      )
                    else
                      Tab(key: ValueKey('market-tab-$key'), text: label),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(bigloopAdvisoryProvider);
              ref.invalidate(marketWatchSnapshotProvider);
              ref.invalidate(selectedMarketPairProvider);
              ref.invalidate(selectedMarketChartBarsProvider);
              ref.invalidate(fredConfigProvider);
              ref.invalidate(fredApiRepositoryProvider);
              ref.invalidate(macroDashboardProvider);
            },
            child: TabBarView(
              controller: _controller,
              children: [
                MarketReadingTab(
                  onInspectIndicators: () =>
                      _controller.animateTo(MarketSignalsSection.symbol.index),
                  onInspectMacro: () =>
                      _controller.animateTo(MarketSignalsSection.macro.index),
                ),
                IndicatorsTab(
                  onOpenChart: () {
                    ref.read(marketSectionProvider.notifier).state =
                        MarketSection.chart;
                    ref
                            .read(selectedMarketChartIntervalProvider.notifier)
                            .state =
                        MarketChartInterval.oneDay;
                    _controller.animateTo(MarketSignalsSection.quotes.index);
                  },
                ),
                const MacroTab(),
                const MarketTab(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

void refreshMarketSignals(WidgetRef ref) {
  ref.invalidate(marketWatchSnapshotProvider);
  ref.invalidate(selectedMarketPairProvider);
  ref.invalidate(selectedMarketChartBarsProvider);
  ref.invalidate(macroDashboardProvider);
}
